import AppKit
import ClipboardCore
import Foundation
import Testing

@MainActor
struct ClipboardCaptureServiceTests {
    @Test
    func retriesDeferredClipboardPayloads() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipboardCaptureServiceTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let repository = RepositorySpy()
        let reader = DeferredReader(
            payloads: [
                nil,
                ClipboardPayload(
                    kind: .image,
                    binaryRef: BinaryRef(mode: .securityScopedBookmark, bookmarkData: Data([0x01]), originalFilename: "capture.png", uti: "public.png"),
                    sourceAppBundleID: "com.apple.screencapture",
                    contentHash: "image-hash",
                    byteSize: 1
                )
            ]
        )
        let settings = makeSettings()
        settings.pollIntervalMs = 100

        let service = ClipboardCaptureService(
            pasteboard: pasteboard,
            repository: repository,
            reader: reader,
            appProvider: FrontmostAppProviderStub(bundleID: "com.apple.screencapture"),
            settings: settings,
            deferredCaptureRetryCount: 3,
            deferredCaptureRetryDelayNs: 20_000_000
        )

        service.startMonitoring()
        defer { service.stopMonitoring() }

        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("trigger", forType: .string)

        for _ in 0..<20 {
            if repository.appendedPayloads.count == 1 {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(reader.readCount >= 2)
        #expect(repository.appendedPayloads.count == 1)
        #expect(repository.appendedPayloads.first?.kind == .image)
    }

    private func makeSettings() -> AppSettings {
        let suiteName = "ClipboardCaptureServiceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(userDefaults: defaults)
    }
}

private final class DeferredReader: PasteboardReading {
    private let payloads: [ClipboardPayload?]
    private(set) var readCount = 0

    init(payloads: [ClipboardPayload?]) {
        self.payloads = payloads
    }

    func readPayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        defer { readCount += 1 }
        if readCount < payloads.count {
            return payloads[readCount]
        }
        return payloads.last ?? nil
    }
}

private final class RepositorySpy: ClipboardRepositoryProtocol {
    private(set) var appendedPayloads: [ClipboardPayload] = []

    func append(_ payload: ClipboardPayload) throws -> ClipboardItem {
        appendedPayloads.append(payload)
        return payload.toItem()
    }

    func recent(limit: Int) throws -> [ClipboardItem] { [] }
    func pin(id: UUID, pinned: Bool) throws {}
    func delete(id: UUID) throws {}
    func clearAll() throws {}
    func item(id: UUID) throws -> ClipboardItem? { nil }
    func setSnapshotError(_ message: String?) {}
}

private struct FrontmostAppProviderStub: FrontmostAppProviding {
    let bundleID: String?

    func frontmostBundleID() -> String? {
        bundleID
    }
}
