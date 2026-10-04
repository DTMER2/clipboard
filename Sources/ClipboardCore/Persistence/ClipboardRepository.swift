import Foundation
import SwiftData

public extension Notification.Name {
    static let clipboardRepositoryDidChange = Notification.Name("ClipboardRepository.didChange")
}

public enum ClipboardRepositoryError: LocalizedError {
    case binaryTooLarge(maxBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .binaryTooLarge(let maxBytes):
            return AppLocalization.text("Item exceeds the maximum allowed size of \(maxBytes) bytes.")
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
    private let notificationCenter: NotificationCenter

    public init(
        context: ModelContext,
        snapshotStore: WidgetSnapshotStoring = WidgetSnapshotStore(),
        maxHistoryItems: Int = AppConstants.maxHistoryItems,
        notificationCenter: NotificationCenter = .default
    ) {
        self.context = context
        self.snapshotStore = snapshotStore
        self.maxHistoryItems = maxHistoryItems
        self.notificationCenter = notificationCenter
    }

    @discardableResult
    public func append(_ payload: ClipboardPayload) throws -> ClipboardItem {
        if payload.kind != .file && payload.byteSize > Int64(AppConstants.maxBinaryBytes) {
            throw ClipboardRepositoryError.binaryTooLarge(maxBytes: AppConstants.maxBinaryBytes)
        }

        if let latest = try fetchLatest(), latest.contentHash == payload.contentHash {
            latest.updatedAt = .now
            latest.sourceAppBundleID = payload.sourceAppBundleID
            try context.save()
            try refreshSnapshot(errorMessage: nil)
            publishDidChange()
            return latest
        }

        let item = payload.toItem()
        context.insert(item)
        try trimUnpinnedHistoryIfNeeded()
        try context.save()
        try refreshSnapshot(errorMessage: nil)
        publishDidChange()
        return item
    }

    public func recent(limit: Int) throws -> [ClipboardItem] {
        let safeLimit = max(limit, 1)
        let pinnedItems = try context.fetch(pinnedFetchDescriptor(limit: safeLimit))
        guard pinnedItems.count < safeLimit else {
            return Array(pinnedItems.prefix(safeLimit))
        }

        let remaining = safeLimit - pinnedItems.count
        let unpinnedItems = try context.fetch(unpinnedFetchDescriptor(limit: remaining, newestFirst: true))
        return pinnedItems + unpinnedItems
    }

    public func pin(id: UUID, pinned: Bool) throws {
        guard let item = try item(id: id) else { return }
        item.isPinned = pinned
        item.updatedAt = .now
        try context.save()
        try refreshSnapshot(errorMessage: nil)
        publishDidChange()
    }

    public func delete(id: UUID) throws {
        guard let item = try item(id: id) else { return }
        context.delete(item)
        try context.save()
        try refreshSnapshot(errorMessage: nil)
        publishDidChange()
    }

    public func clearAll() throws {
        let allItems = try context.fetch(FetchDescriptor<ClipboardItem>())
        for item in allItems {
            context.delete(item)
        }
        try context.save()
        try refreshSnapshot(errorMessage: nil)
        publishDidChange()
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
        var descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\ClipboardItem.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func trimUnpinnedHistoryIfNeeded() throws {
        // Count cheaply first; only the overflow (usually one item) is materialised.
        // This runs on every capture, so avoid fetching the whole unpinned history.
        let unpinnedCount = try context.fetchCount(unpinnedFetchDescriptor(limit: nil, newestFirst: false))
        guard unpinnedCount > maxHistoryItems else {
            return
        }

        let overflow = unpinnedCount - maxHistoryItems
        let oldestUnpinned = try context.fetch(unpinnedFetchDescriptor(limit: overflow, newestFirst: false))
        for item in oldestUnpinned {
            context.delete(item)
        }
    }

    private func refreshSnapshot(errorMessage: String?) throws {
        let items = try recent(limit: AppConstants.widgetDisplayItems)
        snapshotStore.save(items: items, errorMessage: errorMessage)
    }

    private func pinnedFetchDescriptor(limit: Int?) -> FetchDescriptor<ClipboardItem> {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate<ClipboardItem> { $0.isPinned },
            sortBy: [SortDescriptor(\ClipboardItem.updatedAt, order: .reverse)]
        )
        if let limit {
            descriptor.fetchLimit = max(limit, 1)
        }
        return descriptor
    }

    private func unpinnedFetchDescriptor(limit: Int?, newestFirst: Bool) -> FetchDescriptor<ClipboardItem> {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate<ClipboardItem> { !$0.isPinned },
            sortBy: [
                SortDescriptor(
                    \ClipboardItem.updatedAt,
                    order: newestFirst ? .reverse : .forward
                )
            ]
        )
        if let limit {
            descriptor.fetchLimit = max(limit, 1)
        }
        return descriptor
    }

    private func publishDidChange() {
        notificationCenter.post(name: .clipboardRepositoryDidChange, object: self)
    }
}
