import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ClipboardCore
import Foundation
import QuartzCore
import SwiftUI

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
#if APP_STORE
    private static var hasRequestedAccessibility = false
#endif

    func readCurrentSelection(promptForAccessibility: Bool = false) throws -> SelectedTextContext {
#if APP_STORE
        // Sandboxed apps get no system prompt, so guide the user once per launch and
        // keep the shortcut usable with copied text until access is allowed.
        guard isAccessibilityTrusted(prompt: false) else {
            if !Self.hasRequestedAccessibility {
                Self.hasRequestedAccessibility = true
                if Self.askToOpenAccessibilitySettings() {
                    throw SelectedTextLookupError.accessibilityPermissionRequired
                }
            }
            return try Self.context(from: .general)
        }
#else
        guard isAccessibilityTrusted(prompt: promptForAccessibility) else {
            throw SelectedTextLookupError.accessibilityPermissionRequired
        }
#endif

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

#if APP_STORE
    /// Returns true when the user chose to open System Settings.
    private static func askToOpenAccessibilitySettings() -> Bool {
        let alert = NSAlert()
        alert.messageText = AppLocalization.text("Allow Accessibility to use selected text")
        alert.informativeText = AppLocalization.text("Turn on MacClipboard in System Settings > Privacy & Security > Accessibility. Until then, search and translation shortcuts use copied text.")
        alert.addButton(withTitle: AppLocalization.text("Open System Settings"))
        alert.addButton(withTitle: AppLocalization.text("Use Copied Text"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return false
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        return true
    }
#endif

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

    var hasModelFolder: Bool {
        !modelPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || modelBookmarkData != nil
    }
}

struct LocalLLMEndpoint {
    let baseURL: URL
    let model: String
    let isOwnedByApp: Bool
}

private struct LocalTranslationResult {
    let text: String
    let modelLabel: String
}

typealias TranslationPartialHandler = @MainActor @Sendable (String) -> Void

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
    /// Short timeouts for probing servers.
    private let session: URLSession
    /// Translation can wait for a server to load its model and stream a long answer.
    private let translationSession: URLSession

    private var cachedEndpoint: LocalLLMEndpoint?
    private var startupTask: Task<LocalLLMEndpoint, Error>?
    private var scopedModelURL: URL?
    private var isAccessingScopedModel = false

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: configuration)

        let translationConfiguration = URLSessionConfiguration.ephemeral
        translationConfiguration.timeoutIntervalForRequest = 180
        translationConfiguration.timeoutIntervalForResource = 900
        self.translationSession = URLSession(configuration: translationConfiguration)
    }

    func translate(
        text: String,
        settings: AppSettings,
        onPartialTranslation: TranslationPartialHandler? = nil
    ) async throws -> LocalTranslationResult {
        let configuration = LocalLLMConfiguration(settings: settings)

#if APP_STORE
        if let endpoint = try await findExternalEndpoint(configuration: configuration) {
            let translatedText = try await LocalLLMClient(session: translationSession, endpoint: endpoint).translate(
                text: text, onPartialTranslation: onPartialTranslation
            )
            return LocalTranslationResult(text: translatedText, modelLabel: endpoint.model)
        }
        guard configuration.autoStartEnabled else { throw LocalLLMError.autoStartDisabled }
#if arch(arm64)
        let result = try await NativeMLXTranslationRuntime.shared.translate(
            text: text,
            modelPath: configuration.modelPath,
            bookmarkData: configuration.modelBookmarkData,
            idleTimeoutSeconds: configuration.idleTimeoutSeconds,
            onPartialTranslation: onPartialTranslation
        )
        return LocalTranslationResult(text: result.text, modelLabel: result.modelLabel)
#else
        throw LocalLLMError.startupCommandUnavailable(
            AppLocalization.text("In-app local models require Apple silicon. You can connect to a local LLM server or use cloud translation.")
        )
#endif
#else
#if arch(arm64) && canImport(MLXLLM)
        // mlx_lm.server cannot load PLaMo 3 without running the model's Python code,
        // so these folders use the in-app MLX runtime.
        if let directory = Self.plamoModelDirectory(configuration: configuration) {
            guard configuration.autoStartEnabled else { throw LocalLLMError.autoStartDisabled }
            let result = try await NativeMLXTranslationRuntime.shared.translate(
                text: text,
                modelPath: directory.path,
                bookmarkData: nil,
                idleTimeoutSeconds: configuration.idleTimeoutSeconds,
                onPartialTranslation: onPartialTranslation
            )
            return LocalTranslationResult(text: result.text, modelLabel: result.modelLabel)
        }
#endif
        let endpoint = try await ensureEndpoint(configuration: configuration)
        touchSharedActivity()
        defer { touchSharedActivity() }

        let translatedText = try await LocalLLMClient(session: translationSession, endpoint: endpoint).translate(
            text: text,
            onPartialTranslation: onPartialTranslation
        )

        return LocalTranslationResult(text: translatedText, modelLabel: endpoint.model)
#endif
    }

    func shutdownOwnedServerNow() {
#if APP_STORE
#if arch(arm64)
        NativeMLXTranslationRuntime.shared.shutdown()
#endif
#else
#if arch(arm64) && canImport(MLXLLM)
        NativeMLXTranslationRuntime.shared.shutdown()
#endif
        Task {
            try? await runSupervisor(arguments: ["stop"], timeout: 10)
        }
#endif
    }

