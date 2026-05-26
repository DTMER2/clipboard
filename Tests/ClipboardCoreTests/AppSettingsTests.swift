import ClipboardCore
import Foundation
import Testing

@MainActor
struct AppSettingsTests {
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
    func legacyWelcomeGuideFlagMigratesAndShowsCurrentGuideOnce() {
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: "settings.hasSeenWelcomeGuide")

        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.lastSeenWelcomeGuideVersion == 1)
        #expect(settings.shouldShowWelcomeGuideOnLaunch == true)
    }

    @Test
    func localLLMSettingsHaveLazyStartupDefaults() {
        let defaults = makeIsolatedDefaults()
        let settings = AppSettings(userDefaults: defaults)

        #expect(settings.localLLMBaseURL == "")
        #expect(settings.localLLMModelPath == AppSettings.defaultLocalLLMModelPath)
        #expect(settings.localLLMModelPath == "/Users/demo/Models/translategemma-12b-it-4bit")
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
