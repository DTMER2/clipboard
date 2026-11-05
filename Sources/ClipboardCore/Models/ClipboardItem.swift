import Foundation
import SwiftData
import UniformTypeIdentifiers

public enum ClipboardItemKind: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case file
}

public enum BinaryRefMode: String, Codable, Sendable {
    case securityScopedBookmark
    case filePath
}

public struct BinaryRef: Codable, Equatable, Sendable {
    public var mode: BinaryRefMode
    public var bookmarkData: Data
    public var originalFilename: String?
    public var uti: String?

    public init(mode: BinaryRefMode, bookmarkData: Data, originalFilename: String? = nil, uti: String? = nil) {
        self.mode = mode
        self.bookmarkData = bookmarkData
        self.originalFilename = originalFilename
        self.uti = uti
    }
}

@Model
public final class ClipboardItem {
    @Attribute(.unique) public var id: UUID
    public var createdAt: Date
    public var updatedAt: Date
    public var kindRaw: String
    public var textContent: String?
    public var sourceAppBundleID: String?
    public var isPinned: Bool
    public var contentHash: String
    public var byteSize: Int64

    public var binaryModeRaw: String?
    @Attribute(.externalStorage) public var binaryBookmarkData: Data?
    public var originalFilename: String?
    public var uti: String?
    public var formattedTextType: String?
    @Attribute(.externalStorage) public var formattedTextData: Data?

    public init(
        id: UUID = UUID(),
        createdAt: Date = .now,
        updatedAt: Date = .now,
        kind: ClipboardItemKind,
        textContent: String? = nil,
        formattedTextType: String? = nil,
        formattedTextData: Data? = nil,
        binaryRef: BinaryRef? = nil,
        sourceAppBundleID: String? = nil,
        isPinned: Bool = false,
        contentHash: String,
        byteSize: Int64
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.kindRaw = kind.rawValue
        self.textContent = textContent
        self.sourceAppBundleID = sourceAppBundleID
        self.isPinned = isPinned
        self.contentHash = contentHash
        self.byteSize = byteSize
        self.binaryModeRaw = binaryRef?.mode.rawValue
        self.binaryBookmarkData = binaryRef?.bookmarkData
        self.originalFilename = binaryRef?.originalFilename
        self.uti = binaryRef?.uti
        self.formattedTextType = formattedTextType
        self.formattedTextData = formattedTextData
    }

    public var kind: ClipboardItemKind {
        get { ClipboardItemKind(rawValue: kindRaw) ?? .text }
        set { kindRaw = newValue.rawValue }
    }

    public var isFolder: Bool {
        guard kind == .file, let uti, let type = UTType(uti) else { return false }
        return type.conforms(to: .directory)
    }

    public var binaryRef: BinaryRef? {
        get {
            guard
                let rawMode = binaryModeRaw,
                let mode = BinaryRefMode(rawValue: rawMode),
                let bookmarkData = binaryBookmarkData
            else {
                return nil
            }
            return BinaryRef(mode: mode, bookmarkData: bookmarkData, originalFilename: originalFilename, uti: uti)
        }
        set {
            binaryModeRaw = newValue?.mode.rawValue
            binaryBookmarkData = newValue?.bookmarkData
            originalFilename = newValue?.originalFilename
            uti = newValue?.uti
        }
    }

    public var previewText: String {
        switch kind {
        case .text:
            let value = textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? "(empty text)" : value
        case .image:
            return originalFilename ?? "Image"
        case .file:
            if let uti, let type = UTType(uti), type.conforms(to: .movie) || type.conforms(to: .video) {
                return originalFilename ?? "Video"
            }
            return originalFilename ?? "File"
        }
    }
}
