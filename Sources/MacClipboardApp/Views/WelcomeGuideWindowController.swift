import AppKit
import SwiftUI

@MainActor
final class WelcomeGuideWindowController: NSWindowController, NSWindowDelegate {
    init(onOpenQuickPanel: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = WelcomeGuideView(
            onOpenQuickPanel: { [weak self] in
                self?.closeWindow()
                onOpenQuickPanel()
            },
            onOpenSettings: { [weak self] in
                self?.closeWindow()
                onOpenSettings()
            },
            onDismiss: { [weak self] in
                self?.closeWindow()
            }
        )
        window.contentViewController = NSHostingController(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        center(window)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private func closeWindow() {
        guard let window else { return }
        window.close()
    }

    private func center(_ window: NSWindow) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSApp.keyWindow?.screen
            ?? NSApp.mainWindow?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
        let visibleFrame = screen?.visibleFrame ?? window.screen?.visibleFrame
        guard let visibleFrame else {
            window.center()
            return
        }

        let origin = NSPoint(
            x: visibleFrame.midX - (window.frame.width / 2),
            y: visibleFrame.midY - (window.frame.height / 2)
        )
        window.setFrameOrigin(origin)
    }
}
