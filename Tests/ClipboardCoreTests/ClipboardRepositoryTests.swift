import ClipboardCore
import Foundation
import SwiftData
import Testing

@MainActor
struct ClipboardRepositoryTests {
    @Test
    func persistentStoreSurvivesReopenOutsideAppGroup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacClipboardPersistenceTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        try autoreleasepool {
            let container = try ModelContainerFactory.makePersistentContainer(containerURL: directory)
            let context = ModelContext(container)
            context.insert(ClipboardItem(kind: .text, textContent: "Saved locally", contentHash: "local-store-test", byteSize: 13))
            try context.save()
        }

        let reopened = try ModelContainerFactory.makePersistentContainer(containerURL: directory)
        let context = ModelContext(reopened)
        let items = try context.fetch(FetchDescriptor<ClipboardItem>())
        #expect(items.count == 1)
        #expect(items.first?.textContent == "Saved locally")
    }

    final class SnapshotSpy: @unchecked Sendable, WidgetSnapshotStoring {
        private(set) var loadedSnapshot = WidgetSnapshot(items: [])

        func load() -> WidgetSnapshot {
            loadedSnapshot
        }

        func save(items: [ClipboardItem], errorMessage: String?) {
            loadedSnapshot = WidgetSnapshot(
                items: items.map {
                    WidgetSnapshotItem(
                        id: $0.id,
                        kind: $0.kind,
                        previewText: $0.previewText,
                        updatedAt: $0.updatedAt,
                        isPinned: $0.isPinned
                    )
                },
                errorMessage: errorMessage
            )
        }
    }

    @Test
    func consecutiveDuplicatesAreMerged() throws {
        let repository = try makeRepository(maxItems: 10)

        let payload = ClipboardPayload(
            kind: .text,
            textContent: "hello",
            contentHash: ClipboardHashing.hash(text: "hello"),
            byteSize: 5
        )

        let first = try repository.append(payload)
        let firstUpdatedAt = first.updatedAt
        Thread.sleep(forTimeInterval: 0.01)
        _ = try repository.append(payload)

        let items = try repository.recent(limit: 10)
        #expect(items.count == 1)
        #expect(items[0].id == first.id)
        #expect(items[0].updatedAt > firstUpdatedAt)
    }

    @Test
    func oldestUnpinnedItemsAreTrimmed() throws {
        let repository = try makeRepository(maxItems: 2)

        let pinned = ClipboardPayload(
            kind: .text,
            textContent: "pinned",
            contentHash: ClipboardHashing.hash(text: "pinned"),
            byteSize: 6
        )
        let pinnedItem = try repository.append(pinned)
        try repository.pin(id: pinnedItem.id, pinned: true)

        for value in ["a", "b", "c"] {
            let payload = ClipboardPayload(
                kind: .text,
                textContent: value,
                contentHash: ClipboardHashing.hash(text: value),
                byteSize: 1
            )
            _ = try repository.append(payload)
            Thread.sleep(forTimeInterval: 0.005)
        }

        let items = try repository.recent(limit: 10)
        let unpinned = items.filter { !$0.isPinned }
        #expect(unpinned.count == 2)
        #expect(items.contains(where: { $0.id == pinnedItem.id }))
        #expect(unpinned.contains(where: { $0.textContent == "b" }))
        #expect(unpinned.contains(where: { $0.textContent == "c" }))
    }

    @Test
    func recentReturnsPinnedItemsBeforeMoreRecentUnpinnedItems() throws {
        let repository = try makeRepository(maxItems: 10)

        let olderPinned = ClipboardPayload(
            kind: .text,
            textContent: "older-pinned",
            contentHash: ClipboardHashing.hash(text: "older-pinned"),
            byteSize: 12
        )
        let pinnedItem = try repository.append(olderPinned)
        try repository.pin(id: pinnedItem.id, pinned: true)

        Thread.sleep(forTimeInterval: 0.005)

        let newerUnpinned = ClipboardPayload(
            kind: .text,
            textContent: "newer-unpinned",
            contentHash: ClipboardHashing.hash(text: "newer-unpinned"),
            byteSize: 14
        )
        _ = try repository.append(newerUnpinned)

        let items = try repository.recent(limit: 10)
        #expect(items.count == 2)
        #expect(items[0].id == pinnedItem.id)
        #expect(items[1].textContent == "newer-unpinned")
    }

    @Test
    func oversizeBinaryPayloadIsRejected() throws {
        let repository = try makeRepository(maxItems: 10)
        let payload = ClipboardPayload(
            kind: .image,
            binaryRef: BinaryRef(mode: .securityScopedBookmark, bookmarkData: Data([1, 2, 3])),
            contentHash: ClipboardHashing.hash(binary: Data([1, 2, 3]), prefix: "image"),
            byteSize: Int64(AppConstants.maxBinaryBytes + 1)
        )

        #expect(throws: ClipboardRepositoryError.self) {
            _ = try repository.append(payload)
        }
    }

    @Test
    func oversizeFileReferenceIsAccepted() throws {
        let repository = try makeRepository(maxItems: 10)
        let payload = ClipboardPayload(
            kind: .file,
            binaryRef: BinaryRef(mode: .filePath, bookmarkData: Data("/tmp/huge.mov".utf8), originalFilename: "huge.mov"),
            contentHash: ClipboardHashing.hash(url: URL(fileURLWithPath: "/tmp/huge.mov")),
            byteSize: Int64(AppConstants.maxBinaryBytes + 1)
        )

        let item = try repository.append(payload)
        #expect(item.kind == .file)
        #expect(item.originalFilename == "huge.mov")
    }

    @Test
    func invalidBookmarkFailsToResolve() throws {
        let store = FileBackedBinaryStore()
        let invalidRef = BinaryRef(mode: .securityScopedBookmark, bookmarkData: Data([0x00, 0x01]))

        #expect(throws: Error.self) {
            _ = try store.resolveURL(from: invalidRef)
        }
    }

    @Test
    func filePathReferenceResolvesToURL() throws {
        let store = FileBackedBinaryStore()
        let reference = BinaryRef(mode: .filePath, bookmarkData: Data("/tmp/sample.txt".utf8), originalFilename: "sample.txt")

        let url = try store.resolveURL(from: reference)
        #expect(url == URL(fileURLWithPath: "/tmp/sample.txt"))
    }

    @Test
    func storedManagedBinaryUsesFilePathReference() throws {
        let folderURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let store = FileBackedBinaryStore(baseFolderURL: folderURL)
        let reference = try store.storeData(
            Data("image".utf8),
            suggestedName: "capture",
            pathExtension: "png",
            uti: "public.png"
        )

        #expect(reference.mode == .filePath)
        #expect(reference.originalFilename == "capture.png")

        let resolvedURL = try store.resolveURL(from: reference)
        #expect(FileManager.default.fileExists(atPath: resolvedURL.path))
        #expect(resolvedURL.lastPathComponent == "capture.png")
    }

    private func makeRepository(maxItems: Int) throws -> ClipboardRepository {
        let container = try ModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        return ClipboardRepository(context: context, snapshotStore: SnapshotSpy(), maxHistoryItems: maxItems)
    }
}
