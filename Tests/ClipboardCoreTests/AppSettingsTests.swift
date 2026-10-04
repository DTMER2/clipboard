import ClipboardCore
import Foundation
import Testing

@MainActor
struct AppSettingsTests {
    @Test
    func notchGlowColorIsIndependentAndPersists() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)
        #expect(settings.notchGlowColorHex.isEmpty)
        #expect(settings.notchGlowColor == .white)
        settings.accentColorHex = "FF8000"
        #expect(settings.notchGlowColor == .white)
        settings.notchGlowColorHex = "00FF00"
        let reloaded = AppSettings(userDefaults: defaults)
        #expect(reloaded.notchGlowColorHex == "00FF00")
        #expect(reloaded.notchGlowColor.greenComponent == 1)
        #expect(reloaded.accentColorHex == "FF8000")
        reloaded.notchGlowColorHex = ""
        #expect(reloaded.notchGlowColor == .white)
        #expect(reloaded.accentColorHex == "FF8000")
    }

    @Test
    func interfacePreferencesPersistAndValidate() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)
        #expect(settings.interfaceLanguage == .system)
        #expect(settings.accentColorHex.isEmpty)
        #expect(settings.accentColor == .systemBlue)
        #expect(settings.notchHoverDelay == 1)
        settings.interfaceLanguage = .japanese
        settings.accentColorHex = "FF8000"
        settings.notchHoverDelay = 2.5
        let reloaded = AppSettings(userDefaults: defaults)
        #expect(reloaded.interfaceLanguage == .japanese)
        #expect(reloaded.accentColorHex == "FF8000")
        #expect(reloaded.notchHoverDelay == 2.5)
        settings.notchHoverDelay = -1
        #expect(settings.notchHoverDelay == 0.25)
        settings.notchHoverDelay = 100
        #expect(settings.notchHoverDelay == 3)
        settings.notchHoverDelay = .nan
        #expect(settings.notchHoverDelay == 1)
        defaults.set("unknown", forKey: AppLocalization.languageDefaultsKey)
        defaults.set("invalid", forKey: "settings.accentColorHex")
        let repaired = AppSettings(userDefaults: defaults)
        #expect(repaired.interfaceLanguage == .system)
        #expect(repaired.accentColor == .systemBlue)
    }

    @Test
    func interfaceLanguageResolvesSupportedLanguages() {
        #expect(AppInterfaceLanguage.japanese.resolvedIdentifier(preferredLanguages: ["en-US"]) == "ja")
        #expect(AppInterfaceLanguage.english.resolvedIdentifier(preferredLanguages: ["ja-JP"]) == "en")
        #expect(AppInterfaceLanguage.system.resolvedIdentifier(preferredLanguages: ["ja-JP", "en-US"]) == "ja")
        #expect(AppInterfaceLanguage.system.resolvedIdentifier(preferredLanguages: ["fr-FR"]) == "en")
    }

    @Test
    func welcomeGuideIsShownForFreshInstall() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.shouldShowWelcomeGuideOnLaunch == true)
    }

    @Test
    func welcomeGuideVersionPersistsAfterDismiss() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        settings.markWelcomeGuideSeen()

        let reloaded = AppSettings(userDefaults: defaults)
        #expect(reloaded.shouldShowWelcomeGuideOnLaunch == false)
        #expect(reloaded.lastSeenWelcomeGuideVersion == AppSettings.currentWelcomeGuideVersion)
    }

    @Test
    func legacyWelcomeGuideFlagMigratesWithoutRepeatingTutorial() {
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: "settings.hasSeenWelcomeGuide")

        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.lastSeenWelcomeGuideVersion == 1)
        #expect(settings.shouldShowWelcomeGuideOnLaunch == false)
    }

    @Test
    func olderTutorialVersionDoesNotRepeatOnLaunch() {
        let defaults = makeIsolatedDefaults()
        defaults.set(2, forKey: "settings.lastSeenWelcomeGuideVersion")
        let settings = AppSettings(userDefaults: defaults)
        #expect(settings.shouldShowWelcomeGuideOnLaunch == false)
    }

    @Test
    func localLLMSettingsHaveLazyStartupDefaults() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.localLLMBaseURL == "")
        #expect(settings.localLLMModelPath == AppSettings.defaultLocalLLMModelPath)
        #expect(settings.localLLMModelPath == "")
        #expect(settings.localLLMAutoStartEnabled == true)
        #expect(settings.localLLMIdleTimeoutSeconds == 600)
    }

    @Test
    func legacyDeveloperLocalLLMPathMigratesToDemoPath() {
        let defaults = makeIsolatedDefaults()
        defaults.set("/Users/yamadatarou/local_model/translategemma-12b-it-4bit", forKey: "settings.localLLMModelPath")

        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.localLLMModelPath == AppSettings.defaultLocalLLMModelPath)
    }

    @Test
    func googleSearchHotkeyHasDefaultAndPersists() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.googleSearchHotkeyConfiguration == AppSettings.defaultGoogleSearchHotkeyConfiguration)
        #expect(settings.hotkeyConfiguration == HotkeyConfiguration(keyCode: 9, carbonModifiers: 768))
        #expect(settings.googleSearchHotkeyConfiguration == HotkeyConfiguration(keyCode: 5, carbonModifiers: 4096))
        #expect(settings.lookupHotkeyConfiguration == HotkeyConfiguration(keyCode: 13, carbonModifiers: 4096))

        let custom = HotkeyConfiguration(keyCode: 35, carbonModifiers: 256)
        settings.googleSearchHotkeyConfiguration = custom

        let reloaded = AppSettings(userDefaults: defaults)
        #expect(reloaded.googleSearchHotkeyConfiguration == custom)
    }

    @Test
    func localLLMSettingsPersist() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        settings.localLLMBaseURL = "http://127.0.0.1:9999/v1"
        settings.localLLMModelPath = "/Users/example/model"
        settings.localLLMAutoStartEnabled = false
        settings.localLLMIdleTimeoutSeconds = 600

        let reloaded = AppSettings(userDefaults: defaults)
        #expect(reloaded.localLLMBaseURL == "http://127.0.0.1:9999/v1")
        #expect(reloaded.localLLMModelPath == "/Users/example/model")
        #expect(reloaded.localLLMAutoStartEnabled == false)
        #expect(reloaded.localLLMIdleTimeoutSeconds == 600)
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "AppSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
