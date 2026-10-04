import AppKit
import Foundation

public enum ClipboardWriteError: LocalizedError {
    case missingText
    case missingBinaryReference
    case unsupportedKind
    case pasteboardWriteFailed

    public var errorDescription: String? {
        switch self {
        case .missingText:
            return AppLocalization.text("Text payload is missing.")
        case .missingBinaryReference:
            return AppLocalization.text("Binary payload is missing.")
        case .unsupportedKind:
            return AppLocalization.text("Unsupported clipboard payload kind.")
        case .pasteboardWriteFailed:
            return AppLocalization.text("Failed to write content to the clipboard.")
        }
    }
}

public protocol ClipboardWriting {
    func copy(item: ClipboardItem) throws
    func copy(payload: CopyPayload) throws
}

public final class ClipboardWriter: ClipboardWriting {
    private let pasteboard: NSPasteboard
    private let binaryStore: BinaryStoring
    private let preserveTextFormattingProvider: () -> Bool

    public init(
        pasteboard: NSPasteboard = .general,
        binaryStore: BinaryStoring = FileBackedBinaryStore(),
        preserveTextFormattingProvider: @escaping () -> Bool = { SharedSettings.shouldPreserveTextFormatting() }
    ) {
        self.pasteboard = pasteboard
        self.binaryStore = binaryStore
        self.preserveTextFormattingProvider = preserveTextFormattingProvider
    }

    public func copy(item: ClipboardItem) throws {
        try copy(
            payload: CopyPayload(
                kind: item.kind,
                textContent: item.textContent,
                formattedTextType: item.formattedTextType,
                formattedTextData: item.formattedTextData,
                binaryRef: item.binaryRef
            )
        )
    }

    public func copy(payload: CopyPayload) throws {
        pasteboard.clearContents()

        switch payload.kind {
        case .text:
            guard let text = payload.textContent else {
                throw ClipboardWriteError.missingText
            }
            if preserveTextFormattingProvider(),
               let formattedTextType = payload.formattedTextType,
               let formattedTextData = payload.formattedTextData {
                let pasteboardItem = NSPasteboardItem()
                let didSetPlainText = pasteboardItem.setString(text, forType: .string)
                let didSetFormattedText = pasteboardItem.setData(formattedTextData, forType: .init(formattedTextType))
                if didSetPlainText && didSetFormattedText && pasteboard.writeObjects([pasteboardItem]) {
                    return
                }
            }

            guard pasteboard.setString(text, forType: .string) else {
                throw ClipboardWriteError.pasteboardWriteFailed
            }

        case .image:
            guard let binaryRef = payload.binaryRef else {
                throw ClipboardWriteError.missingBinaryReference
            }
            let fileURL = try binaryStore.resolveURL(from: binaryRef)
            let imageData = try Data(contentsOf: fileURL)
            guard let image = NSImage(data: imageData) else {
                throw ClipboardWriteError.unsupportedKind
            }
            guard pasteboard.writeObjects([image]) else {
                throw ClipboardWriteError.pasteboardWriteFailed
            }

        case .file:
            guard let binaryRef = payload.binaryRef else {
                throw ClipboardWriteError.missingBinaryReference
            }

            let fileURL = try binaryStore.resolveURL(from: binaryRef)
            let accessGranted = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessGranted {
                    fileURL.stopAccessingSecurityScopedResource()
                }
            }
            guard pasteboard.writeObjects([fileURL as NSURL]) else {
                throw ClipboardWriteError.pasteboardWriteFailed
            }
        }
    }
}
