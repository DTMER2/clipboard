import AppKit
import ClipboardCore
import SwiftUI

@MainActor
private enum URLRouteBridge {
    static var handler: ((URL) -> Void)?
    static var onLaunch: (() -> Void)?
    static var onReopen: (() -> Void)?
}

@MainActor
private final class AppIconAppearanceController {
    private var originalIcon: NSImage?
    private var isUsingDarkIcon = false
    private var appearanceObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?

    func start() {
        originalIcon = NSApp.applicationIconImage
        updateIcon()

        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateIcon()
            }
        }

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateIcon()
            }
        }
    }

    private func updateIcon() {
        let isDarkAppearance = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard isDarkAppearance != isUsingDarkIcon else {
            return
        }

        if isDarkAppearance, let darkIcon = NSImage(named: "DarkAppIcon") {
            NSApp.applicationIconImage = darkIcon
            isUsingDarkIcon = true
        } else {
            NSApp.applicationIconImage = originalIcon
            isUsingDarkIcon = false
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let iconAppearanceController = AppIconAppearanceController()
    private var hasFinishedLaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        hasFinishedLaunching = true
        NSApp.appearance = NSAppearance(named: .darkAqua)
        iconAppearanceController.start()
        URLRouteBridge.onLaunch?()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard hasFinishedLaunching else { return false }
        URLRouteBridge.onReopen?()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let firstURL = urls.first else { return }
        Task { @MainActor in
            URLRouteBridge.handler?(firstURL)
        }
    }
}

@main
struct MacClipboardApp: App {
    @ObservedObject private var settings = AppSettings.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appEnvironment: AppEnvironment

    init() {
        let environment = AppEnvironment()
        _appEnvironment = StateObject(wrappedValue: environment)
        URLRouteBridge.handler = { url in
            environment.handleIncomingURL(url)
        }
        URLRouteBridge.onLaunch = {
            environment.start()
            environment.presentInitialInterface()
        }
        URLRouteBridge.onReopen = { environment.presentInitialInterface() }
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(AppLocalization.text("Settings…", language: settings.interfaceLanguage), action: appEnvironment.openSettings)
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
