import AppKit

private enum NotchAirDropLayout {
    static let collapsedSize = NSSize(width: 188, height: 34)
    static let expandedSize = NSSize(width: 340, height: 116)
    static let expandedCornerRadius: CGFloat = 30
}

@MainActor
final class NotchAirDropController: NSObject {
    private enum Layout {
        static let activationSize = NotchAirDropLayout.expandedSize
    }

    private var dropWindows: [NotchAirDropWindow] = []
    private var activeSharingService: NSSharingService?
    private var launchObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var mouseEventMonitors: [Any] = []
    private var mouseDownLocation: NSPoint?
    /// While an in-app drag (e.g. from the quick panel) is possible, the drop
    /// windows must accept dragging even though the app's own drag session does
    /// not generate the global/local mouse events that normally toggle
    /// `ignoresMouseEvents`. This flag forces the drop windows receptive.
    private var isInAppDragReceptive = false

    override init() {
        super.init()
    }

    func start() {
        guard NSApplication.shared.isRunning else {
            guard launchObserver == nil else { return }
            launchObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didFinishLaunchingNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.launchObserver = nil
                    self?.start()
                }
            }
            return
        }

        guard screenObserver == nil else { return }

        rebuildDropWindows()
        installMouseEventMonitors()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildDropWindows()
            }
        }
    }

    func expand(window: NotchAirDropWindow) {
        update(window: window, isExpanded: true)
    }

    func collapse(window: NotchAirDropWindow) {
        update(window: window, isExpanded: false)
    }

    /// Makes the notch drop windows receptive to drags that originate inside
    /// this app (which bypass the mouse-event monitors). Called while the quick
    /// panel is visible so its rows can be dropped onto the AirDrop notch.
    func setInAppDragReceptive(_ receptive: Bool) {
        isInAppDragReceptive = receptive
        for window in dropWindows {
            window.ignoresMouseEvents = receptive ? false : !window.dropView.isExpanded
        }
    }

    func sendViaAirDrop(_ fileURLs: [URL], from window: NotchAirDropWindow) {
        guard !fileURLs.isEmpty else {
            collapse(window: window)
            return
        }

        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            collapse(window: window)
            return
        }

        activeSharingService = service
        service.perform(withItems: fileURLs)
        collapse(window: window)
    }

    private func rebuildDropWindows() {
        dropWindows.forEach { $0.orderOut(nil) }
        dropWindows = NSScreen.screens.map { screen in
            let window = NotchAirDropWindow(screen: screen, controller: self)
            window.setFrame(activationFrame(for: screen), display: false)
            window.orderFrontRegardless()
            return window
        }

        // Preserve receptivity across screen reconfiguration so an open quick
        // panel can still drop onto freshly rebuilt notch windows.
        if isInAppDragReceptive {
            setInAppDragReceptive(true)
        }
    }

    private func update(window: NotchAirDropWindow, isExpanded: Bool) {
        if isExpanded {
            window.ignoresMouseEvents = false
        }
        window.dropView.isExpanded = isExpanded
    }

    private func installMouseEventMonitors() {
        guard mouseEventMonitors.isEmpty else { return }

        let downMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.mouseDownLocation = NSEvent.mouseLocation
            }
        }

        let dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateMousePassthrough(for: NSEvent.mouseLocation)
            }
        }

        let upMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.mouseDownLocation = nil
                self?.restoreMousePassthroughForCollapsedWindows()
            }
        }

        let localDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.mouseDownLocation = NSEvent.mouseLocation
            return event
        }

        let localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            self?.updateMousePassthrough(for: NSEvent.mouseLocation)
            return event
        }

        let localUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            self?.mouseDownLocation = nil
            self?.restoreMousePassthroughForCollapsedWindows()
            return event
        }

        mouseEventMonitors = [
            downMonitor,
            dragMonitor,
            upMonitor,
            localDownMonitor,
            localDragMonitor,
            localUpMonitor
        ].compactMap(\.self)
    }

    private func updateMousePassthrough(for location: NSPoint) {
        guard !isInAppDragReceptive else { return }
        guard let mouseDownLocation,
              hypot(location.x - mouseDownLocation.x, location.y - mouseDownLocation.y) > 8 else {
            return
        }

        for window in dropWindows {
            let shouldReceiveDrag = window.frame.contains(location)
            window.ignoresMouseEvents = !shouldReceiveDrag && !window.dropView.isExpanded
        }
    }

    private func restoreMousePassthroughForCollapsedWindows() {
        guard !isInAppDragReceptive else { return }
        for window in dropWindows where !window.dropView.isExpanded {
            window.ignoresMouseEvents = true
        }
    }

    private func activationFrame(for screen: NSScreen) -> NSRect {
        return NSRect(
            x: screen.frame.midX - (Layout.activationSize.width / 2),
            y: screen.frame.maxY - Layout.activationSize.height,
            width: Layout.activationSize.width,
            height: Layout.activationSize.height
        )
    }
}

