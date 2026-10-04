import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ClipboardCore
import Foundation
import SwiftUI

struct SelectedTextContext {
    let text: String
    let anchorRect: CGRect
}

enum SelectedTextLookupError: LocalizedError {
    case accessibilityPermissionRequired
    case frontmostApplicationUnavailable
    case focusedElementUnavailable
    case emptySelection

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            return AppLocalization.text("Accessibility permission is required to inspect the selected text.")
        case .frontmostApplicationUnavailable:
            return AppLocalization.text("The frontmost application could not be determined.")
        case .focusedElementUnavailable:
            return AppLocalization.text("The focused element does not expose selected text.")
        case .emptySelection:
            return AppLocalization.text("No text is currently selected.")
        }
    }
}

@MainActor
struct SelectedTextReader {
    func readCurrentSelection(promptForAccessibility: Bool = false) throws -> SelectedTextContext {
        guard isAccessibilityTrusted(prompt: promptForAccessibility) else {
            throw SelectedTextLookupError.accessibilityPermissionRequired
        }

        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            throw SelectedTextLookupError.frontmostApplicationUnavailable
        }

        let applicationElement = AXUIElementCreateApplication(frontmostApplication.processIdentifier)
        do {
            let focusedElement = try focusedElement(from: applicationElement)
            do {
                let text = try selectedText(from: focusedElement)
                let anchorRect = selectionAnchorRect(from: focusedElement)
                return SelectedTextContext(text: text, anchorRect: anchorRect)
            } catch {
                let text = try readSelectionByTemporaryCopy()
                let anchorRect = selectionAnchorRect(from: focusedElement)
                return SelectedTextContext(text: text, anchorRect: anchorRect)
            }
        } catch {
            let text = try readSelectionByTemporaryCopy()
            return SelectedTextContext(text: text, anchorRect: mouseAnchorRect())
        }
    }

    private func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private func focusedElement(from applicationElement: AXUIElement) throws -> AXUIElement {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            applicationElement,
            kAXFocusedUIElementAttribute as CFString,
            &rawValue
        )

        guard error == .success, let rawValue else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        guard CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        return unsafeDowncast(rawValue, to: AXUIElement.self)
    }

    private func selectedText(from element: AXUIElement) throws -> String {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &rawValue
        )

        guard error == .success, let text = rawValue as? String else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw SelectedTextLookupError.emptySelection
        }

        return normalized
    }

    private func readSelectionByTemporaryCopy() throws -> String {
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        let previousChangeCount = pasteboard.changeCount

        sendCommandC()

        let deadline = Date().addingTimeInterval(0.45)
        var copiedText: String?
        while Date() < deadline {
            if pasteboard.changeCount != previousChangeCount,
               let text = pasteboard.string(forType: .string)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                copiedText = text
                break
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        snapshot.restore(to: pasteboard)

        guard let copiedText else {
            throw SelectedTextLookupError.focusedElementUnavailable
        }

        return copiedText
    }

    private func sendCommandC() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        let keyCode = CGKeyCode(kVK_ANSI_C)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }

    private func selectionAnchorRect(from element: AXUIElement) -> CGRect {
        guard let rangeValue = selectedRange(from: element),
              let accessibilityRect = bounds(for: rangeValue, in: element) else {
            return mouseAnchorRect()
        }

        let anchorRect = preferredAnchorRect(
            for: rangeValue,
            fullAccessibilityRect: accessibilityRect,
            in: element
        ) ?? accessibilityRect

        let converted = convertAccessibilityRectToAppKit(anchorRect)
        if screenUnion().intersects(converted) {
            return converted
        }
        if screenUnion().intersects(anchorRect) {
            return anchorRect
        }
        return mouseAnchorRect()
    }

    private func selectedRange(from element: AXUIElement) -> AXValue? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rawValue
        )

        guard error == .success,
              let rawValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else {
            return nil
        }

        let rangeValue = unsafeDowncast(rawValue, to: AXValue.self)
        guard AXValueGetType(rangeValue) == .cfRange else {
            return nil
        }

        return rangeValue
    }

    private func bounds(for rangeValue: AXValue, in element: AXUIElement) -> CGRect? {
        var rawValue: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &rawValue
        )

        guard error == .success,
              let rawValue,
              CFGetTypeID(rawValue) == AXValueGetTypeID() else {
            return nil
        }

        let rectValue = unsafeDowncast(rawValue, to: AXValue.self)
        guard AXValueGetType(rectValue) == .cgRect else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(rectValue, .cgRect, &rect) else {
            return nil
        }
        return rect
    }

    private func preferredAnchorRect(
        for rangeValue: AXValue,
        fullAccessibilityRect: CGRect,
        in element: AXUIElement
    ) -> CGRect? {
        guard let selectedRange = cfRange(from: rangeValue), selectedRange.length > 0 else {
            return nil
        }

        let isLargeSelection = fullAccessibilityRect.width > 420 || fullAccessibilityRect.height > 56
        guard isLargeSelection else { return fullAccessibilityRect }

        let endLocation = max(selectedRange.location, selectedRange.location + selectedRange.length - 1)
        let endRange = CFRange(location: endLocation, length: 1)
        guard let endRangeValue = axValue(for: endRange),
              let endRect = bounds(for: endRangeValue, in: element) else {
            return fullAccessibilityRect
        }

        let anchorWidth = max(6, min(endRect.width, 32))
        let anchorHeight = max(endRect.height, 20)
        let anchorX = endRect.maxX - anchorWidth
        return CGRect(x: anchorX, y: endRect.minY, width: anchorWidth, height: anchorHeight)
    }

    private func cfRange(from rangeValue: AXValue) -> CFRange? {
        guard AXValueGetType(rangeValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range) else {
            return nil
        }
        return range
    }

    private func axValue(for range: CFRange) -> AXValue? {
        var mutableRange = range
        return AXValueCreate(.cfRange, &mutableRange)
    }

    private func convertAccessibilityRectToAppKit(_ rect: CGRect) -> CGRect {
        let union = screenUnion()
        guard !union.isNull else { return rect }

        return CGRect(
            x: rect.origin.x,
            y: union.maxY - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    private func screenUnion() -> CGRect {
        NSScreen.screens.reduce(into: CGRect.null) { partial, screen in
            partial = partial.union(screen.frame)
        }
    }

    private func mouseAnchorRect() -> CGRect {
        let location = NSEvent.mouseLocation
        return CGRect(x: location.x - 1, y: location.y - 1, width: 2, height: 2)
    }
}

private struct PasteboardSnapshot {
    private struct Item {
        let valuesByType: [(NSPasteboard.PasteboardType, Data)]
    }

    private let items: [Item]

    init(pasteboard: NSPasteboard) {
        items = pasteboard.pasteboardItems?.map { pasteboardItem in
            let values = pasteboardItem.types.compactMap { type -> (NSPasteboard.PasteboardType, Data)? in
                guard let data = pasteboardItem.data(forType: type) else { return nil }
                return (type, data)
            }
            return Item(valuesByType: values)
        } ?? []
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()

        let restoredItems = items.map { item in
            let pasteboardItem = NSPasteboardItem()
            for (type, data) in item.valuesByType {
                pasteboardItem.setData(data, forType: type)
            }
            return pasteboardItem
        }

        if !restoredItems.isEmpty {
            pasteboard.writeObjects(restoredItems)
        }
    }
}

private struct LocalLLMConfiguration {
    let configuredBaseURL: String
    let modelPath: String
    let modelBookmarkData: Data?
    let autoStartEnabled: Bool
    let idleTimeoutSeconds: Int

    @MainActor
    init(settings: AppSettings) {
        configuredBaseURL = settings.localLLMBaseURL
        modelPath = settings.localLLMModelPath
        modelBookmarkData = settings.localLLMModelBookmarkData
        autoStartEnabled = settings.localLLMAutoStartEnabled
        idleTimeoutSeconds = settings.localLLMIdleTimeoutSeconds
    }
}

private struct LocalLLMEndpoint {
    let baseURL: URL
    let model: String
    let isOwnedByApp: Bool
}

private struct LocalTranslationResult {
    let text: String
    let modelLabel: String
}

private typealias TranslationPartialHandler = @MainActor @Sendable (String) -> Void

private struct LocalLLMSupervisorResult {
    let baseURL: URL
    let model: String
}

private enum LocalLLMError: LocalizedError {
    case noRunningServer
    case modelPathMissing(String)
    case autoStartDisabled
    case startupCommandUnavailable(String)
    case startupAlreadyInProgress
    case startupTimedOut
    case serverReturnedEmptyResponse
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .noRunningServer:
            return AppLocalization.text("No running local LLM server was found.")
        case .modelPathMissing(let path):
            return AppLocalization.text("The configured model path was not found: \(path)")
        case .autoStartDisabled:
            return AppLocalization.text("No running local LLM server was found, and on-demand startup is disabled.")
        case .startupCommandUnavailable(let detail):
            return AppLocalization.text("Local MLX server could not start. \(detail)")
        case .startupAlreadyInProgress:
            return AppLocalization.text("Another MacClipboard instance is already starting the local LLM.")
        case .startupTimedOut:
            return AppLocalization.text("The local LLM did not become ready before the startup timeout.")
        case .serverReturnedEmptyResponse:
            return AppLocalization.text("The local LLM returned an empty translation.")
        case .invalidResponse:
            return AppLocalization.text("The local LLM server returned an unexpected response.")
        }
    }
}

