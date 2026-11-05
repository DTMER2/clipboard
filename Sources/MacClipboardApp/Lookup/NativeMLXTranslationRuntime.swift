// Also used by the non-App Store build for PLaMo 3 folders, which mlx_lm.server cannot load.
#if arch(arm64) && canImport(MLXLLM)
import ClipboardCore
import Foundation
import Hub
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Owns model access and waits for GPU work to finish before replacing or releasing it.
@MainActor
final class NativeMLXTranslationRuntime {
    static let shared = NativeMLXTranslationRuntime()

    private typealias Translation = (text: String, modelLabel: String)

    private struct ModelKey: Equatable {
        let path: String
        let bookmark: Data?
    }

    private struct LoadedModel {
        let key: ModelKey
        let directory: URL
        let hasSecurityScope: Bool
        let container: ModelContainer
        /// PLaMo translation models take the raw source text and language codes (PFML3).
        let usesPlamoPrompt: Bool
    }

    private var loadedModel: LoadedModel?
    private var activeOperation: Task<Translation, Error>?
    private var idleTask: Task<Void, Never>?
    private var requestID = UUID()
    private var releaseAfterRequestID: UUID?

    private init() {}

    func translate(
        text: String,
        modelPath: String,
        bookmarkData: Data?,
        idleTimeoutSeconds: Int,
        onPartialTranslation: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> (text: String, modelLabel: String) {
        try Task.checkCancellation()
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { throw NativeTranslationError.emptyInput }

        idleTask?.cancel()
        idleTask = nil
        let id = UUID()
        requestID = id
        releaseAfterRequestID = nil
        let previousOperation = activeOperation
        previousOperation?.cancel()
        let operation = Task {
            // Cancellation of an AsyncStream does not mean its GPU producer has stopped.
            // The previous operation joins that producer before this one can use the model.
            if let previousOperation { _ = await previousOperation.result }
            try Task.checkCancellation()
            return try await self.runTranslation(
                source: source,
                key: ModelKey(path: modelPath, bookmark: bookmarkData),
                onPartialTranslation: onPartialTranslation
            )
        }
        activeOperation = operation

        defer {
            if requestID == id {
                activeOperation = nil
                if releaseAfterRequestID == id {
                    releaseAfterRequestID = nil
                    releaseModel()
                } else {
                    scheduleIdleRelease(seconds: idleTimeoutSeconds, requestID: id)
                }
            }
        }
        return try await withTaskCancellationHandler {
            let result = try await operation.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            operation.cancel()
        }
    }

    func releaseWhenIdle() {
        idleTask?.cancel()
        idleTask = nil
        if activeOperation != nil {
            // The accepted request's defer runs after its producer has been joined.
            // A newer request clears this marker and owns its model selection.
            releaseAfterRequestID = requestID
        } else {
            releaseAfterRequestID = nil
            releaseModel()
        }
    }

    func shutdown() {
        idleTask?.cancel()
        idleTask = nil
        let id = UUID()
        requestID = id
        releaseAfterRequestID = nil
        guard let operation = activeOperation else {
            releaseModel()
            return
        }
        operation.cancel()
        Task {
            _ = await operation.result
            guard requestID == id else { return }
            activeOperation = nil
            releaseModel()
        }
    }

    private func runTranslation(
        source: String,
        key: ModelKey,
        onPartialTranslation: (@MainActor @Sendable (String) -> Void)?
    ) async throws -> Translation {
        let model = try await ensureModel(for: key)
        try Task.checkCancellation()
        let expectsJapanese = LocalLLMClient.shouldTranslateToJapanese(source)
        let usesPlamoPrompt = model.usesPlamoPrompt
        let prompt = usesPlamoPrompt
            ? source
            : LocalLLMClient.translationUserPrompt(for: source, expectsJapanese: expectsJapanese)
        let tokenLimit = LocalLLMClient.estimatedTranslationTokens(for: source)
        let (stream, producer) = try await model.container.perform { context in
            try Task.checkCancellation()
            let additionalContext: [String: any Sendable] = usesPlamoPrompt
                ? ["target_lang": expectsJapanese ? "ja" : "en"]
                : ["enable_thinking": false]
            let input = try await context.processor.prepare(
                input: UserInput(prompt: prompt, additionalContext: additionalContext)
            )
            try Task.checkCancellation()
            let iterator = try TokenIterator(
                input: input,
                model: context.model,
                parameters: GenerateParameters(maxTokens: tokenLimit, temperature: 0)
            )
            return MLXLMCommon.generateTask(
                promptTokenCount: input.text.tokens.size,
                modelConfiguration: context.configuration,
                tokenizer: context.tokenizer,
                iterator: iterator
            )
        }

        return try await withTaskCancellationHandler {
            do {
                var rawText = ""
                var lastPartial = ""
                for await event in stream {
                    try Task.checkCancellation()
                    guard case .chunk(let chunk) = event else { continue }
                    rawText.append(chunk)
                    let partial = LocalLLMClient.normalizePartialTranslation(
                        rawText, sourceText: source, expectsJapanese: expectsJapanese
                    )
                    if !partial.isEmpty && partial != lastPartial {
                        onPartialTranslation?(partial)
                        lastPartial = partial
                    }
                }
                await producer.value
                try Task.checkCancellation()
                let result = LocalLLMClient.normalizeTranslation(
                    rawText, sourceText: source, expectsJapanese: expectsJapanese
                )
                guard !result.isEmpty else { throw NativeTranslationError.emptyResponse }
                if result != lastPartial { onPartialTranslation?(result) }
                return (result, model.directory.lastPathComponent)
            } catch {
                producer.cancel()
                await producer.value
                throw error
            }
        } onCancel: {
            producer.cancel()
        }
    }

    private func ensureModel(for key: ModelKey) async throws -> LoadedModel {
        if let loadedModel, loadedModel.key == key { return loadedModel }
        releaseModel()
        try Task.checkCancellation()

        let directory: URL
        if let bookmark = key.bookmark {
            var stale = false
            directory = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        } else {
            let path = key.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { throw NativeTranslationError.modelFolderRequired }
            directory = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        let hasSecurityScope = directory.startAccessingSecurityScopedResource()
        var retainedScope = false
        defer {
            if !retainedScope {
                MLX.Memory.clearCache()
                if hasSecurityScope { directory.stopAccessingSecurityScopedResource() }
            }
        }
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw NativeTranslationError.modelFolderRequired }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let usesPlamoPrompt = names.contains(Plamo3Tokenizer.vocabularyFileName)
            && Self.modelType(in: directory) == "plamo3"
        guard names.contains("config.json"), names.contains("tokenizer.json") || usesPlamoPrompt,
              names.contains("tokenizer_config.json"), names.contains(where: { $0.hasSuffix(".safetensors") }) else {
            throw NativeTranslationError.incompleteModelFolder
        }

        let load = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            if usesPlamoPrompt { await Plamo3Registration.register() }
            return try await LLMModelFactory.shared.loadContainer(
                from: directory, using: LocalTokenizerLoader()
            )
        }
        let container = try await withTaskCancellationHandler {
            try await load.value
        } onCancel: {
            load.cancel()
        }
        try Task.checkCancellation()
        let model = LoadedModel(
            key: key, directory: directory, hasSecurityScope: hasSecurityScope, container: container,
            usesPlamoPrompt: usesPlamoPrompt
        )
        loadedModel = model
        retainedScope = true
        return model
    }

