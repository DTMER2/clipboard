// Appended to the production notch source by scripts/check-notch-shelf.
// Uses isolated pasteboards and files; never touches clipboard history.
@MainActor
private final class ShelfTestDrag: NSObject, @preconcurrency NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = [.copy, .move]
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard(name: .init("NotchShelfChecks-\(UUID())"))
    var draggingSource: Any?
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@main
private enum NotchShelfChecks {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults(suiteName: "NotchShelfChecks-\(UUID())")!
        let controller = NotchAirDropController(settings: AppSettings(userDefaults: defaults))
        NotchAirDropDropView.checkDisplayVariants(controller: controller)
        let window = NotchAirDropWindow(screen: NSScreen.main!, controller: controller)
        window.setFrame(NSRect(origin: .zero, size: NotchAirDropLayout.canvasSize), display: false)
        let view = window.dropView!
        view.frame = NSRect(origin: .zero, size: NotchAirDropLayout.canvasSize)
        if let screen = NSScreen.main, let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            let size = NotchAirDropLayout.collapsedSize(for: screen)
            precondition(size.width == right.minX - left.maxX && size.height == screen.safeAreaInsets.top)
        }
        let inside = NSPoint(x: view.bounds.midX, y: view.bounds.maxY - 1)
        let outside = NSPoint(x: -20, y: inside.y)

        view.updatePointer(at: inside, now: 10, pressedButtons: 0)
        view.updatePointer(at: NSPoint(x: inside.x + 30, y: inside.y), now: 10.5, pressedButtons: 0)
        view.updatePointer(at: NSPoint(x: inside.x, y: view.bounds.maxY), now: 10.99, pressedButtons: 0)
        precondition(!view.isExpanded, "Hover must wait one full second")
        view.checkHover(startedAt: 10)
        view.updatePointer(at: outside, now: 11, pressedButtons: 0)
        view.updatePointer(at: inside, now: 12, pressedButtons: 0)
        view.updatePointer(at: inside, now: 12.99, pressedButtons: 0)
        precondition(!view.isExpanded, "Leaving must reset the hover timer")
        view.updatePointer(at: inside, now: 13, pressedButtons: 0)
        precondition(view.isExpanded, "One second must expand the notch")
        view.checkExpandedPointerRegion()
        controller.collapse(window: window)
        view.updatePointer(at: inside, now: 15, pressedButtons: 1)
        view.updatePointer(at: inside, now: 17, pressedButtons: 1)
        precondition(!view.isExpanded, "Dragging must not use the hover timer")
        try await view.checkCustomHover(controller: controller, window: window, inside: inside)

        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("work/notch-checks-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("original.txt")
        let moved = root.appendingPathComponent("moved.txt")
        let content = Data("Shelf reference integrity".utf8)
        try content.write(to: original)
        let drag = ShelfTestDrag()
        drag.draggingDestinationWindow = window
        drag.draggingPasteboard.writeObjects([original as NSURL])
        drag.draggingLocation = NSPoint(x: 170, y: 70)
        precondition(view.draggingEntered(drag).isEmpty, "Shelf must not enlarge the old activation area")
        drag.draggingLocation = NSPoint(x: 170, y: 200)
        precondition(view.draggingEntered(drag) == .copy && view.isExpanded,
                     "File drag must expand immediately in the old notch area")
        drag.draggingLocation = NSPoint(x: 170, y: 70)
        precondition(view.draggingUpdated(drag) == .copy)
        precondition(view.performDragOperation(drag))
        view.draggingEnded(drag)
        view.synchronizeShelf()
        view.checkShelfAnimation(itemCount: 1)
        precondition(controller.shelfFiles.count == 1)
        let storedContent = try Data(contentsOf: original)
        precondition(storedContent == content, "Storing must not move or change the source")
        controller.store([original])
        precondition(controller.shelfFiles.count == 1, "Duplicate drops must not duplicate references")

        let session = NSDraggingSession()
        precondition(view.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == .move)
        precondition(view.draggingSession(session, sourceOperationMaskFor: .withinApplication).isEmpty)
        view.completeShelfDrag(controller.shelfFiles[0], operation: [])
        precondition(controller.shelfFiles.count == 1, "Cancelled drags must retain the reference")
        let file = controller.shelfFiles[0]
        controller.removeFromShelf(file.id)
        view.synchronizeShelf()
        view.checkShelfAnimation(itemCount: 0)
        precondition(FileManager.default.fileExists(atPath: original.path), "Removing a reference must preserve the file")
        controller.store([original])
        let stored = controller.shelfFiles[0]
        view.completeShelfDrag(stored, operation: .move)
        precondition(controller.shelfFiles.isEmpty, "Accepted moves must immediately release the shelf reference")
        let sourceContent = try Data(contentsOf: original)
        precondition(sourceContent == content, "Drag completion must leave filesystem operations to the destination")
        try FileManager.default.moveItem(at: original, to: moved)
        let movedContent = try Data(contentsOf: moved)
        precondition(movedContent == content)
        let second = root.appendingPathComponent("second.txt")
        try content.write(to: second)
        view.checkRemovalBeforeReflow(controller: controller, files: [moved, second])
        let gridFiles = try (1...5).map { index in
            let url = root.appendingPathComponent("grid-\(index).txt")
            try content.write(to: url)
            return url
        }
        try await view.checkLiftAndReturn(controller: controller, files: Array(gridFiles.prefix(3)))
        try await view.checkGridAndPaths(controller: controller, files: gridFiles)
        try await view.checkSpringReversal()
        view.stopAnimations()
        drag.draggingPasteboard.releaseGlobally()
        print("PASS: notched/flat display glow and hover, four columns, five-file grid trigger, anchored expansion, hover path hint, copy path, selection, Quick Look data source, Finder menu, hover retention, removal animations, spring continuity and file integrity")
    }
}

