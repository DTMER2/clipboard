import AppKit
import Carbon.HIToolbox
import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    let onClearHistory: () -> Void
    let onShowWelcomeGuide: () -> Void
    var isEmbedded = false
    var onModalPresentationChanged: (Bool) -> Void = { _ in }

    @State private var newExcludedBundleID = ""
    @State private var hotkeyMonitor: Any?
    @State private var confirmationKeyMonitor: Any?
    @State private var excludedAppsMessage: String?
    @State private var recordingTarget: RecordingTarget?
    @State private var showClearHistoryConfirmation = false
    @State private var showLocalLLMInstallInfo = false
    private enum ColorTarget { case accent, notchGlow }
    @State private var colorTarget: ColorTarget?

    private enum RecordingTarget: Equatable {
        case globalHotkey
        case googleSearchHotkey
        case lookupHotkey
        case panelMoveUp
        case panelMoveDown
        case panelConfirmCopy
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var category: Category = .general
    @State private var selectedProvider: CloudTranslationProvider = .openAI
    @State private var configureCloud = false

    private enum Category: String, CaseIterable {
        case general = "General", shortcuts = "Shortcuts", translation = "Translation", privacy = "Privacy"

        var symbol: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .shortcuts: "keyboard"
            case .translation: "character.bubble"
            case .privacy: "hand.raised"
            }
        }
    }

    var body: some View {
        ZStack {
            if showClearHistoryConfirmation {
                clearHistoryConfirmation.transition(.opacity)
            } else {
                settingsContent.transition(.opacity)
            }
        }
        .font(.system(size: 12))
        .environment(\.locale, settings.interfaceLanguage.locale)
        .tint(Color(nsColor: settings.accentColor))
        .accentColor(Color(nsColor: settings.accentColor))
        .controlSize(.small)
        .animation(.easeInOut(duration: reduceMotion ? 0.1 : 0.18), value: category)
        .animation(.easeInOut(duration: 0.16), value: showClearHistoryConfirmation)
        .frame(width: isEmbedded ? nil : 640, height: isEmbedded ? nil : 520)
        .onAppear {
            selectedProvider = settings.activeCloudProvider ?? .openAI
            configureCloud = settings.activeCloudProvider != nil
        }
        .onDisappear {
            if colorTarget != nil { NSColorPanel.shared.close() }
            stopRecordingInput()
            removeConfirmationKeyMonitor()
            if showLocalLLMInstallInfo { onModalPresentationChanged(false) }
        }
        .onChange(of: showLocalLLMInstallInfo) { _, isPresented in
            onModalPresentationChanged(isPresented)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSColorPanel.colorDidChangeNotification)) { notification in
            guard let colorTarget, let panel = notification.object as? NSColorPanel,
                  let rgb = panel.color.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "%02X%02X%02X",
                Int((min(1, max(0, rgb.redComponent)) * 255).rounded()),
                Int((min(1, max(0, rgb.greenComponent)) * 255).rounded()),
                Int((min(1, max(0, rgb.blueComponent)) * 255).rounded()))
            switch colorTarget {
            case .accent: settings.accentColorHex = hex
            case .notchGlow: settings.notchGlowColorHex = hex
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if notification.object is NSColorPanel, colorTarget != nil {
                colorTarget = nil
                onModalPresentationChanged(false)
            }
        }
        .onChange(of: showClearHistoryConfirmation) { _, isPresented in
            removeConfirmationKeyMonitor()
            if isPresented {
                confirmationKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.window?.isKeyWindow == true,
                          event.keyCode == UInt16(kVK_Escape) else { return event }
                    showClearHistoryConfirmation = false
                    return nil
                }
            }
        }
    }

    private func removeConfirmationKeyMonitor() {
        if let confirmationKeyMonitor {
            NSEvent.removeMonitor(confirmationKeyMonitor)
            self.confirmationKeyMonitor = nil
        }
    }

    private var settingsContent: some View {
        VStack(spacing: 16) {
            HStack(spacing: 4) {
                ForEach(Category.allCases, id: \.self) { item in
                    Button {
                        stopRecordingInput()
                        showLocalLLMInstallInfo = false
                        category = item
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 16))
                            Text(LocalizedStringKey(item.rawValue)).font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                        .background(.primary.opacity(category == item ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary.opacity(category == item ? 1 : 0.65))
                    .accessibilityAddTraits(category == item ? .isSelected : [])
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch category {
                    case .general: generalSettings
                    case .shortcuts: shortcutSettings
                    case .translation: translationSettings
                    case .privacy: privacySettings
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(category)
            .transition(.opacity)
        }
        .padding(QuickPanelAppearance.contentPadding)
    }

    private var clearHistoryConfirmation: some View {
        VStack(spacing: 18) {
            Image(systemName: "trash")
                .font(.system(size: 28, weight: .light))
                .frame(width: 64, height: 64)
                .background(.primary.opacity(0.07), in: Circle())
            Text("Clear all clipboard history?")
                .font(.system(size: 20, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            detail("All saved items, including pinned items, will be deleted. This cannot be undone.")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            HStack(spacing: 12) {
                Button("Cancel", role: .cancel) { showClearHistoryConfirmation = false }
                    .keyboardShortcut(.cancelAction)
                Button("Clear History", role: .destructive) {
                    showClearHistoryConfirmation = false
                    onClearHistory()
                }
            }
            .controlSize(.regular)
            .padding(.top, 8)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand { showClearHistoryConfirmation = false }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 12, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func detail(_ text: String) -> some View {
        Text(LocalizedStringKey(text))
            .font(.system(size: 11))
            .foregroundStyle(.primary.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var generalSettings: some View {
        VStack(spacing: 16) {
            group("Language") {
                Picker("Interface language", selection: $settings.interfaceLanguage) {
                    Text("Follow System").tag(AppInterfaceLanguage.system)
                    Text(verbatim: "日本語").tag(AppInterfaceLanguage.japanese)
                    Text(verbatim: "English").tag(AppInterfaceLanguage.english)
                }
                .pickerStyle(.menu)
            }
            group("Appearance") {
                colorButton("Accent color", target: .accent, color: settings.accentColor)
                Button("Reset to Default") { settings.accentColorHex = "" }
                    .disabled(settings.accentColorHex.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            group("Notch") {
                colorButton("Glow color", target: .notchGlow, color: settings.notchGlowColor)
                Button("Reset to Default") { settings.notchGlowColorHex = "" }
                    .disabled(settings.notchGlowColorHex.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Divider().opacity(0.5)
                HStack {
                    Text("Hover delay")
                    Spacer()
                    Text("\(settings.notchHoverDelay, specifier: "%.2f") seconds").monospacedDigit()
                }
                Slider(value: $settings.notchHoverDelay, in: 0.25...3, step: 0.25) { Text("Hover delay") }
                    .labelsHidden()
                detail("Wait at the top center to open the shelf. Works on Macs without a notch too.")
            }
            group("Clipboard") {
                Picker("Capture speed", selection: $settings.pollIntervalMs) {
                    Text("Fast").tag(300)
                    Text("Balanced").tag(500)
                    Text("Low Power").tag(1000)
                }
                .pickerStyle(.segmented)
                Divider().opacity(0.5)
                switchRow("Preserve text formatting", isOn: $settings.preserveTextFormatting)
            }
            group("MacClipboard") {
                HStack {
                    Label("Welcome guide", systemImage: "sparkles")
                    Spacer()
                    Button("Open", action: onShowWelcomeGuide)
                        .buttonStyle(.bordered)
                }
                Divider().opacity(0.5)
                HStack {
                    Label("Open-source licenses", systemImage: "doc.text")
                    Spacer()
                    Button("Open") {
                        if let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Divider().opacity(0.5)
                HStack {
                    detail("Quit to stop clipboard capture.")
                    Spacer()
                    Button("Quit MacClipboard", systemImage: "power") { NSApp.terminate(nil) }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func colorButton(_ title: LocalizedStringKey, target: ColorTarget, color: NSColor) -> some View {
        Button {
            let panel = NSColorPanel.shared
            colorTarget = nil
            panel.color = color
            panel.showsAlpha = false
            panel.isContinuous = true
            colorTarget = target
            onModalPresentationChanged(true)
            panel.makeKeyAndOrderFront(nil)
        } label: {
            HStack {
                Text(title)
                Spacer()
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: color))
                    .frame(width: 36, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.2)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var shortcutSettings: some View {
        VStack(spacing: 16) {
            group("Global shortcuts") {
                globalShortcutRow("Clipboard", configuration: $settings.hotkeyConfiguration,
                                  defaultValue: AppSettings.defaultHotkeyConfiguration,
                                  target: .globalHotkey)
                globalShortcutRow("Google Search", configuration: $settings.googleSearchHotkeyConfiguration,
                                  defaultValue: AppSettings.defaultGoogleSearchHotkeyConfiguration,
                                  target: .googleSearchHotkey)
                globalShortcutRow("Translation", configuration: $settings.lookupHotkeyConfiguration,
                                  defaultValue: AppSettings.defaultLookupHotkeyConfiguration,
                                  target: .lookupHotkey)
#if APP_STORE
                detail("Search and translation shortcuts use copied text. To use selected text, choose MacClipboard from the Services menu. Escape cancels shortcut recording.")
#else
                detail("Record a key combination. Escape cancels. Search and translation require Accessibility access.")
#endif
            }
            group("Inside the panel") {
                keyBindingRow(title: "Move Up", value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.moveUp), target: .panelMoveUp)
                keyBindingRow(title: "Move Down", value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.moveDown), target: .panelMoveDown)
                keyBindingRow(title: "Copy Selected", value: quickPanelShortcutDescription(settings.quickPanelKeyBindings.confirmCopy), target: .panelConfirmCopy)
                Button("Reset to Arrows + Enter") {
                    settings.quickPanelKeyBindings = QuickPanelKeyBindings()
                    stopRecordingInput()
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var translationSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Configure", selection: $configureCloud) {
                Text("Local Model").tag(false)
                Text("Cloud Provider").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if configureCloud {
                group("Cloud translation") {
                    Picker("Provider", selection: $selectedProvider) {
                        ForEach(CloudTranslationProvider.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    cloudProviderRow(selectedProvider)
                }
                detail(cloudEngineStatusText)
            } else {
                group("Local model") {
                    HStack {
                        Text(settings.localLLMModelPath.isEmpty ? AppLocalization.text("No model selected") : URL(fileURLWithPath: settings.localLLMModelPath).lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(settings.localLLMModelPath)
                        Spacer()
                        Button("Choose…", action: chooseLocalLLMModelFolder)
                    }
                    switchRow("Start only when needed", isOn: $settings.localLLMAutoStartEnabled)
                    HStack {
                        Text("Unload after idle")
                        Spacer()
                        Picker("Unload after idle", selection: $settings.localLLMIdleTimeoutSeconds) {
                            Text("1 minute").tag(60)
                            Text("3 minutes").tag(180)
                            Text("5 minutes").tag(300)
                            Text("10 minutes").tag(600)
                            Text("15 minutes").tag(900)
                        }
                        .labelsHidden()
                    }
                    HStack {
                        if settings.activeCloudProvider != nil {
                            Button("Use Local Model") { settings.activeCloudProvider = nil }
                        }
                        Spacer()
                        Button("Setup Help") { showLocalLLMInstallInfo = true }
                            .popover(isPresented: $showLocalLLMInstallInfo, arrowEdge: .bottom) { localLLMInstallInfo }
                    }
                }
                group("Advanced") {
                    DisclosureGroup("Custom local server") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                TextField("Base URL", text: $settings.localLLMBaseURL, prompt: Text("Automatic"))
                                    .textFieldStyle(.roundedBorder)
                                Button("Reset") { settings.localLLMBaseURL = "" }
                            }
                            detail("Leave empty to find a local server automatically, or enter an OpenAI-compatible URL.")
                        }
                        .padding(.top, 8)
                    }
                }
                detail(cloudEngineStatusText)
            }
        }
    }

    private var privacySettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            group("Privacy policy") {
                detail("Search sends text to Google. Cloud translation sends text to the provider you choose. In-app local models process text on this Mac.")
                HStack {
                    Text("CoreMedica")
                    Spacer()
                    Link("Open", destination: URL(string: "https://macclipboard.coremedica.jp/privacy/")!)
                        .buttonStyle(.bordered)
                }
            }
            group("Excluded apps") {
                HStack {
                    detail("Skip clipboard capture from these apps.")
                    Spacer()
                    Button("Add App…", action: chooseExcludedApp)
                }
                if settings.excludedBundleIDs.isEmpty {
                    detail("No apps excluded.")
                } else {
                    ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                        HStack {
                            Text(bundleID).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button {
                                settings.setExcluded(bundleID: bundleID, enabled: false)
                            } label: {
                                Image(systemName: "minus.circle").font(.system(size: 15))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(bundleID)")
                        }
                    }
                }
                DisclosureGroup("Add by Bundle ID") {
                    HStack {
                        TextField("com.apple.Terminal", text: $newExcludedBundleID)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Bundle ID")
                        Button("Add") {
                            let id = newExcludedBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !id.isEmpty else { return }
                            settings.setExcluded(bundleID: id, enabled: true)
                            excludedAppsMessage = AppLocalization.text("Added \(id)")
                            newExcludedBundleID = ""
                        }
                        .disabled(newExcludedBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 8)
                }
                if let excludedAppsMessage { detail(excludedAppsMessage) }
            }
            group("Saved history") {
                detail("History stays on this Mac. Keeps up to 100 unpinned items; pinned items stay until removed.")
                Divider().opacity(0.5)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Clear all history")
                        detail("Includes pinned items.")
                    }
                    Spacer()
                    Button("Clear History…", role: .destructive) { showClearHistoryConfirmation = true }
                }
            }
        }
    }

    private func globalShortcutRow(_ title: String, configuration: Binding<HotkeyConfiguration?>,
                                   defaultValue: HotkeyConfiguration, target: RecordingTarget) -> some View {
        HStack(spacing: 8) {
            keyBindingRow(title: title, value: shortcutDescription(configuration.wrappedValue, emptyText: "Not set"), target: target)
            Menu {
                Button("Reset to Default") {
                    configuration.wrappedValue = defaultValue
                    stopRecordingInput()
                }
                Button("Clear Shortcut") {
                    configuration.wrappedValue = nil
                    stopRecordingInput()
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text("Shortcut options") + Text(" — ") + Text(LocalizedStringKey(title)))
        }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(LocalizedStringKey(title))
            Spacer()
            Toggle(LocalizedStringKey(title), isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func keyBindingRow(title: String, value: String, target: RecordingTarget) -> some View {
        HStack(spacing: 8) {
            Text(LocalizedStringKey(title)).frame(width: 94, alignment: .leading)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
                .background(.primary.opacity(0.06), in: Capsule())
            Button(recordButtonTitle(for: target)) { toggleRecording(target) }
                .accessibilityLabel(Text(LocalizedStringKey(recordingTarget == target ? "Cancel recording" : "Record")) + Text(" — ") + Text(LocalizedStringKey(title)))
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
        recordingTarget == target ? AppLocalization.text("Press keys...") : AppLocalization.text("Record")
    }

    private func chooseExcludedApp() {
        onModalPresentationChanged(true)
        defer { onModalPresentationChanged(false) }
        let panel = NSOpenPanel()
        panel.title = AppLocalization.text("Select App to Exclude")
        panel.prompt = AppLocalization.text("Add Exclusion")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK, let appURL = panel.url else {
            return
        }

        guard let bundle = Bundle(url: appURL), let bundleID = bundle.bundleIdentifier else {
            excludedAppsMessage = AppLocalization.text("Bundle ID was not found for selected app.")
            return
        }

        settings.setExcluded(bundleID: bundleID, enabled: true)
        excludedAppsMessage = AppLocalization.text("Added \(bundleID)")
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

                Button(LocalizedStringKey(isActive ? "Use Local Instead" : "Use Provider")) {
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
    }

    private var cloudEngineStatusText: String {
        if let active = settings.effectiveCloudProvider {
            return AppLocalization.text("Using \(active.displayName). Selected text is sent to this provider for translation.")
        }
        if let selected = settings.activeCloudProvider, !settings.hasAPIKey(for: selected) {
            return AppLocalization.text("\(selected.displayName) is selected but has no API key — using the local LLM.")
        }
        return AppLocalization.text("Using the local model. Translation runs on this Mac.")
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

#if APP_STORE
            Text("When no cloud provider is active, translation uses a running server or the selected MLX model on this Mac. In-app models require Apple silicon.")
            Text("In-app MLX model")
                .fontWeight(.semibold)
            Text("Select a downloaded model folder supported by MLX Swift using Choose. Enable on-demand loading to run it in the app. Python is not required. The model is released after the idle timeout.")
#else
            Text("The local translator runs an OpenAI-compatible server on your Mac (Apple Silicon recommended). It is used whenever no cloud provider above is active.")

            Text("Option A — Bundled MLX runtime")
                .fontWeight(.semibold)
            Text("1. Download an MLX-format model folder (e.g. an MLX 4-bit translation model from Hugging Face).\n2. Click \"Choose...\" and select that model folder.\n3. The app starts its managed server on 127.0.0.1:11435 automatically when you translate.")
#endif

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
        .environment(\.locale, settings.interfaceLanguage.locale)
        .tint(Color(nsColor: settings.accentColor))
    }

    private func chooseLocalLLMModelFolder() {
        onModalPresentationChanged(true)
        defer { onModalPresentationChanged(false) }
        let panel = NSOpenPanel()
        panel.title = AppLocalization.text("Select Local LLM Model Folder")
        panel.prompt = AppLocalization.text("Use Model")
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
            return AppLocalization.string(emptyText)
        }

        var components: [String] = []
        if hotkey.carbonModifiers & UInt32(controlKey) != 0 { components.append("⌃") }
        if hotkey.carbonModifiers & UInt32(optionKey) != 0 { components.append("⌥") }
        if hotkey.carbonModifiers & UInt32(shiftKey) != 0 { components.append("⇧") }
        if hotkey.carbonModifiers & UInt32(cmdKey) != 0 { components.append("⌘") }
        components.append(keyName(for: hotkey.keyCode))

        return components.joined()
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
        case 36: return "↩"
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
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            return "KeyCode(\(keyCode))"
        }
    }
}
