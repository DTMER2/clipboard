import AppKit
import ClipboardCore

struct SelectedTextContext {
    let text: String
    let anchorRect: CGRect
}

#if APP_STORE
@MainActor
struct SelectedTextReader {
    func readCurrentSelection(promptForAccessibility: Bool = false) throws -> SelectedTextContext {
        try Self.context(from: .general)
    }

    static func context(from pasteboard: NSPasteboard) throws -> SelectedTextContext {
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceInputError.emptyText
        }
        let point = NSEvent.mouseLocation
        return SelectedTextContext(text: text, anchorRect: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2))
    }

    private enum ServiceInputError: LocalizedError {
        case emptyText

        var errorDescription: String? {
            AppLocalization.text("Copy text first, or select text and choose MacClipboard from the Services menu.")
        }
    }
}

@MainActor
final class SelectionServicesProvider: NSObject {
    var onTranslate: ((SelectedTextContext) -> Void)?
    var onSearch: ((SelectedTextContext) -> Void)?

    @objc func translateSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        receive(pasteboard, error: error, action: onTranslate)
    }

    @objc func searchSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        receive(pasteboard, error: error, action: onSearch)
    }

    private func receive(_ pasteboard: NSPasteboard, error: AutoreleasingUnsafeMutablePointer<NSString?>, action: ((SelectedTextContext) -> Void)?) {
        do {
            let context = try SelectedTextReader.context(from: pasteboard)
            action?(context)
        } catch let inputError {
            error.pointee = inputError.localizedDescription as NSString
        }
    }
}
#endif
