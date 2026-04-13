import AppKit
import Foundation

public protocol FrontmostAppProviding {
    func frontmostBundleID() -> String?
}

public struct FrontmostAppProvider: FrontmostAppProviding {
    public init() {}

    public func frontmostBundleID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
}
