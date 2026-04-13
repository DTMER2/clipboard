import AppKit
import SwiftUI

@MainActor
private enum URLRouteBridge {
    static var handler: ((URL) -> Void)?
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let firstURL = urls.first else { return }
        Task { @MainActor in
            URLRouteBridge.handler?(firstURL)
        }
    }
}

@main
struct MacClipboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appEnvironment: AppEnvironment

    init() {
        let environment = AppEnvironment()
        _appEnvironment = StateObject(wrappedValue: environment)
        URLRouteBridge.handler = { url in
            environment.handleIncomingURL(url)
        }
    }

    var body: some Scene {
        MenuBarExtra("MacClipboard", systemImage: "list.clipboard") {
            MenuBarContentView(
                viewModel: appEnvironment.listViewModel,
                onOpenQuickPanel: appEnvironment.presentQuickPanel,
                onOpenSettings: appEnvironment.openSettings
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(
                settings: appEnvironment.settings,
                onClearHistory: appEnvironment.clearClipboardHistory
            )
        }
    }
}
