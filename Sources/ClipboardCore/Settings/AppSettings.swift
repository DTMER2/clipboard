import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

public enum AppInterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, japanese = "ja", english = "en"

    public var id: String { rawValue }

    public func resolvedIdentifier(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        self == .system
            ? Bundle.preferredLocalizations(from: ["en", "ja"], forPreferences: preferredLanguages).first ?? "en"
            : rawValue
    }

    public var locale: Locale { Locale(identifier: resolvedIdentifier()) }
}

public enum AppLocalization {
    public static let languageDefaultsKey = "settings.interfaceLanguage"
    public static let interfaceSettingsDidChange = Notification.Name("MacClipboard.interfaceSettingsDidChange")

    public static var language: AppInterfaceLanguage {
        AppInterfaceLanguage(rawValue: UserDefaults.standard.string(forKey: languageDefaultsKey) ?? "") ?? .system
    }

    private static func localizedBundle(_ bundle: Bundle, language: AppInterfaceLanguage) -> Bundle {
        guard let path = bundle.path(forResource: language.resolvedIdentifier(), ofType: "lproj"),
              let localized = Bundle(path: path) else { return bundle }
        return localized
    }

    public static func text(_ key: String.LocalizationValue, language: AppInterfaceLanguage? = nil,
                            bundle: Bundle = .main) -> String {
        let selected = language ?? self.language
        return String(localized: key, bundle: localizedBundle(bundle, language: selected), locale: selected.locale)
    }

    public static func string(_ key: String, language: AppInterfaceLanguage? = nil,
                              bundle: Bundle = .main) -> String {
        localizedBundle(bundle, language: language ?? self.language).localizedString(forKey: key, value: nil, table: nil)
    }
}

public enum SharedSettings {
    public static let preserveTextFormattingKey = "settings.preserveTextFormatting"