@MainActor
private final class LocalLLMRuntimeManager {
    static let shared = LocalLLMRuntimeManager()

    private let appManagedPort = 11435
    private let startupTimeoutSeconds = 180
    private let runtimeDirectoryName = "LocalLLMRuntime"
    private let runtimeName = "com.yamadatarou.local-llm-server"
    private let session: URLSession

    private var cachedEndpoint: LocalLLMEndpoint?
    private var startupTask: Task<LocalLLMEndpoint, Error>?
    private var scopedModelURL: URL?
    private var isAccessingScopedModel = false

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: configuration)
    }

    func translate(
        text: String,
        settings: AppSettings,
        onPartialTranslation: TranslationPartialHandler? = nil
    ) async throws -> LocalTranslationResult {
        let configuration = LocalLLMConfiguration(settings: settings)

        let endpoint = try await ensureEndpoint(configuration: configuration)
        touchSharedActivity()
        defer { touchSharedActivity() }

        let translatedText = try await LocalLLMClient(session: session, endpoint: endpoint).translate(
            text: text,
            onPartialTranslation: onPartialTranslation
        )

        return LocalTranslationResult(text: translatedText, modelLabel: endpoint.model)
    }

    func shutdownOwnedServerNow() {
        Task {
            try? await runSupervisor(arguments: ["stop"], timeout: 10)
        }
    }

    private func ensureEndpoint(configuration: LocalLLMConfiguration) async throws -> LocalLLMEndpoint {
        if let cachedEndpoint,
           let healthy = try? await discoverEndpoint(at: cachedEndpoint.baseURL, isOwnedByApp: cachedEndpoint.isOwnedByApp),
           healthy.model == cachedEndpoint.model {
            return cachedEndpoint
        }

        cachedEndpoint = nil

        for baseURL in candidateBaseURLs(configuration: configuration) {
            if let endpoint = try? await discoverEndpoint(at: baseURL, isOwnedByApp: false) {
                cachedEndpoint = endpoint
                return endpoint
            }
        }

        guard configuration.autoStartEnabled else {
            throw LocalLLMError.autoStartDisabled
        }

        if let startupTask {
            return try await startupTask.value
        }

        let task = Task { @MainActor in
            try await self.startOwnedServer(configuration: configuration)
        }
        startupTask = task

        do {
            let endpoint = try await task.value
            startupTask = nil
            cachedEndpoint = endpoint
            return endpoint
        } catch {
            startupTask = nil
            stopOwnedServer()
            throw error
        }
    }

    private func startOwnedServer(configuration: LocalLLMConfiguration) async throws -> LocalLLMEndpoint {
        let managedURL = managedBaseURL()
        if let endpoint = try? await discoverEndpoint(at: managedURL, isOwnedByApp: false) {
            return endpoint
        }

        let modelURL = try beginModelAccess(configuration: configuration)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw LocalLLMError.modelPathMissing(modelURL.path)
        }

        let supervisorResult = try await ensureSupervisorStarted(
            modelPath: modelURL.path,
            idleTimeoutSeconds: configuration.idleTimeoutSeconds
        )
        if let endpoint = try? await discoverEndpoint(at: supervisorResult.baseURL, isOwnedByApp: true),
           endpoint.model == supervisorResult.model {
            return endpoint
        }

        return LocalLLMEndpoint(
            baseURL: supervisorResult.baseURL,
            model: supervisorResult.model,
            isOwnedByApp: true
        )
    }

    private func ensureSupervisorStarted(modelPath: String, idleTimeoutSeconds: Int) async throws -> LocalLLMSupervisorResult {
        let supervisorURL = try supervisorExecutableURL()
        let output = try await runSupervisor(
            executableURL: URL(fileURLWithPath: venvPythonPath()),
            arguments: [
                supervisorURL.path,
                "ensure",
                "--model",
                modelPath,
                "--python",
                venvPythonPath(),
                "--host",
                "127.0.0.1",
                "--port",
                "\(appManagedPort)",
                "--startup-timeout",
                "\(startupTimeoutSeconds)",
                "--idle-seconds",
                "\(max(60, idleTimeoutSeconds))"
            ],
            timeout: TimeInterval(startupTimeoutSeconds + 10)
        )
        return try Self.decodeSupervisorResult(output)
    }

    private func supervisorExecutableURL() throws -> URL {
        let candidates = [
            ProcessInfo.processInfo.environment["MACCLIPBOARD_LLM_SUPERVISOR"].map(URL.init(fileURLWithPath:)),
            Bundle.main.url(forResource: "local-llm-supervisor", withExtension: nil)
        ].compactMap { $0 }

        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw LocalLLMError.startupCommandUnavailable(
                "Supervisor script was not found. Bundle local-llm-supervisor or set MACCLIPBOARD_LLM_SUPERVISOR."
            )
        }
        return url
    }

    private func runSupervisor(arguments: [String], timeout: TimeInterval) async throws -> Data {
        let supervisorURL = try supervisorExecutableURL()
        return try await runSupervisor(
            executableURL: URL(fileURLWithPath: venvPythonPath()),
            arguments: [supervisorURL.path] + arguments,
            timeout: timeout
        )
    }

    private func runSupervisor(executableURL: URL, arguments: [String], timeout: TimeInterval) async throws -> Data {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = supervisorEnvironment()

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            throw LocalLLMError.startupCommandUnavailable(
                "Failed to run \(executableURL.path): \(error.localizedDescription)"
            )
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }

        if process.isRunning {
            process.terminate()
            throw LocalLLMError.startupCommandUnavailable(
                "Supervisor timed out after \(Int(timeout)) seconds."
            )
        }

        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw LocalLLMError.startupCommandUnavailable(
                message?.isEmpty == false ? message! : "Supervisor exited with status \(process.terminationStatus)."
            )
        }

        return output
    }

    private func supervisorEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let venvBinPath = URL(fileURLWithPath: venvPythonPath()).deletingLastPathComponent().path
        let runtimeDirectory = localLLMRuntimeDirectory()
        let pathEntries = [
            venvBinPath,
            "/usr/local/bin",
            "/opt/homebrew/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        environment["PATH"] = pathEntries.joined(separator: ":")
        environment["PYTHONUNBUFFERED"] = "1"
        environment["MACCLIPBOARD_LLM_RUNTIME_DIR"] = runtimeDirectory.path
        environment["TMPDIR"] = runtimeDirectory.path
        return environment
    }

    private func venvPythonPath() -> String {
        if let configured = ProcessInfo.processInfo.environment["MACCLIPBOARD_LLM_PYTHON"],
           FileManager.default.isExecutableFile(atPath: configured) {
            return configured
        }

        // Prefer the app-managed runtime venv (where mlx_lm is installed). A bare
        // system python generally lacks the MLX packages, so it must not win here.
        let managedVenvPython = localLLMRuntimeDirectory()
            .appendingPathComponent("bin/python")
            .path
        if FileManager.default.isExecutableFile(atPath: managedVenvPython) {
            return managedVenvPython
        }

        let candidates = [
            "/usr/local/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/bin/python3"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }

    private static func decodeSupervisorResult(_ data: Data) throws -> LocalLLMSupervisorResult {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawBaseURL = root["base_url"] as? String,
              let baseURL = URL(string: rawBaseURL),
              let model = root["model"] as? String,
              !model.isEmpty else {
            throw LocalLLMError.invalidResponse
        }

        return LocalLLMSupervisorResult(baseURL: baseURL, model: model)
    }

    private func touchSharedActivity() {
        let value = "\(Int(Date().timeIntervalSince1970 * 1000))"
        let activityURL = localLLMRuntimeDirectory().appendingPathComponent("\(runtimeName).activity")
        try? FileManager.default.createDirectory(
            at: activityURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? value.write(to: activityURL, atomically: true, encoding: .utf8)
    }

    private func localLLMRuntimeDirectory() -> URL {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return baseURL
            .appendingPathComponent("MacClipboard", isDirectory: true)
            .appendingPathComponent(runtimeDirectoryName, isDirectory: true)
    }

    private func discoverEndpoint(at baseURL: URL, isOwnedByApp: Bool) async throws -> LocalLLMEndpoint {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.httpMethod = "GET"

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw LocalLLMError.noRunningServer
        }

        let modelIDs = try Self.modelIDs(from: data)
        guard let model = modelIDs.first else {
            throw LocalLLMError.invalidResponse
        }

        return LocalLLMEndpoint(
            baseURL: baseURL,
            model: model,
            isOwnedByApp: isOwnedByApp
        )
    }

    private static func modelIDs(from data: Data) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalLLMError.invalidResponse
        }

        if let data = root["data"] as? [[String: Any]] {
            return prioritizeLocalModelIDs(data.compactMap { $0["id"] as? String })
        }

        if let models = root["models"] as? [[String: Any]] {
            return prioritizeLocalModelIDs(
                models.compactMap { ($0["name"] as? String) ?? ($0["model"] as? String) }
            )
        }

        throw LocalLLMError.invalidResponse
    }

    private static func prioritizeLocalModelIDs(_ rawIDs: [String]) -> [String] {
        let ids = rawIDs.filter { !$0.isEmpty }
        return ids.sorted { left, right in
            let leftIsLocal = FileManager.default.fileExists(atPath: left)
            let rightIsLocal = FileManager.default.fileExists(atPath: right)
            if leftIsLocal != rightIsLocal {
                return leftIsLocal
            }
            return false
        }
    }

    private func candidateBaseURLs(configuration: LocalLLMConfiguration) -> [URL] {
        var urls: [URL] = []

        if let configured = Self.normalizedBaseURL(configuration.configuredBaseURL) {
            urls.append(configured)
        }

        urls.append(contentsOf: [
            managedBaseURL(),
            URL(string: "http://127.0.0.1:1234/v1")!,
            URL(string: "http://127.0.0.1:8080/v1")!,
            URL(string: "http://127.0.0.1:11434/v1")!
        ])

        var seen = Set<String>()
        return urls.filter { url in
            let key = url.absoluteString
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    private static func normalizedBaseURL(_ rawValue: String) -> URL? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withScheme = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard var components = URLComponents(string: withScheme) else { return nil }

        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty {
            components.path = "/v1"
        }

        return components.url
    }

    private func managedBaseURL() -> URL {
        URL(string: "http://127.0.0.1:\(appManagedPort)/v1")!
    }

    private func beginModelAccess(configuration: LocalLLMConfiguration) throws -> URL {
        if let bookmarkData = configuration.modelBookmarkData {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if url.startAccessingSecurityScopedResource() {
                scopedModelURL = url
                isAccessingScopedModel = true
            }
            return url
        }

        return URL(fileURLWithPath: configuration.modelPath)
    }

    private func stopOwnedServer() {
        cachedEndpoint = nil

        if isAccessingScopedModel {
            scopedModelURL?.stopAccessingSecurityScopedResource()
        }
        scopedModelURL = nil
        isAccessingScopedModel = false
    }
}