@MainActor
final class NotchAirDropWindow: NSPanel {
    private(set) var dropView: NotchAirDropDropView!

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, controller: NotchAirDropController) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        dropView = NotchAirDropDropView(controller: controller)
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = dropView
        hasShadow = false
        ignoresMouseEvents = true
        isFloatingPanel = true
        isOpaque = false
        isReleasedWhenClosed = false
        level = .statusBar
    }

}

@MainActor
final class NotchAirDropDropView: NSView {
    private static let legacyFilenamesPasteboardType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    private weak var controller: NotchAirDropController?
    private var collapseTask: Task<Void, Never>?
    private var animationTask: Task<Void, Never>?
    private var expansionProgress: CGFloat = 0 {
        didSet {
            needsDisplay = true
        }
    }

    var isExpanded = false {
        didSet {
            guard oldValue != isExpanded else { return }
            animateExpansion(to: isExpanded ? 1 : 0)
        }
    }

    init(controller: NotchAirDropController) {
        self.controller = controller
        super.init(frame: .zero)
        registerForDraggedTypes([
            .fileURL,
            .URL,
            Self.legacyFilenamesPasteboardType
        ])
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard expansionProgress > 0.001 else { return }

        let rect = notchRect(for: expansionProgress)
        let radius = 14 + (16 * expansionProgress)
        let path = bottomRoundedRectPath(in: rect, radius: radius)
        NSColor.black.withAlphaComponent(0.78 + (0.13 * expansionProgress)).setFill()
        path.fill()

        let contentAlpha = min(1, max(0, (expansionProgress - 0.42) / 0.58))
        guard contentAlpha > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(contentAlpha)
        drawExpandedContent(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if shouldPassThroughCurrentMouseEvent {
            return nil
        }

        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrag(sender) else {
            return []
        }

        cancelPendingCollapse()
        expandIfNeeded()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrag(sender) else {
            scheduleCollapse()
            return []
        }

        cancelPendingCollapse()
        expandIfNeeded()
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        scheduleCollapse()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        canAcceptDrag(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard canAcceptDrag(sender) else {
            return false
        }

        let fileURLs = readFileURLs(from: sender.draggingPasteboard)
        guard !fileURLs.isEmpty, let window = window as? NotchAirDropWindow else {
            return false
        }

        controller?.sendViaAirDrop(fileURLs, from: window)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        cancelPendingCollapse()
        if let window = window as? NotchAirDropWindow {
            controller?.collapse(window: window)
        }
    }

    private func expandIfNeeded() {
        guard let window = window as? NotchAirDropWindow else { return }
        controller?.expand(window: window)
    }

    private func scheduleCollapse() {
        collapseTask?.cancel()
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, let window = self.window as? NotchAirDropWindow else { return }
                self.controller?.collapse(window: window)
            }
        }
    }

