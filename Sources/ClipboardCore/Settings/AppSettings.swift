import Carbon.HIToolbox
import Combine
import Foundation

public enum SharedSettings {
    public static let preserveTextFormattingKey = "settings.preserveTextFormatting"

    public static func appGroupUserDefaults() -> UserDefaults? {
        UserDefaults(suiteName: AppConstants.appGroupID)
    }

    public static func shouldPreserveTextFormatting() -> Bool {
        appGroupUserDefaults()?.bool(forKey: preserveTextFormattingKey) ?? false
    }

    public static func setPreserveTextFormatting(_ enabled: Bool) {
        appGroupUserDefaults()?.set(enabled, forKey: preserveTextFormattingKey)
    }
}

public struct HotkeyConfiguration: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }
}

public struct QuickPanelKeyConfiguration: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32 = 0) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }
}

public struct QuickPanelKeyBindings: Codable, Equatable, Sendable {
    public var moveUp: QuickPanelKeyConfiguration
    public var moveDown: QuickPanelKeyConfiguration
    public var confirmCopy: QuickPanelKeyConfiguration

    public init(
        moveUp: QuickPanelKeyConfiguration = QuickPanelKeyConfiguration(keyCode: 126),
        moveDown: QuickPanelKeyConfiguration = QuickPanelKeyConfiguration(keyCode: 125),
        confirmCopy: QuickPanelKeyConfiguration = QuickPanelKeyConfiguration(keyCode: 36)
    ) {
        self.moveUp = moveUp
        self.moveDown = moveDown
        self.confirmCopy = confirmCopy
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    public static let defaultHotkeyConfiguration = HotkeyConfiguration(
        keyCode: 9,
        carbonModifiers: UInt32(cmdKey) | UInt32(shiftKey)
    )

    public static let defaultLookupHotkeyConfiguration = HotkeyConfiguration(
        keyCode: 5,
        carbonModifiers: UInt32(controlKey) | UInt32(optionKey)
    )

    @Published public var pollIntervalMs: Int {
        didSet { userDefaults.set(pollIntervalMs, forKey: Keys.pollIntervalMs) }
    }

    @Published public var excludedBundleIDs: [String] {
        didSet { userDefaults.set(excludedBundleIDs, forKey: Keys.excludedBundleIDs) }
    }

    @Published public var hotkeyConfiguration: HotkeyConfiguration? {
        didSet {
            if let hotkeyConfiguration {
                if let data = try? encoder.encode(hotkeyConfiguration) {
                    userDefaults.set(data, forKey: Keys.hotkeyConfiguration)
                }
            } else {
                userDefaults.removeObject(forKey: Keys.hotkeyConfiguration)
            }
        }
    }

    @Published public var lookupHotkeyConfiguration: HotkeyConfiguration? {
        didSet {
            if let lookupHotkeyConfiguration {
                if let data = try? encoder.encode(lookupHotkeyConfiguration) {
                    userDefaults.set(data, forKey: Keys.lookupHotkeyConfiguration)
                }
            } else {
                userDefaults.removeObject(forKey: Keys.lookupHotkeyConfiguration)
            }
        }
    }

    @Published public var quickPanelKeyBindings: QuickPanelKeyBindings {
        didSet {
            if let data = try? encoder.encode(quickPanelKeyBindings) {
                userDefaults.set(data, forKey: Keys.quickPanelKeyBindings)
            }
        }
    }

    @Published public var preserveTextFormatting: Bool {
        didSet {
            userDefaults.set(preserveTextFormatting, forKey: Keys.preserveTextFormatting)
            SharedSettings.setPreserveTextFormatting(preserveTextFormatting)
        }
    }

    private enum Keys {
        static let pollIntervalMs = "settings.pollIntervalMs"
        static let excludedBundleIDs = "settings.excludedBundleIDs"
        static let hotkeyConfiguration = "settings.hotkeyConfiguration"
        static let lookupHotkeyConfiguration = "settings.lookupHotkeyConfiguration"
        static let quickPanelKeyBindings = "settings.quickPanelKeyBindings"
        static let preserveTextFormatting = SharedSettings.preserveTextFormattingKey
    }

    private let userDefaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let storedInterval = userDefaults.integer(forKey: Keys.pollIntervalMs)
        self.pollIntervalMs = [300, 500, 1000].contains(storedInterval) ? storedInterval : 500

        self.excludedBundleIDs = userDefaults.stringArray(forKey: Keys.excludedBundleIDs) ?? []

        if let data = userDefaults.data(forKey: Keys.hotkeyConfiguration),
           let decoded = try? decoder.decode(HotkeyConfiguration.self, from: data) {
            self.hotkeyConfiguration = decoded
        } else {
            self.hotkeyConfiguration = Self.defaultHotkeyConfiguration
        }

        if let data = userDefaults.data(forKey: Keys.lookupHotkeyConfiguration),
           let decoded = try? decoder.decode(HotkeyConfiguration.self, from: data) {
            self.lookupHotkeyConfiguration = decoded
        } else {
            self.lookupHotkeyConfiguration = Self.defaultLookupHotkeyConfiguration
        }

        if let data = userDefaults.data(forKey: Keys.quickPanelKeyBindings),
           let decoded = try? decoder.decode(QuickPanelKeyBindings.self, from: data) {
            self.quickPanelKeyBindings = decoded
        } else {
            self.quickPanelKeyBindings = QuickPanelKeyBindings()
        }

        if userDefaults.object(forKey: Keys.preserveTextFormatting) != nil {
            self.preserveTextFormatting = userDefaults.bool(forKey: Keys.preserveTextFormatting)
        } else {
            self.preserveTextFormatting = SharedSettings.shouldPreserveTextFormatting()
        }
        SharedSettings.setPreserveTextFormatting(self.preserveTextFormatting)
    }

    public func setExcluded(bundleID: String, enabled: Bool) {
        var next = Set(excludedBundleIDs)
        if enabled {
            next.insert(bundleID)
        } else {
            next.remove(bundleID)
        }
        excludedBundleIDs = next.sorted()
    }
}