private struct LocalLLMClient {
    let session: URLSession
    let endpoint: LocalLLMEndpoint

    func translate(text: String, onPartialTranslation: TranslationPartialHandler? = nil) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SelectedTextLookupError.emptySelection
        }

        let expectsJapanese = Self.shouldTranslateToJapanese(trimmed)

        let completionRequest = try makeRequest(path: "completions", body: completionRequestBody(for: trimmed, expectsJapanese: expectsJapanese))
        var completionError: Error?
        do {
            if let content = try await translatedContent(
                from: completionRequest,
                sourceText: trimmed,
                expectsJapanese: expectsJapanese,
                onPartialTranslation: onPartialTranslation
            ) {
                return content
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            completionError = error
        }

        let chatRequest = try makeRequest(path: "chat/completions", body: chatRequestBody(for: trimmed, expectsJapanese: expectsJapanese))
        var chatError: Error?
        do {
            if let content = try await translatedContent(
                from: chatRequest,
                sourceText: trimmed,
                expectsJapanese: expectsJapanese,
                onPartialTranslation: onPartialTranslation
            ) {
                return content
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            chatError = error
        }

        throw completionError ?? chatError ?? LocalLLMError.invalidResponse
    }

    private func makeRequest(path: String, body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: endpoint.baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func translatedContent(
        from request: URLRequest,
        sourceText: String,
        expectsJapanese: Bool,
        onPartialTranslation: TranslationPartialHandler?
    ) async throws -> String? {
        let (bytes, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        var rawContent = ""
        var lastEmittedContent = ""
        var fallbackLines: [String] = []

        do {
            for try await rawLine in bytes.lines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }

                guard let payload = Self.streamPayload(from: line) else {
                    fallbackLines.append(line)
                    continue
                }

                if payload == "[DONE]" {
                    break
                }

                guard let data = payload.data(using: .utf8),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    fallbackLines.append(payload)
                    continue
                }

                let streamDone = Self.isStreamDone(root)
                if let delta = Self.extractStreamDelta(from: root), !delta.isEmpty {
                    rawContent.append(delta)
                } else if let fullContent = try? Self.extractContent(from: data) {
                    rawContent = fullContent
                } else if streamDone {
                    break
                } else {
                    continue
                }

                let partialContent = Self.normalizePartialTranslation(
                    rawContent,
                    sourceText: sourceText,
                    expectsJapanese: expectsJapanese
                )
                if !partialContent.isEmpty && partialContent != lastEmittedContent {
                    await onPartialTranslation?(partialContent)
                    lastEmittedContent = partialContent
                }

                if streamDone {
                    break
                }
            }
        } catch {
            if !lastEmittedContent.isEmpty {
                return lastEmittedContent
            }
            throw error
        }

        if rawContent.isEmpty,
           let fallbackContent = try? Self.extractFallbackContent(from: fallbackLines) {
            rawContent = fallbackContent
        }

        if rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !lastEmittedContent.isEmpty {
            return lastEmittedContent
        }

        guard !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalLLMError.serverReturnedEmptyResponse
        }

        let content = Self.normalizeTranslation(rawContent, sourceText: sourceText, expectsJapanese: expectsJapanese)
        if content.isEmpty, !lastEmittedContent.isEmpty {
            return lastEmittedContent
        }

        guard !content.isEmpty else {
            throw LocalLLMError.serverReturnedEmptyResponse
        }

        if content != lastEmittedContent {
            await onPartialTranslation?(content)
        }

        return content
    }

    static func translationUserPrompt(for text: String, expectsJapanese: Bool) -> String {
        let targetLanguage = expectsJapanese ? "Japanese" : "English"
        return """
        You are a precise translation engine. Return only the final \(targetLanguage) translation.
        Translate every part of the selected text faithfully without omitting, summarizing, or adding content.
        Preserve negation, comparison, causality, tense, modality, treatment choices, efficacy/inefficacy, ability/inability, interactions, and the most-likely-reason structure.
        Do not confuse drug efficacy with ability to use a drug.
        Keep the subject, predicate, object, and modifiers attached to the same concepts as in the source.
        For a single word or short term, return only the single best dictionary translation.
        Preserve paragraph breaks, list markers, numbering, symbols, URLs, code-like text, and technical terms.
        If a name, abbreviation, formula, or symbol should remain unchanged, copy it unchanged.
        Preserve existing target-language glosses in parentheses as-is. Do not add readings, furigana, or explanatory parentheses.
        Do not continue, repeat, explain, label, list alternatives, or quote the source text.

        Translate all of the following selected text into natural \(targetLanguage).
        Keep the same scope and structure as the source. Output only the translated text and stop immediately after it.

        \(text)
        """
    }

    private func chatRequestBody(for text: String, expectsJapanese: Bool) -> [String: Any] {
        let singleTerm = Self.isSingleTerm(text)
        return [
            "model": endpoint.model,
            "messages": [
                [
                    "role": "user",
                    "content": Self.translationUserPrompt(for: text, expectsJapanese: expectsJapanese)
                ]
            ],
            "temperature": 0,
            "max_tokens": Self.estimatedTranslationTokens(for: text),
            "stop": Self.stopSequences(forSingleTerm: singleTerm),
            "stream": true
        ]
    }

    private func completionRequestBody(for text: String, expectsJapanese: Bool) -> [String: Any] {
        let singleTerm = Self.isSingleTerm(text)

        return [
            "model": endpoint.model,
            "prompt": completionPrompt(for: text, expectsJapanese: expectsJapanese),
            "temperature": 0,
            "max_tokens": Self.estimatedTranslationTokens(for: text),
            "stop": Self.stopSequences(forSingleTerm: singleTerm),
            "stream": true
        ]
    }

    private func completionPrompt(for text: String, expectsJapanese: Bool) -> String {
        let sourceLanguage = expectsJapanese ? "English" : "Japanese"
        let targetLanguage = expectsJapanese ? "Japanese" : "English"
        let sourceLanguageCode = expectsJapanese ? "en" : "ja"
        let targetLanguageCode = expectsJapanese ? "ja" : "en"

        return """
        <bos><start_of_turn>user
        You are a professional \(sourceLanguage) (\(sourceLanguageCode)) to \(targetLanguage) (\(targetLanguageCode)) translator. Your goal is to accurately convey the meaning and nuances of the original \(sourceLanguage) text while adhering to \(targetLanguage) grammar, vocabulary, and cultural sensitivities.
        Translate every part of the selected text faithfully without omitting, summarizing, or adding content.
        Preserve negation, comparison, causality, tense, modality, treatment choices, efficacy/inefficacy, ability/inability, interactions, and the most-likely-reason structure.
        Do not confuse drug efficacy with ability to use a drug.
        Keep the subject, predicate, object, and modifiers attached to the same concepts as in the source.
        Preserve paragraph breaks, list markers, numbering, symbols, URLs, code-like text, and technical terms.
        If a name, abbreviation, formula, or symbol should remain unchanged, copy it unchanged.
        Preserve existing target-language glosses in parentheses as-is. Do not add readings, furigana, or explanatory parentheses.
        Produce only the \(targetLanguage) translation, without any additional explanations or commentary. Please translate the following \(sourceLanguage) text into \(targetLanguage):


        \(text.trimmingCharacters(in: .whitespacesAndNewlines))<end_of_turn>
        <start_of_turn>model
        """
    }

    static func estimatedTranslationTokens(for value: String) -> Int {
        if isSingleTerm(value) {
            return 32
        }

        let wordCount = value
            .split { character in
                character.isWhitespace || character.isNewline
            }
            .count
        let nonWhitespaceCharacterCount = value.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }.count
        let wordBasedEstimate = Double(wordCount) * 3.2
        let characterBasedEstimate = Double(nonWhitespaceCharacterCount) * 0.75
        let sourceEstimate = max(wordBasedEstimate, characterBasedEstimate)
        return min(4096, max(256, Int(ceil(sourceEstimate * 1.6)) + 128))
    }

    private static func stopSequences(forSingleTerm singleTerm: Bool) -> [String] {
        var sequences = ["<end_of_turn>", "<eos>", "<pad>"]
        if singleTerm {
            sequences.append(contentsOf: [
                "関連",
                "Related"
            ])
        }
        return sequences
    }

    static func normalizeTranslation(_ value: String, sourceText: String, expectsJapanese: Bool) -> String {
        var normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if let tokenRange = normalized.range(
            of: #"<(?:end_of_turn|eos|pad)>[\s\S]*"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            normalized.removeSubrange(tokenRange)
        }

        normalized = normalized
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        normalized = sliceAfterTargetLabel(normalized, expectsJapanese: expectsJapanese)
        normalized = removeOutputLabels(from: normalized)
        if isSingleTerm(sourceText) {
            normalized = firstSingleTermTranslation(from: normalized)
        }

        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizePartialTranslation(_ value: String, sourceText: String, expectsJapanese: Bool) -> String {
        var normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if let tokenRange = normalized.range(
            of: #"<(?:end_of_turn|eos|pad)>[\s\S]*"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            normalized.removeSubrange(tokenRange)
        }

        normalized = normalized
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        normalized = sliceAfterTargetLabel(normalized, expectsJapanese: expectsJapanese)
        normalized = removeOutputLabels(from: normalized)
        if isSingleTerm(sourceText) {
            normalized = firstSingleTermTranslation(from: normalized)
        }
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sliceAfterTargetLabel(_ value: String, expectsJapanese: Bool) -> String {
        let targetLabels = expectsJapanese
            ? ["Japanese:", "日本語:", "訳文:", "Translation:"]
            : ["English:", "英語:", "Translation:"]
        let sourceLabels = expectsJapanese
            ? ["English:", "英語:", "Source:"]
            : ["Japanese:", "日本語:", "Source:"]

        var candidate = value
        for label in targetLabels {
            if let range = candidate.range(of: label, options: [.caseInsensitive, .backwards]) {
                candidate = String(candidate[range.upperBound...])
                break
            }
        }

        for label in sourceLabels {
            if let range = candidate.range(of: label, options: [.caseInsensitive]) {
                candidate = String(candidate[..<range.lowerBound])
            }
        }

        return candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func removeOutputLabels(from value: String) -> String {
        let labelLines: Set<String> = [
            "japanese:",
            "english:",
            "translation:",
            "source:",
            "日本語:",
            "英語:",
            "訳文:"
        ]

        return value
            .components(separatedBy: .newlines)
            .filter { line in
                !labelLines.contains(line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            .joined(separator: "\n")
    }

    private static func isSingleTerm(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isNewline),
              trimmed.count <= 48 else {
            return false
        }

        let words = trimmed.split { character in
            character.isWhitespace
        }
        return words.count <= 2
    }

    private static func firstSingleTermTranslation(from value: String) -> String {
        guard var line = value
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) else {
            return value
        }

        line = line.replacingOccurrences(
            of: #"^\s*(?:[-*•]|\d+[\.)])\s*"#,
            with: "",
            options: .regularExpression
        )

        let separators = ["、", "，", ",", "；", ";", "／", "/", " - ", " -- ", " -", " (", "（"]
        for separator in separators {
            if let range = line.range(of: separator) {
                line = String(line[..<range.lowerBound])
            }
        }

        return line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsJapaneseText(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(Int(scalar.value)) ||
                (0x3400...0x9FFF).contains(Int(scalar.value)) ||
                (0xF900...0xFAFF).contains(Int(scalar.value))
        }
    }

    static func shouldTranslateToJapanese(_ value: String) -> Bool {
        // Spec: a Japanese selection is translated to English; every other
        // language is translated to Japanese.
        // Hiragana/Katakana are unique to Japanese, so they are the strongest
        // and most reliable signal that the source is Japanese.
        let hasKana = value.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(Int(scalar.value))
        }
        if hasKana {
            return false
        }

        // No kana. Kanji alone is ambiguous (shared with Chinese); treat
        // kanji-dominant text with little Latin as Japanese. Anything else
        // (English, other scripts, symbols) is translated to Japanese.
        let kanjiCount = value.unicodeScalars.filter { scalar in
            (0x3400...0x9FFF).contains(Int(scalar.value)) ||
                (0xF900...0xFAFF).contains(Int(scalar.value))
        }.count
        let asciiLetterCount = value.unicodeScalars.filter { scalar in
            (65...90).contains(Int(scalar.value)) || (97...122).contains(Int(scalar.value))
        }.count

        if kanjiCount > 0 && asciiLetterCount < kanjiCount * 2 {
            return false
        }
        return true
    }

    private static func containsASCIILetter(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (65...90).contains(Int(scalar.value)) || (97...122).contains(Int(scalar.value))
        }
    }

    private static func extractContent(from data: Data) throws -> String? {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalLLMError.invalidResponse
        }

        if let choices = root["choices"] as? [[String: Any]],
           let first = choices.first {
            if let message = first["message"] as? [String: Any],
               let content = message["content"] as? String {
                return content
            }
            if let text = first["text"] as? String {
                return text
            }
        }

        if let response = root["response"] as? String {
            return response
        }

        throw LocalLLMError.invalidResponse
    }

    private static func streamPayload(from line: String) -> String? {
        if line.hasPrefix("data:") {
            return String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if line.hasPrefix("{") {
            return line
        }
        return nil
    }

    private static func isStreamDone(_ root: [String: Any]) -> Bool {
        if let done = root["done"] as? Bool {
            return done
        }

        if let choices = root["choices"] as? [[String: Any]],
           let first = choices.first,
           let finishReason = first["finish_reason"] {
            return !(finishReason is NSNull)
        }

        return false
    }

    private static func extractStreamDelta(from root: [String: Any]) -> String? {
        if let choices = root["choices"] as? [[String: Any]],
           let first = choices.first {
            if let delta = first["delta"] as? [String: Any],
               let content = delta["content"] as? String {
                return content
            }
            if let text = first["text"] as? String {
                return text
            }
        }

        if let response = root["response"] as? String {
            return response
        }

        return nil
    }

    private static func extractFallbackContent(from lines: [String]) throws -> String? {
        let rawValue = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawValue.isEmpty,
              let data = rawValue.data(using: .utf8) else {
            return nil
        }
        return try extractContent(from: data)
    }
}

