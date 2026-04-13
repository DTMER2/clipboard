import AppKit
import Foundation

struct IconSpec {
    let filename: String
    let points: CGFloat
    let scale: CGFloat

    var pixels: Int { Int(points * scale) }
}

let specs: [IconSpec] = [
    .init(filename: "icon_16x16.png", points: 16, scale: 1),
    .init(filename: "icon_16x16@2x.png", points: 16, scale: 2),
    .init(filename: "icon_32x32.png", points: 32, scale: 1),
    .init(filename: "icon_32x32@2x.png", points: 32, scale: 2),
    .init(filename: "icon_128x128.png", points: 128, scale: 1),
    .init(filename: "icon_128x128@2x.png", points: 128, scale: 2),
    .init(filename: "icon_256x256.png", points: 256, scale: 1),
    .init(filename: "icon_256x256@2x.png", points: 256, scale: 2),
    .init(filename: "icon_512x512.png", points: 512, scale: 1),
    .init(filename: "icon_512x512@2x.png", points: 512, scale: 2),
]

func makeBackground(in rect: CGRect) {
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.99, green: 0.67, blue: 0.23, alpha: 1.0),
        NSColor(calibratedRed: 0.94, green: 0.38, blue: 0.21, alpha: 1.0),
        NSColor(calibratedRed: 0.80, green: 0.16, blue: 0.23, alpha: 1.0),
    ])!

    let base = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.23, yRadius: rect.height * 0.23)
    gradient.draw(in: base, angle: -45)

    NSGraphicsContext.saveGraphicsState()
    base.addClip()

    let glowRect = rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.06)
    let glow = NSGradient(colors: [
        NSColor(calibratedWhite: 1.0, alpha: 0.28),
        NSColor(calibratedWhite: 1.0, alpha: 0.02),
    ])!
    glow.draw(in: NSBezierPath(ovalIn: glowRect), relativeCenterPosition: NSPoint(x: -0.4, y: 0.6))

    let stripeRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.58, width: rect.width, height: rect.height * 0.42)
    NSColor(calibratedWhite: 1.0, alpha: 0.08).setFill()
    NSBezierPath(rect: stripeRect).fill()

    NSGraphicsContext.restoreGraphicsState()
}

func drawSymbol(in rect: CGRect) {
    let symbolSize = rect.width * 0.53
    let configuration = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .bold)
    guard let symbol = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else {
        fatalError("Failed to create SF Symbol image.")
    }

    let symbolRect = CGRect(
        x: rect.midX - symbolSize / 2,
        y: rect.midY - symbolSize / 2 + rect.height * 0.01,
        width: symbolSize,
        height: symbolSize
    )

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.22)
    shadow.shadowBlurRadius = rect.width * 0.04
    shadow.shadowOffset = NSSize(width: 0, height: -rect.height * 0.02)
    shadow.set()
    NSColor.white.setFill()
    symbol.draw(in: symbolRect)
    NSGraphicsContext.restoreGraphicsState()
}

func pngData(for pixelSize: Int) -> Data {
    let size = NSSize(width: pixelSize, height: pixelSize)
    let image = NSImage(size: size)
    image.lockFocus()

    let rect = CGRect(origin: .zero, size: size)
    NSColor.clear.setFill()
    rect.fill()
    makeBackground(in: rect)
    drawSymbol(in: rect)

    image.unlockFocus()

    guard
        let tiff = image.tiffRepresentation,
        let rep = NSBitmapImageRep(data: tiff),
        let png = rep.representation(using: .png, properties: [:])
    else {
        fatalError("Failed to encode PNG.")
    }

    return png
}

guard CommandLine.arguments.count == 2 else {
    fputs("usage: swift generate_app_icon.swift <output-directory>\n", stderr)
    exit(1)
}

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fileManager = FileManager.default
try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

for spec in specs {
    let url = outputDirectory.appendingPathComponent(spec.filename)
    try pngData(for: spec.pixels).write(to: url)
    print("wrote \(url.path)")
}
