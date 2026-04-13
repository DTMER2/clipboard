import Foundation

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

    public static func sharedContainerURL(fileManager: FileManager = .default) -> URL {
        if let appGroupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return appGroupURL
        }

        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let url = baseURL.appendingPathComponent("MacClipboard", isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