private enum CloudTranslationError: LocalizedError {
    case missingAPIKey(CloudTranslationProvider)
    case requestFailed(provider: CloudTranslationProvider, status: Int, message: String?)
    case emptyResponse(CloudTranslationProvider)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return AppLocalization.text("No API key is configured for \(provider.displayName).")
        case .requestFailed(let provider, let status, let message):
            if let message, !message.isEmpty {
                return AppLocalization.text("\(provider.displayName) request failed (HTTP \(status)): \(message)")
            }
            return AppLocalization.text("\(provider.displayName) request failed (HTTP \(status)).")
        case .emptyResponse(let provider):
            return AppLocalization.text("\(provider.displayName) returned an empty translation.")
        }
    }
}

private enum CloudTranslationManager {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    static func translate(
        provider: CloudTranslationProvider,
        apiKey: String,
        model: String,
        text: String,
        onPartialTranslation: TranslationPartialHandler?
    ) async throws -> LocalTranslationResult {
        guard !apiKey.isEmpty else {
            throw CloudTranslationError.missingAPIKey(provider)
        }
        let client = CloudTranslationClient(provider: provider, apiKey: apiKey, model: model, session: session)
        let translated = try await client.translate(text: text, onPartialTranslation: onPartialTranslation)
        return LocalTranslationResult(text: translated, modelLabel: "\(provider.displayName) · \(model)")
    }
}