extension NotchAirDropController {
    fileprivate func useTestWindow(_ window: NotchAirDropWindow?) {
        dropWindows = window.map { [$0] } ?? []
    }
}

extension NotchAirDropDropView {
    fileprivate func checkCustomHover(controller: NotchAirDropController, window: NotchAirDropWindow, inside: NSPoint) async throws {
        controller.useTestWindow(window)
        defer { controller.useTestWindow(nil) }
        controller.settings.notchHoverDelay = 2.5
        controller.settings.accentColorHex = "FF8000"
        try await Task.sleep(for: .milliseconds(20))
        precondition(hoverOutline.strokeColor == NSColor.white.cgColor, "Accent changes must not recolor the notch")
        controller.settings.notchGlowColorHex = "00FF00"
        try await Task.sleep(for: .milliseconds(20))
        updatePointer(at: inside, now: 20, pressedButtons: 0)
        precondition(hoverOutline.animation(forKey: "hoverProgress")?.duration == 2.5,
                     "The glow must use the configured delay")
        precondition(hoverOutline.strokeColor == controller.settings.notchGlowColor.cgColor)
        updatePointer(at: inside, now: 22.49, pressedButtons: 0)
        precondition(!isExpanded)
        updatePointer(at: inside, now: 22.5, pressedButtons: 0)
        precondition(isExpanded, "Configured delay must control opening")
        controller.collapse(window: window)
        controller.settings.notchHoverDelay = 1
        controller.settings.accentColorHex = ""
        controller.settings.notchGlowColorHex = ""
        try await Task.sleep(for: .milliseconds(20))
        precondition(hoverOutline.strokeColor == NSColor.white.cgColor)
    }

    fileprivate func completeShelfDrag(_ file: NotchShelfFile, operation: NSDragOperation) {
        _ = liftShelfFile(file)
        synchronizeShelf()
        precondition(controller?.shelfFiles.contains(where: { $0.id == file.id }) == false,
                     "Lifting must take the item out of the shelf")
        draggingSession(NSDraggingSession(), endedAt: .zero, operation: operation)
        synchronizeShelf()
        precondition(draggedFile == nil && draggedFileIndex == nil, "Completion must clear the active drag")
    }

