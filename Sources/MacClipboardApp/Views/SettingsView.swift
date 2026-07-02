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
    @State private var showLocalLLMInstallInfo = false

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
            Section {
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
            } header: {
                Text("Clipboard Panel Shortcut")
            } footer: {
                Text("Press Record and type a shortcut like Cmd+Shift+V to open the clipboard panel.")
            }

            Section {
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
            } header: {
                Text("Google Search Shortcut")
            } footer: {
                Text("Opens Google Chrome and searches the selected text. Accessibility permission is required.")
            }

            Section {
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
            } header: {
                Text("Translation Shortcut")
            } footer: {
                Text("Shows a translation popup for the selected text. Accessibility permission is required.")
            }

            Section {
                ForEach(CloudTranslationProvider.allCases, id: \.self) { provider in
                    cloudProviderRow(provider)
                }
            } header: {
                Text("Translation Engine")
            } footer: {
                Text(cloudEngineStatusText)
            }

            Section {
                Toggle("Start local model only when needed", isOn: $settings.localLLMAutoStartEnabled)

                HStack(spacing: 10) {
                    TextField(
                        "Base URL",
                        text: $settings.localLLMBaseURL,
                        prompt: Text("OpenAI-compatible base URL (auto if empty)")
                    )
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()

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
                        TextField(
                            "Model folder",
                            text: $settings.localLLMModelPath,
                            prompt: Text("Choose a model folder (required for local translation)")
                        )
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()

                        Button("Choose...") {
                            chooseLocalLLMModelFolder()
                        }

                        Button("Demo") {
                            settings.localLLMModelPath = AppSettings.demoLocalLLMModelPath
                            settings.localLLMModelBookmarkData = nil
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
            } header: {
                HStack(spacing: 6) {
                    Text("Local LLM")

                    Button {
                        showLocalLLMInstallInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("How to install and run the local LLM")
                    .popover(isPresented: $showLocalLLMInstallInfo, arrowEdge: .bottom) {
                        localLLMInstallInfo
                    }
                }
            } footer: {
                Text("Used only when no cloud provider above is active.")
            }

            Section {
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
            } header: {
                Text("Quick Panel Keys")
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
                    TextField(
                        "Bundle ID",
                        text: $newExcludedBundleID,
                        prompt: Text("bundle id (e.g. com.apple.Terminal)")
                    )
                    .labelsHidden()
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

    @ViewBuilder
    private func cloudProviderRow(_ provider: CloudTranslationProvider) -> some View {
        let isActive = settings.activeCloudProvider == provider
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(provider.displayName)
                    .fontWeight(.medium)

                if isActive {
                    Text("Active")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                Button(isActive ? "使用中" : "使用") {
                    settings.activeCloudProvider = isActive ? nil : provider
                }
                .disabled(!isActive && !settings.hasAPIKey(for: provider))
            }

            HStack(spacing: 8) {
                Text("API Key")
                    .frame(width: 56, alignment: .leading)
                SecureField(
                    "API key",
                    text: apiKeyBinding(provider),
                    prompt: Text(provider.apiKeyHint)
                )
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
            }

            HStack(spacing: 8) {
                Text("Model")
                    .frame(width: 56, alignment: .leading)
                TextField(
                    "Model",
                    text: modelBinding(provider),
                    prompt: Text(provider.defaultModel)
                )
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
            }
        }
        .padding(8)
        .background(
            isActive ? Color.accentColor.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private var cloudEngineStatusText: String {
        if let active = settings.effectiveCloudProvider {
            return "Active: \(active.displayName). The local LLM is used only when no provider is active."
        }
        if let selected = settings.activeCloudProvider, !settings.hasAPIKey(for: selected) {
            return "\(selected.displayName) is selected but has no API key — using the local LLM."
        }
        return "No cloud provider active — using the local LLM."
    }

    private func apiKeyBinding(_ provider: CloudTranslationProvider) -> Binding<String> {
        Binding(
            get: { settings.cloudTranslationAPIKeys[provider] ?? "" },
            set: { settings.cloudTranslationAPIKeys[provider] = $0 }
        )
    }

    private func modelBinding(_ provider: CloudTranslationProvider) -> Binding<String> {
        Binding(
            get: { settings.cloudTranslationModels[provider] ?? "" },
            set: { settings.cloudTranslationModels[provider] = $0 }
        )
    }

    private var localLLMInstallInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Local LLM setup")
                .font(.headline)

            Text("The local translator runs an OpenAI-compatible server on your Mac (Apple Silicon recommended). It is used whenever no cloud provider above is active.")

            Text("Option A — Bundled MLX runtime")
                .fontWeight(.semibold)
            Text("1. Download an MLX-format model folder (e.g. an MLX 4-bit translation model from Hugging Face).\n2. Click \"Choose...\" and select that model folder.\n3. The app starts its managed server on 127.0.0.1:11435 automatically when you translate.")

            Text("Option B — Your own local server")
                .fontWeight(.semibold)
            Text("Run an OpenAI-compatible server such as LM Studio (port 1234) or Ollama (port 11434). Leave the base URL empty to auto-detect, or set it explicitly.")

            Text("Notes")
                .fontWeight(.semibold)
            Text("First load can take 30–90 seconds while the model loads into memory. The model unloads after the idle timeout to free memory.")
        }
        .font(.caption)
        .padding(16)
        .frame(width: 360, alignment: .leading)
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