#if !APP_STORE && arch(arm64) && canImport(MLXLLM)
    private static func plamoModelDirectory(configuration: LocalLLMConfiguration) -> URL? {
        let path = configuration.modelPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var directory: URL?
        if !path.isEmpty {
            directory = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        } else if let bookmark = configuration.modelBookmarkData {
            var isStale = false
            directory = try? URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                relativeTo: nil, bookmarkDataIsStale: &isStale
            )
        }
        guard let directory, NativeMLXTranslationRuntime.isPlamo3Model(at: directory) else { return nil }
        return directory
    }
#endif

#if APP_STORE
    private func findExternalEndpoint(configuration: LocalLLMConfiguration) async throws -> LocalLLMEndpoint? {
        for baseURL in candidateBaseURLs(configuration: configuration) {
            try Task.checkCancellation()
            if let endpoint = try? await discoverEndpoint(at: baseURL, isOwnedByApp: false) {
                try Task.checkCancellation()
                return endpoint
            }
        }
        try Task.checkCancellation()
        return nil
    }
#else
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

#endif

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

        urls.append(managedBaseURL())
        // A selected model folder is the user's choice. Do not route to whichever
        // server happens to run (e.g. Ollama would load an unrelated large model).
        if urls.count == 1, !configuration.hasModelFolder {
            urls.append(contentsOf: [
                URL(string: "http://127.0.0.1:1234/v1")!,
                URL(string: "http://127.0.0.1:8080/v1")!,
                URL(string: "http://127.0.0.1:11434/v1")!
            ])
        }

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

#if !APP_STORE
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
#endif
}

