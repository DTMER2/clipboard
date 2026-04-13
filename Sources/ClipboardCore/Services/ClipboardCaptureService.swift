import AppKit
import Combine
import Foundation

@MainActor
public protocol ClipboardCaptureControlling: AnyObject {
    func startMonitoring()
    func stopMonitoring()
}

@MainActor
public final class ClipboardCaptureService: ClipboardCaptureControlling {
    private let pasteboard: NSPasteboard
    private let repository: ClipboardRepositoryProtocol
    private let reader: PasteboardReading
    private let appProvider: FrontmostAppProviding
    private let settings: AppSettings

    private var timer: Timer?
    private var settingsCancellable: AnyCancellable?
    private var lastChangeCount: Int

    public init(
        pasteboard: NSPasteboard = .general,
        repository: ClipboardRepositoryProtocol,
        reader: PasteboardReading,
        appProvider: FrontmostAppProviding = FrontmostAppProvider(),
        settings: AppSettings
    ) {
        self.pasteboard = pasteboard
        self.repository = repository
        self.reader = reader
        self.appProvider = appProvider
        self.settings = settings
        self.lastChangeCount = pasteboard.changeCount
    }

    public func startMonitoring() {
        lastChangeCount = pasteboard.changeCount
        scheduleTimer(intervalMs: settings.pollIntervalMs)

        settingsCancellable = settings.$pollIntervalMs
            .removeDuplicates()
            .sink { [weak self] interval in
                self?.scheduleTimer(intervalMs: interval)
            }
    }

    public func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        settingsCancellable?.cancel()
        settingsCancellable = nil
    }

    private func scheduleTimer(intervalMs: Int) {
        timer?.invalidate()
        let interval = TimeInterval(max(intervalMs, 100)) / 1000
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.captureIfNeeded()
            }
        }
    }

    private func captureIfNeeded() {
        guard pasteboard.changeCount != lastChangeCount else {
            return
        }

        lastChangeCount = pasteboard.changeCount

        let sourceBundleID = appProvider.frontmostBundleID()
        if let sourceBundleID,
           settings.excludedBundleIDs.contains(sourceBundleID) {
            return
        }

        do {
            guard let payload = try reader.readPayload(sourceAppBundleID: sourceBundleID) else {
                return
            }
            _ = try repository.append(payload)
            repository.setSnapshotError(nil)
        } catch {
            repository.setSnapshotError(error.localizedDescription)
        }
    }
}
