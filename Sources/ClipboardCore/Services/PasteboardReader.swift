import AppKit
import Foundation
import UniformTypeIdentifiers

public protocol PasteboardReading {
    func readPayload(sourceAppBundleID: String?) throws -> ClipboardPayload?
}

public final class PasteboardReader: PasteboardReading {
    private static let legacyFilenamesPasteboardType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    private static let fileURLPasteboardType = NSPasteboard.PasteboardType(UTType.fileURL.identifier)
    private static let supportedBinaryMediaTypes = [
        UTType.movie,
        UTType.mpeg4Movie,
        UTType.quickTimeMovie,
        UTType.avi,
        UTType.mpeg2Video
    ]

    private let pasteboard: NSPasteboard
    private let binaryStore: BinaryStoring

    public init(
        pasteboard: NSPasteboard = .general,
        binaryStore: BinaryStoring = FileBackedBinaryStore()
    ) {
        self.pasteboard = pasteboard
        self.binaryStore = binaryStore
    }

    public func readPayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        // A folder may also advertise an image (for example, its icon).
        // Preserve the folder URL so it can be pasted in Finder.
        if let url = readPrimaryFileURL(),
           (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return try makeFilePayload(for: url, sourceAppBundleID: sourceAppBundleID)
        }
        let directImageRepresentation = readDirectImageRepresentation()
        let hasImageRepresentation = directImageRepresentation != nil || canReadImageFallback()
        let preferImagePayload = shouldPreferImagePayload(
            sourceAppBundleID: sourceAppBundleID,
            hasImageRepresentation: hasImageRepresentation
        )

        if preferImagePayload {
            if let imagePayload = try readImagePayload(
                sourceAppBundleID: sourceAppBundleID,
                directRepresentation: directImageRepresentation
            ) {
                return imagePayload
            }

            if let mediaPayload = try readBinaryMediaPayload(sourceAppBundleID: sourceAppBundleID) {
                return mediaPayload
            }
        }

        if let filePayload = try readFilePayload(sourceAppBundleID: sourceAppBundleID) {
            return filePayload
        }

        guard !preferImagePayload else {
            return nil
        }

        if let imagePayload = try readImagePayload(
            sourceAppBundleID: sourceAppBundleID,
            directRepresentation: directImageRepresentation
        ) {
            return imagePayload
        }

        if let mediaPayload = try readBinaryMediaPayload(sourceAppBundleID: sourceAppBundleID) {
            return mediaPayload
        }

        if let text = pasteboard.string(forType: .string) {
            let formattedText = readFormattedTextRepresentation()
            return ClipboardPayload(
                kind: .text,
                textContent: text,
                formattedTextType: formattedText?.type.rawValue,
                formattedTextData: formattedText?.data,
                sourceAppBundleID: sourceAppBundleID,
                contentHash: ClipboardHashing.hash(
                    text: text,
                    formattedTextType: formattedText?.type.rawValue,
                    formattedTextData: formattedText?.data
                ),
                byteSize: Int64(text.utf8.count + (formattedText?.data.count ?? 0))
            )
        }

