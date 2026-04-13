import Foundation

@objc public protocol CopyServiceXPCProtocol {
    func copyItem(id: String, reply: @escaping (String?) -> Void)
    func copyRaw(_ payloadData: Data, reply: @escaping (String?) -> Void)
}

public actor XPCCopyServiceClient: CopyServiceProtocol {
    private let connection: NSXPCConnection
    private let encoder = JSONEncoder()

    public init(serviceName: String = AppConstants.xpcServiceName) {
        self.connection = NSXPCConnection(serviceName: serviceName)
        self.connection.remoteObjectInterface = NSXPCInterface(with: CopyServiceXPCProtocol.self)
        self.connection.resume()
    }

    public func invalidate() {
        connection.invalidate()
    }

    public func copyItem(id: UUID) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let proxyObject = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: CopyServiceError.remoteError(error.localizedDescription))
            }

            guard let proxy = proxyObject as? CopyServiceXPCProtocol else {
                continuation.resume(throwing: CopyServiceError.invalidService)
                return
            }

            proxy.copyItem(id: id.uuidString) { errorMessage in
                if let errorMessage {
                    continuation.resume(throwing: CopyServiceError.remoteError(errorMessage))
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    public func copyRaw(payload: CopyPayload) async throws {
        guard let payloadData = try? encoder.encode(payload) else {
            throw CopyServiceError.encodingFailed
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let proxyObject = connection.remoteObjectProxyWithErrorHandler { error in
                continuation.resume(throwing: CopyServiceError.remoteError(error.localizedDescription))
            }

            guard let proxy = proxyObject as? CopyServiceXPCProtocol else {
                continuation.resume(throwing: CopyServiceError.invalidService)
                return
            }

            proxy.copyRaw(payloadData) { errorMessage in
                if let errorMessage {
                    continuation.resume(throwing: CopyServiceError.remoteError(errorMessage))
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
