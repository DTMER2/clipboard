import Foundation

public struct WidgetSnapshotItem: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: ClipboardItemKind
    public var previewText: String
    public var updatedAt: Date
    public var isPinned: Bool

    public init(id: UUID, kind: ClipboardItemKind, previewText: String, updatedAt: Date, isPinned: Bool) {
        self.id = id
        self.kind = kind
        self.previewText = previewText
        self.updatedAt = updatedAt
        self.isPinned = isPinned
    }
}

public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var items: [WidgetSnapshotItem]
    public var errorMessage: String?

    public init(generatedAt: Date = .now, items: [WidgetSnapshotItem], errorMessage: String? = nil) {
        self.generatedAt = generatedAt
        self.items = items
        self.errorMessage = errorMessage
    }
}

public protocol WidgetSnapshotStoring {
    func load() -> WidgetSnapshot
    func save(items: [ClipboardItem], errorMessage: String?)
}

public final class WidgetSnapshotStore: WidgetSnapshotStoring {
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(containerURL: URL = AppConstants.sharedContainerURL()) {
        self.fileURL = containerURL.appendingPathComponent(AppConstants.snapshotFileName)
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder.dateDecodingStrategy = .iso8601
    }

    public func load() -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: fileURL) else {
            return WidgetSnapshot(items: [])
        }
        return (try? decoder.decode(WidgetSnapshot.self, from: data)) ?? WidgetSnapshot(items: [])
    }

    public func save(items: [ClipboardItem], errorMessage: String? = nil) {
        let snapshotItems = items.prefix(AppConstants.widgetDisplayItems).map {
            WidgetSnapshotItem(
                id: $0.id,
                kind: $0.kind,
                previewText: $0.previewText,
                updatedAt: $0.updatedAt,
                isPinned: $0.isPinned
            )
        }

        let snapshot = WidgetSnapshot(items: Array(snapshotItems), errorMessage: errorMessage)
        guard let data = try? encoder.encode(snapshot) else {
            return
        }

        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Snapshot persistence is best-effort and must not break clipboard capture.
        }
    }
}