private struct CloudTranslationClient {
    let provider: CloudTranslationProvider
    let apiKey: String
    let model: String
    let session: URLSession

    func translate(text: String, onPartialTranslation: TranslationPartialHandler?) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SelectedTextLookupError.emptySelection
        }

        let expectsJapanese = LocalLLMClient.shouldTranslateToJapanese(trimmed)
        let prompt = LocalLLMClient.translationUserPrompt(for: trimmed, expectsJapanese: expectsJapanese)
        let request = try makeRequest(prompt: prompt, sourceText: trimmed)

        let (bytes, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CloudTranslationError.requestFailed(provider: provider, status: -1, message: nil)
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let message = try? await Self.collectErrorMessage(from: bytes)
            throw CloudTranslationError.requestFailed(provider: provider, status: httpResponse.statusCode, message: message)
        }

        var rawContent = ""
        var lastEmittedContent = ""

        do {
            for try await rawLine in bytes.lines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard line.hasPrefix("data:") else { continue }

                let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !payload.isEmpty else { continue }
                if payload == "[DONE]" { break }

                guard let data = payload.data(using: .utf8),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    continue
                }

                guard let delta = extractDelta(from: root), !delta.isEmpty else { continue }
                rawContent.append(delta)

                let partial = LocalLLMClient.normalizePartialTranslation(
                    rawContent,
                    sourceText: trimmed,
                    expectsJapanese: expectsJapanese
                )
                if !partial.isEmpty && partial != lastEmittedContent {
                    await onPartialTranslation?(partial)
                    lastEmittedContent = partial
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if !lastEmittedContent.isEmpty {
                return lastEmittedContent
            }
            throw error
        }

        let content = LocalLLMClient.normalizeTranslation(rawContent, sourceText: trimmed, expectsJapanese: expectsJapanese)
        if content.isEmpty {
            if !lastEmittedContent.isEmpty { return lastEmittedContent }
            throw CloudTranslationError.emptyResponse(provider)
        }

        if content != lastEmittedContent {
            await onPartialTranslation?(content)
        }
        return content
    }

    private func makeRequest(prompt: String, sourceText: String) throws -> URLRequest {
        let maxTokens = LocalLLMClient.estimatedTranslationTokens(for: sourceText)

        switch provider {
        case .openAI:
            var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model,
                "messages": [["role": "user", "content": prompt]],
                "temperature": 0,
                "max_tokens": maxTokens,
                "stream": true
            ])
            return request

        case .claude:
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            // Omit `temperature`: current Claude models (e.g. Opus 4.8) reject it.
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model,
                "max_tokens": maxTokens,
                "stream": true,
                "messages": [["role": "user", "content": prompt]]
            ])
            return request

        case .google:
            let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):streamGenerateContent?alt=sse"
            var request = URLRequest(url: URL(string: urlString)!)
            request.httpMethod = "POST"
            request.timeoutInterval = 60
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "contents": [["role": "user", "parts": [["text": prompt]]]],
                "generationConfig": ["temperature": 0, "maxOutputTokens": maxTokens]
            ])
            return request
        }
    }

    private func extractDelta(from root: [String: Any]) -> String? {
        switch provider {
        case .openAI:
            guard let choices = root["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let delta = first["delta"] as? [String: Any],
                  let content = delta["content"] as? String else {
                return nil
            }
            return content

        case .claude:
            guard let type = root["type"] as? String, type == "content_block_delta",
                  let delta = root["delta"] as? [String: Any],
                  let text = delta["text"] as? String else {
                return nil
            }
            return text

        case .google:
            guard let candidates = root["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                return nil
            }
            let text = parts.compactMap { $0["text"] as? String }.joined()
            return text.isEmpty ? nil : text
        }
    }

    private static func collectErrorMessage(from bytes: URLSession.AsyncBytes) async throws -> String {
        var collected = ""
        for try await line in bytes.lines {
            collected.append(line)
            collected.append("\n")
            if collected.count > 2000 { break }
        }
        return collected.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum TranslationPhase: Equatable {
    case idle
    case loading(String)
    case streaming(String)
    case translated(String)
    case failed(String)
}

@MainActor
private final class TranslationViewModel: ObservableObject {
    @Published var selectedText = ""
    @Published var phase: TranslationPhase = .idle
    @Published var modelLabel: String?

    private var activeTask: Task<Void, Never>?
    private var lastSettings: AppSettings?

    func present(context: SelectedTextContext, settings: AppSettings) {
        activeTask?.cancel()
        lastSettings = settings
        selectedText = context.text
        modelLabel = nil
        phase = .loading(Self.initialLoadingMessage(for: settings))
        startTranslation(settings: settings)
    }

    func retry() {
        guard let lastSettings else { return }
        activeTask?.cancel()
        modelLabel = nil
        phase = .loading(Self.initialLoadingMessage(for: lastSettings))
        startTranslation(settings: lastSettings)
    }

    private static func initialLoadingMessage(for settings: AppSettings) -> String {
        if let provider = settings.effectiveCloudProvider {
            return AppLocalization.text("Translating with \(provider.displayName)...")
        }
        return AppLocalization.text("Preparing local LLM...")
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    func copyTranslation() {
        guard case .translated(let translatedText) = phase else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
    }

    private func startTranslation(settings: AppSettings) {
        let text = selectedText
        let cloudProvider = settings.effectiveCloudProvider
        let cloudAPIKey = cloudProvider.map { settings.apiKey(for: $0) } ?? ""
        let cloudModel = cloudProvider.map { settings.model(for: $0) } ?? ""

        activeTask = Task { [weak self] in
            let progressTask: Task<Void, Never>?
            if cloudProvider == nil {
                progressTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    self?.updateLoadingMessage(AppLocalization.text("Starting local MLX server..."))
                    try? await Task.sleep(for: .seconds(22))
                    self?.updateLoadingMessage(AppLocalization.text("Loading model into memory..."))
                    try? await Task.sleep(for: .seconds(45))
                    self?.updateLoadingMessage(AppLocalization.text("Still loading local model..."))
                }
            } else {
                progressTask = nil
            }
            defer { progressTask?.cancel() }

            do {
                let result: LocalTranslationResult
                if let cloudProvider {
                    result = try await CloudTranslationManager.translate(
                        provider: cloudProvider,
                        apiKey: cloudAPIKey,
                        model: cloudModel,
                        text: text,
                        onPartialTranslation: { [weak self] partialText in
                            self?.updateStreamingText(partialText)
                        }
                    )
                } else {
                    result = try await LocalLLMRuntimeManager.shared.translate(
                        text: text,
                        settings: settings,
                        onPartialTranslation: { [weak self] partialText in
                            self?.updateStreamingText(partialText)
                        }
                    )
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.modelLabel = result.modelLabel
                    self?.phase = .translated(result.text)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func updateLoadingMessage(_ message: String) {
        guard case .loading = phase else { return }
        phase = .loading(message)
    }

    private func updateStreamingText(_ text: String) {
        guard !text.isEmpty else { return }
        phase = .streaming(text)
    }
}

private struct TranslationPopupView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var viewModel: TranslationViewModel
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            content
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)

            footer
        }
        .padding(16)
        .frame(minWidth: 420, idealWidth: 520, maxWidth: .infinity, minHeight: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.locale, settings.interfaceLanguage.locale)
        .tint(Color(nsColor: settings.accentColor))
        .accentColor(Color(nsColor: settings.accentColor))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: settings.accentColor))

            Text("Translation")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .idle:
            EmptyView()
        case .loading(let message):
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(message)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .center)
        case .streaming(let partialText):
            translationText(partialText)
        case .translated(let translatedText):
            translationText(translatedText)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Retry") {
                        viewModel.retry()
                    }

                    Button("Settings") {
                        onOpenSettings()
                    }
                }
            }
        }
    }

    private func translationText(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.system(size: 17))
                .foregroundStyle(.primary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 260)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let modelLabel = viewModel.modelLabel {
                Text(modelLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Local LLM")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                viewModel.copyTranslation()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .disabled(!canCopy)
            .help("Copy")
        }
    }

    private var canCopy: Bool {
        if case .translated = viewModel.phase {
            return true
        }
        return false
    }
}