    public static func appGroupUserDefaults() -> UserDefaults? {
        AppConstants.supportsAppGroupStorage ? UserDefaults(suiteName: AppConstants.appGroupID) : .standard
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
    public static let currentWelcomeGuideVersion = 3

    @Published public var interfaceLanguage: AppInterfaceLanguage {
        didSet {
            userDefaults.set(interfaceLanguage.rawValue, forKey: AppLocalization.languageDefaultsKey)
            NotificationCenter.default.post(name: AppLocalization.interfaceSettingsDidChange, object: self)
        }
    }

    @Published public var accentColorHex: String {
        didSet {
            userDefaults.set(accentColorHex, forKey: Keys.accentColorHex)
            NotificationCenter.default.post(name: AppLocalization.interfaceSettingsDidChange, object: self)
        }
    }

    public var accentColor: NSColor {
        Self.color(from: accentColorHex, fallback: .systemBlue)
    }

    @Published public var notchGlowColorHex: String {
        didSet {
            userDefaults.set(notchGlowColorHex, forKey: Keys.notchGlowColorHex)
            NotificationCenter.default.post(name: AppLocalization.interfaceSettingsDidChange, object: self)
        }
    }

    public var notchGlowColor: NSColor {
        Self.color(from: notchGlowColorHex, fallback: .white)
    }

    private static func color(from hex: String, fallback: NSColor) -> NSColor {
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return fallback }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    @Published public var notchHoverDelay: Double {
        didSet {
            let validated = Self.validatedHoverDelay(notchHoverDelay)
            if notchHoverDelay != validated {
                notchHoverDelay = validated
                return
            }
            userDefaults.set(notchHoverDelay, forKey: Keys.notchHoverDelay)
            NotificationCenter.default.post(name: AppLocalization.interfaceSettingsDidChange, object: self)
        }
    }

    private static func validatedHoverDelay(_ value: Double) -> Double {
        value.isFinite ? min(3, max(0.25, value)) : 1
    }

    public static let defaultHotkeyConfiguration = HotkeyConfiguration(
        keyCode: 9,
        carbonModifiers: UInt32(cmdKey) | UInt32(shiftKey)
    )

    public static let defaultLookupHotkeyConfiguration = HotkeyConfiguration(
        keyCode: 13,
        carbonModifiers: UInt32(controlKey)
    )

    public static let defaultGoogleSearchHotkeyConfiguration = HotkeyConfiguration(
        keyCode: 5,
        carbonModifiers: UInt32(controlKey)
    )

    /// Initial value is empty ("ask"): the user must pick a model folder via Choose...
    /// instead of starting from a personal absolute path.
    public static let defaultLocalLLMModelPath = ""
    /// Placeholder path used only by the "Demo" button for App Store screenshots.
    public static let demoLocalLLMModelPath = "/Users/demo/Models/translategemma-12b-it-4bit"
    private static let legacyTranslateGemmaLocalLLMModelPath = "/Users/yamadatarou/local_model/translategemma-12b-it-4bit"
    private static let legacyLocalLLMModelParentPath = "/Users/yamadatarou/local_model"
    private static let legacyQwenLocalLLMModelPath = "/Users/yamadatarou/local_model/Qwen3-4B-Instruct-2507-4bit"
    private static let legacyExternalLocalLLMModelPath = "/Volumes/SSD_1TB/Local_LLM/LLM/Qwen3.6-35B-A3B-4bit"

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

    @Published public var googleSearchHotkeyConfiguration: HotkeyConfiguration? {
        didSet {
            if let googleSearchHotkeyConfiguration {
                if let data = try? encoder.encode(googleSearchHotkeyConfiguration) {
                    userDefaults.set(data, forKey: Keys.googleSearchHotkeyConfiguration)
                }
            } else {
                userDefaults.removeObject(forKey: Keys.googleSearchHotkeyConfiguration)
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

    @Published public var localLLMBaseURL: String {
        didSet { userDefaults.set(localLLMBaseURL, forKey: Keys.localLLMBaseURL) }
    }

    @Published public var localLLMModelPath: String {
        didSet { userDefaults.set(localLLMModelPath, forKey: Keys.localLLMModelPath) }
    }

    @Published public var localLLMModelBookmarkData: Data? {
        didSet {
            if let localLLMModelBookmarkData {
                userDefaults.set(localLLMModelBookmarkData, forKey: Keys.localLLMModelBookmarkData)
            } else {
                userDefaults.removeObject(forKey: Keys.localLLMModelBookmarkData)
            }
        }
    }

    @Published public var localLLMAutoStartEnabled: Bool {
        didSet { userDefaults.set(localLLMAutoStartEnabled, forKey: Keys.localLLMAutoStartEnabled) }
    }

    @Published public var localLLMIdleTimeoutSeconds: Int {
        didSet { userDefaults.set(localLLMIdleTimeoutSeconds, forKey: Keys.localLLMIdleTimeoutSeconds) }
    }

    /// Currently active cloud translation provider, or `nil` to use the local LLM.
    @Published public var activeCloudProvider: CloudTranslationProvider? {
        didSet {
            if let activeCloudProvider {
                userDefaults.set(activeCloudProvider.rawValue, forKey: Keys.activeCloudProvider)
            } else {
                userDefaults.removeObject(forKey: Keys.activeCloudProvider)
            }
        }
    }

    /// Model name per provider (editable; falls back to the provider default when empty).
    @Published public var cloudTranslationModels: [CloudTranslationProvider: String] {
        didSet {
            for provider in CloudTranslationProvider.allCases {
                userDefaults.set(cloudTranslationModels[provider] ?? "", forKey: provider.modelDefaultsKey)
            }
        }
    }

    /// API keys per provider, mirrored to the Keychain (never written to UserDefaults).
    @Published public var cloudTranslationAPIKeys: [CloudTranslationProvider: String] {
        didSet {
            for provider in CloudTranslationProvider.allCases {
                KeychainStore.set(cloudTranslationAPIKeys[provider], for: provider.keychainAccount)
            }
        }
    }

    public func model(for provider: CloudTranslationProvider) -> String {
        let configured = (cloudTranslationModels[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return configured.isEmpty ? provider.defaultModel : configured
    }

    public func apiKey(for provider: CloudTranslationProvider) -> String {
        (cloudTranslationAPIKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func hasAPIKey(for provider: CloudTranslationProvider) -> Bool {
        !apiKey(for: provider).isEmpty
    }

    /// The provider that should actually handle translation, or `nil` for the local LLM.
    public var effectiveCloudProvider: CloudTranslationProvider? {
        guard let activeCloudProvider, hasAPIKey(for: activeCloudProvider) else { return nil }
        return activeCloudProvider
    }

    @Published public private(set) var lastSeenWelcomeGuideVersion: Int {
        didSet {
            userDefaults.set(lastSeenWelcomeGuideVersion, forKey: Keys.lastSeenWelcomeGuideVersion)
        }
    }

    private enum Keys {
        static let accentColorHex = "settings.accentColorHex"
        static let notchGlowColorHex = "settings.notchGlowColorHex"
        static let notchHoverDelay = "settings.notchHoverDelay"
        static let pollIntervalMs = "settings.pollIntervalMs"
        static let excludedBundleIDs = "settings.excludedBundleIDs"
        static let hotkeyConfiguration = "settings.hotkeyConfiguration"
        static let lookupHotkeyConfiguration = "settings.lookupHotkeyConfiguration"
        static let googleSearchHotkeyConfiguration = "settings.googleSearchHotkeyConfiguration"
        static let quickPanelKeyBindings = "settings.quickPanelKeyBindings"
        static let preserveTextFormatting = SharedSettings.preserveTextFormattingKey
        static let localLLMBaseURL = "settings.localLLMBaseURL"
        static let localLLMModelPath = "settings.localLLMModelPath"
        static let localLLMModelBookmarkData = "settings.localLLMModelBookmarkData"
        static let localLLMAutoStartEnabled = "settings.localLLMAutoStartEnabled"
        static let localLLMIdleTimeoutSeconds = "settings.localLLMIdleTimeoutSeconds"
        static let activeCloudProvider = "settings.activeCloudProvider"
        static let lastSeenWelcomeGuideVersion = "settings.lastSeenWelcomeGuideVersion"
        static let legacyHasSeenWelcomeGuide = "settings.hasSeenWelcomeGuide"
    }

    private let userDefaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.interfaceLanguage = AppInterfaceLanguage(rawValue: userDefaults.string(forKey: AppLocalization.languageDefaultsKey) ?? "") ?? .system
        self.accentColorHex = userDefaults.string(forKey: Keys.accentColorHex) ?? ""
        self.notchGlowColorHex = userDefaults.string(forKey: Keys.notchGlowColorHex) ?? ""
        self.notchHoverDelay = Self.validatedHoverDelay(userDefaults.object(forKey: Keys.notchHoverDelay) as? Double ?? 1)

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

        if let data = userDefaults.data(forKey: Keys.googleSearchHotkeyConfiguration),
           let decoded = try? decoder.decode(HotkeyConfiguration.self, from: data) {
            self.googleSearchHotkeyConfiguration = decoded
        } else {
            self.googleSearchHotkeyConfiguration = Self.defaultGoogleSearchHotkeyConfiguration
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

        self.localLLMBaseURL = userDefaults.string(forKey: Keys.localLLMBaseURL) ?? ""
        let storedLocalLLMModelPath = userDefaults.string(forKey: Keys.localLLMModelPath)
        self.localLLMModelPath = [
            Self.legacyExternalLocalLLMModelPath,
            Self.legacyQwenLocalLLMModelPath,
            Self.legacyTranslateGemmaLocalLLMModelPath,
            Self.legacyLocalLLMModelParentPath
        ].contains(storedLocalLLMModelPath)
            ? Self.defaultLocalLLMModelPath
            : (storedLocalLLMModelPath ?? Self.defaultLocalLLMModelPath)
        self.localLLMModelBookmarkData = userDefaults.data(forKey: Keys.localLLMModelBookmarkData)

        if userDefaults.object(forKey: Keys.localLLMAutoStartEnabled) != nil {
            self.localLLMAutoStartEnabled = userDefaults.bool(forKey: Keys.localLLMAutoStartEnabled)
        } else {
            self.localLLMAutoStartEnabled = true
        }

        let storedIdleTimeout = userDefaults.integer(forKey: Keys.localLLMIdleTimeoutSeconds)
        self.localLLMIdleTimeoutSeconds = [60, 180, 300, 600, 900].contains(storedIdleTimeout)
            ? storedIdleTimeout
            : 600

        if let rawProvider = userDefaults.string(forKey: Keys.activeCloudProvider) {
            self.activeCloudProvider = CloudTranslationProvider(rawValue: rawProvider)
        } else {
            self.activeCloudProvider = nil
        }

        var models: [CloudTranslationProvider: String] = [:]
        var apiKeys: [CloudTranslationProvider: String] = [:]
        for provider in CloudTranslationProvider.allCases {
            models[provider] = userDefaults.string(forKey: provider.modelDefaultsKey) ?? ""
            apiKeys[provider] = KeychainStore.string(for: provider.keychainAccount) ?? ""
        }
        self.cloudTranslationModels = models
        self.cloudTranslationAPIKeys = apiKeys

        if userDefaults.object(forKey: Keys.lastSeenWelcomeGuideVersion) != nil {
            self.lastSeenWelcomeGuideVersion = userDefaults.integer(forKey: Keys.lastSeenWelcomeGuideVersion)
        } else if userDefaults.bool(forKey: Keys.legacyHasSeenWelcomeGuide) {
            self.lastSeenWelcomeGuideVersion = 1
        } else {
            self.lastSeenWelcomeGuideVersion = 0
        }
        SharedSettings.setPreserveTextFormatting(self.preserveTextFormatting)
    }

    public var shouldShowWelcomeGuideOnLaunch: Bool {
        lastSeenWelcomeGuideVersion == 0
    }

    public func markWelcomeGuideSeen() {
        lastSeenWelcomeGuideVersion = Self.currentWelcomeGuideVersion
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