    private func cancelPendingCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
    }

    private func canAcceptDrag(_ sender: NSDraggingInfo) -> Bool {
        containsFileURLs(sender.draggingPasteboard) && isInsideExpandedNotch(sender)
    }

    private func isInsideExpandedNotch(_ sender: NSDraggingInfo) -> Bool {
        let location = convert(sender.draggingLocation, from: nil)
        let path = bottomRoundedRectPath(
            in: expandedNotchRect(),
            radius: NotchAirDropLayout.expandedCornerRadius
        )
        return path.contains(location)
    }

    private func animateExpansion(to target: CGFloat) {
        animationTask?.cancel()

        let start = expansionProgress
        guard abs(target - start) > 0.001 else {
            expansionProgress = target
            if target <= 0.001 {
                window?.ignoresMouseEvents = true
            }
            return
        }

        let duration = target > start ? 0.18 : 0.14
        animationTask = Task { [weak self] in
            let startTime = Date()

            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(startTime)
                let linearProgress = min(1, max(0, CGFloat(elapsed / duration)))
                let easedProgress = target > start
                    ? Self.easeOutCubic(linearProgress)
                    : Self.easeInCubic(linearProgress)

                await MainActor.run {
                    self?.expansionProgress = start + ((target - start) * easedProgress)
                }

                if linearProgress >= 1 {
                    break
                }

                try? await Task.sleep(for: .milliseconds(16))
            }

            await MainActor.run {
                guard !Task.isCancelled else { return }
                self?.expansionProgress = target
                if target <= 0.001 {
                    self?.window?.ignoresMouseEvents = true
                }
            }
        }
    }

    private var shouldPassThroughCurrentMouseEvent: Bool {
        guard let event = NSApp.currentEvent else { return false }

        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown,
             .leftMouseUp, .rightMouseUp, .otherMouseUp,
             .scrollWheel:
            return true
        default:
            return false
        }
    }

    private func containsFileURLs(_ pasteboard: NSPasteboard) -> Bool {
        !readFileURLs(from: pasteboard).isEmpty
    }

    private func readFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            return urls.filter(\.isFileURL)
        }

        if let paths = pasteboard.propertyList(forType: Self.legacyFilenamesPasteboardType) as? [String] {
            return paths.map(URL.init(fileURLWithPath:))
        }

        return []
    }

    private func notchRect(for progress: CGFloat) -> NSRect {
        let collapsedSize = NotchAirDropLayout.collapsedSize
        let expandedSize = NotchAirDropLayout.expandedSize
        let size = NSSize(
            width: collapsedSize.width + ((expandedSize.width - collapsedSize.width) * progress),
            height: collapsedSize.height + ((expandedSize.height - collapsedSize.height) * progress)
        )

        return notchRect(for: size)
    }

    private func expandedNotchRect() -> NSRect {
        notchRect(for: NotchAirDropLayout.expandedSize)
    }

    private func notchRect(for size: NSSize) -> NSRect {
        return NSRect(
            x: bounds.midX - (size.width / 2),
            y: bounds.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func bottomRoundedRectPath(in rect: NSRect, radius: CGFloat) -> NSBezierPath {
        let radius = min(radius, rect.width / 2, rect.height)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY + radius))
        path.curve(
            to: NSPoint(x: rect.maxX - radius, y: rect.minY),
            controlPoint1: NSPoint(x: rect.maxX, y: rect.minY + radius * 0.45),
            controlPoint2: NSPoint(x: rect.maxX - radius * 0.45, y: rect.minY)
        )
        path.line(to: NSPoint(x: rect.minX + radius, y: rect.minY))
        path.curve(
            to: NSPoint(x: rect.minX, y: rect.minY + radius),
            controlPoint1: NSPoint(x: rect.minX + radius * 0.45, y: rect.minY),
            controlPoint2: NSPoint(x: rect.minX, y: rect.minY + radius * 0.45)
        )
        path.line(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.close()
        return path
    }

    private func drawExpandedContent(in rect: NSRect) {
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 25, weight: .semibold)
        let symbol = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "AirDrop")?
            .withSymbolConfiguration(symbolConfig)
        symbol?.isTemplate = true

        let iconRect = NSRect(
            x: rect.midX - 13,
            y: rect.maxY - 42,
            width: 26,
            height: 26
        )
        NSColor.white.set()
        symbol?.draw(in: iconRect)

        let title = NSAttributedString(
            string: "Drop to AirDrop",
            attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        title.draw(at: NSPoint(x: rect.midX - title.size().width / 2, y: rect.midY - 6))

        let subtitle = NSAttributedString(
            string: "Release files here",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.68)
            ]
        )
        subtitle.draw(at: NSPoint(x: rect.midX - subtitle.size().width / 2, y: rect.minY + 18))
    }

    private static func easeOutCubic(_ value: CGFloat) -> CGFloat {
        let inverse = 1 - value
        return 1 - (inverse * inverse * inverse)
    }

    private static func easeInCubic(_ value: CGFloat) -> CGFloat {
        value * value * value
    }
}
