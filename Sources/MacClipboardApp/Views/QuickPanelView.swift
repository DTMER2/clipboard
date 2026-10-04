import AppKit
import Carbon.HIToolbox
import ClipboardCore
import ImageIO
import QuickLookThumbnailing
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

enum QuickPanelAppearance {
    static let cornerRadius: CGFloat = 40
    static let width: CGFloat = 520
    static let listHeight: CGFloat = 430
    static let toolbarHeight: CGFloat = 44
    static let spacing: CGFloat = 12
    static let contentPadding: CGFloat = 20
    static let height = listHeight + toolbarHeight + spacing
    static let transitionScale: CGFloat = 1.2
    static let dismissalScale: CGFloat = 1.2
    static let animationCanvasScale: CGFloat = 1.4
}

struct QuickPanelView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: QuickPanelViewModel
    @ObservedObject var settings: AppSettings
    let onClearHistory: () -> Void
    let onShowWelcomeGuide: () -> Void
    @State private var keyMonitor: Any?
    @State private var hoveredImageItemID: UUID?
    @State private var keyboardPreviewMouseLocation: NSPoint?
    @State private var isPointerInsidePreviewPopover = false
    @State private var previewDismissTask: Task<Void, Never>?
    @State private var imagePreviewCache: [UUID: NSImage] = [:]
    @State private var previewLoadingItemIDs: Set<UUID> = []
    @State private var previewUnavailableItemIDs: Set<UUID> = []
    @State private var previewTasks: [UUID: Task<Void, Never>] = [:]
    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        VStack(spacing: QuickPanelAppearance.spacing) {
            HStack(spacing: QuickPanelAppearance.spacing) {
                ZStack {
                    if viewModel.isShowingSettings {
                        settingsHeading
                            .transition(.opacity)
                    } else {
                        searchBar
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.16), value: viewModel.isShowingSettings)
                .modifier(QuickPanelSurface(shape: Capsule()))
                settingsButton
            }
            ZStack {
                if viewModel.isShowingSettings {
                    SettingsView(
                        settings: settings,
                        onClearHistory: onClearHistory,
                        onShowWelcomeGuide: onShowWelcomeGuide,
                        isEmbedded: true,
                        onModalPresentationChanged: { viewModel.onSettingsModalPresentationChanged?($0) }
                    )
                    .transition(pageTransition(offset: 24))
                } else {
                    historyPanel
                        .transition(pageTransition(offset: -24))
                }
            }
            .frame(width: QuickPanelAppearance.width, height: QuickPanelAppearance.listHeight)
            .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.9), value: viewModel.isShowingSettings)
            .modifier(QuickPanelSurface(shape: RoundedRectangle(cornerRadius: QuickPanelAppearance.cornerRadius, style: .continuous)))
        }
        .frame(width: QuickPanelAppearance.width, height: QuickPanelAppearance.height)
        .ignoresSafeArea()
        .environment(\.locale, settings.interfaceLanguage.locale)
        .tint(Color(nsColor: settings.accentColor))
        .accentColor(Color(nsColor: settings.accentColor))
        .animation(.easeInOut(duration: 0.22), value: viewModel.copiedItemID)
        .onChange(of: viewModel.copiedItemID) { _, copiedID in
            guard copiedID != nil else { return }
            hoveredImageItemID = nil
            keyboardPreviewMouseLocation = nil
            cancelPreviewDismiss()
            viewModel.dismissAfterCopyBegan()
        }
        .onAppear {
            installKeyMonitor()
            focusSearchField()
            showSelectedPreview()
        }
        .onDisappear {
            removeKeyMonitor()
            hoveredImageItemID = nil
            keyboardPreviewMouseLocation = nil
            isPointerInsidePreviewPopover = false
            cancelPreviewDismiss()
            cancelPreviewTasks()
            releasePreviewCaches()
        }
        .onChange(of: viewModel.selectedItemID) { _, _ in
            guard viewModel.copiedItemID == nil, !viewModel.isShowingSettings else { return }
            focusSearchField()
            showSelectedPreview()
        }
        .onChange(of: viewModel.isShowingSettings) { _, isShowingSettings in
            if isShowingSettings {
                isSearchFieldFocused = false
                hoveredImageItemID = nil
                keyboardPreviewMouseLocation = nil
                isPointerInsidePreviewPopover = false
                cancelPreviewDismiss()
                cancelPreviewTasks()
                releasePreviewCaches()
                NSApp.activate(ignoringOtherApps: true)
            } else {
                focusSearchField()
                showSelectedPreview()
            }
        }
        .onChange(of: viewModel.filteredItems.map(\.id)) { _, visibleIDs in
            if !visibleIDs.contains(where: { $0 == viewModel.selectedItemID }) {
                viewModel.selectedItemID = visibleIDs.first
            }
            guard let hoveredImageItemID,
                  !visibleIDs.contains(hoveredImageItemID) else {
                return
            }
            self.hoveredImageItemID = nil
            isPointerInsidePreviewPopover = false
            cancelPreviewDismiss()
        }
        .onMoveCommand { direction in
            guard !viewModel.isShowingSettings else { return }
            switch direction {
            case .up:
                moveSelectionAndPreview(offset: -1)
            case .down:
                moveSelectionAndPreview(offset: 1)
            default:
                break
            }
        }
        .onExitCommand {
            if viewModel.isShowingSettings {
                viewModel.isShowingSettings = false
            } else {
                viewModel.dismiss()
            }
        }
        .onSubmit {
            guard !viewModel.isShowingSettings else { return }
            viewModel.confirmSelection()
        }
    }

    private func pageTransition(offset: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .offset(x: offset).combined(with: .opacity)
    }

    private var historyPanel: some View {
        VStack(spacing: 0) {
            if viewModel.filteredItems.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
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
            }

            if let error = viewModel.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.circle")
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .padding(.top, 10)
            }
        }
        .padding(QuickPanelAppearance.contentPadding)
    }

    private var settingsHeading: some View {
        HStack {
            Text("Settings")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: QuickPanelAppearance.toolbarHeight)
    }

    private var settingsButton: some View {
        Button {
            viewModel.isShowingSettings.toggle()
        } label: {
            Image(systemName: viewModel.isShowingSettings ? "arrow.left" : "gearshape")
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.16), value: viewModel.isShowingSettings)
                .font(.system(size: 15))
                .frame(width: QuickPanelAppearance.toolbarHeight, height: QuickPanelAppearance.toolbarHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(viewModel.isShowingSettings ? .escape : ",", modifiers: viewModel.isShowingSettings ? [] : .command)
        .foregroundStyle(.secondary)
        .modifier(QuickPanelSurface(shape: Circle()))
        .help(LocalizedStringKey(viewModel.isShowingSettings ? "Back to Clipboard (Esc)" : "Settings… (⌘,)"))
        .accessibilityLabel(LocalizedStringKey(viewModel.isShowingSettings ? "Back to Clipboard" : "Settings"))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: viewModel.searchText.isEmpty ? "clipboard" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(LocalizedStringKey(viewModel.searchText.isEmpty ? "No clipboard history" : "No results"))
                .font(.headline)
            Text(LocalizedStringKey(viewModel.searchText.isEmpty ? "Copy text, an image, or a file to get started." : "Try a different search."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search clipboard", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .focused($isSearchFieldFocused)
                .accessibilityLabel("Search clipboard")
            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                    focusSearchField()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: QuickPanelAppearance.toolbarHeight)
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
                        .foregroundStyle(isSelected ? .primary : .secondary)
                    Text(item.previewText)
                        .lineLimit(1)
                        .truncationMode(item.kind == .text ? .tail : .middle)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(backgroundFill)
            )
            .modifier(QuickPanelRowHoverHighlight(isEnabled: !isSelected && !isCopied))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { viewModel.copy(item: item) }
            Button(LocalizedStringKey(item.isPinned ? "Unpin" : "Pin"), systemImage: item.isPinned ? "pin.slash" : "pin") {
                viewModel.togglePin(item)
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { viewModel.delete(item) }
        }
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
        // Scrolling the selected row under a stationary pointer must not replace
        // a keyboard preview with the row that happens to pass underneath it.
        if keyboardPreviewMouseLocation == NSEvent.mouseLocation { return }
        if isHovering { keyboardPreviewMouseLocation = nil }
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

    private func showSelectedPreview() {
        cancelPreviewDismiss()
        keyboardPreviewMouseLocation = NSEvent.mouseLocation
        isPointerInsidePreviewPopover = false
        guard let item = viewModel.filteredItems.first(where: { $0.id == viewModel.selectedItemID }),
              isPreviewable(item) else {
            hoveredImageItemID = nil
            return
        }
        hoveredImageItemID = item.id
        loadPreviewImageIfNeeded(for: item)
    }

    private func moveSelectionAndPreview(offset: Int) {
        viewModel.moveSelection(offset: offset)
        showSelectedPreview()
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
            guard !Task.isCancelled, !isPointerInsidePreviewPopover,
                  keyboardPreviewMouseLocation == nil else { return }
            hoveredImageItemID = nil
        }
    }

    private func cancelPreviewDismiss() {
        previewDismissTask?.cancel()
        previewDismissTask = nil
    }

    private func isPreviewable(_ item: ClipboardItem) -> Bool {
        guard item.kind != .text, let reference = item.binaryRef else { return false }
        if let identifier = reference.uti ?? item.uti,
           let type = UTType(identifier), type.conforms(to: .directory) { return false }
        guard let url = try? FileBackedBinaryStore().resolveURL(from: reference) else { return false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false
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
        context.scaleBy(x: scale, y: scale)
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
            return Color.primary.opacity(0.14)
        }
        return .clear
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
            guard event.window?.identifier == NSUserInterfaceItemIdentifier("QuickPanel"),
                  event.window?.isKeyWindow == true else { return event }
            guard !viewModel.isShowingSettings else { return event }
            if event.keyCode == UInt16(kVK_ANSI_Comma), carbonModifiers(from: event.modifierFlags) == UInt32(cmdKey) {
                viewModel.isShowingSettings = true
                return nil
            }
            if viewModel.copiedItemID != nil {
                return nil
            }

            let bindings = settings.quickPanelKeyBindings
            if matches(event, binding: bindings.moveUp) {
                moveSelectionAndPreview(offset: -1)
                return nil
            }
            if matches(event, binding: bindings.moveDown) {
                moveSelectionAndPreview(offset: 1)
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
            guard !viewModel.isShowingSettings else { return }
            isSearchFieldFocused = true
        }
    }
}

