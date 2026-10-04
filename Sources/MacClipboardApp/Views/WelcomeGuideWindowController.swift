import AppKit
import ClipboardCore
import SwiftUI

private final class WelcomeGuidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class WelcomeGuideWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void
    private let onOpenQuickPanel: () -> Void
    private let onOpenSettings: () -> Void

    init(onOpenQuickPanel: @escaping () -> Void, onOpenSettings: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.onOpenQuickPanel = onOpenQuickPanel
        self.onOpenSettings = onOpenSettings
        let contentSize = NSSize(
            width: QuickPanelAppearance.width + 48,
            height: WelcomeGuideAppearance.height + 48
        )
        let window = WelcomeGuidePanel(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.title = AppLocalization.text("Welcome")
        window.identifier = NSUserInterfaceItemIdentifier("WelcomeGuide")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
    }

    private func installContent(in window: NSWindow) {
        let rootView = WelcomeGuideView(
            onOpenQuickPanel: { [weak self] in
                self?.closeWindow()
                self?.onOpenQuickPanel()
            },
            onOpenSettings: { [weak self] in
                self?.closeWindow()
                self?.onOpenSettings()
            },
            onDismiss: { [weak self] in
                self?.closeWindow()
            }
        )
        window.contentViewController = NSHostingController(rootView: rootView.padding(24))
        // Hosting can reset the initial size to zero until SwiftUI's first layout.
        window.setContentSize(NSSize(width: QuickPanelAppearance.width + 48, height: WelcomeGuideAppearance.height + 48))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        installContent(in: window)
        window.contentView?.layoutSubtreeIfNeeded()
        center(window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func closeWindow() {
        guard let window else { return }
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        // Release the player and its loop when the tutorial is no longer visible.
        window?.contentViewController = nil
        onClose()
    }

    private func center(_ window: NSWindow) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? window.screen
        guard let screenFrame = screen?.frame else {
            window.center()
            return
        }

        let origin = NSPoint(
            x: screenFrame.midX - (window.frame.width / 2),
            y: screenFrame.midY - (window.frame.height / 2)
        )
        window.setFrameOrigin(origin)
    }
}
