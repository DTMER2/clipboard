// Appended to QuickPanelView.swift so the checks exercise the actual presenter.
private struct PreviewCheckCopy: CopyServiceProtocol {
    func copyItem(id: UUID) async throws {}
    func copyRaw(payload: CopyPayload) async throws {}
}

private final class PreviewCheckRepository: ClipboardRepositoryProtocol {
    var fixtures: [ClipboardItem] = []
    func append(_ payload: ClipboardPayload) throws -> ClipboardItem { fatalError() }
    func recent(limit: Int) throws -> [ClipboardItem] { Array(fixtures.prefix(limit)) }
    func pin(id: UUID, pinned: Bool) throws {}
    func delete(id: UUID) throws {}
    func clearAll() throws {}
    func item(id: UUID) throws -> ClipboardItem? { nil }
    func setSnapshotError(_ message: String?) {}
}

extension QuickPanelView {
    @MainActor
    fileprivate static func checkScrolling() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/preview-checks", isDirectory: true)
        let store = FileBackedBinaryStore(baseFolderURL: folder)
        let reference = store.reference(forFileURL: folder.appendingPathComponent("large-image.png"))
        let repository = PreviewCheckRepository()
        repository.fixtures = (0..<300).map {
            ClipboardItem(kind: .image, binaryRef: reference, contentHash: "image-\($0)", byteSize: 1)
        }
        let model = QuickPanelViewModel(repository: repository, copyService: PreviewCheckCopy())
        model.prepareForPresentation()
        let settings = AppSettings(userDefaults: UserDefaults(suiteName: "MacClipboard.PreviewChecks")!)
        let host = NSHostingController(rootView: Self(viewModel: model, settings: settings, onClearHistory: {}, onShowWelcomeGuide: {}))
        let panel = NSPanel(contentRect: NSRect(x: 150, y: 200, width: QuickPanelAppearance.width, height: QuickPanelAppearance.height), styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentViewController = host
        panel.orderFrontRegardless()
        defer { panel.close() }
        try await Task.sleep(for: .milliseconds(300))
        func findScrollView(_ view: NSView) -> NSScrollView? {
            if let scrollView = view as? NSScrollView { return scrollView }
            return view.subviews.lazy.compactMap { findScrollView($0) }.first
        }
        guard let scroll = findScrollView(host.view), let document = scroll.documentView else {
            preconditionFailure("The history panel must expose its scroll view")
        }
        precondition(document.bounds.height > scroll.contentView.bounds.height * 10)
        let selectedID = model.selectedItemID
        for _ in 0..<3 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.height))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(80))
            precondition(scroll.contentView.bounds.minY > 0)
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(80))
            precondition(scroll.contentView.bounds.minY == 0)
        }
        precondition(model.selectedItemID == selectedID, "Scrolling must preserve keyboard selection")
        model.moveSelection(offset: 299)
        try await Task.sleep(for: .milliseconds(300))
        precondition(model.selectedItemID == repository.fixtures.last?.id)
        precondition(scroll.contentView.bounds.minY > 0, "Keyboard selection must still scroll to the last row")
    }

    @MainActor
    fileprivate static func checkThumbnails() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/preview-checks", isDirectory: true)
        let imageURL = folder.appendingPathComponent("large-image.png")
        let bitmap = CGContext(data: nil, width: 4096, height: 3072, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 4096, height: 3072))
        let destination = CGImageDestinationCreateWithURL(imageURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, bitmap.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        let store = FileBackedBinaryStore(baseFolderURL: folder)
        let thumbnail = await makeDirectPreviewImage(kind: .image, binaryRef: store.reference(forFileURL: imageURL), uti: UTType.png.identifier)
        precondition(thumbnail?.width == 720 && thumbnail?.height == 540, "Large images must be downsampled with their aspect ratio preserved")

        let pdfURL = folder.appendingPathComponent("sample.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 600, height: 800)
        let pdf = CGContext(pdfURL as CFURL, mediaBox: &mediaBox, nil)!
        pdf.beginPDFPage(nil)
        pdf.setFillColor(CGColor(gray: 0.5, alpha: 1))
        pdf.fill(mediaBox)
        pdf.endPDFPage()
        pdf.closePDF()
        let pdfThumbnail = await makeDirectPreviewImage(kind: .file, binaryRef: store.reference(forFileURL: pdfURL), uti: UTType.pdf.identifier)
        precondition(pdfThumbnail?.width == 270 && pdfThumbnail?.height == 360)
        let invalid = BinaryRef(mode: .filePath, bookmarkData: Data(), originalFilename: "missing")
        let missingThumbnail = await makeDirectPreviewImage(kind: .image, binaryRef: invalid, uti: nil)
        precondition(missingThumbnail == nil, "Unreadable images must fail without crashing")
    }

    @MainActor
    fileprivate static func checkEligibility() throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/preview-checks", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("sample.txt")
        try Data("Preview fixture".utf8).write(to: file)
        let store = FileBackedBinaryStore(baseFolderURL: folder)
        let settings = AppSettings(userDefaults: UserDefaults(suiteName: "MacClipboard.PreviewChecks")!)
        let view = Self(viewModel: QuickPanelViewModel(repository: PreviewCheckRepository(), copyService: PreviewCheckCopy()), settings: settings, onClearHistory: {}, onShowWelcomeGuide: {})
        let directoryItem = ClipboardItem(kind: .file, binaryRef: store.reference(forFileURL: folder), contentHash: "folder", byteSize: 0)
        let fileItem = ClipboardItem(kind: .file, binaryRef: store.reference(forFileURL: file), contentHash: "file", byteSize: 1)
        let textItem = ClipboardItem(kind: .text, textContent: "A note", contentHash: "text", byteSize: 1)
        precondition(!view.isPreviewable(directoryItem))
        precondition(view.isPreviewable(fileItem))
        precondition(!view.isPreviewable(textItem))
        let untypedDirectory = ClipboardItem(kind: .file, binaryRef: BinaryRef(mode: .filePath, bookmarkData: Data(folder.path.utf8), originalFilename: "folder"), contentHash: "untyped-folder", byteSize: 0)
        precondition(!view.isPreviewable(untypedDirectory), "Directories without a UTI must also be excluded")
    }
}

