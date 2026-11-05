import Foundation
import MLX
import MLXLLM
import MLXNN

@main
struct NativeTranslationChecks {
    @MainActor
    static func main() async throws {
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: fixture.path) else {
            throw CheckFailure.fixtureAlreadyExists
        }
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let runtime = NativeMLXTranslationRuntime.shared
        var passes = 0

        func expectFailure(_ label: String, _ body: () async throws -> Void) async throws {
            do {
                try await body()
                throw CheckFailure.unexpectedSuccess(label)
            } catch let error as CheckFailure {
                throw error
            } catch {
                passes += 1
                print("PASS \(label): \(type(of: error))")
            }
        }

        func translate(_ path: String, text: String = "Hello") async throws -> String {
            try await runtime.translate(text: text, modelPath: path, bookmarkData: nil, idleTimeoutSeconds: 60).text
        }

        runtime.releaseWhenIdle()
        try await expectFailure("empty input") { _ = try await translate("", text: " \n") }
        try await expectFailure("no selected folder") { _ = try await translate("") }
        try await expectFailure("missing folder") { _ = try await translate(fixture.appendingPathComponent("missing").path) }
        try await expectFailure("incomplete model folder") { _ = try await translate(fixture.path) }
        try await expectFailure("invalid bookmark") {
            _ = try await runtime.translate(text: "Hello", modelPath: fixture.path, bookmarkData: Data([0, 1, 2]), idleTimeoutSeconds: 60)
        }
        let cancelled = Task { @MainActor in try await translate(fixture.path) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            throw CheckFailure.unexpectedSuccess("cancelled request")
        } catch is CancellationError {
            passes += 1
            print("PASS cancelled request")
        }
        runtime.releaseWhenIdle()
        try await expectFailure("request after settings release") { _ = try await translate(fixture.path) }
        runtime.shutdown()

        // A deterministic, tiny zero-weight Llama exercises MLX I/O and Metal generation.
        // It is deliberately incapable of translation: every output token is "x".
        let symbols = ["x"] + (32...126).compactMap { UnicodeScalar($0).map(String.init) }.filter { $0 != "x" } + ["\n", "<eos>"]
        let vocabulary = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { ($0.element, $0.offset) })
        let config = LlamaConfiguration(
            hiddenSize: 8, hiddenLayers: 1, intermediateSize: 16,
            attentionHeads: 2, rmsNormEps: 0.00001,
            vocabularySize: symbols.count, kvHeads: 2,
            maxPositionEmbeddings: 4096, modelType: "llama"
        )
        let configuration = try JSONEncoder().encode(config)
        let configurationURL = fixture.appendingPathComponent("config.json")
        try configuration.write(to: configurationURL)
        let tokenizerConfig: [String: Any] = [
            "tokenizer_class": "PreTrainedTokenizer", "eos_token": "<eos>",
            "chat_template": "{{ messages[0]['content'] }}"
        ]
        let tokenizer: [String: Any] = [
            "version": "1.0", "added_tokens": [],
            "model": ["type": "BPE", "vocab": vocabulary, "merges": []]
        ]
        try JSONSerialization.data(withJSONObject: tokenizerConfig).write(to: fixture.appendingPathComponent("tokenizer_config.json"))
        try JSONSerialization.data(withJSONObject: tokenizer).write(to: fixture.appendingPathComponent("tokenizer.json"))
        let model = LlamaModel(config)
        let weights = Dictionary(uniqueKeysWithValues: model.parameters().flattened().map { ($0.0, MLXArray.zeros($0.1.shape)) })
        try MLX.save(arrays: weights, url: fixture.appendingPathComponent("model.safetensors"))

        var partialCount = 0
        let generated = try await runtime.translate(
            text: "Hello", modelPath: fixture.path, bookmarkData: nil, idleTimeoutSeconds: 60,
            onPartialTranslation: { _ in partialCount += 1 }
        )
        guard !generated.text.isEmpty, partialCount > 0 else { throw CheckFailure.missingOutput }
        passes += 1
        print("PASS actual tiny-model generation (\(generated.text.count) characters, \(partialCount) partial callbacks)")

        runtime.releaseWhenIdle()
        try Data("{}".utf8).write(to: configurationURL)
        try await expectFailure("idle settings change releases cached model") { _ = try await translate(fixture.path) }
        try configuration.write(to: configurationURL)

        var didChangeSettings = false
        _ = try await runtime.translate(
            text: "Hello", modelPath: fixture.path, bookmarkData: nil, idleTimeoutSeconds: 60,
            onPartialTranslation: { _ in
                if !didChangeSettings {
                    didChangeSettings = true
                    runtime.releaseWhenIdle()
                }
            }
        )
        guard didChangeSettings else { throw CheckFailure.missingOutput }
        try Data("{}".utf8).write(to: configurationURL)
        try await expectFailure("settings change during generation releases after completion") { _ = try await translate(fixture.path) }
        try configuration.write(to: configurationURL)

        let first = Task { @MainActor in try await translate(fixture.path) }
        let second = Task { @MainActor in try await translate(fixture.path) }
        do {
            _ = try await first.value
            throw CheckFailure.unexpectedSuccess("replaced request")
        } catch is CancellationError {
            passes += 1
            print("PASS replacement cancels earlier request")
        }
        let replacement = try await second.value
        guard !replacement.isEmpty else { throw CheckFailure.missingOutput }
        passes += 1
        print("PASS replacement request succeeds")

        var cancellationOperation: Task<String, Error>?
        var cancellationPartials = 0
        let cancellation = Task { @MainActor in
            try await runtime.translate(
                text: "Hello", modelPath: fixture.path, bookmarkData: nil, idleTimeoutSeconds: 60,
                onPartialTranslation: { _ in
                    cancellationPartials += 1
                    cancellationOperation?.cancel()
                }
            ).text
        }
        cancellationOperation = cancellation
        do {
            _ = try await cancellation.value
            throw CheckFailure.unexpectedSuccess("cancellation during generation")
        } catch is CancellationError {
            guard cancellationPartials == 1 else { throw CheckFailure.staleCallbacks }
            passes += 1
            print("PASS cancellation during generation stops partial callbacks")
        }
        cancellationOperation = nil

        var shutdownPartials = 0
        do {
            _ = try await runtime.translate(
                text: "Hello", modelPath: fixture.path, bookmarkData: nil, idleTimeoutSeconds: 60,
                onPartialTranslation: { _ in
                    shutdownPartials += 1
                    runtime.shutdown()
                }
            )
            throw CheckFailure.unexpectedSuccess("shutdown during generation")
        } catch is CancellationError {
            guard shutdownPartials == 1 else { throw CheckFailure.staleCallbacks }
            passes += 1
            print("PASS shutdown during generation cancels and stops partial callbacks")
        }
        let reopened = try await translate(fixture.path)
        guard !reopened.isEmpty else { throw CheckFailure.missingOutput }
        passes += 1
        print("PASS request immediately after shutdown succeeds")
        runtime.shutdown()
        print("\(passes) native runtime checks passed. Tiny-model output does not establish translation quality or App Sandbox behavior.")
    }

    enum CheckFailure: Error {
        case unexpectedSuccess(String)
        case missingOutput
        case staleCallbacks
        case fixtureAlreadyExists
    }
}
