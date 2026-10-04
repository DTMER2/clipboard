import Foundation
import UniformTypeIdentifiers

public enum BinaryStoreError: LocalizedError {
    case invalidBookmark
    case staleBookmark
    case notAFileURL

    public var errorDescription: String? {
        switch self {
        case .invalidBookmark:
            return AppLocalization.text("Failed to resolve bookmark URL.")
        case .staleBookmark:
            return AppLocalization.text("Bookmark data is stale.")
        case .notAFileURL:
            return AppLocalization.text("The clipboard file payload is not a file URL.")
        }
    }
}

public protocol BinaryStoring {
    func storeImage(_ data: Data, suggestedName: String?) throws -> BinaryRef
    func storeData(_ data: Data, suggestedName: String?, pathExtension: String?, uti: String?) throws -> BinaryRef
    func bookmark(forFileURL url: URL) throws -> BinaryRef
    func reference(forFileURL url: URL) -> BinaryRef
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
        try storeData(data, suggestedName: suggestedName, pathExtension: "png", uti: "public.png")
    }

    public func storeData(
        _ data: Data,
        suggestedName: String? = nil,
        pathExtension: String? = nil,
        uti: String? = nil
    ) throws -> BinaryRef {
        let folderURL = baseFolderURL.appendingPathComponent(AppConstants.imageStorageFolder, isDirectory: true)
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let fileName = (suggestedName?.isEmpty == false ? suggestedName! : UUID().uuidString)
        var fileURL = folderURL.appendingPathComponent(fileName)
        if let pathExtension, !pathExtension.isEmpty {
            fileURL.appendPathExtension(pathExtension)
        }
        try data.write(to: fileURL, options: .atomic)

        return BinaryRef(
            mode: .filePath,
            bookmarkData: Data(fileURL.path.utf8),
            originalFilename: fileURL.lastPathComponent,
            uti: uti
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
            uti: contentTypeIdentifier(for: url)
        )
    }

    public func reference(forFileURL url: URL) -> BinaryRef {
        BinaryRef(
            mode: .filePath,
            bookmarkData: Data(url.path.utf8),
            originalFilename: url.lastPathComponent,
            uti: contentTypeIdentifier(for: url)
        )
    }

    public func resolveURL(from reference: BinaryRef) throws -> URL {
        switch reference.mode {
        case .securityScopedBookmark:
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

        case .filePath:
            guard let path = String(data: reference.bookmarkData, encoding: .utf8), !path.isEmpty else {
                throw BinaryStoreError.invalidBookmark
            }
            return URL(fileURLWithPath: path)
        }
    }

    private func contentTypeIdentifier(for url: URL) -> String? {
        if let resourceValues = try? url.resourceValues(forKeys: [.contentTypeKey]),
           let contentType = resourceValues.contentType {
            return contentType.identifier
        }
        return UTType(filenameExtension: url.pathExtension)?.identifier
    }
}
