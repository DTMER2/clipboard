import Foundation

public enum BinaryStoreError: LocalizedError {
    case invalidBookmark
    case staleBookmark
    case notAFileURL

    public var errorDescription: String? {
        switch self {
        case .invalidBookmark:
            return "Failed to resolve bookmark URL."
        case .staleBookmark:
            return "Bookmark data is stale."
        case .notAFileURL:
            return "The clipboard file payload is not a file URL."
        }
    }
}

public protocol BinaryStoring {
    func storeImage(_ data: Data, suggestedName: String?) throws -> BinaryRef
    func bookmark(forFileURL url: URL) throws -> BinaryRef
    func resolveURL(from reference: BinaryRef) throws -> URL
}

public final class FileBackedBinaryStore: BinaryStoring {
    private let fileManager: FileManager
    private let baseFolderURL: URL

    public init(fileManager: FileManager = .default, baseFolderURL: URL = AppConstants.sharedContainerURL()) {
        self.fileManager = fileManager
        self.baseFolderURL = baseFolderURL
    }

    public func storeImage(_ data: Data, suggestedName: String? = nil) throws -> BinaryRef {
        let folderURL = baseFolderURL.appendingPathComponent(AppConstants.imageStorageFolder, isDirectory: true)
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let fileName = (suggestedName?.isEmpty == false ? suggestedName! : UUID().uuidString)
        let fileURL = folderURL.appendingPathComponent(fileName).appendingPathExtension("png")
        try data.write(to: fileURL, options: .atomic)

        let bookmarkData = try fileURL.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        return BinaryRef(
            mode: .securityScopedBookmark,
            bookmarkData: bookmarkData,
            originalFilename: fileURL.lastPathComponent,
            uti: "public.png"
        )
    }

    public func bookmark(forFileURL url: URL) throws -> BinaryRef {
        guard url.isFileURL else {
            throw BinaryStoreError.notAFileURL
        }

        let bookmarkData = try url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        return BinaryRef(
            mode: .securityScopedBookmark,
            bookmarkData: bookmarkData,
            originalFilename: url.lastPathComponent,
            uti: nil
        )
    }

    public func resolveURL(from reference: BinaryRef) throws -> URL {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: reference.bookmarkData,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )

        guard !isStale else {
            throw BinaryStoreError.staleBookmark
        }

        guard url.isFileURL else {
            throw BinaryStoreError.invalidBookmark
        }

        return url
    }
}
