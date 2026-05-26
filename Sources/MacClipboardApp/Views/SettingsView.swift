import AppKit
import Carbon.HIToolbox
import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let onClearHistory: () -> Void
    let onShowWelcomeGuide: () -> Void

    @State private var newExcludedBundleID = ""
    @State private var hotkeyMonitor: Any?
    @State private var excludedAppsMessage: String?
    @State private var recordingTarget: RecordingTarget?
    @State private var showClearHistoryConfirmation = false
    @State private var isDownloadingDefaultModel = false
    @State private var modelDownloadMessage: String?

    private static let defaultModelRepository = "mlx-community/translategemma-12b-it-4bit"
    private static let defaultModelFolderName = "translategemma-12b-it-4bit"
    private static let defaultModelPageURL = URL(string: "https://huggingface.co/mlx-community/translategemma-12b-it-4bit")!

    private enum RecordingTarget: Equatable {
        case globalHotkey
        case googleSearchHotkey
        case lookupHotkey
        case panelMoveUp
        case panelMoveDown
        case panelConfirmCopy
    }

    var body: some View {
        Form {
            Section("Shortcuts") {
                Text("Press Record and type a shortcut like Cmd+Shift+V.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Clipboard Panel")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Text(shortcutDescription(settings.hotkeyConfiguration, emptyText: "Not set"))
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))

                    Button(recordButtonTitle(for: .globalHotkey)) {
                        toggleRecording(.globalHotkey)
                    }
                }

                HStack(spacing: 8) {
                    Button("Use Cmd+Shift+V") {
                        settings.hotkeyConfiguration = HotkeyConfiguration(
                            keyCode: 9,
                            carbonModifiers: UInt32(cmdKey | shiftKey)
                        )
                        stopRecordingInput()
                    }

                    Button("Clear") {
                        settings.hotkeyConfiguration = nil
                        stopRecordingInput()
                    }
                }

                Divider()

                Text("Google Search")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Opens Google Chrome and searches the selected text. Accessibility permission is required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Text(shortcutDescription(settings.googleSearchHotkeyConfiguration, emptyText: "Not set"))
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))

                    Button(recordButtonTitle(for: .googleSearchHotkey)) {
                        toggleRecording(.googleSearchHotkey)
                    }
                }

                HStack(spacing: 8) {
                    Button("Use Ctrl+Opt+S") {
                        settings.googleSearchHotkeyConfiguration = AppSettings.defaultGoogleSearchHotkeyConfiguration
                        stopRecordingInput()
                    }

                    Button("Clear") {
                        settings.googleSearchHotkeyConfiguration = nil
                        stopRecordingInput()
                    }
                }

                Divider()

                Text("Translation")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Shows a local LLM translation popup for the selected text. Accessibility permission is required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Text(shortcutDescription(settings.lookupHotkeyConfiguration, emptyText: "Not set"))
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))

                    Button(recordButtonTitle(for: .lookupHotkey)) {
                        toggleRecording(.lookupHotkey)
                    }
                }

                HStack(spacing: 8) {
                    Button("Use Ctrl+Opt+G") {
                        settings.lookupHotkeyConfiguration = AppSettings.defaultLookupHotkeyConfiguration
                        stopRecordingInput()
                    }

                    Button("Clear") {
                        settings.lookupHotkeyConfiguration = nil
                        stopRecordingInput()
                    }
                }

                Toggle("Start local model only when needed", isOn: $settings.localLLMAutoStartEnabled)

                HStack(spacing: 10) {
                    TextField("OpenAI-compatible base URL (auto if empty)", text: $settings.localLLMBaseURL)
                        .textFieldStyle(.roundedBorder)

                    Button("Clear") {
                        settings.localLLMBaseURL = ""
                    }
                }

                Text("If empty, the app checks common local endpoints first, then starts its managed server on 127.0.0.1:11435 only when translation is requested.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Default Model")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        TextField("Model folder path", text: Binding(
                            get: { settings.localLLMModelPath },
                            set: { newValue in
                                settings.localLLMModelPath = newValue
                                settings.localLLMModelBookmarkData = nil
                            }
                        ))
                            .textFieldStyle(.roundedBorder)

                        Button("Choose...") {
                            chooseLocalLLMModelFolder()
                        }

                        Button(isDownloadingDefaultModel ? "Downloading..." : "Download Default Model...") {
                            downloadDefaultLocalLLMModel()
                        }
                        .disabled(isDownloadingDefaultModel)

                        Button("Demo") {
                            settings.localLLMModelPath = AppSettings.defaultLocalLLMModelPath
                            settings.localLLMModelBookmarkData = nil
                        }
                    }

                    HStack(spacing: 10) {
                        Link("Model page", destination: Self.defaultModelPageURL)

                        if isDownloadingDefaultModel {
                            ProgressView()
                                .controlSize(.small)
                        }

                        if let modelDownloadMessage {
                            Text(modelDownloadMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Demo path is a placeholder for App Store screenshots. Choose the real model folder before using on-demand local translation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Unload after idle", selection: $settings.localLLMIdleTimeoutSeconds) {
                    Text("1 min").tag(60)
                    Text("3 min").tag(180)
                    Text("5 min").tag(300)
                    Text("10 min").tag(600)
                    Text("15 min").tag(900)
                }
                .pickerStyle(.segmented)

                Divider()

                Text("Quick Panel Keys")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                keyBindingRow(
                    title: "Move Up",
                    value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.moveUp),
                    target: .panelMoveUp
                )
                keyBindingRow(
                    title: "Move Down",
                    value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.moveDown),
                    target: .panelMoveDown
                )
                keyBindingRow(
                    title: "Copy Selected",
                    value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.confirmCopy),
                    target: .panelConfirmCopy
                )

                HStack(spacing: 8) {
                    Button("Reset to Arrows + Enter") {
                        settings.quickPanelKeyBindings = QuickPanelKeyBindings()
                        stopRecordingInput()
                    }
                }
            }

            Section("Capture") {
                Picker("Polling", selection: $settings.pollIntervalMs) {
                    Text("300ms").tag(300)
                    Text("500ms").tag(500)
                    Text("1000ms").tag(1000)
                }
                .pickerStyle(.segmented)

                Text("Polling means how often this app checks clipboard changes. Faster polling detects copies sooner but uses a bit more CPU.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                Toggle("Preserve original text formatting when pasting", isOn: $settings.preserveTextFormatting)
                Text("Off (default): pastes plain text only. On: re-copies saved text with original formatting when available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Clipboard capture is local-only and stores up to 100 unpinned items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Excluded Apps") {
                HStack {
                    Button("Choose from Applications...") {
                        chooseExcludedApp()
                    }
                    Spacer()
                }

                HStack {
                    TextField("bundle id (e.g. com.apple.Terminal)", text: $newExcludedBundleID)
                    Button("Add") {
                        let id = newExcludedBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !id.isEmpty else { return }
                        settings.setExcluded(bundleID: id, enabled: true)
                        excludedAppsMessage = "Added \(id)"
                        newExcludedBundleID = ""
                    }
                }

                if let excludedAppsMessage {
                    Text(excludedAppsMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if settings.excludedBundleIDs.isEmpty {
                    Text("No excluded apps configured.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                        HStack {
                            Text(bundleID)
                            Spacer()
                            Button("Remove") {
                                settings.setExcluded(bundleID: bundleID, enabled: false)
                            }
                        }
                    }
                }
            }

            Section("Maintenance") {
                Button("Show Welcome Guide") {
                    onShowWelcomeGuide()
                }

                Button(role: .destructive) {
                    showClearHistoryConfirmation = true
                } label: {
                    Text("Clear All Clipboard History")
                }

                Text("Deletes all saved clipboard items including pinned items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Quit Zone") {
                Button(role: .destructive) {
                    NSApp.terminate(nil)
                } label: {
                    Text("Quit MacClipboard")
                }

                Text("Closes the menu bar app immediately.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 640, height: 720)
        .padding(14)
        .alert("Clear all clipboard history?", isPresented: $showClearHistoryConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                onClearHistory()
            }
        } message: {
            Text("This cannot be undone.")
        }
        .onDisappear {
            stopRecordingInput()
        }
    }

    @ViewBuilder
    private func keyBindingRow(title: String, value: String, target: RecordingTarget) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
            Button(recordButtonTitle(for: target)) {
                toggleRecording(target)
            }
        }
    }

    private func toggleRecording(_ target: RecordingTarget) {
        if recordingTarget == target {
            stopRecordingInput()
        } else {
            startRecordingInput(target: target)
        }
    }

    private func startRecordingInput(target: RecordingTarget) {
        stopRecordingInput()
        recordingTarget = target

        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let recordingTarget else {
                return event
            }

            if event.keyCode == UInt16(kVK_Escape) {
                stopRecordingInput()
                return nil
            }

            let keyCode = UInt32(event.keyCode)
            let modifiers = carbonModifiers(from: event.modifierFlags)

            switch recordingTarget {
            case .globalHotkey:
                guard modifiers != 0 else {
                    return nil
                }
                settings.hotkeyConfiguration = HotkeyConfiguration(
                    keyCode: keyCode,
                    carbonModifiers: modifiers
                )
            case .googleSearchHotkey:
                guard modifiers != 0 else {
                    return nil
                }
                settings.googleSearchHotkeyConfiguration = HotkeyConfiguration(
                    keyCode: keyCode,
                    carbonModifiers: modifiers
                )
            case .lookupHotkey:
                guard modifiers != 0 else {
                    return nil
                }
                settings.lookupHotkeyConfiguration = HotkeyConfiguration(
                    keyCode: keyCode,
                    carbonModifiers: modifiers
                )
            case .panelMoveUp:
                var next = settings.quickPanelKeyBindings
                next.moveUp = QuickPanelKeyConfiguration(keyCode: keyCode, carbonModifiers: modifiers)
                settings.quickPanelKeyBindings = next
            case .panelMoveDown:
                var next = settings.quickPanelKeyBindings
                next.moveDown = QuickPanelKeyConfiguration(keyCode: keyCode, carbonModifiers: modifiers)
                settings.quickPanelKeyBindings = next
            case .panelConfirmCopy:
                var next = settings.quickPanelKeyBindings
                next.confirmCopy = QuickPanelKeyConfiguration(keyCode: keyCode, carbonModifiers: modifiers)
                settings.quickPanelKeyBindings = next
            }

            stopRecordingInput()
            return nil
        }
    }

    private func stopRecordingInput() {
        recordingTarget = nil
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
            self.hotkeyMonitor = nil
        }
    }

    private func recordButtonTitle(for target: RecordingTarget) -> String {
        recordingTarget == target ? "Press keys..." : "Record"
    }

    private func chooseExcludedApp() {
        let panel = NSOpenPanel()
        panel.title = "Select App to Exclude"
        panel.prompt = "Add Exclusion"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK, let appURL = panel.url else {
            return
        }

        guard let bundle = Bundle(url: appURL), let bundleID = bundle.bundleIdentifier else {
            excludedAppsMessage = "Bundle ID was not found for selected app."
            return
        }

        settings.setExcluded(bundleID: bundleID, enabled: true)
        excludedAppsMessage = "Added \(bundleID)"
    }

    private func chooseLocalLLMModelFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select Local LLM Model Folder"
        panel.prompt = "Use Model"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: settings.localLLMModelPath).deletingLastPathComponent()

        guard panel.runModal() == .OK, let modelURL = panel.url else {
            return
        }

        settings.localLLMModelPath = modelURL.path
        settings.localLLMModelBookmarkData = try? modelURL.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    private func downloadDefaultLocalLLMModel() {
        guard !isDownloadingDefaultModel else { return }

        let panel = NSOpenPanel()
        panel.title = "Select Download Folder"
        panel.message = "A \(Self.defaultModelFolderName) folder will be created here."
        panel.prompt = "Download"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: settings.localLLMModelPath).deletingLastPathComponent()

        guard panel.runModal() == .OK, let parentURL = panel.url else {
            return
        }

        let modelURL = parentURL.appendingPathComponent(Self.defaultModelFolderName, isDirectory: true)
        isDownloadingDefaultModel = true
        modelDownloadMessage = "Downloading \(Self.defaultModelRepository)..."

        Task {
            let didStartAccessing = parentURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    parentURL.stopAccessingSecurityScopedResource()
                }
            }

            do {
                try FileManager.default.createDirectory(at: modelURL, withIntermediateDirectories: true)
                try await runDefaultModelDownload(to: modelURL)
                let bookmarkData = try? modelURL.bookmarkData(
                    options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )

                await MainActor.run {
                    settings.localLLMModelPath = modelURL.path
                    settings.localLLMModelBookmarkData = bookmarkData
                    modelDownloadMessage = "Downloaded to \(modelURL.path)"
                    isDownloadingDefaultModel = false
                }
            } catch {
                await MainActor.run {
                    modelDownloadMessage = error.localizedDescription
                    isDownloadingDefaultModel = false
                }
            }
        }
    }

    private func runDefaultModelDownload(to modelURL: URL) async throws {
        let pythonPath = try modelDownloadPythonPath()
        let script = """
        import sys
        from huggingface_hub import snapshot_download

        snapshot_download(
            repo_id=sys.argv[1],
            local_dir=sys.argv[2],
            local_dir_use_symlinks=False,
        )
        """

        try await runProcess(
            executableURL: URL(fileURLWithPath: pythonPath),
            arguments: [
                "-c",
                script,
                Self.defaultModelRepository,
                modelURL.path
            ]
        )
    }

    private func runProcess(executableURL: URL, arguments: [String]) async throws {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments

            var environment = ProcessInfo.processInfo.environment
            let binPath = executableURL.deletingLastPathComponent().path
            environment["PATH"] = "\(binPath):\(environment["PATH"] ?? "")"
            environment["PYTHONNOUSERSITE"] = "1"
            environment["PYTHONUNBUFFERED"] = "1"
            environment["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
            if let cacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                let hubCacheURL = cacheURL
                    .appendingPathComponent("MacClipboard", isDirectory: true)
                    .appendingPathComponent("HuggingFaceCache", isDirectory: true)
                try? FileManager.default.createDirectory(at: hubCacheURL, withIntermediateDirectories: true)
                environment["HF_HOME"] = hubCacheURL.path
            }
            process.environment = environment

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            try process.run()
            process.waitUntilExit()

            let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            guard process.terminationStatus == 0 else {
                let message = String(data: errorData + output, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw ModelDownloadError.failed(message?.isEmpty == false ? message! : "Downloader exited with status \(process.terminationStatus).")
            }
        }.value
    }

    private func modelDownloadPythonPath() throws -> String {
        if let configured = ProcessInfo.processInfo.environment["MACCLIPBOARD_LLM_PYTHON"],
           FileManager.default.isExecutableFile(atPath: configured) {
            return configured
        }

        let candidates = [
            Bundle.main.privateFrameworksURL?
                .appendingPathComponent("LocalLLMRuntime", isDirectory: true)
                .appendingPathComponent("bin", isDirectory: true)
                .appendingPathComponent("python3"),
            Bundle.main.resourceURL?
                .appendingPathComponent("LocalLLMRuntime", isDirectory: true)
                .appendingPathComponent("bin", isDirectory: true)
                .appendingPathComponent("python3"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("LocalLLMRuntime", isDirectory: true)
                .appendingPathComponent("bin", isDirectory: true)
                .appendingPathComponent("python3")
        ].compactMap { $0 }

        if let candidate = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) {
            return candidate.path
        }

        throw ModelDownloadError.failed("Bundled LocalLLMRuntime was not found. Run scripts/build-local-llm-runtime before building the distribution app.")
    }

    private enum ModelDownloadError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let message):
                return message
            }
        }
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }

    private func quickPanelShortcutDescription(_ config: QuickPanelKeyConfiguration) -> String {
        shortcutDescription(
            HotkeyConfiguration(
                keyCode: config.keyCode,
                carbonModifiers: config.carbonModifiers
            ),
            emptyText: "Not set"
        )
    }

    private func shortcutDescription(_ hotkey: HotkeyConfiguration?, emptyText: String) -> String {
        guard let hotkey else {
            return emptyText
        }

        var components: [String] = []
        if hotkey.carbonModifiers & UInt32(cmdKey) != 0 { components.append("Cmd") }
        if hotkey.carbonModifiers & UInt32(optionKey) != 0 { components.append("Opt") }
        if hotkey.carbonModifiers & UInt32(controlKey) != 0 { components.append("Ctrl") }
        if hotkey.carbonModifiers & UInt32(shiftKey) != 0 { components.append("Shift") }
        components.append(keyName(for: hotkey.keyCode))

        return components.joined(separator: "+")
    }

    private func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "Return"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "Tab"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "Delete"
        case 53: return "Esc"
        case 123: return "Left"
        case 124: return "Right"
        case 125: return "Down"
        case 126: return "Up"
        default:
            return "KeyCode(\(keyCode))"
        }
    }
}
