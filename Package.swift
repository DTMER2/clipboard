// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacClipboard",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ClipboardCore", targets: ["ClipboardCore"]),
        .executable(name: "MacClipboardApp", targets: ["MacClipboardApp"]),
        .library(name: "ClipboardWidgetExtension", targets: ["ClipboardWidgetExtension"]),
        .executable(name: "ClipboardCopyHelper", targets: ["ClipboardCopyHelper"])
    ],
    targets: [
        .target(
            name: "ClipboardCore",
            path: "Sources/ClipboardCore"
        ),
        .executableTarget(
            name: "MacClipboardApp",
            dependencies: ["ClipboardCore"],
            path: "Sources/MacClipboardApp"
        ),
        .target(
            name: "ClipboardWidgetExtension",
            dependencies: ["ClipboardCore"],
            path: "Sources/ClipboardWidgetExtension"
        ),
        .executableTarget(
            name: "ClipboardCopyHelper",
            dependencies: ["ClipboardCore"],
            path: "Sources/ClipboardCopyHelper"
        ),
        .testTarget(
            name: "ClipboardCoreTests",
            dependencies: ["ClipboardCore"],
            path: "Tests/ClipboardCoreTests"
        )
    ]
)
