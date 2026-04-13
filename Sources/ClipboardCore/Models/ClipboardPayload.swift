import Foundation

public struct ClipboardPayload: Sendable {
    public var kind: ClipboardItemKind
    public var textContent: String?
    public var formattedTextType: String?
    public var formattedTextData: Data?
    public var binaryRef: BinaryRef?
    public var sourceAppBundleID: String?
    public var contentHash: String
    public var byteSize: Int64

    public init(
        kind: ClipboardItemKind,
        textContent: String? = nil,
        formattedTextType: String? = nil,
        formattedTextData: Data? = nil,
        binaryRef: BinaryRef? = nil,
        sourceAppBundleID: String? = nil,
        contentHash: String,
        byteSize: Int64
    ) {
        self.kind = kind
        self.textContent = textContent
        self.formattedTextType = formattedTextType
        self.formattedTextData = formattedTextData
        self.binaryRef = binaryRef
        self.sourceAppBundleID = sourceAppBundleID
        self.contentHash = contentHash
        self.byteSize = byteSize
    }

    public func toItem(at date: Date = .now) -> ClipboardItem {
        ClipboardItem(
            createdAt: date,
            updatedAt: date,
            kind: kind,
            textContent: textContent,
            formattedTextType: formattedTextType,
            formattedTextData: formattedTextData,
            binaryRef: binaryRef,
            sourceAppBundleID: sourceAppBundleID,
            contentHash: contentHash,
            byteSize: byteSize
        )
    }
}
