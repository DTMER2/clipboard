import ClipboardCore
import Foundation
import SwiftData
import Testing

@MainActor
struct ClipboardRepositoryTests {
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
    func invalidBookmarkFailsToResolve() throws {
        let store = FileBackedBinaryStore()
        let invalidRef = BinaryRef(mode: .securityScopedBookmark, bookmarkData: Data([0x00, 0x01]))

        #expect(throws: Error.self) {
            _ = try store.resolveURL(from: invalidRef)
        }
    }

    private func makeRepository(maxItems: Int) throws -> ClipboardRepository {
        let container = try ModelContainerFactory.makeInMemoryContainer()
        let context = ModelContext(container)
        return ClipboardRepository(context: context, snapshotStore: SnapshotSpy(), maxHistoryItems: maxItems)
    }
}