@MainActor
private final class TranslationPopupWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class TranslationPopupShieldWindow: NSPanel {
    var onClickOutside: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onClickOutside?()
    }
}

@MainActor
final class SelectionLookupWindowController: NSObject, NSWindowDelegate {
    private let viewModel = TranslationViewModel()
    private let settings: AppSettings
    private let onOpenSettings: () -> Void
    private let popupWindow: TranslationPopupWindow
    private let host: NSHostingController<TranslationPopupView>
    private weak var previouslyActiveApplication: NSRunningApplication?
    private var shieldWindows: [TranslationPopupShieldWindow] = []
    private var isClosingProgrammatically = false

    init(settings: AppSettings, onOpenSettings: @escaping () -> Void) {
        self.settings = settings
        self.onOpenSettings = onOpenSettings

        self.host = NSHostingController(
            rootView: TranslationPopupView(
                viewModel: viewModel,
                onOpenSettings: {}
            )
        )
        self.popupWindow = TranslationPopupWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init()

        host.rootView = TranslationPopupView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.onOpenSettings()
            }
        )

        popupWindow.title = ""
        popupWindow.titleVisibility = .hidden
        popupWindow.titlebarAppearsTransparent = true
        popupWindow.standardWindowButton(.closeButton)?.isHidden = true
        popupWindow.standardWindowButton(.miniaturizeButton)?.isHidden = true
        popupWindow.standardWindowButton(.zoomButton)?.isHidden = true
        popupWindow.isMovableByWindowBackground = true
        popupWindow.isOpaque = false
        popupWindow.backgroundColor = .clear
        popupWindow.hasShadow = true
        popupWindow.level = .floating
        popupWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        popupWindow.isReleasedWhenClosed = false
        popupWindow.minSize = NSSize(width: 420, height: 300)
        popupWindow.contentViewController = host
        popupWindow.delegate = self
    }

    func show(for context: SelectedTextContext) {
        hide(restoreApplication: false, cancelTranslation: true)
        capturePreviouslyActiveApplication()
        viewModel.present(context: context, settings: settings)
        showPopup(at: NSEvent.mouseLocation)
    }

    func hide() {
        hide(restoreApplication: true, cancelTranslation: true)
    }

    private func hide(restoreApplication: Bool, cancelTranslation: Bool) {
        if cancelTranslation {
            viewModel.cancel()
        }
        guard popupWindow.isVisible else {
            teardownShieldWindows()
            if restoreApplication {
                restorePreviouslyActiveApplication()
            }
            return
        }
        isClosingProgrammatically = true
        teardownShieldWindows()
        popupWindow.orderOut(nil)
        isClosingProgrammatically = false
        if restoreApplication {
            restorePreviouslyActiveApplication()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosingProgrammatically else { return }
        teardownShieldWindows()
        viewModel.cancel()
        restorePreviouslyActiveApplication()
    }

    private func capturePreviouslyActiveApplication() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        previouslyActiveApplication = NSWorkspace.shared.runningApplications.first { application in
            application.isActive && application.processIdentifier != ownPID
        }
    }

    private func restorePreviouslyActiveApplication() {
        previouslyActiveApplication?.activate(options: [])
        previouslyActiveApplication = nil
    }

    private func showPopup(at point: NSPoint) {
        positionPopup(near: point)
        NSApp.activate(ignoringOtherApps: true)
        installShieldWindows(around: popupWindow)
        popupWindow.alphaValue = 0.0
        popupWindow.orderFrontRegardless()
        popupWindow.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            popupWindow.animator().alphaValue = 1.0
        }
    }

    private func installShieldWindows(around popupWindow: NSWindow) {
        teardownShieldWindows()

        shieldWindows = NSScreen.screens.map { screen in
            let shieldWindow = TranslationPopupShieldWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            shieldWindow.backgroundColor = .clear
            shieldWindow.isOpaque = false
            shieldWindow.hasShadow = false
            shieldWindow.level = popupWindow.level
            shieldWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            shieldWindow.ignoresMouseEvents = false
            shieldWindow.isReleasedWhenClosed = false
            shieldWindow.onClickOutside = { [weak self] in
                self?.hide()
            }
            shieldWindow.orderFrontRegardless()
            return shieldWindow
        }

        shieldWindows.forEach { shieldWindow in
            popupWindow.orderFrontRegardless()
            popupWindow.order(.above, relativeTo: shieldWindow.windowNumber)
        }
    }

    private func teardownShieldWindows() {
        shieldWindows.forEach { $0.orderOut(nil) }
        shieldWindows.removeAll()
    }

    private func positionPopup(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? popupWindow.frame
        let margin: CGFloat = 8
        let gap: CGFloat = 8
        let windowSize = popupWindow.frame.size
        let proposedOrigin = NSPoint(
            x: point.x - (windowSize.width / 2),
            y: point.y - windowSize.height - gap
        )
        let minX = visibleFrame.minX + margin
        let minY = visibleFrame.minY + margin
        let maxX = max(minX, visibleFrame.maxX - windowSize.width - margin)
        let maxY = max(minY, visibleFrame.maxY - windowSize.height - margin)
        let clampedOrigin = NSPoint(
            x: min(max(proposedOrigin.x, minX), maxX),
            y: min(max(proposedOrigin.y, minY), maxY)
        )
        popupWindow.setFrameOrigin(clampedOrigin)
    }
}
