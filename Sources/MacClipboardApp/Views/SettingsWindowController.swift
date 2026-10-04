import AppKit
import ClipboardCore
import Combine
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var languageSubscription: AnyCancellable?
    init(
        settings: AppSettings,
        onClearHistory: @escaping () -> Void,
        onShowWelcomeGuide: @escaping () -> Void
    ) {
        let rootView = SettingsView(
            settings: settings,
            onClearHistory: onClearHistory,
            onShowWelcomeGuide: onShowWelcomeGuide
        )
        let host = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppLocalization.text("Settings")
        window.isReleasedWhenClosed = false
        window.center()
        window.contentViewController = host

        super.init(window: window)
        window.delegate = self
        languageSubscription = settings.$interfaceLanguage.sink { [weak window] language in
            window?.title = AppLocalization.text("Settings", language: language)
        }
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