struct QuickPanelSurface<SurfaceShape: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: SurfaceShape
    var solidBackground: Color?

    func body(content: Content) -> some View {
        Group {
            if let solidBackground {
                content.background(solidBackground)
            } else if #available(macOS 26.0, *) {
                content.glassEffect(
                    .regular.tint(colorScheme == .dark ? .black.opacity(0.30) : .white.opacity(0.15)),
                    in: shape
                )
            } else {
                content.background(QuickPanelMaterial())
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
    }
}

private struct QuickPanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

@MainActor
private struct QuickPanelRowHoverHighlight: ViewModifier {
    let isEnabled: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.primary.opacity(0.07))
                    .opacity(isHovered && isEnabled ? 1 : 0)
                    .animation(.easeInOut(duration: 0.14), value: isHovered && isEnabled)
            )
            .onHover { isHovered = $0 }
            .onDisappear { isHovered = false }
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
        coordinator.closeImmediately()
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var anchorView: NSView?
        private var popover: NSPopover?
        private var pendingShowTask: Task<Void, Never>?
        private var transitionID = UUID()
        private var isClosing = false
        private static let fadeDuration: TimeInterval = 0.10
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
            if isClosing {
                transitionID = UUID()
                isClosing = false
                fade(to: 1)
            }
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
                popover.contentViewController?.view.window?.alphaValue = 0
                self.fade(to: 1)
            }
        }

        func close() {
            pendingShowTask?.cancel()
            pendingShowTask = nil
            guard let popover, popover.isShown, !isClosing else { return }
            isClosing = true
            transitionID = UUID()
            let closingID = transitionID
            fade(to: 0) { [weak self] in
                guard let self, self.transitionID == closingID, self.isClosing else { return }
                popover.close()
                self.isClosing = false
            }
        }

        func closeImmediately() {
            pendingShowTask?.cancel()
            pendingShowTask = nil
            transitionID = UUID()
            isClosing = false
            popover?.close()
        }

        private func fade(to alpha: CGFloat, completion: (@MainActor () -> Void)? = nil) {
            guard let window = popover?.contentViewController?.view.window else {
                completion?()
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().alphaValue = alpha
            } completionHandler: {
                Task { @MainActor in completion?() }
            }
        }

        private func makePopover() -> NSPopover {
            let popover = NSPopover()
            popover.behavior = .applicationDefined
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
