import Foundation

public enum WidgetCopyBridge {
    public static let notificationName = Notification.Name(AppConstants.widgetCopyNotificationName)

    public static func copyURL(itemID: UUID) -> URL {
        var components = URLComponents()
        components.scheme = AppConstants.widgetCopyURLScheme
        components.host = AppConstants.widgetCopyURLHost
        components.queryItems = [
            URLQueryItem(name: AppConstants.widgetCopyURLItemIDQueryKey, value: itemID.uuidString)
        ]
        return components.url!
    }

    public static func postCopyRequest(itemID: UUID) {
        sharedDefaults()?.set(itemID.uuidString, forKey: AppConstants.widgetPendingCopyItemIDKey)
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: nil,
            userInfo: [AppConstants.widgetCopyNotificationItemIDKey: itemID.uuidString],
            deliverImmediately: true
        )
    }

    public static func consumePendingCopyRequest() -> UUID? {
        guard
            let defaults = sharedDefaults(),
            let rawID = defaults.string(forKey: AppConstants.widgetPendingCopyItemIDKey),
            let id = UUID(uuidString: rawID)
        else {
            return nil
        }
        defaults.removeObject(forKey: AppConstants.widgetPendingCopyItemIDKey)
        return id
    }

    public static func clearPendingCopyRequest(itemID: UUID) {
        guard
            let defaults = sharedDefaults(),
            let rawID = defaults.string(forKey: AppConstants.widgetPendingCopyItemIDKey),
            let pendingID = UUID(uuidString: rawID),
            pendingID == itemID
        else {
            return
        }
        defaults.removeObject(forKey: AppConstants.widgetPendingCopyItemIDKey)
    }

    public static func extractItemID(from userInfo: [AnyHashable: Any]?) -> UUID? {
        guard
            let userInfo,
            let rawID = userInfo[AppConstants.widgetCopyNotificationItemIDKey] as? String,
            let id = UUID(uuidString: rawID)
        else {
            return nil
        }
        return id
    }

    public static func extractItemID(from url: URL) -> UUID? {
        guard
            url.scheme == AppConstants.widgetCopyURLScheme,
            url.host == AppConstants.widgetCopyURLHost,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let rawID = components.queryItems?.first(where: { $0.name == AppConstants.widgetCopyURLItemIDQueryKey })?.value,
            let id = UUID(uuidString: rawID)
        else {
            return nil
        }
        return id
    }

    private static func sharedDefaults() -> UserDefaults? {
        UserDefaults(suiteName: AppConstants.appGroupID)
    }
}
