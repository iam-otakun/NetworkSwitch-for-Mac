//
//  AppDelegate.swift
//  NetworkSwitch
//
//  A menu-bar-only app (LSUIElement): AppDelegate wires the
//  network service, the menu and the programmatic windows
//  together. Launch behaviour follows the house rule from
//  BingWallpaper 0.8.0: a login-item launch stays silent in the
//  menu bar; only a launch the user started shows the Settings
//  window.
//

import Cocoa

/// Explicit entry point: create the delegate, hand it to the
/// shared application and run. (The `@main`-on-the-delegate
/// synthesis left the delegate unwired in a storyboard-less
/// setup — the app ran its event loop without ever hearing
/// applicationDidFinishLaunching. Learned on the NASA APOD
/// standalone; do not regress to the attribute form.)
@main
struct AppMain {
    static func main() {
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private let service = NetworkService()
    private lazy var menuController = MenuController(service: service)
    private lazy var settingsWc = SettingsWindowController()
    private lazy var trafficWc = TrafficWindowController(service: service)
    private lazy var profileEditorWc = ProfileEditorWindowController(service: service)
    private lazy var proxyEditorWc = ProxyEditorWindowController(service: service)

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        menuController.onShowSettings = { [weak self] in
            self?.settingsWc.showWindow(nil)
        }
        settingsWc.onToggleShowSpeed = { [weak self] on in
            Task { @MainActor in
                self?.menuController.setShowSpeedInTitle(on)
            }
        }
        settingsWc.onToggleShowProfileName = { [weak self] on in
            Task { @MainActor in
                self?.menuController.setShowProfileNameInTitle(on)
            }
        }
        menuController.onShowTraffic = { [weak self] in
            self?.trafficWc.showWindow(nil)
        }
        menuController.onAddProfile = { [weak self] in
            self?.profileEditorWc.presentAdd()
        }
        menuController.onEditProfile = { [weak self] profile in
            self?.profileEditorWc.presentEdit(profile)
        }
        menuController.onEditProxy = { [weak self] in
            self?.proxyEditorWc.present()
        }
        menuController.setup()

        if launchedAsLoginItem == false {
            settingsWc.showWindow(nil)
        }

        Task {
            await AppUpdateManager.checkForUpdate()
        }
    }

    /// `true` when macOS launched the app as a login item (the open
    /// application Apple event then carries the
    /// `keyAELaunchedAsLogInItem` parameter).
    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else {
            return false
        }
        return event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Activating the already running app (Dock or Finder icon
        // click) brings Settings up, like a manual launch. Becoming
        // active by itself (e.g. after a login-item launch) must not.
        if flag == false {
            settingsWc.showWindow(nil)
        }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}
