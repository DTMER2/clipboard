import Foundation
import SwiftData

public enum ClipboardRepositoryError: LocalizedError {
    case binaryTooLarge(maxBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .binaryTooLarge(let maxBytes):
            return "Item exceeds the maximum allowed size of \(maxBytes) bytes."
        }
    }
}

public protocol ClipboardRepositoryProtocol: AnyObject {
    func append(_ payload: ClipboardPayload) throws -> ClipboardItem
    func recent(limit: Int) throws -> [ClipboardItem]
    func pin(id: UUID, pinned: Bool) throws
    func delete(id: UUID) throws
    func clearAll() throws
    func item(id: UUID) throws -> ClipboardItem?
    func setSnapshotError(_ message: String?)
}

public final class ClipboardRepository: ClipboardRepositoryProtocol {
    private let context: ModelContext
    private let snapshotStore: WidgetSnapshotStoring
    private let maxHistoryItems: Int

    public init(
        context: ModelContext,
        snapshotStore: WidgetSnapshotStoring = WidgetSnapshotStore(),
        maxHistoryItems: Int = AppConstants.maxHistoryItems
    ) {
        self.context = context
        self.snapshotStore = snapshotStore
        self.maxHistoryItems = maxHistoryItems
    }

    @discardableResult
    public func append(_ payload: ClipboardPayload) throws -> ClipboardItem {
        if payload.byteSize > Int64(AppConstants.maxBinaryBytes) {
            throw ClipboardRepositoryError.binaryTooLarge(maxBytes: AppConstants.maxBinaryBytes)
        }

        if let latest = try fetchLatest(), latest.contentHash == payload.contentHash {
            latest.updatedAt = .now
            latest.sourceAppBundleID = payload.sourceAppBundleID
            try context.save()
            try refreshSnapshot(errorMessage: nil)
            return latest
        }

        let item = payload.toItem()
        context.insert(item)
        try trimUnpinnedHistoryIfNeeded()
        try context.save()
        try refreshSnapshot(errorMessage: nil)
        return item
    }

    public func recent(limit: Int) throws -> [ClipboardItem] {
        let items = try context.fetch(FetchDescriptor<ClipboardItem>())
        let sorted = items.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        return Array(sorted.prefix(max(limit, 1)))
    }

    public func pin(id: UUID, pinned: Bool) throws {
        guard let item = try item(id: id) else { return }
        item.isPinned = pinned
        item.updatedAt = .now
        try context.save()
        try refreshSnapshot(errorMessage: nil)
    }

    public func delete(id: UUID) throws {
        guard let item = try item(id: id) else { return }
        context.delete(item)
        try context.save()
        try refreshSnapshot(errorMessage: nil)
    }

    public func clearAll() throws {
        let allItems = try context.fetch(FetchDescriptor<ClipboardItem>())
        for item in allItems {
            context.delete(item)
        }
        try context.save()
        try refreshSnapshot(errorMessage: nil)
    }

    public func item(id: UUID) throws -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func setSnapshotError(_ message: String?) {
        try? refreshSnapshot(errorMessage: message)
    }

    private func fetchLatest() throws -> ClipboardItem? {
        try recent(limit: 1).first
    }

    private func trimUnpinnedHistoryIfNeeded() throws {
        let allItems = try context.fetch(FetchDescriptor<ClipboardItem>())
        let unpinned = allItems
            .filter { !$0.isPinned }
            .sorted { $0.updatedAt < $1.updatedAt }
        guard unpinned.count > maxHistoryItems else {
            return
        }

        let overflow = unpinned.count - maxHistoryItems
        for item in unpinned.prefix(overflow) {
            context.delete(item)
        }
    }

    private func refreshSnapshot(errorMessage: String?) throws {
        let items = try recent(limit: AppConstants.widgetDisplayItems)
        snapshotStore.save(items: items, errorMessage: errorMessage)
    }
}
