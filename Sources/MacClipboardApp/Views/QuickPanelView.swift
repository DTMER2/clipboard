import AppKit
import Carbon.HIToolbox
import ClipboardCore
import ImageIO
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct QuickPanelView: View {
    @ObservedObject var viewModel: QuickPanelViewModel
    @ObservedObject var settings: AppSettings
    @State private var keyMonitor: Any?
    @State private var hoveredImageItemID: UUID?
    @State private var isPointerInsidePreviewPopover = false
    @State private var previewDismissTask: Task<Void, Never>?
    @State private var imagePreviewCache: [UUID: NSImage] = [:]
    @State private var previewLoadingItemIDs: Set<UUID> = []
    @State private var previewUnavailableItemIDs: Set<UUID> = []
    @State private var previewTasks: [UUID: Task<Void, Never>] = [:]
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 12) {
                searchBar

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(viewModel.filteredItems, id: \.id) { item in
                                row(for: item)
                                    .id(item.id)
                            }
                        }
                    }
                    .onChange(of: viewModel.selectedItemID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                    .onAppear {
                        guard let id = viewModel.selectedItemID else { return }
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .frame(minHeight: 280)

                if let error = viewModel.errorMessage {
                    HStack {
                        Spacer()
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 520, height: 430)
        .background(panelBackground)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.22), value: viewModel.copiedItemID)
        .onChange(of: viewModel.copiedItemID) { _, copiedID in
            guard copiedID != nil else { return }
            viewModel.dismissAfterCopyBegan()
        }
        .onAppear {
            installKeyMonitor()
            focusSearchField()
        }
        .onDisappear {
            removeKeyMonitor()
            hoveredImageItemID = nil
            isPointerInsidePreviewPopover = false
            cancelPreviewDismiss()
            cancelPreviewTasks()
            releasePreviewCaches()
        }
        .onChange(of: viewModel.selectedItemID) { _, _ in
            guard viewModel.copiedItemID == nil else { return }
            focusSearchField()
        }
        .onChange(of: viewModel.filteredItems.map(\.id)) { _, visibleIDs in
            guard let hoveredImageItemID,
                  !visibleIDs.contains(hoveredImageItemID) else {
                return
            }
            self.hoveredImageItemID = nil
            isPointerInsidePreviewPopover = false
            cancelPreviewDismiss()
        }
        .onMoveCommand { direction in
            switch direction {
            case .up:
                viewModel.moveSelection(offset: -1)
            case .down:
                viewModel.moveSelection(offset: 1)
            default:
                break
            }
        }
        .onExitCommand {
            viewModel.dismiss()
        }
        .onSubmit {
            viewModel.confirmSelection()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.78))
            TextField("Filter clipboard", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .foregroundStyle(.white.opacity(0.94))
                .focused($isSearchFieldFocused)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.44))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func row(for item: ClipboardItem) -> some View {
        let isCopied = viewModel.copiedItemID == item.id
        let isSelected = viewModel.selectedItemID == item.id
        let backgroundFill = rowBackgroundFill(isCopied: isCopied, isSelected: isSelected)

        let rowButton = Button {
            viewModel.selectedItemID = item.id
            viewModel.copy(item: item)
        } label: {
            HStack(spacing: 8) {
                if isCopied {
                    Image(systemName: "checkmark.circle.fill")
                        .frame(width: 16)
                        .foregroundStyle(.green)
                    Text("Copied!")
                        .fontWeight(.semibold)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Image(systemName: iconName(for: item.kind))
                        .frame(width: 16)
                        .foregroundStyle(.white.opacity(0.78))
                    Text(item.previewText)
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.94))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(backgroundFill)
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { isHovering in
            updateImagePreviewHover(isHovering: isHovering, item: item)
        }
        .background(
            ImagePreviewPopoverPresenter(
                isPresented: hoveredImageItemID == item.id && isPreviewable(item),
                content: previewPopoverContent(for: item),
                onHoverChanged: { handlePopoverHover(isHovering: $0) },
                makeItemProvider: { makeDragProvider(for: item) }
            )
        )
        .disabled(viewModel.copiedItemID != nil)

        rowButton
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.96),
                        Color(red: 0.05, green: 0.06, blue: 0.08).opacity(0.98)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }

    private func previewPopoverContent(for item: ClipboardItem) -> ImagePreviewPopoverContentState {
        if let image = imagePreviewCache[item.id] {
            return .image(image)
        }
        if previewUnavailableItemIDs.contains(item.id) {
            return .unavailable
        }
        return .loading
    }

    private func updateImagePreviewHover(isHovering: Bool, item: ClipboardItem) {
        guard isPreviewable(item) else {
            if isHovering {
                schedulePreviewDismiss()
            }
            return
        }

        if isHovering {
            cancelPreviewDismiss()
            hoveredImageItemID = item.id
            loadPreviewImageIfNeeded(for: item)
        } else if hoveredImageItemID == item.id {
            schedulePreviewDismiss()
        }
    }

    /// Keeps the preview popover alive while the pointer is over it so it can be
    /// used as a drag source. Called back from the popover content's hover.
    private func handlePopoverHover(isHovering: Bool) {
        isPointerInsidePreviewPopover = isHovering
        if isHovering {
            cancelPreviewDismiss()
        } else {
            schedulePreviewDismiss()
        }
    }

    /// Dismisses the popover after a short grace period, letting the pointer
    /// travel the gap between a row and its popover without it disappearing.
    private func schedulePreviewDismiss() {
        previewDismissTask?.cancel()
        previewDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !isPointerInsidePreviewPopover else { return }
            hoveredImageItemID = nil
        }
    }

    private func cancelPreviewDismiss() {
        previewDismissTask?.cancel()
        previewDismissTask = nil
    }

    private func isPreviewable(_ item: ClipboardItem) -> Bool {
        switch item.kind {
        case .image, .file:
            return item.binaryRef != nil
        case .text:
            return false
        }
    }

    /// Builds a file-backed drag payload for an image/file row. For app-owned
    /// files (screenshots) the on-disk URL is vended directly; security-scoped
    /// bookmarks are copied to a temporary file first so the destination can
    /// read the bytes without holding the security scope.
    private func makeDragProvider(for item: ClipboardItem) -> NSItemProvider? {
        guard let binaryRef = item.binaryRef,
              let sourceURL = try? FileBackedBinaryStore().resolveURL(from: binaryRef) else {
            return nil
        }

        switch binaryRef.mode {
        case .filePath:
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { return nil }
            return NSItemProvider(contentsOf: sourceURL)
        case .securityScopedBookmark:
            let accessGranted = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessGranted {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }
            let tempDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClipboardAirDrop-\(UUID().uuidString)", isDirectory: true)
            let tempURL = tempDirectory.appendingPathComponent(sourceURL.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: sourceURL, to: tempURL)
                return NSItemProvider(contentsOf: tempURL)
            } catch {
                return nil
            }
        }
    }

    private func loadPreviewImageIfNeeded(for item: ClipboardItem) {
        guard imagePreviewCache[item.id] == nil,
              !previewLoadingItemIDs.contains(item.id) else {
            return
        }
        previewUnavailableItemIDs.remove(item.id)

        guard let binaryRef = item.binaryRef else {
            previewUnavailableItemIDs.insert(item.id)
            return
        }

        let itemID = item.id
        let kind = item.kind
        let uti = item.uti
        previewLoadingItemIDs.insert(itemID)
        previewTasks[itemID] = Task {
            let imageData = await Self.makeDirectPreviewImageData(kind: kind, binaryRef: binaryRef, uti: uti)
            guard !Task.isCancelled else { return }

            if let imageData,
               let image = NSImage(data: imageData) {
                imagePreviewCache[itemID] = image
                previewLoadingItemIDs.remove(itemID)
                previewUnavailableItemIDs.remove(itemID)
                previewTasks[itemID] = nil
                return
            }

            previewTasks[itemID] = nil
            if kind == .file {
                loadQuickLookPreview(itemID: itemID, binaryRef: binaryRef)
            } else {
                previewLoadingItemIDs.remove(itemID)
                previewUnavailableItemIDs.insert(itemID)
            }
        }
    }

    private func loadQuickLookPreview(itemID: UUID, binaryRef: BinaryRef) {
        previewLoadingItemIDs.insert(itemID)

        do {
            let fileURL = try FileBackedBinaryStore().resolveURL(from: binaryRef)
            let accessGranted = fileURL.startAccessingSecurityScopedResource()
            let request = QLThumbnailGenerator.Request(
                fileAt: fileURL,
                size: CGSize(width: 480, height: 360),
                scale: NSScreen.main?.backingScaleFactor ?? 2,
                representationTypes: .thumbnail
            )

            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
                if accessGranted {
                    fileURL.stopAccessingSecurityScopedResource()
                }

                guard let image = thumbnail?.nsImage else {
                    Task { @MainActor in
                        previewLoadingItemIDs.remove(itemID)
                        previewUnavailableItemIDs.insert(itemID)
                    }
                    return
                }

                Task { @MainActor in
                    imagePreviewCache[itemID] = image
                    previewLoadingItemIDs.remove(itemID)
                    previewUnavailableItemIDs.remove(itemID)
                }
            }
        } catch {
            previewLoadingItemIDs.remove(itemID)
            previewUnavailableItemIDs.insert(itemID)
        }
    }

    private func cancelPreviewTasks() {
        previewTasks.values.forEach { $0.cancel() }
        previewTasks.removeAll()
        previewLoadingItemIDs.removeAll()
    }

    /// Releases the accumulated preview thumbnails when the panel is dismissed.
    /// The popover only ever shows a single hovered image, so retaining the full
    /// cache for the lifetime of the (persistently held) window controller would
    /// leak memory in this always-resident app. Images reload cheaply on hover.
    private func releasePreviewCaches() {
        imagePreviewCache.removeAll()
        previewUnavailableItemIDs.removeAll()
    }

    nonisolated private static func makeDirectPreviewImageData(kind: ClipboardItemKind, binaryRef: BinaryRef, uti: String?) async -> Data? {
        await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }

            do {
                let fileURL = try FileBackedBinaryStore().resolveURL(from: binaryRef)
                let accessGranted = fileURL.startAccessingSecurityScopedResource()
                defer {
                    if accessGranted {
                        fileURL.stopAccessingSecurityScopedResource()
                    }
                }

                let type = previewType(for: fileURL, uti: uti)
                if kind == .image || type?.conforms(to: .image) == true {
                    return imageThumbnailData(for: fileURL)
                }

                if type?.conforms(to: .pdf) == true {
                    return pdfFirstPageThumbnailData(for: fileURL)
                }

                return nil
            } catch {
                return nil
            }
        }.value
    }

    nonisolated private static func previewType(for fileURL: URL, uti: String?) -> UTType? {
        if let uti,
           let type = UTType(uti) {
            return type
        }
        return UTType(filenameExtension: fileURL.pathExtension)
    }

    nonisolated private static func imageThumbnailData(for fileURL: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else {
            return nil
        }

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 720
        ] as CFDictionary

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            return nil
        }
        return pngData(for: image)
    }

    nonisolated private static func pdfFirstPageThumbnailData(for fileURL: URL) -> Data? {
        guard let document = CGPDFDocument(fileURL as CFURL),
              let page = document.page(at: 1) else {
            return nil
        }

        let pageRect = page.getBoxRect(.cropBox)
        guard pageRect.width > 0, pageRect.height > 0 else {
            return nil
        }

        let scale = min(480 / pageRect.width, 360 / pageRect.height)
        let width = max(1, Int((pageRect.width * scale).rounded(.up)))
        let height = max(1, Int((pageRect.height * scale).rounded(.up)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -pageRect.minX, y: -pageRect.minY)
        context.drawPDFPage(page)

        guard let image = context.makeImage() else {
            return nil
        }
        return pngData(for: image)
    }

    nonisolated private static func pngData(for image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    private func rowBackgroundFill(isCopied: Bool, isSelected: Bool) -> Color {
        if isCopied {
            return Color.green.opacity(0.2)
        }
        if isSelected {
            return Color.accentColor.opacity(0.34)
        }
        return Color.white.opacity(0.08)
    }

    private func iconName(for kind: ClipboardItemKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "doc"
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if viewModel.copiedItemID != nil {
                return nil
            }

            let bindings = settings.quickPanelKeyBindings
            if matches(event, binding: bindings.moveUp) {
                viewModel.moveSelection(offset: -1)
                return nil
            }
            if matches(event, binding: bindings.moveDown) {
                viewModel.moveSelection(offset: 1)
                return nil
            }
            if matches(event, binding: bindings.confirmCopy) {
                viewModel.confirmSelection()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func matches(_ event: NSEvent, binding: QuickPanelKeyConfiguration) -> Bool {
        UInt32(event.keyCode) == binding.keyCode && carbonModifiers(from: event.modifierFlags) == binding.carbonModifiers
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }

    private func focusSearchField() {
        DispatchQueue.main.async {
            isSearchFieldFocused = true
        }
    }
}

@MainActor
private struct ImagePreviewPopoverPresenter: NSViewRepresentable {
    let isPresented: Bool
    let content: ImagePreviewPopoverContentState
    let onHoverChanged: (Bool) -> Void
    let makeItemProvider: () -> NSItemProvider?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.anchorView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.anchorView = nsView
        guard isPresented else {
            context.coordinator.close()
            return
        }
        context.coordinator.show(
            content: content,
            onHoverChanged: onHoverChanged,
            makeItemProvider: makeItemProvider,
            from: nsView
        )
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var anchorView: NSView?
        private var popover: NSPopover?
        private var pendingShowTask: Task<Void, Never>?
        private let previewWidth: CGFloat = 240
        private let previewHeight: CGFloat = 180
        private let contentPadding: CGFloat = 10

        func show(
            content: ImagePreviewPopoverContentState,
            onHoverChanged: @escaping (Bool) -> Void,
            makeItemProvider: @escaping () -> NSItemProvider?,
            from anchorView: NSView
        ) {
            let popover = self.popover ?? makePopover()
            let content = ImagePreviewPopoverContent(
                state: content,
                width: previewWidth,
                height: previewHeight,
                padding: contentPadding,
                onHoverChanged: onHoverChanged,
                makeItemProvider: makeItemProvider
            )

            if let hostingController = popover.contentViewController as? NSHostingController<ImagePreviewPopoverContent> {
                hostingController.rootView = content
            } else {
                popover.contentViewController = NSHostingController(rootView: content)
            }

            popover.contentSize = CGSize(
                width: previewWidth + (contentPadding * 2),
                height: previewHeight + (contentPadding * 2)
            )

            guard !popover.isShown else { return }
            pendingShowTask?.cancel()
            pendingShowTask = Task { @MainActor [weak self, weak anchorView] in
                await Task.yield()
                guard let self,
                      !Task.isCancelled,
                      let anchorView,
                      anchorView === self.anchorView,
                      anchorView.window != nil,
                      !anchorView.bounds.isEmpty,
                      !popover.isShown else {
                    return
                }
                popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxX)
            }
        }

        func close() {
            pendingShowTask?.cancel()
            pendingShowTask = nil
            popover?.close()
        }

        private func makePopover() -> NSPopover {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = false
            self.popover = popover
            return popover
        }
    }
}

private enum ImagePreviewPopoverContentState {
    case image(NSImage)
    case loading
    case unavailable
}

private struct ImagePreviewPopoverContent: View {
    let state: ImagePreviewPopoverContentState
    let width: CGFloat
    let height: CGFloat
    let padding: CGFloat
    let onHoverChanged: (Bool) -> Void
    let makeItemProvider: () -> NSItemProvider?

    var body: some View {
        Group {
            switch state {
            case .image(let image):
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .onDrag { makeItemProvider() ?? NSItemProvider() }
            case .loading:
                ProgressView()
                    .controlSize(.small)
            case .unavailable:
                Image(systemName: "eye.slash")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: height)
        .padding(padding)
        .contentShape(Rectangle())
        .onHover { onHoverChanged($0) }
    }
}
