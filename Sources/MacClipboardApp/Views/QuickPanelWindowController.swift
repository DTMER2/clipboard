import AppKit
import ClipboardCore
import QuartzCore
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

private final class QuickPanelCanvasView: NSView {
    var onClickOutside: (() -> Void)?
    weak var panelContentView: NSView?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // Unhandled clicks on SwiftUI labels and empty space reach this view too.
        guard let panelContentView, !panelContentView.frame.contains(point) else { return }
        onClickOutside?()
    }
}

@MainActor
final class QuickPanelWindowController: NSWindowController, NSWindowDelegate {
    private static let disappearanceDuration: TimeInterval = 0.14
    private var previouslyActiveApplication: NSRunningApplication?
    private var shieldWindows: [QuickPanelShieldWindow] = []
    private let viewModel: QuickPanelViewModel
    private let animatedContentView: NSView

    /// Notifies when the panel becomes visible (`true`) or hidden (`false`).
    /// Used to let the AirDrop notch accept drags originating from panel rows.
    var onVisibilityChanged: ((Bool) -> Void)?

    /// Tracks the intended visibility so the async hide-completion does not tear
    /// down (or flip notch receptivity for) a panel that was re-shown mid-fade.
    private var isShown = false
    private var transitionID = UUID()
    private var isSettingsModalPresented = false
    private var isSheetPresented = false

    init(viewModel: QuickPanelViewModel, settings: AppSettings, onClearHistory: @escaping () -> Void, onShowWelcomeGuide: @escaping () -> Void) {
        self.viewModel = viewModel
        let rootView = QuickPanelView(viewModel: viewModel, settings: settings, onClearHistory: onClearHistory, onShowWelcomeGuide: onShowWelcomeGuide)
        let host = NSHostingController(rootView: rootView)
        host.view.wantsLayer = true
        host.view.layer?.masksToBounds = false
        self.animatedContentView = host.view

        // Keep room for the spring and its shadows; animate only the content.
        let canvasSize = NSSize(
            width: ceil(QuickPanelAppearance.width * QuickPanelAppearance.animationCanvasScale),
            height: ceil(QuickPanelAppearance.height * QuickPanelAppearance.animationCanvasScale)
        )
        let canvas = QuickPanelCanvasView(frame: NSRect(origin: .zero, size: canvasSize))
        let container = NSViewController()
        container.view = canvas
        container.addChild(host)
        canvas.addSubview(host.view)
        canvas.panelContentView = host.view
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            host.view.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            host.view.widthAnchor.constraint(equalToConstant: QuickPanelAppearance.width),
            host.view.heightAnchor.constraint(equalToConstant: QuickPanelAppearance.height)
        ])

        let panel = QuickPanelWindow(
            contentRect: NSRect(origin: .zero, size: canvasSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.title = ""
        panel.identifier = NSUserInterfaceItemIdentifier("QuickPanel")
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentViewController = container

        super.init(window: panel)
        panel.delegate = self
        canvas.onClickOutside = { [weak self] in self?.hide() }

        viewModel.onDismissRequested = { [weak self] in
            self?.hide()
        }
        viewModel.onSettingsModalPresentationChanged = { [weak self] isPresented in
            self?.isSettingsModalPresented = isPresented
            self?.updateModalPresentation()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        guard !isShown else {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let wasVisible = window.isVisible
        if !wasVisible {
            capturePreviouslyActiveApplication()
            center(window)
            window.alphaValue = 0.0
        }
        transitionID = UUID()
        isShown = true
        window.ignoresMouseEvents = false
        installShieldWindows(around: window)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        onVisibilityChanged?(true)
        animateScale(to: 1, initialScale: wasVisible ? nil : QuickPanelAppearance.transitionScale)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1.0
        }
    }

    func showSettings() {
        if !isShown {
            viewModel.prepareForPresentation()
        }
        viewModel.isShowingSettings = true
        show()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func animateScale(to scale: CGFloat, initialScale: CGFloat? = nil, duration: TimeInterval? = nil) {
        guard let layer = animatedContentView.layer else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = transform(for: reduceMotion ? 1 : scale, layer: layer)
        let current = initialScale.map { transform(for: reduceMotion ? 1 : $0, layer: layer) }
            ?? layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey: "quickPanelScale")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        guard !reduceMotion else { return }

        let animation: CABasicAnimation
        if let duration {
            // Dismiss without compressing a spring's overshoot into a few frames.
            animation = CABasicAnimation(keyPath: "transform")
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = 400
            spring.damping = 28
            spring.duration = spring.settlingDuration
            animation = spring
        }
        animation.fromValue = NSValue(caTransform3D: current)
        animation.toValue = NSValue(caTransform3D: target)
        layer.add(animation, forKey: "quickPanelScale")
    }

    private func transform(for scale: CGFloat, layer: CALayer) -> CATransform3D {
        // Scale around the visual center without changing AppKit's layer anchor.
        let pivotX = layer.bounds.width * (0.5 - layer.anchorPoint.x)
        let pivotY = layer.bounds.height * (0.5 - layer.anchorPoint.y)
        var value = CATransform3DMakeTranslation(pivotX, pivotY, 0)
        value = CATransform3DScale(value, scale, scale, 1)
        return CATransform3DTranslate(value, -pivotX, -pivotY, 0)
    }

    func hide(restoringPreviousApplication: Bool = true) {
        if !restoringPreviousApplication {
            previouslyActiveApplication = nil
        }
        guard let window, isShown else { return }
        isShown = false
        transitionID = UUID()
        let hidingTransitionID = transitionID
        window.ignoresMouseEvents = true
        teardownShieldWindows()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.disappearanceDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animateScale(to: QuickPanelAppearance.dismissalScale, duration: Self.disappearanceDuration)
            window.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShown, self.transitionID == hidingTransitionID else { return }
                self.teardownShieldWindows()
                let applicationToRestore = self.takeApplicationToRestore()
                window.orderOut(nil)
                self.onVisibilityChanged?(false)
                applicationToRestore?.activate(options: [])
                self.viewModel.setInactive()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, !self.isSettingsModalPresented, !self.isSheetPresented, !NSColorPanel.shared.isVisible,
                  self.window?.attachedSheet == nil, self.window?.isKeyWindow == false else { return }
            self.hide()
        }
    }

    func windowWillBeginSheet(_ notification: Notification) {
        isSheetPresented = true
        updateModalPresentation()
    }

    func windowDidEndSheet(_ notification: Notification) {
        isSheetPresented = false
        updateModalPresentation()
    }

    private func updateModalPresentation() {
        guard isShown, let window else { return }
        if isSettingsModalPresented || isSheetPresented {
            teardownShieldWindows()
        } else if NSApp.isActive {
            installShieldWindows(around: window)
            window.makeKeyAndOrderFront(nil)
        } else {
            hide(restoringPreviousApplication: false)
        }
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

    private func takeApplicationToRestore() -> NSRunningApplication? {
        defer { previouslyActiveApplication = nil }
        // Check before orderOut can automatically select another app window.
        // An intentional transfer to Quick Look during the fade still wins.
        guard NSApp.keyWindow == nil || NSApp.keyWindow === window else { return nil }
        guard let previouslyActiveApplication,
              !previouslyActiveApplication.isTerminated else {
            return nil
        }
        return previouslyActiveApplication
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
