import AppKit

@main
private enum SelectionServicesChecks {
    @MainActor static func main() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let originalClipboardChangeCount = NSPasteboard.general.changeCount
        let provider = SelectionServicesProvider()
        var translated: String?
        var searched: String?
        provider.onTranslate = { translated = $0.text }
        provider.onSearch = { searched = $0.text }
        precondition(provider.responds(to: NSSelectorFromString("translateSelection:userData:error:")))
        precondition(provider.responds(to: NSSelectorFromString("searchSelection:userData:error:")))

        board.setString("first line\n二行目", forType: .string)
        var error: NSString?
        provider.translateSelection(board, userData: nil, error: &error)
        precondition(error == nil && translated == "first line\n二行目")
        provider.searchSelection(board, userData: nil, error: &error)
        precondition(error == nil && searched == translated)
        precondition(NSPasteboard.general.changeCount == originalClipboardChangeCount,
                     "Services must not temporarily copy or alter the user's clipboard")

        translated = nil
        board.clearContents()
        board.setString(" \n\t", forType: .string)
        provider.translateSelection(board, userData: nil, error: &error)
        precondition(error != nil && translated == nil, "Blank service input must not start translation")
        error = nil
        board.clearContents()
        provider.searchSelection(board, userData: nil, error: &error)
        precondition(error != nil, "Non-text service input must report an error")
        print("PASS: Services selectors, Unicode/multiline input, isolated pasteboard, blank/missing input")
    }
}
