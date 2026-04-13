import AppKit
import ClipboardCore
import SwiftUI

private final class QuickPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickPanelWindowController: NSWindowController, NSWindowDelegate {
    private weak var previouslyActiveApplication: NSRunningApplication?

    init(viewModel: QuickPanelViewModel, settings: AppSettings) {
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
        window.center()
        window.alphaValue = 0.0
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            window.animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard let window else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            window.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor in
                window.orderOut(nil)
                self.restorePreviouslyActiveApplicationIfNeeded()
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
}
