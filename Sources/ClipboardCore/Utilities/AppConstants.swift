import Foundation
import Security

public enum AppConstants {
    public static let defaultAppGroupID = "group.jp.coremedica.macclipboard"
    public static let appGroupEnvironmentKey = "MAC_CLIPBOARD_APP_GROUP"
    public static let snapshotFileName = "widget_snapshot.json"
    public static let imageStorageFolder = "ClipboardImages"
    public static let maxHistoryItems = 100
    public static let widgetDisplayItems = 5
    public static let maxBinaryBytes = 100 * 1024 * 1024
    public static let xpcServiceName = "jp.coremedica.macclipboard.copyhelper"
    public static let widgetCopyNotificationName = "jp.coremedica.macclipboard.widget.copyitem"
    public static let widgetCopyNotificationItemIDKey = "itemID"
    public static let widgetPendingCopyItemIDKey = "widget.pendingCopy.itemID"
    public static let widgetCopyURLScheme = "macclipboard"
    public static let widgetCopyURLHost = "copy"
    public static let widgetCopyURLItemIDQueryKey = "itemID"

    public static var appGroupID: String {
        ProcessInfo.processInfo.environment[appGroupEnvironmentKey] ?? defaultAppGroupID
    }

    // A locally signed build has no developer identity with which macOS can
    // authorize the protected group container, even when its URL is returned.
    public static let supportsAppGroupStorage: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any],
              let team = values[kSecCodeInfoTeamIdentifier as String] as? String else { return false }
        return !team.isEmpty
    }()

    public static func sharedContainerURL(fileManager: FileManager = .default) -> URL {
        if supportsAppGroupStorage,
           let appGroupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return appGroupURL
        }

        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let url = baseURL.appendingPathComponent("MacClipboard", isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
