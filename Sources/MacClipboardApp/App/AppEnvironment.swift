import AppKit
import ClipboardCore
import Combine
import Foundation
import SwiftData

private enum GoogleSearchOpeningError: LocalizedError {
    case chromeUnavailable
    case invalidSearchURL

    var errorDescription: String? {
        switch self {
        case .chromeUnavailable:
            return "Google Chrome could not be found."
        case .invalidSearchURL:
            return "The Google search URL could not be created."
        }
    }
}

private enum GoogleSearchOpener {
    static func makeSearchURL(query: String) -> URL? {
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url
    }

    static func openInChrome(_ url: URL) throws {
        guard let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            throw GoogleSearchOpeningError.chromeUnavailable
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(
            [url],
            withApplicationAt: chromeURL,
            configuration: configuration
        )
    }
}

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
    private let googleSearchShortcutManager: GlobalShortcutManager
    private let selectedTextReader: SelectedTextReader
    private lazy var notchAirDropController = NotchAirDropController()
    private var quickPanelController: QuickPanelWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var welcomeGuideWindowController: WelcomeGuideWindowController?
    private var selectionLookupController: SelectionLookupWindowController?
    private var widgetCopyObserver: NSObjectProtocol?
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
        self.googleSearchShortcutManager = GlobalShortcutManager(identifier: 3)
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

        googleSearchShortcutManager.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                self?.openGoogleSearchForSelection()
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

        settings.$googleSearchHotkeyConfiguration
            .sink { [weak self] configuration in
                self?.applyGoogleSearchHotkey(configuration)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.drainPendingWidgetCopyRequest()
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
        // View models populate lazily when their UI becomes visible (see
        // ClipboardListViewModel.setActive / QuickPanelViewModel.prepareForPresentation),
        // so we avoid materialising the full history at launch while nothing is shown.
        applyHotkey(settings.hotkeyConfiguration)
        applyLookupHotkey(settings.lookupHotkeyConfiguration)
        applyGoogleSearchHotkey(settings.googleSearchHotkeyConfiguration)
        notchAirDropController.start()
        drainPendingWidgetCopyRequest()

        presentWelcomeGuideIfNeeded()
    }

    func presentQuickPanel() {
        if quickPanelController == nil {
            let controller = QuickPanelWindowController(viewModel: quickPanelViewModel, settings: settings)
            controller.onVisibilityChanged = { [weak self] isVisible in
                self?.notchAirDropController.setInAppDragReceptive(isVisible)
            }
            quickPanelController = controller
        }
        quickPanelViewModel.prepareForPresentation()
        quickPanelController?.show()
    }

    func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                settings: settings,
                onClearHistory: clearClipboardHistory,
                onShowWelcomeGuide: presentWelcomeGuide
            )
        }
        settingsWindowController?.show()
    }

    func presentWelcomeGuide() {
        if welcomeGuideWindowController == nil {
            welcomeGuideWindowController = WelcomeGuideWindowController(
                onOpenQuickPanel: { [weak self] in
                    self?.presentQuickPanel()
                },
                onOpenSettings: { [weak self] in
                    self?.openSettings()
                }
            )
        }
        welcomeGuideWindowController?.show()
    }

    func hideQuickPanel() {
        quickPanelController?.hide()
    }

    func presentSelectionLookup() {
        do {
            let context = try selectedTextReader.readCurrentSelection(promptForAccessibility: false)
            if selectionLookupController == nil {
                selectionLookupController = SelectionLookupWindowController(
                    settings: settings,
                    onOpenSettings: { [weak self] in
                        self?.openSettings()
                    }
                )
            }
            selectionLookupController?.show(for: context)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func openGoogleSearchForSelection() {
        do {
            let context = try selectedTextReader.readCurrentSelection(promptForAccessibility: true)
            guard let searchURL = GoogleSearchOpener.makeSearchURL(query: context.text) else {
                throw GoogleSearchOpeningError.invalidSearchURL
            }

            try GoogleSearchOpener.openInChrome(searchURL)

            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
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

    private func applyGoogleSearchHotkey(_ configuration: HotkeyConfiguration?) {
        do {
            try googleSearchShortcutManager.register(configuration: configuration)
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

    private func presentWelcomeGuideIfNeeded() {
        guard settings.shouldShowWelcomeGuideOnLaunch else {
            return
        }
        settings.markWelcomeGuideSeen()
        presentWelcomeGuide()
    }
}
