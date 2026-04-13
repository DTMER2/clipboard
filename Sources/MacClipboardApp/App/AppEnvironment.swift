import AppKit
import ClipboardCore
import Combine
import Foundation
import SwiftData

@MainActor
final class AppEnvironment: ObservableObject {
    @Published var lastErrorMessage: String?

    let settings: AppSettings
    let modelContainer: ModelContainer
    let repository: ClipboardRepository
    let listViewModel: ClipboardListViewModel
    let quickPanelViewModel: QuickPanelViewModel

    private let captureService: ClipboardCaptureService
    private let localCopyService: InProcessCopyService
    private let shortcutManager: GlobalShortcutManager
    private let lookupShortcutManager: GlobalShortcutManager
    private let selectedTextReader: SelectedTextReader
    private var quickPanelController: QuickPanelWindowController?
    private var selectionLookupController: SelectionLookupWindowController?
    private var widgetCopyObserver: NSObjectProtocol?
    private var copiedFeedbackPanel: NSPanel?
    private var copiedFeedbackLabel: NSTextField?
    private var copiedFeedbackIconView: NSImageView?
    private var copiedFeedbackHideTask: Task<Void, Never>?
    private var widgetPendingPollCancellable: AnyCancellable?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        self.settings = .shared

        do {
            self.modelContainer = try ModelContainerFactory.makePersistentContainer()
        } catch {
            fatalError("Failed to create persistent model container: \(error.localizedDescription)")
        }

        let context = ModelContext(modelContainer)
        self.repository = ClipboardRepository(
            context: context,
            snapshotStore: WidgetSnapshotStore(),
            maxHistoryItems: AppConstants.maxHistoryItems
        )

        self.localCopyService = InProcessCopyService(repository: repository)
        self.listViewModel = ClipboardListViewModel(repository: repository, copyService: localCopyService)
        self.quickPanelViewModel = QuickPanelViewModel(repository: repository, copyService: localCopyService)

        let reader = PasteboardReader(binaryStore: FileBackedBinaryStore())
        self.captureService = ClipboardCaptureService(
            repository: repository,
            reader: reader,
            settings: settings
        )

        self.shortcutManager = GlobalShortcutManager(identifier: 1)
        self.lookupShortcutManager = GlobalShortcutManager(identifier: 2)
        self.selectedTextReader = SelectedTextReader()

        shortcutManager.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                self?.presentQuickPanel()
            }
        }

        lookupShortcutManager.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                self?.presentSelectionLookup()
            }
        }

        settings.$hotkeyConfiguration
            .sink { [weak self] configuration in
                self?.applyHotkey(configuration)
            }
            .store(in: &cancellables)

        settings.$lookupHotkeyConfiguration
            .sink { [weak self] configuration in
                self?.applyLookupHotkey(configuration)
            }
            .store(in: &cancellables)

        widgetCopyObserver = DistributedNotificationCenter.default().addObserver(
            forName: WidgetCopyBridge.notificationName,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let id = WidgetCopyBridge.extractItemID(from: note.userInfo) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                WidgetCopyBridge.clearPendingCopyRequest(itemID: id)
                self.handleWidgetCopyRequest(itemID: id)
            }
        }

        start()
    }

    func start() {
        captureService.startMonitoring()
        listViewModel.startRefreshing()
        listViewModel.refresh()
        quickPanelViewModel.reload()
        applyHotkey(settings.hotkeyConfiguration)
        applyLookupHotkey(settings.lookupHotkeyConfiguration)
        drainPendingWidgetCopyRequest()
        widgetPendingPollCancellable = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.drainPendingWidgetCopyRequest()
                }
            }
    }

    func presentQuickPanel() {
        if quickPanelController == nil {
            quickPanelController = QuickPanelWindowController(viewModel: quickPanelViewModel, settings: settings)
        }
        quickPanelViewModel.reload()
        quickPanelController?.show()
    }

    func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        _ = NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    func hideQuickPanel() {
        quickPanelController?.hide()
    }

    func presentSelectionLookup() {
        do {
            let context = try selectedTextReader.readCurrentSelection()
            if selectionLookupController == nil {
                selectionLookupController = SelectionLookupWindowController()
            }
            selectionLookupController?.show(for: context)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
            showLookupFailureOverlay(for: error)
        }
    }

    func clearClipboardHistory() {
        do {
            try repository.clearAll()
            listViewModel.refresh()
            quickPanelViewModel.reload()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard let itemID = WidgetCopyBridge.extractItemID(from: url) else {
            return
        }
        WidgetCopyBridge.clearPendingCopyRequest(itemID: itemID)
        handleWidgetCopyRequest(itemID: itemID)
    }

    private func applyHotkey(_ configuration: HotkeyConfiguration?) {
        do {
            try shortcutManager.register(configuration: configuration)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func applyLookupHotkey(_ configuration: HotkeyConfiguration?) {
        do {
            try lookupShortcutManager.register(configuration: configuration)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func handleWidgetCopyRequest(itemID: UUID) {
        Task {
            do {
                try await localCopyService.copyItem(id: itemID)
                WidgetCopyBridge.clearPendingCopyRequest(itemID: itemID)
                lastErrorMessage = nil
                showCopiedOverlay()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func drainPendingWidgetCopyRequest() {
        guard let pendingItemID = WidgetCopyBridge.consumePendingCopyRequest() else {
            return
        }
        handleWidgetCopyRequest(itemID: pendingItemID)
    }

    private func showCopiedOverlay() {
        showStatusOverlay(
            message: "Copied!",
            symbolName: "checkmark.circle.fill",
            tintColor: .systemGreen
        )
    }

    private func showLookupFailureOverlay(for error: Error) {
        let message: String
        switch error {
        case SelectedTextLookupError.accessibilityPermissionRequired:
            message = "Enable Accessibility for MacClipboard."
        case SelectedTextLookupError.emptySelection:
            message = "No text is selected."
        default:
            message = "Unable to read selected text."
        }

        showStatusOverlay(
            message: message,
            symbolName: "exclamationmark.circle.fill",
            tintColor: .systemOrange
        )
    }

    private func showStatusOverlay(message: String, symbolName: String, tintColor: NSColor) {
        let panel = copiedFeedbackPanel ?? buildCopiedFeedbackPanel()
        copiedFeedbackPanel = panel

        copiedFeedbackLabel?.stringValue = message
        copiedFeedbackIconView?.contentTintColor = tintColor
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        copiedFeedbackIconView?.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: message
        )?.withSymbolConfiguration(symbolConfig)

        if let screenFrame = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame {
            let size = panel.frame.size
            let x = screenFrame.midX - (size.width / 2)
            let y = screenFrame.maxY - size.height - 18
            panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: false)
        }

        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1.0
        }

        copiedFeedbackHideTask?.cancel()
        copiedFeedbackHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let panel = self?.copiedFeedbackPanel else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    panel.animator().alphaValue = 0.0
                } completionHandler: {
                    Task { @MainActor in
                        panel.orderOut(nil)
                    }
                }
            }
        }
    }

    private func buildCopiedFeedbackPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let effectView = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        effectView.material = .hudWindow
        effectView.blendingMode = .withinWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = .systemGreen
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Copied")?
            .withSymbolConfiguration(symbolConfig)
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        let label = NSTextField(labelWithString: "Copied!")
        label.textColor = .labelColor
        label.alignment = .center
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effectView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effectView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18)
        ])

        let host = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        host.addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            effectView.topAnchor.constraint(equalTo: host.topAnchor),
            effectView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])

        panel.contentView = host
        copiedFeedbackLabel = label
        copiedFeedbackIconView = iconView
        return panel
    }
}