    fileprivate func checkLiftAndReturn(controller: NotchAirDropController, files: [URL]) async throws {
        controller.useTestWindow(window as? NotchAirDropWindow)
        defer { controller.useTestWindow(nil) }
        controller.store([files[0]])
        controller.store([files[1], files[2], files[1]])
        precondition(controller.shelfFiles.map(\.url) == [files[1], files[2], files[0]],
                     "New files must go first, preserving batch order and suppressing duplicates")
        synchronizeShelf()
        isExpanded = true
        pointerWasInside = true
        isContextMenuOpen = true
        try await Task.sleep(for: .milliseconds(650))
        let originalOrder = controller.shelfFiles.map(\.id)
        let lifted = controller.shelfFiles[1]
        let following = controller.shelfFiles[2]
        let originalTile = window!.convertToScreen(tileRect(at: 1))
        let followingTile = window!.convertToScreen(tileRect(at: 2))
        _ = liftShelfFile(lifted)
        synchronizeShelf()
        precondition(controller.shelfFiles.map(\.id) == [originalOrder[0], originalOrder[2]])
        precondition(!fileMotions.contains(where: { $0.file.id == lifted.id }),
                     "The lifted icon must not leave a shrinking duplicate behind")
        let closing = fileMotions.first { $0.file.id == following.id }!
        precondition(closing.from != closing.to && window!.convertToScreen(closing.to) == originalTile && closing.delay == 0,
                     "The following item must immediately animate into the vacated slot")
        try await Task.sleep(for: .milliseconds(650))
        draggingSession(NSDraggingSession(), endedAt: originalTile.origin, operation: [])
        synchronizeShelf()
        precondition(controller.shelfFiles.map(\.id) == originalOrder, "Returning must restore the original order")
        let returning = fileMotions.first { $0.file.id == lifted.id }!
        let opening = fileMotions.first { $0.file.id == following.id }!
        precondition(window!.convertToScreen(returning.to) == originalTile
                     && window!.convertToScreen(opening.from) == originalTile
                     && window!.convertToScreen(opening.to) == followingTile,
                     "Returning must animate back into its original slot while the neighbor makes room")
        for releasePoint in [NSPoint(x: window!.frame.minX + 12, y: window!.frame.maxY - 12),
                             NSPoint(x: window!.frame.maxX - 12, y: window!.frame.minY + 12),
                             NSPoint(x: window!.frame.maxX + 100, y: window!.frame.minY - 100)] {
            try await Task.sleep(for: .milliseconds(650))
            _ = liftShelfFile(lifted)
            try await Task.sleep(for: .milliseconds(650))
            draggingSession(NSDraggingSession(), endedAt: releasePoint, operation: [])
            precondition(controller.shelfFiles.map(\.id) == originalOrder)
            let motion = fileMotions.first { $0.file.id == lifted.id }!
            let start = window!.convertToScreen(motion.from)
            precondition(abs(start.midX - releasePoint.x) < 0.01
                         && abs(start.minY + 32 + NotchAirDropLayout.iconSize / 2 - releasePoint.y) < 0.01,
                         "Return must start at the release point, including outside the shelf")
            precondition(window!.convertToScreen(motion.to) == originalTile && motion.fromAlpha == 1)
            let peak = sampledMotion(motion, at: fileMotionStartedAt + 0.2).0
            precondition(hypot(peak.minX - motion.from.minX, peak.minY - motion.from.minY)
                         > hypot(motion.to.minX - motion.from.minX, motion.to.minY - motion.from.minY),
                         "Returning to the original slot must have spring overshoot")
        }
        for file in controller.shelfFiles { controller.removeFromShelf(file.id) }
        synchronizeShelf()
        try await Task.sleep(for: .milliseconds(650))
        isContextMenuOpen = false
    }

