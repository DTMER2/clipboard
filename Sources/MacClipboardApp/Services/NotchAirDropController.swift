import AppKit
import ClipboardCore
import QuartzCore
import QuickLookUI

private enum NotchAirDropLayout {
    static let expandedSize = NSSize(width: 340, height: 116)
    static let collapsedSize = NSSize(width: expandedSize.width, height: 6)
    static let expandedCornerRadius: CGFloat = 30
    static let shelfHeight: CGFloat = 150
    static let columns = 4
    static let tileHeight: CGFloat = 96
    static let rowStride: CGFloat = 108
    static let iconSize: CGFloat = 56
    static let shelfGap: CGFloat = 8
    static let canvasSize = NSSize(width: expandedSize.width + 40, height: expandedSize.height + shelfGap + shelfHeight + 24)

    static func collapsedSize(for screen: NSScreen) -> NSSize {
        cameraNotchSize(for: screen) ?? collapsedSize
    }

    static func cameraNotchSize(for screen: NSScreen) -> NSSize? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else { return nil }
        return NSSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }
}

@MainActor
private final class NotchShelfFile {
    let id = UUID()
    let url: URL
    let icon: NSImage
    private let hasSecurityScope: Bool

    init(url: URL) {
        self.url = url
        hasSecurityScope = url.startAccessingSecurityScopedResource()
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }

    deinit {
        if hasSecurityScope { url.stopAccessingSecurityScopedResource() }
    }
}

@MainActor
final class NotchAirDropController: NSObject {
    private enum Layout {
        static let activationSize = NotchAirDropLayout.canvasSize
    }

    private var dropWindows: [NotchAirDropWindow] = []
    fileprivate let settings: AppSettings
    private var activeSharingService: NSSharingService?
    private var launchObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var languageObserver: NSObjectProtocol?
    private var mouseEventMonitors: [Any] = []
    private var mouseDownLocation: NSPoint?
    private var pointerTask: Task<Void, Never>?
    fileprivate var shelfFiles: [NotchShelfFile] = []

    fileprivate func store(_ urls: [URL], arrivalPoint: NSPoint? = nil) {
        var knownURLs = Set(shelfFiles.map { $0.url.standardizedFileURL })
        var incoming: [NotchShelfFile] = []
        for url in urls where url.isFileURL {
            guard !knownURLs.contains(url.standardizedFileURL),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            knownURLs.insert(url.standardizedFileURL)
            incoming.append(NotchShelfFile(url: url))
        }
        shelfFiles.insert(contentsOf: incoming, at: 0)
        refreshShelves(arrivalPoint: arrivalPoint)
    }

    fileprivate func removeFromShelf(_ id: UUID) {
        shelfFiles.removeAll { $0.id == id }
        refreshShelves()
    }

    fileprivate func restoreToShelf(_ file: NotchShelfFile, at index: Int, from point: NSPoint) {
        guard !shelfFiles.contains(where: { $0.url.standardizedFileURL == file.url.standardizedFileURL }) else { return }
        shelfFiles.insert(file, at: min(index, shelfFiles.count))
        refreshShelves(arrivalPoint: point, returningFileID: file.id)
    }

    private func refreshShelves(arrivalPoint: NSPoint? = nil, returningFileID: UUID? = nil) {
        dropWindows.forEach { $0.dropView.synchronizeShelf(arrivalPoint: arrivalPoint, returningFileID: returningFileID) }
    }

    /// While an in-app drag (e.g. from the quick panel) is possible, the drop
    /// windows must accept dragging even though the app's own drag session does
    /// not generate the global/local mouse events that normally toggle
    /// `ignoresMouseEvents`. This flag forces the drop windows receptive.
    private var isInAppDragReceptive = false

    init(settings: AppSettings = .shared) {
        self.settings = settings
        super.init()
        languageObserver = NotificationCenter.default.addObserver(
            forName: AppLocalization.interfaceSettingsDidChange, object: settings, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dropWindows.forEach { $0.dropView.refreshInterface() }
            }
        }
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
        // Polling also sees the physical camera notch, which cannot receive
        // ordinary NSView tracking events. No global keyboard access is needed.
        pointerTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.dropWindows.forEach { $0.dropView.updatePointer(at: NSEvent.mouseLocation) }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }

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
        dropWindows.forEach { $0.dropView.stopAnimations(); $0.orderOut(nil) }
        dropWindows = NSScreen.screens.map { screen in
            let window = NotchAirDropWindow(screen: screen, controller: self)
            window.setFrame(activationFrame(for: screen), display: false)
            window.dropView.synchronizeShelf()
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
            let activationFrame = NSRect(x: window.frame.midX - NotchAirDropLayout.expandedSize.width / 2,
                                         y: window.frame.maxY - NotchAirDropLayout.expandedSize.height,
                                         width: NotchAirDropLayout.expandedSize.width,
                                         height: NotchAirDropLayout.expandedSize.height)
            let shouldReceiveDrag = activationFrame.contains(location)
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

    // Only the expanded shelf takes keyboard input. Staying key-eligible while
    // collapsed lets AppKit hand key status back to this window when the quick
    // panel closes, which keeps focus away from the previously active app.
    override var canBecomeKey: Bool { dropView?.isExpanded ?? false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, controller: NotchAirDropController) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        let cameraNotchSize = NotchAirDropLayout.cameraNotchSize(for: screen)
        dropView = NotchAirDropDropView(
            controller: controller,
            collapsedSize: cameraNotchSize ?? NotchAirDropLayout.collapsedSize,
            hasCameraNotch: cameraNotchSize != nil
        )
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = dropView
        hasShadow = false
        ignoresMouseEvents = true
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        isReleasedWhenClosed = false
        level = .statusBar
    }

}

@MainActor
private final class NotchShelfContentView: NSView {
    weak var owner: NotchAirDropDropView?

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: -owner.shelfRect.minX, yBy: -owner.shelfRect.minY)
        transform.concat()
        owner.drawShelf()
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
private final class NotchShelfFilesView: NSView {
    weak var owner: NotchAirDropDropView?

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: -owner.filesViewportRect.minX, yBy: -owner.filesViewportRect.minY)
        transform.concat()
        owner.drawShelfFiles()
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
private final class NotchShelfDisplayLinkTarget: NSObject {
    weak var owner: NotchAirDropDropView?

