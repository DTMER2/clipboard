import AppKit
import ClipboardCore
import SwiftUI

private final class QuickPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class QuickPanelShieldWindow: NSPanel {
    var onClickOutside: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onClickOutside?()
    }
}

@MainActor
final class QuickPanelWindowController: NSWindowController, NSWindowDelegate {
    private weak var previouslyActiveApplication: NSRunningApplication?
    private var shieldWindows: [QuickPanelShieldWindow] = []
    private let viewModel: QuickPanelViewModel

    /// Notifies when the panel becomes visible (`true`) or hidden (`false`).
    /// Used to let the AirDrop notch accept drags originating from panel rows.
    var onVisibilityChanged: ((Bool) -> Void)?

    /// Tracks the intended visibility so the async hide-completion does not tear
    /// down (or flip notch receptivity for) a panel that was re-shown mid-fade.
    private var isShown = false

    init(viewModel: QuickPanelViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        let rootView = QuickPanelView(viewModel: viewModel, settings: settings)
        let host = NSHostingController(rootView: rootView)

        let panel = QuickPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 430),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = ""
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentViewController = host

        super.init(window: panel)
        panel.delegate = self

        viewModel.onDismissRequested = { [weak self] in
            self?.hide()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        capturePreviouslyActiveApplication()
        center(window)
        installShieldWindows(around: window)
        window.alphaValue = 0.0
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        isShown = true
        onVisibilityChanged?(true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            window.animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard let window, isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            window.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor in
                // A show() during the fade re-arms isShown; skip teardown so the
                // re-shown panel (and notch receptivity) are not torn down.
                guard !self.isShown else { return }
                self.teardownShieldWindows()
                window.orderOut(nil)
                self.onVisibilityChanged?(false)
                self.restorePreviouslyActiveApplicationIfNeeded()
                self.viewModel.setInactive()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func capturePreviouslyActiveApplication() {
        let currentApp = NSRunningApplication.current
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              frontmostApplication != currentApp else {
            previouslyActiveApplication = nil
            return
        }
        previouslyActiveApplication = frontmostApplication
    }

    private func restorePreviouslyActiveApplicationIfNeeded() {
        guard let previouslyActiveApplication,
              !previouslyActiveApplication.isTerminated else {
            return
        }
        previouslyActiveApplication.activate(options: [])
    }

    private func installShieldWindows(around quickPanelWindow: NSWindow) {
        teardownShieldWindows()

        shieldWindows = NSScreen.screens.map { screen in
            let shieldWindow = QuickPanelShieldWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            shieldWindow.backgroundColor = .clear
            shieldWindow.isOpaque = false
            shieldWindow.hasShadow = false
            shieldWindow.level = quickPanelWindow.level
            shieldWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            shieldWindow.ignoresMouseEvents = false
            shieldWindow.isReleasedWhenClosed = false
            shieldWindow.onClickOutside = { [weak self] in
                self?.hide()
            }
            shieldWindow.orderFrontRegardless()
            return shieldWindow
        }

        shieldWindows.forEach { shieldWindow in
            quickPanelWindow.orderFrontRegardless()
            quickPanelWindow.order(.above, relativeTo: shieldWindow.windowNumber)
        }
    }

    private func teardownShieldWindows() {
        shieldWindows.forEach { $0.orderOut(nil) }
        shieldWindows.removeAll()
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
