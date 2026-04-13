import AppKit
import Foundation

public protocol PasteboardReading {
    func readPayload(sourceAppBundleID: String?) throws -> ClipboardPayload?
}

public final class PasteboardReader: PasteboardReading {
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
        if let filePayload = try readFilePayload(sourceAppBundleID: sourceAppBundleID) {
            return filePayload
        }

        if let imagePayload = try readImagePayload(sourceAppBundleID: sourceAppBundleID) {
            return imagePayload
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
                byteSize: Int64(Data(text.utf8).count + (formattedText?.data.count ?? 0))
            )
        }

        return nil
    }

    private func readFilePayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], let fileURL = objects.first else {
            return nil
        }

        let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let binaryRef = try binaryStore.bookmark(forFileURL: fileURL)
        return ClipboardPayload(
            kind: .file,
            binaryRef: binaryRef,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: ClipboardHashing.hash(url: fileURL),
            byteSize: fileSize
        )
    }

    private func readImagePayload(sourceAppBundleID: String?) throws -> ClipboardPayload? {
        guard let image = NSImage(pasteboard: pasteboard),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }

        let binaryRef = try binaryStore.storeImage(pngData, suggestedName: UUID().uuidString)
        return ClipboardPayload(
            kind: .image,
            binaryRef: binaryRef,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: ClipboardHashing.hash(binary: pngData, prefix: "image"),
            byteSize: Int64(pngData.count)
        )
    }

    private func readFormattedTextRepresentation() -> (type: NSPasteboard.PasteboardType, data: Data)? {
        let preferredTypes: [NSPasteboard.PasteboardType] = [.rtfd, .rtf, .html]
        for type in preferredTypes {
            if let data = pasteboard.data(forType: type), !data.isEmpty {
                return (type: type, data: data)
            }
        }
        return nil
    }
}