    fileprivate static func checkDisplayVariants(controller: NotchAirDropController) {
        for hasNotch in [false, true] {
            let size = hasNotch ? NSSize(width: 188, height: 34) : NotchAirDropLayout.collapsedSize
            let view = NotchAirDropDropView(controller: controller, collapsedSize: size, hasCameraNotch: hasNotch)
            let host = NSWindow(contentRect: NSRect(origin: .zero, size: NotchAirDropLayout.canvasSize),
                                styleMask: .borderless, backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            host.contentView = view
            view.frame = NSRect(origin: .zero, size: NotchAirDropLayout.canvasSize)
            let path = view.hoverOutlinePath().boundingBoxOfPath
            if hasNotch {
                precondition(path.height > size.height && path.width > size.width,
                             "Camera notch glow must remain outside its physical cutout")
            } else {
                precondition(path.width == NotchAirDropLayout.expandedSize.width && path.height == 0,
                             "Flat displays must glow along one line spanning the expanded panel")
                precondition(path.maxY + view.hoverOutline.lineWidth / 2 == view.bounds.maxY,
                             "The glow must remain inside the top screen edge")
            }
            for x in [view.bounds.midX - size.width / 2, view.bounds.midX + size.width / 2] {
                view.resetHover()
                let point = host.convertPoint(toScreen: view.convert(NSPoint(x: x, y: view.bounds.maxY), to: nil))
                view.updatePointer(at: point, now: 20, pressedButtons: 0)
                view.checkHover(startedAt: 20)
            }
            let outside = host.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.maxY - size.height - 1), to: nil))
            view.updatePointer(at: outside, now: 20.5, pressedButtons: 0)
            precondition(view.hoverStartedAt == nil && view.hoverTrack.opacity == 0)
            view.stopAnimations()
            host.close()
        }
    }

    fileprivate func checkGridAndPaths(controller: NotchAirDropController, files: [URL]) async throws {
        cancelPendingCollapse()
        isExpanded = true
        controller.store(files)
        synchronizeShelf()
        try await Task.sleep(for: .milliseconds(800))
        cancelPendingCollapse()
        isExpanded = true
        precondition(!gridToggle.isHidden && !isGridExpanded)
        precondition(tileRect(at: 3).intersects(filesViewportRect))
        precondition(!tileRect(at: 4).intersects(filesViewportRect), "Compact shelf must show four files")
        let top = window!.frame.maxY
        let firstScreenPoint = window!.convertPoint(toScreen: NSPoint(x: tileRect(at: 0).midX, y: tileRect(at: 0).midY))
        let hoverTime = CACurrentMediaTime()
        updatePointer(at: firstScreenPoint, now: hoverTime, pressedButtons: 0)
        updatePointer(at: firstScreenPoint, now: hoverTime + 0.36, pressedButtons: 0)
        precondition(pathHintLabel.stringValue == files[0].path, "Hover must expose the original path")
        let event = NSEvent.mouseEvent(with: .rightMouseDown,
                                      location: window!.convertPoint(fromScreen: firstScreenPoint),
                                      modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let items = menu(for: event)!.items
        let reveal = items.first!
        precondition(reveal.action == NSSelectorFromString("revealShelfFile:") && reveal.representedObject as? URL == files[0])
        precondition(items[1].action == NSSelectorFromString("copyShelfFilePath:") && items[1].representedObject as? URL == files[0])
        precondition(items.last?.title == AppLocalization.text("Remove from Shelf"))
        let pasteboard = NSPasteboard(name: .init("NotchPathChecks-\(UUID())"))
        copyFilePath(files[0], to: pasteboard)
        precondition(pasteboard.string(forType: .string) == files[0].path)
        pasteboard.releaseGlobally()
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: event.locationInWindow,
                                      modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        mouseDown(with: click)
        precondition(selectedFileID == controller.shelfFiles[0].id)
        precondition(numberOfPreviewItems(in: nil) == 1)
        precondition(previewPanel(nil, previewItemAt: 0)?.previewItemURL == files[0])
        let repeatedSpace = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: window!.windowNumber, context: nil, characters: " ",
                                            charactersIgnoringModifiers: " ", isARepeat: true, keyCode: 49)!
        keyDown(with: repeatedSpace)
        precondition(!isPreviewVisible, "Holding Space must not repeatedly toggle Quick Look")
        precondition(handlePreviewKeyEvent(repeatedSpace), "Quick Look must consume repeated Space")
        let commandSpace = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: window!.windowNumber, context: nil, characters: " ",
                                           charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        precondition(!handlePreviewKeyEvent(commandSpace), "System shortcuts must remain outside Quick Look toggling")
        mouseUp(with: click)
        resetFileHover()
        precondition(pathHintLabel.stringValue.isEmpty)
        gridToggle.performClick(nil)
        try await Task.sleep(for: .milliseconds(800))
        precondition(isGridExpanded && window!.frame.maxY == top, "Grid must expand downward without moving the notch")
        precondition(tileRect(at: 4).intersects(filesViewportRect) && shelfHeight > NotchAirDropLayout.shelfHeight + 24)
        let firstAfter = window!.convertPoint(toScreen: NSPoint(x: tileRect(at: 0).midX, y: tileRect(at: 0).midY))
        precondition(firstAfter == firstScreenPoint, "The first file must remain in place during expansion")
        func arrow(_ key: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: window!.windowNumber, context: nil, characters: "",
                                        charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)!
            keyDown(with: event)
        }
        arrow(124)
        precondition(selectedFileID == controller.shelfFiles[1].id, "Right must select the adjacent column")
        arrow(123)
        precondition(selectedFileID == controller.shelfFiles[0].id)
        arrow(125)
        precondition(selectedFileID == controller.shelfFiles[4].id, "Down must select the next row")
        arrow(126)
        precondition(selectedFileID == controller.shelfFiles[0].id)
        let source = previewPanel(nil, sourceFrameOnScreenFor: files[0] as NSURL)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(source.width == NotchAirDropLayout.iconSize && source.height == source.width,
                         "Quick Look must zoom from the file icon")
        }
        precondition(previewPanel(nil, transitionImageFor: files[0] as NSURL, contentRect: nil) is NSImage)
        let fifth = tileRect(at: 4)
        let fifthPoint = window!.convertPoint(toScreen: NSPoint(x: fifth.midX, y: fifth.midY))
        updatePointer(at: fifthPoint, now: hoverTime + 1, pressedButtons: 0)
        updatePointer(at: fifthPoint, now: hoverTime + 1.36, pressedButtons: 0)
        precondition(pathHintLabel.stringValue == files[4].path && isExpanded)
        controller.removeFromShelf(controller.shelfFiles[4].id)
        synchronizeShelf()
        try await Task.sleep(for: .milliseconds(900))
        precondition(gridToggle.isHidden && !isGridExpanded, "Four files must restore the compact shelf")
        let drag = ShelfTestDrag()
        drag.draggingDestinationWindow = window
        drag.draggingLocation = NSPoint(x: expandedNotchRect().midX, y: expandedNotchRect().midY)
        drag.draggingPasteboard.writeObjects([files[0] as NSURL])
        precondition(draggingEntered(drag) == .copy)
        precondition(isDragGridExpanded && targetShelfHeight >= NotchAirDropLayout.shelfHeight + NotchAirDropLayout.rowStride,
                     "Dragging with exactly four files must open an extra row")
        draggingExited(drag)
        precondition(!isDragGridExpanded && !isGridExpanded, "Drag exit must restore the compact state")
        drag.draggingPasteboard.releaseGlobally()
        for file in controller.shelfFiles { controller.removeFromShelf(file.id) }
        synchronizeShelf()
    }

    fileprivate func checkExpandedPointerRegion() {
        let points = [NSPoint(x: bounds.midX, y: bounds.maxY),
                      NSPoint(x: expandedNotchRect().minX, y: bounds.maxY),
                      NSPoint(x: expandedNotchRect().maxX, y: bounds.maxY),
                      NSPoint(x: expandedNotchRect().minX + 4, y: expandedNotchRect().midY),
                      NSPoint(x: shelfRect.midX, y: shelfRect.midY),
                      NSPoint(x: shelfRect.midX, y: shelfRect.maxY + 4)]
        for _ in 0..<5 {
            for point in points {
                let screenPoint = window!.convertPoint(toScreen: convert(point, to: nil))
                updatePointer(at: screenPoint, pressedButtons: 0)
                collapseIfPointerIsOutside(at: screenPoint)
                precondition(isExpanded && pointerWasInside && collapseTask == nil,
                             "Expanded area, shelf, gap and top edge must keep the notch open")
            }
        }
        pointerWasInside = false
        collapseIfPointerIsOutside(at: window!.convertPoint(toScreen: points[0]))
        precondition(isExpanded, "Delayed collapse must read current position, not stale hover state")
        collapseIfPointerIsOutside(at: NSPoint(x: -100, y: -100))
        precondition(!isExpanded, "Leaving the whole expanded area must allow collapse")
    }

    fileprivate func checkRemovalBeforeReflow(controller: NotchAirDropController, files: [URL]) {
        controller.store(files)
        isExpanded = true
        synchronizeShelf()
        shelfAnimationTask?.cancel()
        fileMotions = []
        let first = controller.shelfFiles[0]
        let second = controller.shelfFiles[1]
        let originalWindowFrame = window!.frame
        precondition(tileRect(at: 0).minX == shelfRect.minX + 12, "First file must keep its original position")
        precondition(filesViewportRect.width == shelfRect.width, "File viewport must extend to both edges")
        precondition(shelfFileContent.layer?.mask === fileEdgeMask)
        controller.removeFromShelf(first.id)
        synchronizeShelf()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let outgoing = fileMotions.first { $0.file.id == first.id }!
        let remaining = fileMotions.first { $0.file.id == second.id }!
        let halfway = fileMotionStartedAt + Self.fileRemovalDuration / 2
        let (exitFrame, exitAlpha, exitScale) = sampledMotion(outgoing, at: halfway)
        precondition(exitFrame == outgoing.from && exitAlpha > 0 && exitAlpha < 1 && exitScale < 1,
                     "Removal must shrink and fade in place")
        let (heldFrame, _, _) = sampledMotion(remaining, at: halfway)
        precondition(heldFrame == remaining.from, "Other files must wait for removal to finish")
        let afterExit = fileMotionStartedAt + Self.fileRemovalDuration + 0.001
        precondition(sampledMotion(outgoing, at: afterExit).1 == 0)
        precondition(sampledMotion(outgoing, at: afterExit).2 == 0.5)
        precondition(window!.frame == originalWindowFrame, "Removing a file within one row must not resize the window")
        precondition(shelfDisplayLink != nil, "Shelf animations must render in sync with the display")
        let shifted = sampledMotion(remaining, at: afterExit + 0.1).0
        precondition(shifted.minX < remaining.from.minX && shifted.minX > remaining.to.minX,
                     "Reflow must animate only after the outgoing file disappears")
        let end = fileMotionStartedAt + Self.fileRemovalDuration + Self.fileMotionDuration + 0.001
        precondition(sampledMotion(remaining, at: end).0 == remaining.to)
        let springPeak = sampledMotion(remaining, at: afterExit + 0.2).0
        precondition(springPeak.minX < remaining.to.minX, "Reflow must have a damped spring overshoot")
        shelfAnimationTask?.cancel()
        shelfAnimationTask = nil
        fileMotions = []
        controller.removeFromShelf(second.id)
    }

    fileprivate func checkHover(startedAt: CFTimeInterval) {
        precondition(hoverStartedAt == startedAt, "Movement, including the top screen edge, must not restart dwell")
        precondition(hoverTrack.opacity == 1 && hoverOutline.animation(forKey: "hoverProgress") != nil)
        precondition(hoverTrack.strokeColor!.alpha < 0.2, "The full outline must remain dim")
    }

    fileprivate func checkShelfAnimation(itemCount: Int) {
        precondition(displayedFiles.count == itemCount)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(!fileMotions.isEmpty, "Adding and removing references must animate")
        }
        if #available(macOS 26.0, *) {
            precondition(shelfSurface is NSGlassEffectView)
            precondition((shelfSurface as! NSGlassEffectView).contentView === shelfContent)
        }
    }

    fileprivate func checkSpringReversal() async throws {
        stopAnimations()
        expansionProgress = 0
        expansionVelocity = 0
        animateExpansion(to: 1)
        try await Task.sleep(for: .milliseconds(80))
        let position = expansionProgress
        let velocity = expansionVelocity
        animateExpansion(to: 0)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(expansionProgress == position && expansionVelocity == velocity,
                         "Reversing the spring must preserve position and velocity")
        }
        try await Task.sleep(for: .milliseconds(900))
        precondition(expansionProgress == 0 && expansionVelocity == 0, "The spring must settle fully")
    }
}
