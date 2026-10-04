// Appended to the production controller; activation is recorded without switching user apps.
private final class FocusCheckApplication: NSRunningApplication {
    var activations = 0
    override var isTerminated: Bool { false }
    override func activate(options: NSApplication.ActivationOptions = []) -> Bool {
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
        print("PASS: dismissal restores source after automatic key-window replacement; intentional focus transfers are preserved")
    }
}