@MainActor
private func checkScrollPreviewWork() async throws {
    let hover = PreviewHoverRequest()
    var loadedIDs: [UUID] = []
    for _ in 0..<30 {
        let id = UUID()
        hover.schedule(itemID: id) { loadedIDs.append(id) }
        try await Task.sleep(for: .milliseconds(5))
        hover.cancel(itemID: id)
    }
    precondition(loadedIDs.isEmpty, "Rows crossed during scrolling must not start image work")
    let settledID = UUID()
    hover.schedule(itemID: settledID) { loadedIDs.append(settledID) }
    hover.cancel(itemID: UUID())
    try await Task.sleep(for: .milliseconds(220))
    precondition(loadedIDs == [settledID], "Only the settled row loads; stale exits cannot cancel it")
    let passedID = UUID()
    hover.schedule(itemID: passedID) { preconditionFailure("A briefly crossed second row must not load") }
    precondition(!hover.cancel(itemID: settledID), "A stale exit must preserve the new pending hover")
    precondition(hover.cancel(itemID: passedID), "Exiting a pending second row must signal that the previous preview needs dismissal")
    hover.schedule(itemID: UUID()) { preconditionFailure("Dismissed hover must never load") }
    hover.cancel()
    try await Task.sleep(for: .milliseconds(180))

    var cache = PreviewImageCache()
    let image = NSImage(size: NSSize(width: 720, height: 540))
    let ids = (0..<300).map { _ in UUID() }
    for id in ids { cache.insert(image, for: id) }
    precondition(ids.filter { cache[$0] != nil } == Array(ids.suffix(8)), "Scrolling through 300 images must retain only eight thumbnails")
    precondition(cache.touch(ids[292]))
    cache.insert(image, for: UUID())
    precondition(cache[ids[292]] != nil && cache[ids[293]] == nil, "Recently viewed images must survive eviction")
    cache.removeAll()
    precondition(ids.allSatisfy { cache[$0] == nil })

    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let first = Task.detached {
        await PreviewImageWorker.shared.run {
            started.signal()
            precondition(release.wait(timeout: .now() + 5) == .success)
            return nil
        }
    }
    let didStart = await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: started.wait(timeout: .now() + 2) == .success)
        }
    }
    precondition(didStart)
    let cancelled = (0..<30).map { _ in
        Task.detached {
            await PreviewImageWorker.shared.run {
                preconditionFailure("Cancelled queued requests must not decode images")
            }
        }
    }
    cancelled.forEach { $0.cancel() }
    release.signal()
    _ = await first.value
    for task in cancelled { _ = await task.value }
}

extension ImagePreviewPopoverPresenter.Coordinator {
    @MainActor
    fileprivate func checkFade() async throws {
        let host = NSPanel(contentRect: NSRect(x: 150, y: 200, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        let anchor = NSView(frame: NSRect(x: 30, y: 100, width: 180, height: 34))
        host.contentView!.addSubview(anchor)
        host.orderFrontRegardless()
        anchorView = anchor
        func present() {
            show(content: .image(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)!), onHoverChanged: { _ in }, makeItemProvider: { nil }, from: anchor)
        }
        present()
        try await Task.sleep(for: .milliseconds(180))
        precondition(popover?.isShown == true && popover?.animates == false)
        let frame = popover!.contentViewController!.view.window!.frame
        precondition(popover!.contentViewController!.view.window!.alphaValue > 0.99)
        close()
        precondition(popover!.isShown, "The preview must remain present while its opacity fades out")
        try await Task.sleep(for: .milliseconds(40))
        precondition(popover!.contentViewController!.view.window!.frame == frame, "Opacity transitions must not move or resize the preview")
        present()
        try await Task.sleep(for: .milliseconds(180))
        precondition(popover!.isShown && popover!.contentViewController!.view.window!.alphaValue > 0.99,
                     "An interrupted fade-out must not close a newly shown preview")
        close()
        try await Task.sleep(for: .milliseconds(180))
        precondition(!popover!.isShown)
        precondition(popover!.contentViewController == nil, "Closed row popovers must release images evicted from the shared cache")
        present()
        closeImmediately()
        try await Task.sleep(for: .milliseconds(50))
        precondition(!popover!.isShown, "A pending show must not outlive its anchor")
        precondition(popover!.contentViewController == nil)
        present()
        close()
        try await Task.sleep(for: .milliseconds(50))
        precondition(!popover!.isShown && popover!.contentViewController == nil,
                     "Cancelling a pending show through ordinary close must also release its image")
        host.close()
    }
}

@main
private enum QuickPanelPreviewChecks {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        try QuickPanelView.checkEligibility()
        try await QuickPanelView.checkThumbnails()
        try await checkScrollPreviewWork()
        try await QuickPanelView.checkScrolling()
        try await ImagePreviewPopoverPresenter.Coordinator().checkFade()
        print("PASS: file/directory eligibility, image/PDF downsampling, hover dwell/cancellation, bounded LRU cache, cancelled decode queue, 300-image panel scrolling/selection, opacity-only fade, interrupted fade, pending-show cancellation/image release")
    }
}
