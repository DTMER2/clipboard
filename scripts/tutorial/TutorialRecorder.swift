// Compiled with the production views. Uses fixtures, never the user's history or clipboard.
import AVFoundation
import AVKit
import ClipboardCore
import SwiftUI
import ScreenCaptureKit

extension NotchAirDropController {
    fileprivate func setRecordingWindow(_ window: NotchAirDropWindow) { dropWindows = [window] }
}

extension NotchAirDropWindow {
    fileprivate func setRecordingView(_ view: NotchAirDropDropView) {
        dropView = view
        contentView = view
    }
}

private final class TutorialRepository: ClipboardRepositoryProtocol {
    var items: [ClipboardItem] = []
    func append(_ payload: ClipboardPayload) throws -> ClipboardItem { fatalError("Unused") }
    func recent(limit: Int) throws -> [ClipboardItem] { items.sorted { $0.isPinned && !$1.isPinned } }
    func pin(id: UUID, pinned: Bool) throws { items.first { $0.id == id }?.isPinned = pinned }
    func delete(id: UUID) throws { items.removeAll { $0.id == id } }
    func clearAll() throws { items = [] }
    func item(id: UUID) throws -> ClipboardItem? { items.first { $0.id == id } }
    func setSnapshotError(_ message: String?) {}
}

private struct TutorialCopyService: CopyServiceProtocol {
    func copyItem(id: UUID) async throws {}
    func copyRaw(payload: CopyPayload) async throws {}
}

