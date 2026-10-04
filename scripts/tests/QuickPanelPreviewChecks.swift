// Appended to QuickPanelView.swift so the checks exercise the actual presenter.
private struct PreviewCheckCopy: CopyServiceProtocol {
    func copyItem(id: UUID) async throws {}
    func copyRaw(payload: CopyPayload) async throws {}
}

private final class PreviewCheckRepository: ClipboardRepositoryProtocol {
    func append(_ payload: ClipboardPayload) throws -> ClipboardItem { fatalError() }
    func recent(limit: Int) throws -> [ClipboardItem] { [] }
    func pin(id: UUID, pinned: Bool) throws {}
    func delete(id: UUID) throws {}
    func clearAll() throws {}
    func item(id: UUID) throws -> ClipboardItem? { nil }
    func setSnapshotError(_ message: String?) {}
}

extension QuickPanelView {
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
        present()
        closeImmediately()
        try await Task.sleep(for: .milliseconds(50))
        precondition(!popover!.isShown, "A pending show must not outlive its anchor")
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
        try await ImagePreviewPopoverPresenter.Coordinator().checkFade()
        print("PASS: file/directory eligibility, opacity-only fade, interrupted fade, pending-show cancellation")
    }
}
