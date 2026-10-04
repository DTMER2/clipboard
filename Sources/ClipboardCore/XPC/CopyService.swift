import Foundation

public struct CopyPayload: Codable, Sendable {
    public var kind: ClipboardItemKind
    public var textContent: String?
    public var formattedTextType: String?
    public var formattedTextData: Data?
    public var binaryRef: BinaryRef?

    public init(
        kind: ClipboardItemKind,
        textContent: String? = nil,
        formattedTextType: String? = nil,
        formattedTextData: Data? = nil,
        binaryRef: BinaryRef? = nil
    ) {
        self.kind = kind
        self.textContent = textContent
        self.formattedTextType = formattedTextType
        self.formattedTextData = formattedTextData
        self.binaryRef = binaryRef
    }
}

public enum CopyServiceError: LocalizedError {
    case itemNotFound
    case encodingFailed
    case decodingFailed
    case invalidService
    case remoteError(String)

    public var errorDescription: String? {
        switch self {
        case .itemNotFound:
            return AppLocalization.text("Clipboard item was not found.")
        case .encodingFailed:
            return AppLocalization.text("Failed to encode payload.")
        case .decodingFailed:
            return AppLocalization.text("Failed to decode payload.")
        case .invalidService:
            return AppLocalization.text("Failed to connect to clipboard copy service.")
        case .remoteError(let message):
            return message
        }
    }
}

public protocol CopyServiceProtocol: Sendable {
    func copyItem(id: UUID) async throws
    func copyRaw(payload: CopyPayload) async throws
}

@MainActor
public final class InProcessCopyService: CopyServiceProtocol {
    private let repository: ClipboardRepositoryProtocol
    private let writer: ClipboardWriting

    public init(repository: ClipboardRepositoryProtocol, writer: ClipboardWriting = ClipboardWriter()) {
        self.repository = repository
        self.writer = writer
    }

    public func copyItem(id: UUID) async throws {
        guard let item = try repository.item(id: id) else {
            throw CopyServiceError.itemNotFound
        }
        try writer.copy(item: item)
    }

    public func copyRaw(payload: CopyPayload) async throws {
        try writer.copy(payload: payload)
    }
}