private final class TutorialPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@main
private enum TutorialRecorder {
    @MainActor private static var reviewDelegate: TutorialReviewDelegate?
    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() }
            catch { print("Tutorial recording failed: \(error)"); exit(1) }
            NSApp.terminate(nil)
        }
        NSApp.run()
    }

    @MainActor
    private static func run() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        guard CGPreflightScreenCaptureAccess() else {
            throw NSError(domain: "TutorialRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen capture permission is needed to record the fixture app's own windows."])
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let work = root.appendingPathComponent("work/tutorial-recording")
        let output = root.appendingPathComponent("XcodeSupport/App/TutorialVideos")
        let ja = CommandLine.arguments.contains("--ja")
        let suffix = ja ? "Ja" : "En"
        let folder = work.appendingPathComponent(ja ? "プロジェクト" : "Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = work.appendingPathComponent(ja ? "デザイン.png" : "Design.png")
        let sourceIcon = root.appendingPathComponent("XcodeSupport/App/Assets.xcassets/AppIcon.appiconset/icon_512x512.png")
        try Data(contentsOf: sourceIcon).write(to: picture)
        let pdf = work.appendingPathComponent(ja ? "企画メモ.pdf" : "Project notes.pdf")
        let pdfView = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        let pdfLabel = NSTextField(labelWithString: ja ? "企画メモ\n\nアイデアを、次の一歩へ。" : "PROJECT NOTES\n\nMake room for your next idea.")
        pdfLabel.font = .systemFont(ofSize: 23, weight: .semibold)
        pdfLabel.frame = NSRect(x: 26, y: 60, width: 308, height: 140)
        pdfView.addSubview(pdfLabel)
        try pdfView.dataWithPDF(inside: pdfView.bounds).write(to: pdf)
        let store = FileBackedBinaryStore(baseFolderURL: work)
        let repository = TutorialRepository()
        repository.items = [
            ClipboardItem(kind: .text, textContent: ja ? "アイデアを、次の一歩へ。" : "Make room for your next idea.", contentHash: "demo-text", byteSize: 32),
            ClipboardItem(kind: .image, binaryRef: store.reference(forFileURL: picture), contentHash: "demo-image", byteSize: 128),
            ClipboardItem(kind: .file, binaryRef: store.reference(forFileURL: pdf), contentHash: "demo-pdf", byteSize: 128),
            ClipboardItem(kind: .file, binaryRef: store.reference(forFileURL: folder), contentHash: "demo-folder", byteSize: 0)
        ]
        let defaults = UserDefaults(suiteName: "MacClipboard.TutorialRecording")!
        let settings = CommandLine.arguments.contains("--interface-review") ? AppSettings.shared : AppSettings(userDefaults: defaults)
        let model = QuickPanelViewModel(repository: repository, copyService: TutorialCopyService())
        if CommandLine.arguments.contains("--interface-review") {
            var guide: WelcomeGuideWindowController?
            let panel = QuickPanelWindowController(viewModel: model, settings: settings, onClearHistory: {}, onShowWelcomeGuide: {
                guide = WelcomeGuideWindowController(onOpenQuickPanel: {}, onOpenSettings: {}, onClose: {})
                guide?.show()
            })
            let delegate = TutorialReviewDelegate()
            delegate.onActivate = { panel.showSettings() }
            reviewDelegate = delegate
            NSApp.delegate = delegate
            panel.showSettings()
            for _ in 0..<1200 { try await Task.sleep(for: .milliseconds(500)) }
            guide?.close()
            panel.hide(restoringPreviousApplication: false)
            return
        }
        let window = TutorialPanel(contentRect: NSRect(x: 100, y: 180, width: 840, height: 486),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("QuickPanel")
        window.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.17, alpha: 1)
        let container = NSViewController()
        container.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 486))
        let host = NSHostingController(rootView: QuickPanelView(viewModel: model, settings: settings, onClearHistory: {}, onShowWelcomeGuide: {}))
        container.addChild(host)
        container.view.addSubview(host.view)
        host.view.frame = NSRect(x: 20, y: 0, width: 520, height: 486)
        host.view.autoresizingMask = []
        window.contentViewController = container
        window.setContentSize(NSSize(width: 840, height: 486))
        model.prepareForPresentation()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(300))
        if CommandLine.arguments.contains("--review") {
            window.orderOut(nil)
            let guide = WelcomeGuideWindowController(
                onOpenQuickPanel: { window.makeKeyAndOrderFront(nil) },
                onOpenSettings: { model.isShowingSettings = true; window.makeKeyAndOrderFront(nil) },
                onClose: {}
            )
            guide.show()
            try await Task.sleep(for: .seconds(2))
            let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let guideWindow = guide.window!
            let match = available.windows.first { $0.windowID == CGWindowID(guideWindow.windowNumber) }!
            let image = try await capture(match, size: guideWindow.frame.size)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: work.appendingPathComponent("tutorial-review-" + suffix + ".png"))
            func players(in view: NSView) -> [AVPlayerView] {
                (view as? AVPlayerView).map { [$0] } ?? view.subviews.flatMap { players(in: $0) }
            }
            guard let player = players(in: guideWindow.contentView!).first?.player else { fatalError("Tutorial player missing") }
            precondition(player.currentItem?.status == .readyToPlay && player.rate > 0, "Bundled movie must load and play")
            player.pause()
            precondition(player.rate == 0)
            player.play()
            print("PASS: bundled localized video loads, plays, pauses and resumes")
            for _ in 0..<600 { try await Task.sleep(for: .milliseconds(500)) }
            guide.close()
            window.close()
            return
        }
        if CommandLine.arguments.contains("--snapshot") {
            let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let match = available.windows.first { $0.windowID == CGWindowID(window.windowNumber) }!
            let image = try await capture(match, size: window.frame.size)
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .png, properties: [:])!.write(to: work.appendingPathComponent("capture-check.png"))
            window.close()
            return
        }

        for scene in ["Find", "Preview", "Pin"] {
            repository.items.forEach { $0.isPinned = false }
            model.prepareForPresentation()
            var lastAction = -1
            try await record(name: "Tutorial\(scene)\(suffix)", output: output, work: work, seconds: 6,
                             camera: window.frame, windows: { NSApp.windows.filter { $0.isVisible } }) { time in
                let action = Int(time * 2)
                guard action != lastAction else { return }
                lastAction = action
                switch scene {
                case "Find":
                    let query = ja ? "企画" : "Project"
                    if action >= 2 && action <= 5 {
                        model.searchText = String(query.prefix(min(query.count, (action - 1) * 2)))
                    }
                    if action == 8 { model.confirmSelection() }
                case "Preview":
                    if action == 1 { model.moveSelection(offset: 1) }
                    if action == 4 { model.moveSelection(offset: 1) }
                    if action == 7 { model.moveSelection(offset: 1) }
                    if action == 10 { model.moveSelection(offset: -2) }
                default:
                    if action == 3 { model.togglePin(repository.items[0]) }
                    if action == 7 { model.searchText = ja ? "アイデア" : "idea" }
                }
            }
        }
        model.setInactive()
        window.orderOut(nil)
        try await Task.sleep(for: .milliseconds(200))
        try await recordShelf(output: output, work: work, file: pdf, suffix: suffix)
        window.close()
        print("Recorded four production UI demos (\(suffix)).")
    }

    @MainActor
    private static func recordShelf(output: URL, work: URL, file: URL, suffix: String) async throws {
        let controller = NotchAirDropController()
        let window = NotchAirDropWindow(screen: NSScreen.main!, controller: controller)
        controller.setRecordingWindow(window)
        // Record the flat-display variant even when this Mac has a camera notch.
        let view = NotchAirDropDropView(controller: controller, collapsedSize: NotchAirDropLayout.collapsedSize, hasCameraNotch: false)
        window.setRecordingView(view)
        window.setFrame(NSRect(x: 330, y: 280, width: 380, height: 298), display: false)
        window.orderFrontRegardless()
        var stored = false
        let camera = NSRect(x: window.frame.midX - 420, y: window.frame.maxY - 486, width: 840, height: 486)
        try await record(name: "TutorialShelf\(suffix)", output: output, work: work, seconds: 6,
                         camera: camera, windows: { [window] }) { time in
            let point = window.convertPoint(toScreen: NSPoint(x: view.bounds.midX, y: view.bounds.maxY - 1))
            view.updatePointer(at: point, now: 10 + time, pressedButtons: 0)
            if time >= 2.4 && !stored {
                stored = true
                controller.store([file], arrivalPoint: NSPoint(x: view.bounds.midX, y: view.bounds.midY))
            }
        }
        view.stopAnimations()
        window.close()
    }

    @MainActor
    private static func capture(_ window: SCWindow, size: NSSize) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width * 2)
        configuration.height = Int(size.height * 2)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }

    @MainActor
    private static func record(name: String, output: URL, work: URL, seconds: Int, camera: NSRect,
                               windows: () -> [NSWindow], update: (Double) -> Void) async throws {
        let movie = work.appendingPathComponent(name + "-raw.mov")
        if FileManager.default.fileExists(atPath: movie.path) {
            try FileManager.default.moveItem(at: movie, to: work.appendingPathComponent(name + "-previous-" + UUID().uuidString + ".mov"))
        }
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1008, AVVideoHeightKey: 584])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 1008, kCVPixelBufferHeightKey as String: 584])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 30) {
            update(Double(frame) / 30)
            try await Task.sleep(for: .milliseconds(33))
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixelBuffer = buffer!
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: 1008, height: 584,
                                    bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.17, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1008, height: 584))
            context.scaleBy(x: 1008 / camera.width, y: 584 / camera.height)
            context.translateBy(x: -camera.minX, y: -camera.minY)
            let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            for w in windows().reversed() {
                guard let match = available.windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else { continue }
                let image = try await capture(match, size: w.frame.size)
                context.saveGState()
                context.draw(image, in: w.frame)
                context.restoreGState()
            }
            if frame == 100, let image = context.makeImage() {
                let rep = NSBitmapImageRep(cgImage: image)
                try rep.representation(using: .png, properties: [:])!.write(to: work.appendingPathComponent(name + ".png"))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            guard adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else { throw writer.error! }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error! }
        print(movie.path)
    }
}

@MainActor
private final class TutorialReviewDelegate: NSObject, NSApplicationDelegate {
    var onActivate: (() -> Void)?
    func applicationDidBecomeActive(_ notification: Notification) { onActivate?() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onActivate?()
        return false
    }
}
