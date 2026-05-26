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
    private let deferredCaptureRetryCount: Int
    private let deferredCaptureRetryDelayNs: UInt64

    private var timer: Timer?
    private var settingsCancellable: AnyCancellable?
    private var lastChangeCount: Int
    private var deferredCaptureTask: Task<Void, Never>?
    private var scheduledIntervalMs: Int?

    public init(
        pasteboard: NSPasteboard = .general,
        repository: ClipboardRepositoryProtocol,
        reader: PasteboardReading,
        appProvider: FrontmostAppProviding = FrontmostAppProvider(),
        settings: AppSettings,
        deferredCaptureRetryCount: Int = 20,
        deferredCaptureRetryDelayNs: UInt64 = 250_000_000
    ) {
        self.pasteboard = pasteboard
        self.repository = repository
        self.reader = reader
        self.appProvider = appProvider
        self.settings = settings
        self.deferredCaptureRetryCount = max(0, deferredCaptureRetryCount)
        self.deferredCaptureRetryDelayNs = deferredCaptureRetryDelayNs
        self.lastChangeCount = pasteboard.changeCount
    }

    public func startMonitoring() {
        lastChangeCount = pasteboard.changeCount
        scheduleTimer(intervalMs: settings.pollIntervalMs)

        settingsCancellable = settings.$pollIntervalMs
            .dropFirst()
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
        deferredCaptureTask?.cancel()
        deferredCaptureTask = nil
        scheduledIntervalMs = nil
    }

    private func scheduleTimer(intervalMs: Int) {
        let safeIntervalMs = max(intervalMs, 100)
        guard scheduledIntervalMs != safeIntervalMs || timer == nil else {
            return
        }

        scheduledIntervalMs = safeIntervalMs
        timer?.invalidate()
        let interval = TimeInterval(safeIntervalMs) / 1000
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.captureIfNeeded()
            }
        }
        timer?.tolerance = min(interval * 0.2, 0.1)
    }

    private func captureIfNeeded() {
        guard pasteboard.changeCount != lastChangeCount else {
            return
        }

        let changeCount = pasteboard.changeCount
        lastChangeCount = changeCount
        deferredCaptureTask?.cancel()
        deferredCaptureTask = nil

        let sourceBundleID = appProvider.frontmostBundleID()
        if let sourceBundleID,
           settings.excludedBundleIDs.contains(sourceBundleID) {
            return
        }

        capture(changeCount: changeCount, sourceAppBundleID: sourceBundleID, remainingDeferredRetries: deferredCaptureRetryCount)
    }

    private func capture(changeCount: Int, sourceAppBundleID: String?, remainingDeferredRetries: Int) {
        do {
            guard let payload = try reader.readPayload(sourceAppBundleID: sourceAppBundleID) else {
                scheduleDeferredCaptureRetryIfNeeded(
                    changeCount: changeCount,
                    sourceAppBundleID: sourceAppBundleID,
                    remainingDeferredRetries: remainingDeferredRetries
                )
                return
            }
            _ = try repository.append(payload)
            repository.setSnapshotError(nil)
        } catch {
            repository.setSnapshotError(error.localizedDescription)
        }
    }

    private func scheduleDeferredCaptureRetryIfNeeded(
        changeCount: Int,
        sourceAppBundleID: String?,
        remainingDeferredRetries: Int
    ) {
        guard remainingDeferredRetries > 0 else {
            return
        }

        deferredCaptureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(nanoseconds: self.deferredCaptureRetryDelayNs)
            } catch {
                return
            }

            guard !Task.isCancelled, self.pasteboard.changeCount == changeCount else {
                return
            }

            self.capture(
                changeCount: changeCount,
                sourceAppBundleID: sourceAppBundleID,
                remainingDeferredRetries: remainingDeferredRetries - 1
            )
        }
    }
}
