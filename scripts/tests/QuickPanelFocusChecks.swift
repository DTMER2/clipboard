// Appended to the production controller; activation is recorded without switching user apps.
private final class FocusCheckApplication: NSRunningApplication {
    var activations = 0
    var uncoordinatedActivations = 0
    override var isTerminated: Bool { false }
    override func activate(options: NSApplication.ActivationOptions = []) -> Bool {
        // Model a focus request that macOS denies without an explicit handoff.
        uncoordinatedActivations += 1
        return false
    }
    override func activate(from application: NSRunningApplication, options: NSApplication.ActivationOptions = []) -> Bool {
        precondition(application == .current, "Return focus from the app that owns the panel")
        activations += 1
        return true
    }
}

private struct FocusCheckCopy: CopyServiceProtocol {
    func copyItem(id: UUID) async throws {}
    func copyRaw(payload: CopyPayload) async throws {}
}

private final class FocusCheckRepository: ClipboardRepositoryProtocol {
    func append(_ payload: ClipboardPayload) throws -> ClipboardItem { fatalError() }
    func recent(limit: Int) throws -> [ClipboardItem] { [] }
    func pin(id: UUID, pinned: Bool) throws {}
    func delete(id: UUID) throws {}
    func clearAll() throws {}
    func item(id: UUID) throws -> ClipboardItem? { nil }
    func setSnapshotError(_ message: String?) {}
}

@MainActor
private final class FocusCheckPanel: NSPanel {
    var replacement: NSWindow?
    override var canBecomeKey: Bool { true }
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        replacement?.makeKey()
    }
}

extension QuickPanelWindowController {
    fileprivate func checkFocusReturn() async throws {
        let source = FocusCheckApplication()
        let panel = FocusCheckPanel(contentRect: NSRect(x: 40, y: 40, width: 100, height: 100),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let fallback = FocusCheckPanel(contentRect: panel.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        fallback.isReleasedWhenClosed = false
        window = panel
        fallback.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.replacement = fallback
        previouslyActiveApplication = source
        isShown = true
        precondition(panel.isKeyWindow)
        hide()
        try await Task.sleep(for: .milliseconds(350))
        precondition(fallback.isKeyWindow, "Exercise automatic key-window replacement on orderOut")
        precondition(source.activations == 1, "Copy dismissal must restore the source despite automatic key-window replacement")

        panel.makeKeyAndOrderFront(nil)
        previouslyActiveApplication = source
        isShown = true
        hide()
        fallback.makeKey()
        try await Task.sleep(for: .milliseconds(350))
        precondition(source.activations == 1, "An intentional focus transfer during the fade must be preserved")
        precondition(previouslyActiveApplication == nil)

        panel.makeKeyAndOrderFront(nil)
        previouslyActiveApplication = source
        isShown = true
        hide()
        show()
        try await Task.sleep(for: .milliseconds(350))
        precondition(isShown && panel.isVisible, "A stale close must not hide a reopened panel")
        precondition(source.activations == 1, "A stale close must not return focus after reopening")
        precondition(previouslyActiveApplication === source, "Reopening must retain the original source")
        hide()
        try await Task.sleep(for: .milliseconds(350))
        precondition(source.activations == 2, "The next completed close must return focus")
        precondition(source.uncoordinatedActivations == 0, "Use cooperative activation for focus return")
        panel.replacement = nil
        panel.close()
        fallback.close()
    }
}

@main
private enum QuickPanelFocusChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let settings = AppSettings(userDefaults: UserDefaults(suiteName: "MacClipboard.FocusChecks")!)
        let controller = QuickPanelWindowController(
            viewModel: QuickPanelViewModel(repository: FocusCheckRepository(), copyService: FocusCheckCopy()),
            settings: settings, onClearHistory: {}, onShowWelcomeGuide: {})
        try await controller.checkFocusReturn()
        print("PASS: cooperative focus return; automatic key replacement; intentional focus transfer; close/reopen interruption")
    }
}
