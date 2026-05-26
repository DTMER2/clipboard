import AppKit
import ClipboardCore
import Foundation
import Testing
import UniformTypeIdentifiers

@MainActor
struct PasteboardReaderTests {
    private static let fileURLPasteboardType = NSPasteboard.PasteboardType(UTType.fileURL.identifier)
    private static let legacyFilenamesPasteboardType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    @Test
    func readsPNGImageDataFromPasteboard() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let pngData = try makeImageData(type: .png)
        pasteboard.declareTypes([.png], owner: nil)
        #expect(pasteboard.setData(pngData, forType: .png))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.example.test")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .image)
        #expect(requiredPayload.binaryRef?.uti == UTType.png.identifier)
        #expect(requiredPayload.binaryRef?.originalFilename?.hasSuffix(".png") == true)
        #expect(requiredPayload.byteSize == Int64(pngData.count))
    }

    @Test
    func fallsBackToTIFFImageWhenOnlyNSImageIsAvailable() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let image = try makeNSImage()
        #expect(pasteboard.writeObjects([image]))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.example.test")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .image)
        #expect(requiredPayload.binaryRef?.uti == UTType.tiff.identifier || requiredPayload.binaryRef?.uti == UTType.png.identifier)
    }

    @Test
    func prefersImageDataOverStringEncodedFileURLWhenPasteboardAlsoContainsImageData() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let fileURL = try makeTempFileURL(named: "Screenshot.png", contents: Data("placeholder".utf8))
        let pngData = try makeImageData(type: .png)
        pasteboard.declareTypes([.png, Self.fileURLPasteboardType], owner: nil)
        #expect(pasteboard.setData(pngData, forType: .png))
        #expect(pasteboard.setString(fileURL.absoluteString, forType: Self.fileURLPasteboardType))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.apple.screencapture")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .image)
        #expect(requiredPayload.binaryRef?.uti == UTType.png.identifier)
        #expect(requiredPayload.binaryRef?.originalFilename?.hasSuffix(".png") == true)
    }

    @Test
    func keepsFinderCopiesAsFilesWhenImageRepresentationAlsoExists() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let fileURL = try makeTempFileURL(named: "FinderCopy.png", contents: Data("placeholder".utf8))
        let pngData = try makeImageData(type: .png)
        pasteboard.declareTypes([.png, Self.fileURLPasteboardType], owner: nil)
        #expect(pasteboard.setData(pngData, forType: .png))
        #expect(pasteboard.setString(fileURL.absoluteString, forType: Self.fileURLPasteboardType))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.apple.finder")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .file)
        #expect(requiredPayload.binaryRef?.originalFilename == "FinderCopy.png")
    }

    @Test
    func readsFileURLStringFromPasteboardItem() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let fileURL = try makeTempFileURL(named: "Sample.txt", contents: Data("hello".utf8))
        pasteboard.declareTypes([Self.fileURLPasteboardType], owner: nil)
        #expect(pasteboard.setString(fileURL.absoluteString, forType: Self.fileURLPasteboardType))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.example.test")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .file)
        #expect(requiredPayload.binaryRef?.originalFilename == "Sample.txt")
        #expect(requiredPayload.byteSize > 0)
    }

    @Test
    func readsLegacyFinderFileListFromPasteboard() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("PasteboardReaderTests-\(UUID().uuidString)"))
        pasteboard.clearContents()

        let fileURL = try makeTempFileURL(named: "Legacy.txt", contents: Data("legacy".utf8))
        pasteboard.declareTypes([Self.legacyFilenamesPasteboardType], owner: nil)
        #expect(pasteboard.setPropertyList([fileURL.path], forType: Self.legacyFilenamesPasteboardType))

        let reader = PasteboardReader(
            pasteboard: pasteboard,
            binaryStore: FileBackedBinaryStore(baseFolderURL: makeTempFolderURL())
        )

        let payload = try reader.readPayload(sourceAppBundleID: "com.example.test")
        let requiredPayload = try #require(payload)
        #expect(requiredPayload.kind == .file)
        #expect(requiredPayload.binaryRef?.originalFilename == "Legacy.txt")
        #expect(requiredPayload.byteSize > 0)
    }

    private func makeNSImage() throws -> NSImage {
        let size = NSSize(width: 8, height: 8)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        image.unlockFocus()
        return image
    }

    private func makeImageData(type: NSPasteboard.PasteboardType) throws -> Data {
        let image = try makeNSImage()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            throw CocoaError(.coderInvalidValue)
        }

        switch type {
        case .png:
            if let data = bitmap.representation(using: .png, properties: [:]) {
                return data
            }
        case .tiff:
            return tiffData
        default:
            break
        }

        throw CocoaError(.coderInvalidValue)
    }

    private func makeTempFolderURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeTempFileURL(named name: String, contents: Data) throws -> URL {
        let folderURL = makeTempFolderURL()
        let fileURL = folderURL.appendingPathComponent(name)
        try contents.write(to: fileURL)
        return fileURL
    }
}
