import AppKit
import Foundation

struct IconSpec {
    let filename: String
    let points: CGFloat
    let scale: CGFloat
    let appearance: IconAppearance

    var pixels: Int { Int(points * scale) }
}

enum IconAppearance: CaseIterable {
    case light
    case dark

    var filenamePrefix: String {
        switch self {
        case .light:
            return "icon"
        case .dark:
            return "icon_dark"
        }
    }
}

let baseSpecs: [(points: CGFloat, scale: CGFloat)] = [
    (points: 16, scale: 1),
    (points: 16, scale: 2),
    (points: 32, scale: 1),
    (points: 32, scale: 2),
    (points: 128, scale: 1),
    (points: 128, scale: 2),
    (points: 256, scale: 1),
    (points: 256, scale: 2),
    (points: 512, scale: 1),
    (points: 512, scale: 2),
]

let appIconSpecs: [IconSpec] = baseSpecs.map { spec in
    let suffix = spec.scale == 1 ? "" : "@\(Int(spec.scale))x"
    return IconSpec(
        filename: "\(IconAppearance.light.filenamePrefix)_\(Int(spec.points))x\(Int(spec.points))\(suffix).png",
        points: spec.points,
        scale: spec.scale,
        appearance: .light
    )
}

let darkImageSpecs: [IconSpec] = [
    .init(filename: "dark_app_icon_512x512.png", points: 512, scale: 1, appearance: .dark),
    .init(filename: "dark_app_icon_512x512@2x.png", points: 512, scale: 2, appearance: .dark),
]

let darkImagesetContents = """
{
  "images" : [
    {
      "filename" : "dark_app_icon_512x512.png",
      "idiom" : "universal",
      "scale" : "1x"
    },
    {
      "filename" : "dark_app_icon_512x512@2x.png",
      "idiom" : "universal",
      "scale" : "2x"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
"""

func makeBackground(in rect: CGRect, appearance: IconAppearance) {
    let gradientColors: [NSColor]
    switch appearance {
    case .light:
        gradientColors = [
            NSColor(calibratedRed: 0.99, green: 0.67, blue: 0.23, alpha: 1.0),
            NSColor(calibratedRed: 0.94, green: 0.38, blue: 0.21, alpha: 1.0),
            NSColor(calibratedRed: 0.80, green: 0.16, blue: 0.23, alpha: 1.0),
        ]
    case .dark:
        gradientColors = [
            NSColor.black,
            NSColor.black,
            NSColor.black,
        ]
    }

    let gradient = NSGradient(colors: gradientColors)!

    let base = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.23, yRadius: rect.height * 0.23)
    gradient.draw(in: base, angle: -45)

    NSGraphicsContext.saveGraphicsState()
    base.addClip()

    let glowRect = rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.06)
    let glow = NSGradient(colors: [
        NSColor(calibratedWhite: 1.0, alpha: appearance == .light ? 0.28 : 0.0),
        NSColor(calibratedWhite: 1.0, alpha: appearance == .light ? 0.02 : 0.0),
    ])!
    glow.draw(in: NSBezierPath(ovalIn: glowRect), relativeCenterPosition: NSPoint(x: -0.4, y: 0.6))

    let stripeRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.58, width: rect.width, height: rect.height * 0.42)
    NSColor(calibratedWhite: 1.0, alpha: appearance == .light ? 0.08 : 0.0).setFill()
    NSBezierPath(rect: stripeRect).fill()

    NSGraphicsContext.restoreGraphicsState()
}

func drawSymbol(in rect: CGRect, appearance: IconAppearance) {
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
    shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: appearance == .light ? 0.22 : 0.48)
    shadow.shadowBlurRadius = rect.width * 0.04
    shadow.shadowOffset = NSSize(width: 0, height: -rect.height * 0.02)
    shadow.set()
    switch appearance {
    case .light:
        NSColor.white.setFill()
    case .dark:
        NSColor.white.setFill()
    }
    symbol.draw(in: symbolRect)
    NSGraphicsContext.restoreGraphicsState()
}

func pngData(for pixelSize: Int, appearance: IconAppearance) -> Data {
    let size = NSSize(width: pixelSize, height: pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to create bitmap representation.")
    }
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = CGRect(origin: .zero, size: size)
    NSColor.clear.setFill()
    rect.fill()
    makeBackground(in: rect, appearance: appearance)
    drawSymbol(in: rect, appearance: appearance)

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG.")
    }

    return png
}

guard CommandLine.arguments.count == 2 else {
    fputs("usage: swift generate_app_icon.swift <appiconset-output-directory>\n", stderr)
    exit(1)
}

let appIconDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let assetCatalogDirectory = appIconDirectory.deletingLastPathComponent()
let darkImagesetDirectory = assetCatalogDirectory.appendingPathComponent("DarkAppIcon.imageset", isDirectory: true)
let fileManager = FileManager.default
try fileManager.createDirectory(at: appIconDirectory, withIntermediateDirectories: true)
try fileManager.createDirectory(at: darkImagesetDirectory, withIntermediateDirectories: true)

for spec in appIconSpecs {
    let url = appIconDirectory.appendingPathComponent(spec.filename)
    try pngData(for: spec.pixels, appearance: spec.appearance).write(to: url)
    print("wrote \(url.path)")
}

for spec in darkImageSpecs {
    let url = darkImagesetDirectory.appendingPathComponent(spec.filename)
    try pngData(for: spec.pixels, appearance: spec.appearance).write(to: url)
    print("wrote \(url.path)")
}

let darkImagesetContentsURL = darkImagesetDirectory.appendingPathComponent("Contents.json")
try darkImagesetContents.write(to: darkImagesetContentsURL, atomically: true, encoding: .utf8)
print("wrote \(darkImagesetContentsURL.path)")
