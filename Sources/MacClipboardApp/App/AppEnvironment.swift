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
            return AppLocalization.text("Google Chrome could not be found.")
        case .invalidSearchURL:
            return AppLocalization.text("The Google search URL could not be created.")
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
    let quickPanelViewModel: QuickPanelViewModel

    private let captureService: ClipboardCaptureService
    private let localCopyService: InProcessCopyService
    private let shortcutManager: GlobalShortcutManager
    private let lookupShortcutManager: GlobalShortcutManager
    private let googleSearchShortcutManager: GlobalShortcutManager
    private let selectedTextReader: SelectedTextReader
#if APP_STORE
    private let selectionServicesProvider = SelectionServicesProvider()
#endif
    private lazy var notchAirDropController = NotchAirDropController()
    private var quickPanelController: QuickPanelWindowController?
    private var welcomeGuideWindowController: WelcomeGuideWindowController?
    private var selectionLookupController: SelectionLookupWindowController?
    private var widgetCopyObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var hasStarted = false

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
            .dropFirst()
            .sink { [weak self] configuration in
                self?.applyHotkey(configuration)
            }
            .store(in: &cancellables)

        settings.$lookupHotkeyConfiguration
            .dropFirst()
            .sink { [weak self] configuration in
                self?.applyLookupHotkey(configuration)
            }
            .store(in: &cancellables)

        settings.$googleSearchHotkeyConfiguration
            .dropFirst()
            .sink { [weak self] configuration in
                self?.applyGoogleSearchHotkey(configuration)
            }
            .store(in: &cancellables)

#if arch(arm64) && canImport(MLXLLM)
        Publishers.MergeMany([
            settings.$localLLMModelPath.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$localLLMModelBookmarkData.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$localLLMBaseURL.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$localLLMAutoStartEnabled.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$localLLMIdleTimeoutSeconds.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$activeCloudProvider.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$cloudTranslationAPIKeys.dropFirst().map { _ in () }.eraseToAnyPublisher()
        ])
        .sink { NativeMLXTranslationRuntime.shared.releaseWhenIdle() }
        .store(in: &cancellables)
#endif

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
            guard let rawID = note.object as? String, let id = UUID(uuidString: rawID) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                WidgetCopyBridge.clearPendingCopyRequest(itemID: id)
                self.handleWidgetCopyRequest(itemID: id)
            }
        }

    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
#if APP_STORE
        selectionServicesProvider.onTranslate = { [weak self] context in
            self?.presentSelectionLookup(context: context)
        }
        selectionServicesProvider.onSearch = { [weak self] context in
            self?.openGoogleSearchForSelection(context: context)
        }
        NSApp.servicesProvider = selectionServicesProvider
#endif
        captureService.startMonitoring()
        // The view model populates lazily when the panel becomes visible (see
        // QuickPanelViewModel.prepareForPresentation),
        // so we avoid materialising the full history at launch while nothing is shown.
        applyHotkey(settings.hotkeyConfiguration)
        applyLookupHotkey(settings.lookupHotkeyConfiguration)
        applyGoogleSearchHotkey(settings.googleSearchHotkeyConfiguration)
        notchAirDropController.start()
        drainPendingWidgetCopyRequest()
    }

    func presentInitialInterface() {
        if settings.shouldShowWelcomeGuideOnLaunch {
            presentWelcomeGuide()
            if welcomeGuideWindowController?.window?.isVisible == true {
                settings.markWelcomeGuideSeen()
            }
        } else {
            welcomeGuideWindowController?.close()
            presentQuickPanel()
        }
    }

    func presentQuickPanel() {
        prepareQuickPanelController()
        quickPanelViewModel.prepareForPresentation()
        quickPanelController?.show()
    }

    private func prepareQuickPanelController() {
        if quickPanelController == nil {
            let controller = QuickPanelWindowController(
                viewModel: quickPanelViewModel,
                settings: settings,
                onClearHistory: { [weak self] in self?.clearClipboardHistory() },
                onShowWelcomeGuide: { [weak self] in self?.presentWelcomeGuide() }
            )
            controller.onVisibilityChanged = { [weak self] isVisible in
                self?.notchAirDropController.setInAppDragReceptive(isVisible)
            }
            quickPanelController = controller
        }
    }

    func openSettings() {
        prepareQuickPanelController()
        quickPanelController?.showSettings()
    }

    func presentWelcomeGuide() {
        quickPanelController?.hide(restoringPreviousApplication: false)
        if welcomeGuideWindowController == nil {
            welcomeGuideWindowController = WelcomeGuideWindowController(
                onOpenQuickPanel: { [weak self] in
                    self?.presentQuickPanel()
                },
                onOpenSettings: { [weak self] in
                    self?.openSettings()
                },
                onClose: { [weak self] in
                    self?.settings.markWelcomeGuideSeen()
                }
            )
        }
        welcomeGuideWindowController?.show()
    }

    func hideQuickPanel() {
        quickPanelController?.hide()
    }

    func presentSelectionLookup(context suppliedContext: SelectedTextContext? = nil) {
        do {
            let context = try suppliedContext ?? selectedTextReader.readCurrentSelection(promptForAccessibility: false)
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

    func openGoogleSearchForSelection(context suppliedContext: SelectedTextContext? = nil) {
        do {
            let context = try suppliedContext ?? selectedTextReader.readCurrentSelection(promptForAccessibility: true)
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

}
