@main
private enum QuickPanelClickChecks {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let canvas = QuickPanelCanvasView(frame: NSRect(x: 0, y: 0, width: 728, height: 681))
        let content = NSView(frame: NSRect(x: 104, y: 97, width: 520, height: 486))
        canvas.addSubview(content)
        canvas.panelContentView = content
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = canvas
        var dismissalCount = 0
        canvas.onClickOutside = { dismissalCount += 1 }
        func click(_ point: NSPoint) {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1)!
            canvas.mouseDown(with: event)
        }
        for point in [NSPoint(x: 110, y: 110), NSPoint(x: 364, y: 340), NSPoint(x: 610, y: 570)] {
            click(point)
        }
        precondition(dismissalCount == 0, "Clicks bubbling from panel labels and padding must not dismiss it")
        for point in [NSPoint(x: 20, y: 340), NSPoint(x: 700, y: 340), NSPoint(x: 364, y: 20)] {
            click(point)
        }
        precondition(dismissalCount == 3, "Clicks outside the panel must still dismiss it")
        print("PASS: panel interior clicks stay open; exterior clicks dismiss")
    }
}
