import ClipboardCore
import Foundation
import SwiftData

final class CopyServiceHost: NSObject, NSXPCListenerDelegate, CopyServiceXPCProtocol {
    private let repository: ClipboardRepository
    private let writer: ClipboardWriter
    private let decoder = JSONDecoder()

    override init() {
        let container: ModelContainer
        do {
            container = try ModelContainerFactory.makePersistentContainer()
        } catch {
            fatalError("Unable to initialize model container: \(error.localizedDescription)")
        }

        let context = ModelContext(container)
        self.repository = ClipboardRepository(context: context)
        self.writer = ClipboardWriter()
        super.init()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: CopyServiceXPCProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }

    func copyItem(id: String, reply: @escaping (String?) -> Void) {
        guard let uuid = UUID(uuidString: id) else {
            reply("Invalid item id")
            return
        }

        do {
            guard let item = try repository.item(id: uuid) else {
                reply(CopyServiceError.itemNotFound.localizedDescription)
                return
            }

            try writer.copy(item: item)
            reply(nil)
        } catch {
            reply(error.localizedDescription)
        }
    }

    func copyRaw(_ payloadData: Data, reply: @escaping (String?) -> Void) {
        guard let payload = try? decoder.decode(CopyPayload.self, from: payloadData) else {
            reply(CopyServiceError.decodingFailed.localizedDescription)
            return
        }

        do {
            try writer.copy(payload: payload)
            reply(nil)
        } catch {
            reply(error.localizedDescription)
        }
    }
}