struct LocalLLMClient {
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
        var body: [String: Any] = [
            "model": endpoint.model,
            "messages": [
                [
                    "role": "user",
                    "content": usesPlamoPrompt
                        ? text
                        : Self.translationUserPrompt(for: text, expectsJapanese: expectsJapanese)
                ]
            ],
            "temperature": 0,
            "max_tokens": Self.estimatedTranslationTokens(for: text),
            "stop": stopSequences(forSingleTerm: singleTerm),
            "stream": true
        ]
        if usesPlamoPrompt {
            // PLaMo's chat template builds PFML3 from the target language.
            body["chat_template_kwargs"] = ["target_lang": expectsJapanese ? "ja" : "en"]
        }
        return body
    }

    /// PLaMo 3 translation models expect PFML3 prompts instead of an instruction prompt.
    private var usesPlamoPrompt: Bool {
        let model = endpoint.model.lowercased()
        return model.contains("plamo-3") || model.contains("plamo3")
    }

    private func completionRequestBody(for text: String, expectsJapanese: Bool) -> [String: Any] {
        let singleTerm = Self.isSingleTerm(text)

        return [
            "model": endpoint.model,
            "prompt": completionPrompt(for: text, expectsJapanese: expectsJapanese),
            "temperature": 0,
            "max_tokens": Self.estimatedTranslationTokens(for: text),
            "stop": stopSequences(forSingleTerm: singleTerm),
            "stream": true
        ]
    }

    private func completionPrompt(for text: String, expectsJapanese: Bool) -> String {
        if usesPlamoPrompt {
            // The server adds <|plamo:bos|>, so the prompt starts at the dataset element.
            return "<|plamo:tag|>dataset<|plamo:msg|>translation<|plamo:tag|>input<|plamo:msg|>"
                + text.trimmingCharacters(in: .whitespacesAndNewlines)
                + "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>\(expectsJapanese ? "ja" : "en")<|plamo:msg|>"
        }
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

    private func stopSequences(forSingleTerm singleTerm: Bool) -> [String] {
        var sequences = usesPlamoPrompt ? ["<|plamo:tag|>", "<|plamo:bos|>"] : ["<end_of_turn>", "<eos>", "<pad>"]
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

/// A run of translated text that fades in from `start`.
private struct TranslationTextSegment: Identifiable {
    let id: Int
    let text: String
    let start: Date
}

@MainActor
private final class TranslationViewModel: ObservableObject {
    static let segmentFadeDuration: TimeInterval = 0.35

    @Published var selectedText = ""
    @Published var phase: TranslationPhase = .idle {
        didSet { updateSegments(for: phase) }
    }
    @Published var modelLabel: String?
    @Published private(set) var segments: [TranslationTextSegment] = []
    private var segmentedText = ""
    private var nextSegmentID = 0

    private var activeTask: Task<Void, Never>?
    private var requestID: UUID?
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

    private func updateSegments(for phase: TranslationPhase) {
        switch phase {
        case .streaming(let text), .translated(let text):
            appendSegment(for: text)
        case .idle, .loading, .failed:
            segments = []
            segmentedText = ""
        }
    }

    /// Adds only the newly streamed tail so it fades in; a rewritten text is shown at once.
    private func appendSegment(for text: String) {
        guard text != segmentedText else { return }
        nextSegmentID += 1
        guard !segmentedText.isEmpty, text.hasPrefix(segmentedText) else {
            let start = segmentedText.isEmpty ? Date() : .distantPast
            segments = [TranslationTextSegment(id: nextSegmentID, text: text, start: start)]
            segmentedText = text
            return
        }
        let now = Date()
        var updated = segments
        // Merge segments that finished fading so the Text stays small.
        let settled = updated.prefix { now.timeIntervalSince($0.start) >= Self.segmentFadeDuration }
        if settled.count > 1 {
            let merged = TranslationTextSegment(
                id: settled[settled.startIndex].id, text: settled.map(\.text).joined(), start: .distantPast
            )
            updated.replaceSubrange(0 ..< settled.count, with: [merged])
        }
        updated.append(TranslationTextSegment(
            id: nextSegmentID, text: String(text.dropFirst(segmentedText.count)), start: now
        ))
        segments = updated
        segmentedText = text
    }

    private static func initialLoadingMessage(for settings: AppSettings) -> String {
        if let provider = settings.effectiveCloudProvider {
            return AppLocalization.text("Translating with \(provider.displayName)...")
        }
        return AppLocalization.text("Preparing local LLM...")
    }

    func cancel() {
        requestID = nil
        activeTask?.cancel()
        activeTask = nil
    }

    @discardableResult
    func copyTranslation() -> Bool {
        guard case .translated(let translatedText) = phase else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(translatedText, forType: .string)
    }

    private func startTranslation(settings: AppSettings) {
        let requestID = UUID()
        self.requestID = requestID
        let text = selectedText
        let cloudProvider = settings.effectiveCloudProvider
        let cloudAPIKey = cloudProvider.map { settings.apiKey(for: $0) } ?? ""
        let cloudModel = cloudProvider.map { settings.model(for: $0) } ?? ""

        activeTask = Task { [weak self] in
            do {
                let result: LocalTranslationResult
                if let cloudProvider {
                    result = try await CloudTranslationManager.translate(
                        provider: cloudProvider,
                        apiKey: cloudAPIKey,
                        model: cloudModel,
                        text: text,
                        onPartialTranslation: { [weak self] partialText in
                            guard self?.requestID == requestID else { return }
                            self?.updateStreamingText(partialText)
                        }
                    )
                } else {
                    result = try await LocalLLMRuntimeManager.shared.translate(
                        text: text,
                        settings: settings,
                        onPartialTranslation: { [weak self] partialText in
                            guard self?.requestID == requestID else { return }
                            self?.updateStreamingText(partialText)
                        }
                    )
                }
                guard !Task.isCancelled, self?.requestID == requestID else { return }
                await MainActor.run {
                    self?.modelLabel = result.modelLabel
                    self?.phase = .translated(result.text)
                }
            } catch {
                guard !Task.isCancelled, self?.requestID == requestID else { return }
                await MainActor.run {
                    self?.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func updateStreamingText(_ text: String) {
        guard !text.isEmpty else { return }
        phase = .streaming(text)
    }
}

enum TranslationPopupAppearance {
    static let width: CGFloat = QuickPanelAppearance.width
    static let height: CGFloat = 300
}

private struct TranslationPopupView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var viewModel: TranslationViewModel
    let onOpenSettings: () -> Void
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var isScrollingToTop = false
    @State private var completionShimmerStart: Date?
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    // Automatic scrolls run one at a time; requests during a scroll are coalesced.
    // A scroll counts as finished when the observed offset reaches its target,
    // because SwiftUI's animation completion fires before AppKit finishes scrolling.
    @State private var autoScrollTarget: AutoScrollTarget?
    @State private var autoScrollID = UUID()
    @State private var scrollMetrics = TranslationScrollMetrics()
    @State private var isAutoScrollPending = false
    @State private var isFinishPending = false

    private enum AutoScrollTarget {
        case end
        case top
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isTranslated: Bool {
        if case .translated = viewModel.phase { return true }
        return false
    }

    private var isStreaming: Bool {
        if case .streaming = viewModel.phase { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            footer
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
        .padding(.bottom, 18)
        .frame(width: TranslationPopupAppearance.width, height: TranslationPopupAppearance.height)
        .background(TranslationPopupDragArea())
        .modifier(QuickPanelSurface(shape: RoundedRectangle(cornerRadius: QuickPanelAppearance.cornerRadius, style: .continuous)))
        .environment(\.locale, settings.interfaceLanguage.locale)
        .tint(Color(nsColor: settings.accentColor))
        .accentColor(Color(nsColor: settings.accentColor))
        .onDisappear {
            copyResetTask?.cancel()
            didCopy = false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .idle:
            EmptyView()
        case .loading(let message):
            TranslationSkeleton()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(message)
        case .streaming, .translated:
            // One view for both phases keeps the scroll position when generation finishes.
            translationText(isStreaming: isStreaming)
                .onAppear {
                    // A non-streaming provider goes straight from loading to translated.
                    if isTranslated { startCompletionShimmer() }
                }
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

    private func translationText(isStreaming: Bool) -> some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear
                            .frame(height: 0)
                            .id(Self.translationStartID)
                        translationBody
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: TranslationContentHeightKey.self, value: geometry.size.height
                                    )
                                }
                            }
                        Color.clear
                            .frame(height: 0)
                            .id(Self.translationEndID)
                    }
                    // Fill the viewport so the empty area below short text can still drag the popup.
                    .frame(minHeight: viewport.size.height, alignment: .topLeading)
                    .background(TranslationPopupDragArea())
                }
                .modifier(TranslationScrollObserver { metrics in
                    scrollMetrics = metrics
                    checkAutoScrollCompletion(proxy: proxy)
                })
                // Automatic scrolling should not flash the scroller.
                .scrollIndicators(isStreaming || isScrollingToTop ? .hidden : .automatic)
                .onAppear {
                    viewportHeight = viewport.size.height
                    autoScrollTarget = nil
                    isAutoScrollPending = false
                    isFinishPending = false
                }
                .onChange(of: viewport.size.height) { _, height in
                    viewportHeight = height
                }
                .onPreferenceChange(TranslationContentHeightKey.self) { height in
                    MainActor.assumeIsolated {
                        contentHeight = height
                        // Scroll only when a new line is added, not on every streamed token.
                        guard isStreaming, height > viewportHeight else { return }
                        requestAutoScroll(proxy: proxy)
                    }
                }
                .onChange(of: isTranslated) { _, translated in
                    guard translated else { return }
                    finishTranslation(proxy: proxy)
                }
            }
        }
    }

    private static let translationStartID = "translationStart"
    private static let translationEndID = "translationEnd"
    private static let scrollToTopDuration: TimeInterval = 0.5
    private static let completionShimmerDuration: TimeInterval = 1.4

    /// Follows the end of the streamed text without starting a scroll over a running one.
    private func requestAutoScroll(proxy: ScrollViewProxy) {
        guard isStreaming else { return }
        guard autoScrollTarget == nil else {
            isAutoScrollPending = true
            return
        }
        beginAutoScroll(.end, proxy: proxy)
    }

    /// Lets a running auto-scroll finish, scrolls back to the beginning, then highlights.
    private func finishTranslation(proxy: ScrollViewProxy) {
        isAutoScrollPending = false
        guard autoScrollTarget == nil else {
            isFinishPending = true
            return
        }
        scrollToTopThenShimmer(proxy: proxy)
    }

    private func scrollToTopThenShimmer(proxy: ScrollViewProxy) {
        guard contentHeight > viewportHeight + 1 else {
            startCompletionShimmer()
            return
        }
        isScrollingToTop = true
        beginAutoScroll(.top, proxy: proxy)
    }

    private func beginAutoScroll(_ target: AutoScrollTarget, proxy: ScrollViewProxy) {
        let id = UUID()
        autoScrollID = id
        autoScrollTarget = target
        let duration = target == .top ? Self.scrollToTopDuration : 0.3
        withAnimation(.easeOut(duration: duration)) {
            switch target {
            case .end: proxy.scrollTo(Self.translationEndID, anchor: .bottom)
            case .top: proxy.scrollTo(Self.translationStartID, anchor: .top)
            }
        }
        // Already at the top means no offset change will arrive. A scroll to the end
        // always moves (the text just grew), and its metrics may still be stale here.
        if target == .top { checkAutoScrollCompletion(proxy: proxy) }
        // macOS 14 cannot observe the offset, so it waits for the animation duration.
        // Newer systems use the timeout only as a safety net.
        let timeout = TranslationScrollObserver.isSupported ? duration + 0.6 : duration + 0.05
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeout))
            guard autoScrollID == id, autoScrollTarget != nil else { return }
            completeAutoScroll(proxy: proxy)
        }
    }

    private func checkAutoScrollCompletion(proxy: ScrollViewProxy) {
        guard let autoScrollTarget else { return }
        let reached: Bool
        switch autoScrollTarget {
        case .top:
            reached = scrollMetrics.offset <= 0.5
        case .end:
            reached = scrollMetrics.offset >= scrollMetrics.maxOffset - 0.5
        }
        if reached { completeAutoScroll(proxy: proxy) }
    }

    private func completeAutoScroll(proxy: ScrollViewProxy) {
        let finished = autoScrollTarget
        autoScrollTarget = nil
        autoScrollID = UUID()
        if finished == .top {
            isScrollingToTop = false
            startCompletionShimmer()
        } else if isFinishPending {
            isFinishPending = false
            scrollToTopThenShimmer(proxy: proxy)
        } else if isAutoScrollPending {
            isAutoScrollPending = false
            requestAutoScroll(proxy: proxy)
        }
    }

    private func startCompletionShimmer() {
        guard !reduceMotion else { return }
        let start = Date()
        completionShimmerStart = start
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.completionShimmerDuration + 0.1))
            if completionShimmerStart == start { completionShimmerStart = nil }
        }
    }

    @ViewBuilder
    private var translationBody: some View {
        if #available(macOS 15.0, *) {
            animatedTranslationBody
        } else {
            styled(Text(verbatim: viewModel.segments.map(\.text).joined()))
        }
    }

    /// Fades streamed text and plays the completion shimmer at draw time, so the
    /// animation never re-lays out the text (which made scrolling stutter).
    @available(macOS 15.0, *)
    private var animatedTranslationBody: some View {
        let segments = viewModel.segments
        let now = Date()
        let isFading = segments.contains {
            now.timeIntervalSince($0.start) < TranslationViewModel.segmentFadeDuration
        }
        let shimmerStart = completionShimmerStart
        let isShimmering = shimmerStart.map { now.timeIntervalSince($0) < Self.completionShimmerDuration } ?? false
        let text = segments.reduce(Text(verbatim: "")) { text, segment in
            text + Text(verbatim: segment.text)
                .customAttribute(TranslationSegmentStartAttribute(start: segment.start))
        }
        let accent = (settings.accentColor.usingColorSpace(.sRGB) ?? .controlAccentColor)
        let tint = (Double(accent.redComponent), Double(accent.greenComponent), Double(accent.blueComponent))
        return TimelineView(.animation(minimumInterval: nil, paused: !isFading && !isShimmering)) { context in
            let shimmerProgress = shimmerStart
                .map { context.date.timeIntervalSince($0) / Self.completionShimmerDuration }
                .flatMap { (0 ..< 1).contains($0) ? $0 : nil }
            styled(text.textRenderer(TranslationTextRenderer(
                now: context.date,
                fadeDuration: TranslationViewModel.segmentFadeDuration,
                shimmerProgress: shimmerProgress,
                tint: tint,
                visibleHeight: viewportHeight
            )))
        }
    }

    private func styled(_ text: some View) -> some View {
        text
            .font(.system(size: 14))
            .foregroundStyle(.primary)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let modelLabel = viewModel.modelLabel {
                VStack(alignment: .leading, spacing: 1) {
                    Text(modelLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    // Attribution required by the PLaMo Community License.
                    if modelLabel.localizedCaseInsensitiveContains("plamo") {
                        Text(verbatim: "Built with PLaMo")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                Text("Local LLM")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                copyTranslation()
            } label: {
                copyIcon
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canCopy)
            .opacity(canCopy ? 1 : 0.35)
            .help("Copy")
            .accessibilityLabel("Copy")
        }
    }

    @ViewBuilder
    private var copyIcon: some View {
        let icon = Image(systemName: didCopy ? "doc.on.doc.fill" : "doc.on.doc")
        if #available(macOS 15.0, *) {
            icon.contentTransition(.symbolEffect(.replace.magic(fallback: .downUp.byLayer), options: .nonRepeating))
        } else {
            icon.contentTransition(.symbolEffect(.replace))
        }
    }

    private func copyTranslation() {
        guard viewModel.copyTranslation() else { return }
        copyResetTask?.cancel()
        withAnimation { didCopy = true }
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation { didCopy = false }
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

@available(macOS 15.0, *)
private struct TranslationSegmentStartAttribute: TextAttribute {
    let start: Date
}

/// Draws translated text with per-segment fade-in and the completion shimmer.
/// The shimmer treats the visible text block as one rectangle: a soft band crosses it
/// from the top-leading corner to the bottom-trailing corner, and glyphs under the
/// band grow and take the accent color.
@available(macOS 15.0, *)
private struct TranslationTextRenderer: TextRenderer {
    var now: Date
    var fadeDuration: TimeInterval
    var shimmerProgress: Double?
    var tint: (red: Double, green: Double, blue: Double)
    /// Height of the scroll viewport, so the sweep spans what is on screen.
    var visibleHeight: CGFloat

    private static let bandSigma = 0.2

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var block = CGRect.null
        for line in layout {
            block = block.union(line.typographicBounds.rect)
        }
        if block.isNull { block = CGRect(x: 0, y: 0, width: 1, height: 1) }
        if visibleHeight > 0 {
            block.size.height = min(block.height, visibleHeight - block.minY)
        }
        block.size.width = max(block.width, 1)
        block.size.height = max(block.height, 1)

        // 0 at the top-leading corner and 1 at the bottom-trailing corner, whatever the
        // aspect ratio, so the band always runs corner to corner across the whole block.
        func position(_ point: CGPoint) -> Double {
            Double(((point.x - block.minX) / block.width + (point.y - block.minY) / block.height) / 2)
        }
        let bandCenter = shimmerProgress.map { progress -> Double in
            let eased = progress * progress * (3 - 2 * progress)
            return -0.45 + eased * 1.9
        }
        var tintMatrix = ColorMatrix()
        tintMatrix.r1 = 0; tintMatrix.r2 = 0; tintMatrix.r3 = 0; tintMatrix.r5 = Float(tint.red)
        tintMatrix.g1 = 0; tintMatrix.g2 = 0; tintMatrix.g3 = 0; tintMatrix.g5 = Float(tint.green)
        tintMatrix.b1 = 0; tintMatrix.b2 = 0; tintMatrix.b3 = 0; tintMatrix.b5 = Float(tint.blue)

        for line in layout {
            for run in line {
                let start = run[TranslationSegmentStartAttribute.self]?.start ?? .distantPast
                let alpha = min(1, max(0, now.timeIntervalSince(start) / fadeDuration))
                for glyph in run {
                    var glyphContext = context
                    glyphContext.opacity = alpha
                    guard let bandCenter else {
                        glyphContext.draw(glyph)
                        continue
                    }
                    let rect = glyph.typographicBounds.rect
                    let offset = position(CGPoint(x: rect.midX, y: rect.midY)) - bandCenter
                    let strength = exp(-pow(offset / Self.bandSigma, 2))
                    let scale = 1 + 0.18 * strength
                    glyphContext.translateBy(x: rect.midX, y: rect.midY)
                    glyphContext.scaleBy(x: scale, y: scale)
                    glyphContext.translateBy(x: -rect.midX, y: -rect.midY)
                    glyphContext.draw(glyph)
                    if strength > 0.01 {
                        var tinted = glyphContext
                        tinted.opacity = alpha * strength
                        tinted.addFilter(.colorMatrix(tintMatrix))
                        tinted.draw(glyph)
                    }
                }
            }
        }
    }
}

private struct TranslationScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var maxOffset: CGFloat = 0
}