    @objc func update(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.updateShelfAnimationFrame()
    }
}

@MainActor
private final class NotchPathHintWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NotchAirDropDropView: NSView, NSDraggingSource, NSMenuDelegate,
                                  @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    private static let legacyFilenamesPasteboardType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    private weak var controller: NotchAirDropController?
    private let collapsedSize: NSSize
    private let hasCameraNotch: Bool
    private var collapseTask: Task<Void, Never>?
    private var animationTask: Task<Void, Never>?
    private let hoverOutline = CAShapeLayer()
    private let hoverTrack = CAShapeLayer()
    private var expansionVelocity: CGFloat = 0
    private var shelfSurface: NSView!
    private let shelfContent = NotchShelfContentView()
    private let shelfFileContent = NotchShelfFilesView()
    private let fileEdgeMask = CAGradientLayer()
    private let gridToggle = NSButton()
    private var isGridExpanded = false
    private var isDragGridExpanded = false
    private var isShelfGridExpanded: Bool { isGridExpanded || isDragGridExpanded }
    private var shelfHeight = NotchAirDropLayout.shelfHeight
    private var shelfHeightTask: Task<Void, Never>?
    private var verticalOffset: CGFloat = 0
    private var hoveredFileID: UUID?
    private var selectedFileID: UUID?
    private weak var controlledPreviewPanel: QLPreviewPanel?
    private var previewKeyMonitor: Any?

    private var selectedFile: NotchShelfFile? {
        controller?.shelfFiles.first { $0.id == selectedFileID }
    }

    private var isPreviewVisible: Bool { controlledPreviewPanel?.isVisible == true }
    private var fileHoverStartedAt: CFTimeInterval?
    private var pathHintWindow: NotchPathHintWindow?
    private let pathHintLabel = NSTextField(wrappingLabelWithString: "")
    private var shelfAnimationTask: Task<Void, Never>?
    private var shelfDisplayLink: CADisplayLink?
    private var displayedFiles: [NotchShelfFile] = []
    private struct FileMotion {
        let file: NotchShelfFile
        let from: NSRect
        let to: NSRect
        let fromAlpha: CGFloat
        let toAlpha: CGFloat
        let fromScale: CGFloat
        let toScale: CGFloat
        let delay: TimeInterval
        let duration: TimeInterval
    }
    private var fileMotions: [FileMotion] = []
    private var fileMotionStartedAt: CFTimeInterval = 0
    private static let fileMotionDuration: TimeInterval = 0.5
    private static let fileRemovalDuration: TimeInterval = 0.2
    private var hoverStartedAt: CFTimeInterval?
    private var pointerWasInside = false
    private var isReceivingDrag = false
    private var isContextMenuOpen = false
    private var draggedFile: NotchShelfFile?
    private var draggedFileIndex: Int?
    private var pressedFile: NotchShelfFile?
    private var mouseDownPoint: NSPoint?
    private var shelfHighlighted = false {
        didSet { invalidateShelf() }
    }
    private var expansionProgress: CGFloat = 0 {
        didSet {
            needsDisplay = true
            updateShelfSurface()
        }
    }

    var isExpanded = false {
        didSet {
            guard oldValue != isExpanded else { return }
            if !isExpanded { resetFileHover() }
            resetHover()
            animateExpansion(to: isExpanded ? 1 : 0)
        }
    }

    init(controller: NotchAirDropController, collapsedSize: NSSize, hasCameraNotch: Bool) {
        self.controller = controller
        self.collapsedSize = collapsedSize
        self.hasCameraNotch = hasCameraNotch
        super.init(frame: .zero)
        registerForDraggedTypes([
            .fileURL,
            .URL,
            Self.legacyFilenamesPasteboardType
        ])
        wantsLayer = true
        shelfContent.owner = self
        shelfFileContent.owner = self
        shelfFileContent.wantsLayer = true
        shelfFileContent.layer?.mask = fileEdgeMask
        fileEdgeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor,
                               NSColor.black.cgColor, NSColor.clear.cgColor]
        fileEdgeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fileEdgeMask.endPoint = CGPoint(x: 1, y: 0.5)
        shelfContent.addSubview(shelfFileContent)
        gridToggle.isBordered = false
        gridToggle.imagePosition = .imageOnly
        gridToggle.contentTintColor = .white.withAlphaComponent(0.8)
        gridToggle.target = self
        gridToggle.action = #selector(toggleGrid)
        shelfContent.addSubview(gridToggle)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 24
            glass.contentView = shelfContent
            shelfSurface = glass
        } else {
            let material = NSVisualEffectView()
            material.material = .hudWindow
            material.blendingMode = .behindWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = 24
            material.layer?.masksToBounds = true
            material.addSubview(shelfContent)
            shelfSurface = material
        }
        shelfSurface.appearance = NSAppearance(named: .darkAqua)
        addSubview(shelfSurface)
        shelfSurface.isHidden = true
        hoverTrack.strokeColor = controller.settings.notchGlowColor.withAlphaComponent(0.16).cgColor
        hoverTrack.fillColor = nil
        hoverTrack.lineWidth = 2
        hoverTrack.lineCap = .round
        hoverTrack.opacity = 0
        layer?.addSublayer(hoverTrack)
        hoverOutline.strokeColor = controller.settings.notchGlowColor.cgColor
        hoverOutline.fillColor = nil
        hoverOutline.lineWidth = 2
        hoverOutline.lineCap = .round
        hoverOutline.strokeEnd = 0
        layer?.addSublayer(hoverOutline)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverOutline.frame = bounds
        hoverTrack.frame = bounds
        CATransaction.commit()
        updateShelfSurface()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard expansionProgress > 0.001 else { return }

        let rect = notchRect(for: expansionProgress)
        let radius = 14 + (16 * expansionProgress)
        let path = bottomRoundedRectPath(in: rect, radius: radius)
        NSColor.black.setFill()
        path.fill()

        let contentAlpha = min(1, max(0, (expansionProgress - 0.42) / 0.58))
        guard contentAlpha > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(contentAlpha)
        drawExpandedContent(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if isExpanded, !gridToggle.isHidden {
            let buttonPoint = gridToggle.convert(point, from: self)
            if gridToggle.bounds.contains(buttonPoint) { return gridToggle }
        }
        if let event = NSApp.currentEvent,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel].contains(event.type) {
            return isExpanded && shelfRect.contains(point) ? self : nil
        }
        // Keep drag destination handling on this view, above the glass subview.
        return bounds.contains(point) ? self : nil
    }

    fileprivate func stopAnimations() {
        collapseTask?.cancel()
        animationTask?.cancel()
        shelfAnimationTask?.cancel()
        shelfDisplayLink?.invalidate()
        shelfDisplayLink = nil
        shelfHeightTask?.cancel()
        controlledPreviewPanel?.orderOut(nil)
        removePreviewKeyMonitor()
        resetFileHover()
        resetHover()
    }

    fileprivate func updatePointer(at screenPoint: NSPoint, now: CFTimeInterval = CACurrentMediaTime(),
                                   pressedButtons: Int = NSEvent.pressedMouseButtons) {
        guard let window else { return }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let hovered = isExpanded && pressedButtons == 0 && !isReceivingDrag && !isContextMenuOpen
            && draggedFile == nil ? file(at: point) : nil
        if hovered?.id != hoveredFileID {
            hidePathHint()
            hoveredFileID = hovered?.id
            fileHoverStartedAt = hovered == nil ? nil : now
        }
        if let hovered, let started = fileHoverStartedAt, now - started >= 0.35 {
            showPathHint(for: hovered.url, near: screenPoint)
        }
        if isExpanded || expansionProgress > 0.001 {
            pointerWasInside = containsIncludingEdges(point, in: expandedPointerRect)
            if pointerWasInside || isReceivingDrag || draggedFile != nil || isContextMenuOpen || isPreviewVisible {
                cancelPendingCollapse()
                if pointerWasInside, !isExpanded, pressedButtons == 0 { expandIfNeeded() }
            } else {
                scheduleCollapse()
            }
            return
        }

        let hoverRect = notchRect(for: collapsedSize)
        pointerWasInside = containsIncludingEdges(point, in: hoverRect)
        guard pointerWasInside, pressedButtons == 0 else {
            resetHover()
            return
        }
        if let hoverStartedAt {
            if now - hoverStartedAt >= (controller?.settings.notchHoverDelay ?? 1) { expandIfNeeded() }
        } else {
            hoverStartedAt = now
            let outline = hoverOutlinePath()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hoverOutline.path = outline
            hoverTrack.path = outline
            hoverTrack.opacity = 1
            hoverOutline.strokeEnd = 1
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = controller?.settings.notchHoverDelay ?? 1
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            hoverOutline.add(animation, forKey: "hoverProgress")
            CATransaction.commit()
        }
    }

    private func hoverOutlinePath() -> CGPath {
        let outline = CGMutablePath()
        if !hasCameraNotch {
            // Keep the whole stroke inside the display, spanning the expanded panel.
            let rect = expandedNotchRect()
            let y = bounds.maxY - hoverOutline.lineWidth / 2
            outline.move(to: CGPoint(x: rect.minX, y: y))
            outline.addLine(to: CGPoint(x: rect.maxX, y: y))
        } else {
            // Place the stroke outside the camera cutout; an inset stroke is
            // physically hidden by the notch even if a screenshot shows it.
            let edgeOffset: CGFloat = 1.5
            var rect = notchRect(for: collapsedSize).insetBy(dx: -edgeOffset, dy: 0)
            rect.origin.y -= edgeOffset
            rect.size.height += edgeOffset - 1
            let radius: CGFloat = 8 + edgeOffset
            // AppKit's y axis points up: down the left edge, across the bottom,
            // then up the right edge is counterclockwise around the notch.
            outline.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            outline.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
            outline.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY),
                                 control: CGPoint(x: rect.minX, y: rect.minY))
            outline.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
            outline.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius),
                                 control: CGPoint(x: rect.maxX, y: rect.minY))
            outline.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        return outline
    }

    private func resetHover() {
        hoverStartedAt = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverOutline.removeAnimation(forKey: "hoverProgress")
        hoverOutline.strokeEnd = 0
        hoverTrack.opacity = 0
        CATransaction.commit()
    }

    private func resetFileHover() {
        hoveredFileID = nil
        fileHoverStartedAt = nil
        hidePathHint()
    }

    private func hidePathHint() {
        guard let hint = pathHintWindow else { return }
        hint.parent?.removeChildWindow(hint)
        hint.orderOut(nil)
        pathHintLabel.stringValue = ""
    }

    private func showPathHint(for url: URL, near point: NSPoint) {
        guard let window else { return }
        if pathHintWindow?.isVisible == true, pathHintLabel.stringValue == url.path { return }
        if pathHintWindow == nil {
            let hint = NotchPathHintWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                           backing: .buffered, defer: false)
            hint.title = AppLocalization.text("File Path")
            hint.identifier = NSUserInterfaceItemIdentifier("NotchFilePathHint")
            hint.isOpaque = false
            hint.backgroundColor = .clear
            hint.hasShadow = true
            hint.ignoresMouseEvents = true
            hint.isReleasedWhenClosed = false
            hint.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            hint.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let background = NSVisualEffectView()
            background.material = .popover
            background.blendingMode = .behindWindow
            background.state = .active
            background.appearance = NSAppearance(named: .darkAqua)
            background.wantsLayer = true
            background.layer?.cornerRadius = 9
            background.layer?.masksToBounds = true
            pathHintLabel.font = .systemFont(ofSize: 11)
            pathHintLabel.textColor = .labelColor
            pathHintLabel.maximumNumberOfLines = 0
            pathHintLabel.cell?.lineBreakMode = .byCharWrapping
            background.addSubview(pathHintLabel)
            hint.contentView = background
            pathHintWindow = hint
        }
        guard let hint = pathHintWindow else { return }
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let maximumWidth = min(480, screen.width - 24)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        let text = NSAttributedString(string: url.path, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .paragraphStyle: paragraph,
            .foregroundColor: NSColor.labelColor
        ])
        let width = min(maximumWidth, max(220, ceil(text.size().width) + 20))
        let textHeight = ceil(text.boundingRect(with: NSSize(width: width - 20, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        let height = max(30, textHeight + 16)
        let x = min(max(screen.minX + 8, point.x + 12), screen.maxX - width - 8)
        let y = point.y - height - 16 >= screen.minY + 8
            ? point.y - height - 16 : min(point.y + 20, screen.maxY - height - 8)
        hint.setFrame(NSRect(x: x, y: y, width: width, height: height), display: false)
        pathHintLabel.frame = NSRect(x: 10, y: 8, width: width - 20, height: height - 16)
        pathHintLabel.attributedStringValue = text
        if window.isVisible {
            if hint.parent == nil { window.addChildWindow(hint, ordered: .above) }
            hint.orderFrontRegardless()
        }
    }

    private func containsIncludingEdges(_ point: NSPoint, in rect: NSRect) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    private var expandedPointerRect: NSRect {
        // Keep the full destination area active throughout the spring, including
        // its overshoot, the shelf and the gap. NSRect.contains excludes the top
        // screen edge, which otherwise causes repeated open/close cycles.
        expandedNotchRect().union(notchRect(for: max(1, expansionProgress)))
            .union(shelfRect).union(shelfSurface.frame).insetBy(dx: -3, dy: -3)
    }

    fileprivate func collapseIfPointerIsOutside(at screenPoint: NSPoint) {
        guard let window = window as? NotchAirDropWindow else { return }
        let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        pointerWasInside = containsIncludingEdges(point, in: expandedPointerRect)
        guard isExpanded, !pointerWasInside, !isReceivingDrag, !isContextMenuOpen, !isPreviewVisible, draggedFile == nil,
              fileMotions.isEmpty else { return }
        controller?.collapse(window: window)
    }

    fileprivate var shelfRect: NSRect {
        NSRect(x: bounds.midX - NotchAirDropLayout.expandedSize.width / 2,
               y: bounds.maxY - NotchAirDropLayout.expandedSize.height - NotchAirDropLayout.shelfGap - shelfHeight,
               width: NotchAirDropLayout.expandedSize.width,
               height: shelfHeight)
    }

    private var filesRect: NSRect {
        NSRect(x: shelfRect.minX + 12, y: shelfRect.maxY - 41 - NotchAirDropLayout.tileHeight,
               width: shelfRect.width - 24, height: NotchAirDropLayout.tileHeight)
    }

    fileprivate var filesViewportRect: NSRect {
        let bottom = shelfRect.minY + (displayedFiles.count > NotchAirDropLayout.columns ? 32 : 13)
        return NSRect(x: shelfRect.minX, y: bottom, width: shelfRect.width,
                      height: max(0, filesRect.maxY - bottom))
    }

    private var gridRows: Int {
        max(1, (displayedFiles.count + NotchAirDropLayout.columns - 1) / NotchAirDropLayout.columns)
    }

    private var targetShelfHeight: CGFloat {
        let footer: CGFloat = displayedFiles.count > NotchAirDropLayout.columns ? 24 : 0
        let rows = isDragGridExpanded
            ? max(gridRows, displayedFiles.count / NotchAirDropLayout.columns + 1)
            : (isGridExpanded ? gridRows : 1)
        let desired = NotchAirDropLayout.shelfHeight + footer + CGFloat(rows - 1) * NotchAirDropLayout.rowStride
        let available = (window?.screen?.visibleFrame.height ?? 800) - 172
        return min(desired, max(NotchAirDropLayout.shelfHeight + footer, available))
    }

    @objc private func toggleGrid() {
        guard displayedFiles.count > NotchAirDropLayout.columns else { return }
        isGridExpanded.toggle()
        verticalOffset = 0
        animateShelfHeight()
    }

    private func setDragGridExpanded(_ dragging: Bool) {
        let expanded = dragging && displayedFiles.count >= NotchAirDropLayout.columns
        guard expanded != isDragGridExpanded else { return }
        isDragGridExpanded = expanded
        verticalOffset = 0
        animateShelfHeight()
    }

    private func resizeCanvas(for height: CGFloat) {
        guard let window else { return }
        let desired = ceil(NotchAirDropLayout.expandedSize.height + NotchAirDropLayout.shelfGap + height + 24)
        let delta = desired - window.frame.height
        guard abs(delta) > 0.5 else { return }
        var frame = window.frame
        frame.origin.y -= delta
        frame.size.height = desired
        window.setFrame(frame, display: false)
        fileMotions = fileMotions.map {
            FileMotion(file: $0.file, from: $0.from.offsetBy(dx: 0, dy: delta), to: $0.to.offsetBy(dx: 0, dy: delta),
                       fromAlpha: $0.fromAlpha, toAlpha: $0.toAlpha, fromScale: $0.fromScale, toScale: $0.toScale,
                       delay: $0.delay, duration: $0.duration)
        }
    }

    private func animateShelfHeight(delay: TimeInterval = 0) {
        shelfHeightTask?.cancel()
        if delay > 0, isExpanded, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            shelfHeightTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.animateShelfHeight()
            }
            return
        }
        let target = targetShelfHeight
        if abs(target - shelfHeight) < 0.05 {
            shelfHeight = target
            updateShelfSurface()
            return
        }
        resizeCanvas(for: max(shelfHeight, target) + 8)
        if !isExpanded || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            shelfHeight = target
            resizeCanvas(for: target)
            updateShelfSurface()
            return
        }
        shelfHeightTask = Task { [weak self] in
            var velocity: CGFloat = 0
            var previous = CACurrentMediaTime()
            while !Task.isCancelled {
                guard let self else { return }
                let now = CACurrentMediaTime()
                let dt = CGFloat(min(0.032, max(0.001, now - previous)))
                previous = now
                velocity += (360 * (target - self.shelfHeight) - 30 * velocity) * dt
                self.shelfHeight += velocity * dt
                self.updateShelfSurface()
                if abs(target - self.shelfHeight) < 0.05 && abs(velocity) < 0.1 {
                    self.shelfHeight = target
                    self.resizeCanvas(for: target)
                    self.updateShelfSurface()
                    self.shelfHeightTask = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func invalidateShelf() {
        shelfContent.needsDisplay = true
        shelfFileContent.needsDisplay = true
    }

    fileprivate func refreshInterface() {
        resetHover()
        let glow = controller?.settings.notchGlowColor ?? .white
        hoverTrack.strokeColor = glow.withAlphaComponent(0.16).cgColor
        hoverOutline.strokeColor = glow.cgColor
        pathHintWindow?.title = AppLocalization.text("File Path")
        updateShelfSurface()
        needsDisplay = true
    }

    fileprivate func updateShelfAnimationFrame() {
        invalidateShelf()
        shelfFileContent.displayIfNeeded()
    }

    private func tileRect(at index: Int) -> NSRect {
        let columnSpacing = (filesRect.width - 74) / CGFloat(NotchAirDropLayout.columns - 1)
        return NSRect(x: filesRect.minX + CGFloat(index % NotchAirDropLayout.columns) * columnSpacing,
                      y: filesRect.minY - CGFloat(index / NotchAirDropLayout.columns) * NotchAirDropLayout.rowStride + verticalOffset,
                      width: 74, height: NotchAirDropLayout.tileHeight)
    }

    private func file(at point: NSPoint) -> NotchShelfFile? {
        guard filesViewportRect.contains(point) else { return nil }
        if !fileMotions.isEmpty {
            return fileMotions.reversed().first { motion in
                let (frame, alpha, _) = sampledMotion(motion, at: CACurrentMediaTime())
                return motion.file.id != draggedFile?.id && motion.toAlpha > 0 && alpha > 0.1 && frame.contains(point)
            }?.file
        }
        return controller?.shelfFiles.enumerated().first(where: {
            $0.element.id != draggedFile?.id && tileRect(at: $0.offset).contains(point)
        })?.element
    }

    private func updateDropHighlight(_ sender: NSDraggingInfo) {
        shelfHighlighted = shelfRect.contains(convert(sender.draggingLocation, from: nil))
        needsDisplay = true
    }

    private func updateShelfSurface() {
        guard shelfSurface != nil else { return }
        let progress = min(1, max(0, expansionProgress))
        shelfSurface.frame = shelfRect.offsetBy(dx: 0, dy: 14 * (1 - expansionProgress))
        shelfContent.frame = shelfSurface.bounds
        gridToggle.isHidden = displayedFiles.count <= NotchAirDropLayout.columns
        gridToggle.frame = NSRect(x: shelfSurface.bounds.midX - 24, y: 4, width: 48, height: 26)
        gridToggle.image = NSImage(systemSymbolName: isShelfGridExpanded ? "chevron.compact.up" : "chevron.compact.down",
                                  accessibilityDescription: isShelfGridExpanded ? AppLocalization.text("Collapse") : AppLocalization.text("Show All Files"))
        gridToggle.setAccessibilityLabel(isShelfGridExpanded ? AppLocalization.text("Collapse Shelf") : AppLocalization.text("Expand Shelf Grid"))
        shelfFileContent.frame = filesViewportRect.offsetBy(dx: -shelfRect.minX, dy: -shelfRect.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fileEdgeMask.frame = shelfFileContent.bounds
        let fadeFraction = 12 / filesViewportRect.width
        fileEdgeMask.locations = [0, NSNumber(value: Double(fadeFraction)),
                                 NSNumber(value: Double(1 - fadeFraction)), 1]
        CATransaction.commit()
        shelfSurface.alphaValue = progress
        shelfSurface.isHidden = progress < 0.001
        invalidateShelf()
    }

    private func sampledMotion(_ motion: FileMotion, at now: CFTimeInterval) -> (NSRect, CGFloat, CGFloat) {
        let elapsed = min(1, max(0, (now - fileMotionStartedAt - motion.delay) / motion.duration))
        let progress = motion.toAlpha == 0
            ? CGFloat(elapsed * elapsed * (3 - 2 * elapsed))
            : Self.easeOutCubic(CGFloat(elapsed))
        let time = CGFloat(elapsed * motion.duration)
        let spring: CGFloat = elapsed >= 1 ? 1 : 1 - exp(-18 * time) * (cos(16 * time) + 18 / 16 * sin(16 * time))
        let frame = NSRect(x: motion.from.minX + (motion.to.minX - motion.from.minX) * spring,
                           y: motion.from.minY + (motion.to.minY - motion.from.minY) * spring,
                           width: motion.to.width, height: motion.to.height)
        return (frame, motion.fromAlpha + (motion.toAlpha - motion.fromAlpha) * progress,
                motion.fromScale + (motion.toScale - motion.fromScale) * progress)
    }

    fileprivate func synchronizeShelf(arrivalPoint: NSPoint? = nil, returningFileID: UUID? = nil) {
        let files = controller?.shelfFiles ?? []
        guard files.map(\.id) != displayedFiles.map(\.id) else { return }
        let now = CACurrentMediaTime()
        var previous: [UUID: (NotchShelfFile, NSRect, CGFloat, CGFloat)] = [:]
        for (index, file) in displayedFiles.enumerated() {
            previous[file.id] = (file, tileRect(at: index), 1, 1)
        }
        for motion in fileMotions {
            let (frame, alpha, scale) = sampledMotion(motion, at: now)
            previous[motion.file.id] = (motion.file, frame, alpha, scale)
        }
        // A lifted icon already left the shelf; do not draw a second removal animation.
        if let draggedFile, !files.contains(where: { $0.id == draggedFile.id }) {
            previous.removeValue(forKey: draggedFile.id)
        }
        shelfAnimationTask?.cancel()
        shelfAnimationTask = nil
        shelfDisplayLink?.invalidate()
        shelfDisplayLink = nil
        displayedFiles = files
        if selectedFileID != nil, !files.contains(where: { $0.id == selectedFileID }) {
            selectedFileID = nil
            controlledPreviewPanel?.orderOut(nil)
        }
        let remainingIDs = Set(files.map(\.id))
        let hasRemovals = previous.values.contains { !remainingIDs.contains($0.0.id) && $0.2 > 0.001 }
        let reflowDelay = hasRemovals ? Self.fileRemovalDuration : 0
        if files.count <= NotchAirDropLayout.columns, draggedFile == nil { isGridExpanded = false }
        verticalOffset = min(verticalOffset, max(0, CGFloat(gridRows - 1) * NotchAirDropLayout.rowStride + NotchAirDropLayout.tileHeight - filesViewportRect.height))
        var arrival: NSPoint?
        if let arrivalPoint, let window, returningFileID != nil || window.frame.contains(arrivalPoint) {
            arrival = convert(window.convertPoint(fromScreen: arrivalPoint), from: nil)
        }
        fileMotions = files.enumerated().map { index, file in
            let target = tileRect(at: index)
            let prior = previous.removeValue(forKey: file.id)
            let incoming = arrival.map { NSRect(x: $0.x - target.width / 2, y: $0.y - 32 - NotchAirDropLayout.iconSize / 2,
                                               width: target.width, height: target.height) }
                ?? target.offsetBy(dx: 0, dy: 24)
            return FileMotion(file: file, from: prior?.1 ?? incoming, to: target,
                              fromAlpha: prior?.2 ?? (file.id == returningFileID ? 1 : 0), toAlpha: 1,
                              fromScale: prior?.3 ?? 1, toScale: 1,
                              delay: reflowDelay, duration: Self.fileMotionDuration)
        }
        fileMotions += previous.values.map { file, frame, alpha, scale in
            FileMotion(file: file, from: frame, to: frame,
                       fromAlpha: alpha, toAlpha: 0, fromScale: scale, toScale: 0.5,
                       delay: 0, duration: Self.fileRemovalDuration)
        }
        fileMotionStartedAt = now
        animateShelfHeight(delay: reflowDelay)
        if !isExpanded || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            fileMotions = []
            invalidateShelf()
            return
        }
        cancelPendingCollapse()
        let displayTarget = NotchShelfDisplayLinkTarget()
        displayTarget.owner = self
        let link = displayLink(target: displayTarget, selector: #selector(NotchShelfDisplayLinkTarget.update(_:)))
        link.add(to: .main, forMode: .common)
        shelfDisplayLink = link
        let duration = fileMotions.map { $0.delay + $0.duration }.max() ?? 0
        shelfAnimationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.fileMotions = []
            self.shelfDisplayLink?.invalidate()
            self.shelfDisplayLink = nil
            self.shelfAnimationTask = nil
            self.invalidateShelf()
            self.scheduleCollapse()
        }
    }

    fileprivate func drawShelf() {
        if shelfHighlighted {
            NSColor.white.withAlphaComponent(0.75).setStroke()
            let border = NSBezierPath(roundedRect: shelfRect.insetBy(dx: 2, dy: 2), xRadius: 22, yRadius: 22)
            border.lineWidth = 2
            border.stroke()
        }
        let files = displayedFiles
        drawText(AppLocalization.text("Shelf"), in: NSRect(x: shelfRect.minX + 18, y: shelfRect.maxY - 31,
                                      width: 140, height: 19), size: 12, color: .white, alignment: .left)
        let visibleCount = files.filter { $0.id != draggedFile?.id }.count
        drawText("\(visibleCount)", in: NSRect(x: shelfRect.maxX - 60, y: shelfRect.maxY - 31,
                                            width: 40, height: 19), size: 11, color: .white.withAlphaComponent(0.6), alignment: .right)
        guard !files.isEmpty || !fileMotions.isEmpty else {
            drawText(AppLocalization.text("Drop files here"), in: filesRect.offsetBy(dx: 0, dy: 14),
                     size: 12, color: .white.withAlphaComponent(0.8))
            return
        }
    }

    fileprivate func drawShelfFiles() {
        let files = displayedFiles
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: filesViewportRect).addClip()
        if fileMotions.isEmpty {
            for (index, file) in files.enumerated() {
                drawFile(file, in: tileRect(at: index), alpha: 1)
            }
        } else {
            let now = CACurrentMediaTime()
            for motion in fileMotions {
                let (tile, alpha, scale) = sampledMotion(motion, at: now)
                drawFile(motion.file, in: tile, alpha: alpha, scale: scale)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawFile(_ file: NotchShelfFile, in tile: NSRect, alpha: CGFloat, scale: CGFloat = 1) {
        guard file.id != draggedFile?.id, tile.intersects(filesViewportRect) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(alpha)
        let transform = NSAffineTransform()
        transform.translateX(by: tile.midX, yBy: tile.midY)
        transform.scale(by: scale)
        transform.translateX(by: -tile.midX, yBy: -tile.midY)
        transform.concat()
        if file.id == selectedFileID {
            NSColor.white.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: tile.insetBy(dx: 0, dy: 2), xRadius: 10, yRadius: 10).fill()
        }
        let iconSize = NotchAirDropLayout.iconSize
        NSGraphicsContext.current?.cgContext.setAlpha(1)
        file.icon.draw(in: NSRect(x: tile.midX - iconSize / 2, y: tile.minY + 32, width: iconSize, height: iconSize),
                       from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        NSGraphicsContext.current?.cgContext.setAlpha(alpha)
        drawText(file.url.lastPathComponent,
                 in: NSRect(x: tile.minX + 2, y: tile.minY + 7, width: tile.width - 4, height: 18),
                 size: 10, color: .white.withAlphaComponent(0.9))
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawText(_ text: String, in rect: NSRect, size: CGFloat,
                          color: NSColor, alignment: NSTextAlignment = .center) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingMiddle
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            .foregroundColor: color, .paragraphStyle: paragraph
        ])
        label.draw(in: NSRect(x: rect.minX, y: rect.midY - 8, width: rect.width, height: 17))
    }

    override func scrollWheel(with event: NSEvent) {
        guard isShelfGridExpanded, fileMotions.isEmpty, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return }
        let maximum = max(0, CGFloat(gridRows - 1) * NotchAirDropLayout.rowStride + NotchAirDropLayout.tileHeight - filesViewportRect.height)
        verticalOffset = min(maximum, max(0, verticalOffset - event.scrollingDeltaY))
        needsDisplay = true
        invalidateShelf()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mouseDownPoint = point
        pressedFile = file(at: point)
        selectedFileID = pressedFile?.id
        window?.makeKey()
        window?.makeFirstResponder(self)
        invalidateShelf()
        if event.clickCount == 2, let file = pressedFile {
            resetFileHover()
            NSWorkspace.shared.open(file.url)
            pressedFile = nil
        } else if isPreviewVisible {
            controlledPreviewPanel?.reloadData()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if moveSelection(with: event) { return }
        if event.keyCode == 49, !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            super.keyDown(with: event)
        } else if event.keyCode == 49 {
            if !event.isARepeat { toggleQuickLook() }
        } else if event.keyCode == 53 {
            closeQuickLook()
            selectedFileID = nil
            invalidateShelf()
        } else {
            super.keyDown(with: event)
        }
    }

    private func moveSelection(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, (123...126).contains(event.keyCode),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              !displayedFiles.isEmpty else { return false }
        let columns = NotchAirDropLayout.columns
        let current = displayedFiles.firstIndex { $0.id == selectedFileID }
        var next = current ?? 0
        if let current {
            switch event.keyCode {
            case 123: if current % columns > 0 { next -= 1 }
            case 124: if current % columns < columns - 1 { next = min(current + 1, displayedFiles.count - 1) }
            case 125: if (current / columns + 1) * columns < displayedFiles.count {
                next = min(current + columns, displayedFiles.count - 1)
            }
            case 126: next = max(current - columns, current % columns)
            default: break
            }
        }
        selectedFileID = displayedFiles[next].id
        resetFileHover()
        if next >= columns, !isShelfGridExpanded {
            isGridExpanded = true
            animateShelfHeight()
        }
        let bottomInset: CGFloat = displayedFiles.count > columns ? 32 : 13
        let viewportHeight = isShelfGridExpanded ? targetShelfHeight - 41 - bottomInset : filesViewportRect.height
        let rowBottom = CGFloat(next / columns) * NotchAirDropLayout.rowStride + NotchAirDropLayout.tileHeight
        verticalOffset = max(0, min(verticalOffset, rowBottom - NotchAirDropLayout.tileHeight))
        verticalOffset = max(verticalOffset, rowBottom - viewportHeight)
        invalidateShelf()
        if isPreviewVisible { controlledPreviewPanel?.reloadData() }
        return true
    }

    private func toggleQuickLook() {
        guard let file = selectedFile, FileManager.default.fileExists(atPath: file.url.path) else { return }
        resetFileHover()
        guard let panel = QLPreviewPanel.shared() else { return }
        if isPreviewVisible {
            closeQuickLook()
        } else {
            // The shelf is nonactivating; Quick Look needs this app to own
            // keyboard focus before it replaces the shelf as the key window.
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKey()
            window?.makeFirstResponder(self)
            panel.updateController()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func closeQuickLook() {
        controlledPreviewPanel?.orderOut(nil)
        guard let window, window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(self)
    }

    private func handlePreviewKeyEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if event.keyCode == 49 || event.keyCode == 53 {
            if !event.isARepeat { closeQuickLook() }
            return true
        }
        return moveSelection(with: event)
    }

    private func removePreviewKeyMonitor() {
        if let previewKeyMonitor { NSEvent.removeMonitor(previewKeyMonitor) }
        previewKeyMonitor = nil
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { selectedFile != nil }
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            controlledPreviewPanel = panel
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            removePreviewKeyMonitor()
            previewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let preview = self.controlledPreviewPanel, preview.isVisible,
                      event.window === preview || (event.window === self.window && preview.isKeyWindow)
                else { return event }
                return self.handlePreviewKeyEvent(event) ? nil : event
            }
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            controlledPreviewPanel = nil
            removePreviewKeyMonitor()
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selectedFile == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        selectedFile?.url as NSURL?
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        handlePreviewKeyEvent(event)
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let window,
              let index = displayedFiles.firstIndex(where: { $0.url == item.previewItemURL }) else { return .zero }
        let tile = tileRect(at: index)
        let size = NotchAirDropLayout.iconSize
        let icon = NSRect(x: tile.midX - size / 2, y: tile.minY + 32, width: size, height: size)
        return window.convertToScreen(convert(icon, to: nil))
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: (any QLPreviewItem)!,
                      contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        guard let file = displayedFiles.first(where: { $0.url == item.previewItemURL }) else { return nil }
        contentRect?.pointee = NSRect(origin: .zero, size: file.icon.size)
        return file.icon
    }

    override func mouseUp(with event: NSEvent) {
        pressedFile = nil
        mouseDownPoint = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard draggedFile == nil, let file = pressedFile, let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            NSSound.beep()
            pressedFile = nil
            return
        }
        let iconFrame = liftShelfFile(file)
        let item = NSDraggingItem(pasteboardWriter: file.url as NSURL)
        item.setDraggingFrame(iconFrame, contents: file.icon)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        // The shelf restores the icon and opens its original slot together.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    private func liftShelfFile(_ file: NotchShelfFile) -> NSRect {
        let index = displayedFiles.firstIndex(where: { $0.id == file.id }) ?? 0
        let tile = fileMotions.first(where: { $0.file.id == file.id })
            .map { sampledMotion($0, at: CACurrentMediaTime()).0 } ?? tileRect(at: index)
        let size = NotchAirDropLayout.iconSize
        let iconFrame = NSRect(x: tile.midX - size / 2, y: tile.minY + 32, width: size, height: size)
        let screenFrame = window?.convertToScreen(convert(iconFrame, to: nil))
        draggedFile = file
        draggedFileIndex = controller?.shelfFiles.firstIndex(where: { $0.id == file.id })
        resetFileHover()
        invalidateShelf()
        pressedFile = nil
        cancelPendingCollapse()
        controller?.removeFromShelf(file.id)
        if let window, let screenFrame { return convert(window.convertFromScreen(screenFrame), from: nil) }
        return iconFrame
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .move : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let file = draggedFile
        let index = draggedFileIndex
        draggedFile = nil
        draggedFileIndex = nil
        if !operation.contains(.move), let file, let index {
            controller?.restoreToShelf(file, at: index, from: screenPoint)
            selectedFileID = file.id
        }
        if displayedFiles.count <= NotchAirDropLayout.columns { isGridExpanded = false }
        setDragGridExpanded(false)
        animateShelfHeight()
        invalidateShelf()
        mouseDownPoint = nil
        scheduleCollapse()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let file = file(at: convert(event.locationInWindow, from: nil)) else { return nil }
        let menu = NSMenu()
        menu.delegate = self
        let reveal = NSMenuItem(title: AppLocalization.text("Show in Finder"), action: #selector(revealShelfFile(_:)), keyEquivalent: "")
        reveal.target = self
        reveal.representedObject = file.url
        menu.addItem(reveal)
        let copyPath = NSMenuItem(title: AppLocalization.text("Copy Path"), action: #selector(copyShelfFilePath(_:)), keyEquivalent: "")
        copyPath.target = self
        copyPath.representedObject = file.url
        menu.addItem(copyPath)
        menu.addItem(.separator())
        let item = NSMenuItem(title: AppLocalization.text("Remove from Shelf"), action: #selector(removeShelfReference(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = file.id
        menu.addItem(item)
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        resetFileHover()
        isContextMenuOpen = true
        cancelPendingCollapse()
    }

    func menuDidClose(_ menu: NSMenu) {
        isContextMenuOpen = false
        scheduleCollapse()
    }

    @objc private func revealShelfFile(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func copyShelfFilePath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        copyFilePath(url)
    }

    fileprivate func copyFilePath(_ url: URL, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    @objc private func removeShelfReference(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller?.removeFromShelf(id)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        resetFileHover()
        guard canAcceptDrag(sender) else {
            return []
        }

        cancelPendingCollapse()
        isReceivingDrag = true
        updateDropHighlight(sender)
        expandIfNeeded()
        setDragGridExpanded(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canAcceptDrag(sender) else {
            isReceivingDrag = false
            setDragGridExpanded(false)
            shelfHighlighted = false
            needsDisplay = true
            scheduleCollapse()
            return []
        }

        cancelPendingCollapse()
        isReceivingDrag = true
        updateDropHighlight(sender)
        expandIfNeeded()
        setDragGridExpanded(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isReceivingDrag = false
        setDragGridExpanded(false)
        shelfHighlighted = false
        needsDisplay = true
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

        if shelfRect.contains(convert(sender.draggingLocation, from: nil)) {
            controller?.store(fileURLs, arrivalPoint: window.convertPoint(toScreen: sender.draggingLocation))
        } else {
            controller?.sendViaAirDrop(fileURLs, from: window)
        }
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isReceivingDrag = false
        setDragGridExpanded(false)
        shelfHighlighted = false
        needsDisplay = true
        scheduleCollapse()
    }

    private func expandIfNeeded() {
        guard let window = window as? NotchAirDropWindow else { return }
        controller?.expand(window: window)
    }

    private func scheduleCollapse() {
        guard collapseTask == nil, fileMotions.isEmpty, !isContextMenuOpen else { return }
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.collapseTask = nil
            self.collapseIfPointerIsOutside(at: NSEvent.mouseLocation)
        }
    }

    private func cancelPendingCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
    }

    private func canAcceptDrag(_ sender: NSDraggingInfo) -> Bool {
        guard !(sender.draggingSource is NotchAirDropDropView),
              sender.draggingSourceOperationMask.contains(.copy) else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        return containsFileURLs(sender.draggingPasteboard)
            && (isInsideExpandedNotch(sender) || (isExpanded && shelfRect.contains(point)))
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
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            expansionProgress = target
            expansionVelocity = 0
            if target == 0 { window?.ignoresMouseEvents = true }
            return
        }
        animationTask = Task { [weak self] in
            var previousTime = CACurrentMediaTime()
            while !Task.isCancelled {
                guard let self else { return }
                let now = CACurrentMediaTime()
                let dt = CGFloat(min(0.032, max(0.001, now - previousTime)))
                previousTime = now
                // Carry velocity through direction changes rather than restarting
                // the spring when a drag or hover reverses the transition.
                let acceleration = 360 * (target - self.expansionProgress) - 26 * self.expansionVelocity
                self.expansionVelocity += acceleration * dt
                self.expansionProgress += self.expansionVelocity * dt
                if abs(target - self.expansionProgress) < 0.001 && abs(self.expansionVelocity) < 0.01 {
                    self.expansionProgress = target
                    self.expansionVelocity = 0
                    if target == 0 { self.window?.ignoresMouseEvents = true }
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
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
        let title = NSAttributedString(
            string: AppLocalization.text("Drop to AirDrop"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        title.draw(at: NSPoint(x: rect.midX - title.size().width / 2, y: rect.midY - 5))

        let subtitle = NSAttributedString(
            string: AppLocalization.text("Drop files here"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.68)
            ]
        )
        subtitle.draw(at: NSPoint(x: rect.midX - subtitle.size().width / 2, y: rect.midY - 34))
    }

    private static func easeOutCubic(_ value: CGFloat) -> CGFloat {
        let inverse = 1 - value
        return 1 - (inverse * inverse * inverse)
    }

}