        return nil
    }

    private func readFilePayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        guard let fileURL = readPrimaryFileURL() else {
            return nil
        }

        return try makeFilePayload(for: fileURL, sourceAppBundleID: sourceAppBundleID)
    }

    private func readPrimaryFileURL() -> URL? {
        if let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], let fileURL = objects.first {
            return fileURL
        }

        if let paths = pasteboard.propertyList(forType: Self.legacyFilenamesPasteboardType) as? [String] {
            return paths.lazy
                .map(URL.init(fileURLWithPath:))
                .first(where: \.isFileURL)
        }

        if let fileURL = readFileURLFromPasteboardItems() {
            return fileURL
        }

        return nil
    }

    private func readFileURLFromPasteboardItems() -> URL? {
        let candidateTypes: [NSPasteboard.PasteboardType] = [
            Self.fileURLPasteboardType,
            .URL,
            .string
        ]

        for item in pasteboard.pasteboardItems ?? [] {
            for type in candidateTypes {
                if let stringValue = item.string(forType: type),
                   let url = URL(string: stringValue),
                   url.isFileURL {
                    return url
                }
            }
        }

        return nil
    }

    private func makeFilePayload(for fileURL: URL, sourceAppBundleID: String?) throws -> ClipboardPayload {
        let binaryRef: BinaryRef
        do {
            binaryRef = try binaryStore.bookmark(forFileURL: fileURL)
        } catch {
            binaryRef = binaryStore.reference(forFileURL: fileURL)
        }
        return ClipboardPayload(
            kind: .file,
            binaryRef: binaryRef,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: ClipboardHashing.hash(url: fileURL),
            byteSize: Int64(binaryRef.bookmarkData.count)
        )
    }

    private func readImagePayload(
        sourceAppBundleID: String?,
        directRepresentation: (type: UTType, data: Data)?
    ) throws -> ClipboardPayload? {
        if let directRepresentation {
            return try makeBinaryPayload(
                kind: .image,
                data: directRepresentation.data,
                type: directRepresentation.type,
                suggestedNamePrefix: "ClipboardImage",
                sourceAppBundleID: sourceAppBundleID
            )
        }

        guard let image = NSImage(pasteboard: pasteboard),
              let tiffData = image.tiffRepresentation else {
            return nil
        }

        return try makeBinaryPayload(
            kind: .image,
            data: tiffData,
            type: .tiff,
            suggestedNamePrefix: "ClipboardImage",
            sourceAppBundleID: sourceAppBundleID
        )
    }

    private func readDirectImageRepresentation() -> (type: UTType, data: Data)? {
        for pasteboardType in pasteboard.types ?? [] {
            guard let utType = UTType(pasteboardType.rawValue), utType.conforms(to: .image) else {
                continue
            }
            guard let data = pasteboard.data(forType: pasteboardType), !data.isEmpty else {
                continue
            }
            return (utType, data)
        }
        return nil
    }

    private func canReadImageFallback() -> Bool {
        pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private func shouldPreferImagePayload(sourceAppBundleID: String?, hasImageRepresentation: Bool) -> Bool {
        guard hasImageRepresentation else {
            return false
        }

        return sourceAppBundleID?.localizedCaseInsensitiveCompare("com.apple.finder") != .orderedSame
    }

    private func readFormattedTextRepresentation() -> (type: NSPasteboard.PasteboardType, data: Data)? {
        let preferredTypes: [NSPasteboard.PasteboardType] = [.rtfd, .rtf, .html]
        guard let availableType = pasteboard.availableType(from: preferredTypes),
              let data = pasteboard.data(forType: availableType),
              !data.isEmpty else {
            return nil
        }
        return (type: availableType, data: data)
    }

    private func readBinaryMediaPayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        for type in Self.supportedBinaryMediaTypes {
            let pasteboardType = NSPasteboard.PasteboardType(type.identifier)
            guard let data = pasteboard.data(forType: pasteboardType), !data.isEmpty else {
                continue
            }

            return try makeBinaryPayload(
                kind: .file,
                data: data,
                type: type,
                suggestedNamePrefix: "ClipboardMedia",
                sourceAppBundleID: sourceAppBundleID,
            )
        }

        return nil
    }

    private func makeBinaryPayload(
        kind: ClipboardItemKind,
        data: Data,
        type: UTType,
        suggestedNamePrefix: String,
        sourceAppBundleID: String?
    ) throws -> ClipboardPayload {
        let binaryRef = try binaryStore.storeData(
            data,
            suggestedName: "\(suggestedNamePrefix)-\(UUID().uuidString)",
            pathExtension: type.preferredFilenameExtension,
            uti: type.identifier
        )

        return ClipboardPayload(
            kind: kind,
            binaryRef: binaryRef,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: ClipboardHashing.hash(binary: data, prefix: type.identifier),
            byteSize: Int64(data.count)
        )
    }
}