/// Reports the real scroll position, which follows AppKit's scroll animation
/// (SwiftUI's animation completion fires as soon as the scroll starts).
private struct TranslationScrollObserver: ViewModifier {
    static var isSupported: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    let onChange: @MainActor (TranslationScrollMetrics) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: TranslationScrollMetrics.self) { geometry in
                TranslationScrollMetrics(
                    offset: geometry.contentOffset.y,
                    maxOffset: max(0, geometry.contentSize.height - geometry.containerSize.height)
                )
            } action: { _, metrics in
                onChange(metrics)
            }
        } else {
            content
        }
    }
}

private struct TranslationContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Three shimmering placeholder lines shown while a translation is loading.
private struct TranslationSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let lineWidths: [CGFloat] = [1.0, 0.92, 0.6]
    private static let shimmerPeriod: TimeInterval = 1.4

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
                let width = geometry.size.width
                let phase = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: Self.shimmerPeriod) / Self.shimmerPeriod
                lines(width: width)
                    .foregroundStyle(Color.primary.opacity(0.10))
                    .overlay {
                        // A highlight band sweeps left to right, clipped to the line shapes.
                        LinearGradient(
                            colors: [.clear, Color.primary.opacity(0.14), .clear],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: width * 0.5)
                        .offset(x: (phase * 1.5 - 0.5) * width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .opacity(reduceMotion ? 0 : 1)
                        .mask { lines(width: width) }
                    }
            }
        }
    }

    private func lines(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Self.lineWidths.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .frame(width: width * Self.lineWidths[index], height: 12)
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Lets the popup be dragged from anywhere that is not text or a control.
private struct TranslationPopupDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Transparent margin around the popup so the scale animation and shadow are not clipped.
@MainActor
private final class TranslationPopupCanvasView: NSView {
    var onClickOutside: (() -> Void)?
    weak var panelContentView: NSView?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let panelContentView, !panelContentView.frame.contains(point) else { return }
        onClickOutside?()
    }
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
    private var isShown = false
    private var transitionID = UUID()
    private static let canvasSize = NSSize(
        width: ceil(TranslationPopupAppearance.width * QuickPanelAppearance.animationCanvasScale),
        height: ceil(TranslationPopupAppearance.height * QuickPanelAppearance.animationCanvasScale)
    )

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
            contentRect: NSRect(origin: .zero, size: Self.canvasSize),
            styleMask: [.nonactivatingPanel, .borderless],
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

        host.view.wantsLayer = true
        host.view.layer?.masksToBounds = false
        let canvas = TranslationPopupCanvasView(frame: NSRect(origin: .zero, size: Self.canvasSize))
        let container = NSViewController()
        container.view = canvas
        container.addChild(host)
        canvas.addSubview(host.view)
        canvas.panelContentView = host.view
        canvas.onClickOutside = { [weak self] in self?.hide() }
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            host.view.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            host.view.widthAnchor.constraint(equalToConstant: TranslationPopupAppearance.width),
            host.view.heightAnchor.constraint(equalToConstant: TranslationPopupAppearance.height)
        ])

        popupWindow.title = ""
        popupWindow.isMovableByWindowBackground = true
        popupWindow.isOpaque = false
        popupWindow.backgroundColor = .clear
        popupWindow.hasShadow = false
        popupWindow.animationBehavior = .none
        popupWindow.level = .floating
        popupWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        popupWindow.isReleasedWhenClosed = false
        popupWindow.hidesOnDeactivate = false
        popupWindow.contentViewController = container
        popupWindow.delegate = self
    }

    func show(for context: SelectedTextContext) {
        hide(restoreApplication: false, cancelTranslation: true, animated: false)
        capturePreviouslyActiveApplication()
        viewModel.present(context: context, settings: settings)
        showPopup(at: NSEvent.mouseLocation)
    }

    func hide() {
        hide(restoreApplication: true, cancelTranslation: true)
    }

    private func hide(restoreApplication: Bool, cancelTranslation: Bool, animated: Bool = true) {
        if cancelTranslation {
            viewModel.cancel()
        }
        teardownShieldWindows()
        transitionID = UUID()
        let hidingTransitionID = transitionID
        let wasShown = isShown
        isShown = false

        guard wasShown, animated, popupWindow.isVisible else {
            finishHiding(restoreApplication: restoreApplication)
            return
        }

        // Same dismissal as the quick panel: grow slightly while fading out.
        popupWindow.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = QuickPanelAppearance.disappearanceDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            PanelScaleAnimation.animate(
                host.view, key: "translationPopupScale", to: QuickPanelAppearance.dismissalScale,
                duration: QuickPanelAppearance.disappearanceDuration
            )
            popupWindow.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShown, self.transitionID == hidingTransitionID else { return }
                self.finishHiding(restoreApplication: restoreApplication)
            }
        }
    }

    private func finishHiding(restoreApplication: Bool) {
        isClosingProgrammatically = true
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
        // Like the quick panel, take key focus without activating the app.
        installShieldWindows(around: popupWindow)
        transitionID = UUID()
        isShown = true
        popupWindow.ignoresMouseEvents = false
        popupWindow.alphaValue = 0.0
        popupWindow.orderFrontRegardless()
        popupWindow.makeKeyAndOrderFront(nil)
        popupWindow.contentView?.layoutSubtreeIfNeeded()
        // Same appearance as the quick panel: spring down from a larger scale while fading in.
        PanelScaleAnimation.animate(
            host.view, key: "translationPopupScale", to: 1,
            initialScale: QuickPanelAppearance.transitionScale
        )
        NSAnimationContext.runAnimationGroup { context in
            context.duration = QuickPanelAppearance.appearanceDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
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
        // Place the visible popup; the window adds a transparent animation margin around it.
        let panelSize = NSSize(width: TranslationPopupAppearance.width, height: TranslationPopupAppearance.height)
        let proposedOrigin = NSPoint(
            x: point.x - (panelSize.width / 2),
            y: point.y - panelSize.height - gap
        )
        let minX = visibleFrame.minX + margin
        let minY = visibleFrame.minY + margin
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)
        let clampedOrigin = NSPoint(
            x: min(max(proposedOrigin.x, minX), maxX),
            y: min(max(proposedOrigin.y, minY), maxY)
        )
        popupWindow.setFrameOrigin(NSPoint(
            x: clampedOrigin.x - (Self.canvasSize.width - panelSize.width) / 2,
            y: clampedOrigin.y - (Self.canvasSize.height - panelSize.height) / 2
        ))
    }
}