    nonisolated static func isPlamo3Model(at directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(Plamo3Tokenizer.vocabularyFileName).path)
            && modelType(in: directory) == "plamo3"
    }

    nonisolated fileprivate static func modelType(in directory: URL) -> String? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("config.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["model_type"] as? String
    }

    private func scheduleIdleRelease(seconds: Int, requestID id: UUID) {
        guard loadedModel != nil else { return }
        idleTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(60, seconds)))
            } catch {
                return
            }
            guard let self, self.requestID == id, self.activeOperation == nil else { return }
            self.releaseModel()
            self.idleTask = nil
        }
    }

    private func releaseModel() {
        let directory = loadedModel?.directory
        let hasSecurityScope = loadedModel?.hasSecurityScope == true
        loadedModel = nil
        MLX.Memory.clearCache()
        if hasSecurityScope { directory?.stopAccessingSecurityScopedResource() }
    }
}

private enum NativeTranslationError: LocalizedError {
    case emptyInput
    case emptyResponse
    case modelFolderRequired
    case incompleteModelFolder

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return AppLocalization.text("No text is selected.")
        case .emptyResponse:
            return AppLocalization.text("The local LLM returned an empty translation.")
        case .modelFolderRequired:
            return AppLocalization.text("Choose a local MLX model folder in Settings.")
        case .incompleteModelFolder:
            return AppLocalization.text("The model folder must contain config.json, tokenizer.json, tokenizer_config.json, and safetensors weights supported by MLX Swift.")
        }
    }
}

private struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        try Task.checkCancellation()
        if Plamo3Tokenizer.isAvailable(in: directory), NativeMLXTranslationRuntime.modelType(in: directory) == "plamo3" {
            return try Plamo3Tokenizer(directory: directory)
        }
        // Supplying a local base and disabling the Hub cache avoids its Documents default.
        let hub = HubApi(downloadBase: directory, cache: nil, hfToken: "", useOfflineMode: true)
        let tokenizer = try await AutoTokenizer.from(modelFolder: directory, hubApi: hub)
        try Task.checkCancellation()
        return LocalTokenizerAdapter(tokenizer: tokenizer)
    }
}

private struct LocalTokenizerAdapter: MLXLMCommon.Tokenizer {
    let tokenizer: any Tokenizers.Tokenizer

    var bosToken: String? { tokenizer.bosToken }
    var eosToken: String? { tokenizer.eosToken }
    var unknownToken: String? { tokenizer.unknownToken }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        tokenizer.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        tokenizer.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { tokenizer.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { tokenizer.convertIdToToken(id) }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try tokenizer.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
#endif
