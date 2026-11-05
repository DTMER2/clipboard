import AppIntents
import ClipboardCore
import Foundation

struct WidgetCopyIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy Clipboard Item"
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Item ID")
    var itemID: String

    init() {
        self.itemID = ""
    }

    init(itemID: String) {
        self.itemID = itemID
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let uuid = UUID(uuidString: itemID) else {
            return .result(dialog: "Invalid clipboard item id.")
        }

        WidgetCopyBridge.postCopyRequest(itemID: uuid)

        do {
            let client = XPCCopyServiceClient()
            try await client.copyItem(id: uuid)
        } catch {
            // Main app handles the pending copy request via bridge fallback.
            return .result(dialog: "Copy requested.")
        }
        return .result(dialog: "Copied!")
    }
}
