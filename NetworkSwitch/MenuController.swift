//
//  MenuController.swift
//  NetworkSwitch
//
//  The menu-bar front end, mirroring the SwiftBar plugin's menu:
//
//      Office-Overseas            (status item title, live)
//      ---
//      Current: Office-Overseas (gateway …, DNS …)
//      ---
//      ↓ x  ↑ y
//      Traffic Details...
//      ---
//      Office ✓
//      --Direct (gateway …, DNS …)
//      --Overseas (gateway …, DNS …) ✓
//      -----
//      --Edit this Profile...
//      --Delete this Profile...
//      ... (one block per profile)
//      ---
//      Proxy ✓ / greyed
//      Edit Proxy Address...
//      ---
//      Add Profile...
//      Restore Automatic (DHCP)
//      ---
//      Settings… / Check for Updates... / About… / Quit
//
//  The plugin's About submenu (Version / Idea / Coding / GitHub
//  link) folds into the house About panel, and its Quit (which
//  quit SwiftBar) is the fleet Quit. The status item is the app's
//  only entry point: always visible, no hide option anywhere.
//  State is re-measured on every menu open, and the title's speed
//  read-out refreshes about once a second from the sampler.
//

import Cocoa
import OSLog

private let logger = Logger(
    subsystem: Logging.subsystem,
    category: Logging.Category.Menu.rawValue
)

class MenuController: NSObject {
    private let service: NetworkService
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var speedTimer: Timer?
    private var latestSpeed: String?
    private weak var speedMenuItem: NSMenuItem?
    private var state = NetworkState()

    /// "Show speed in menu bar" (Settings window): ON (the default)
    /// appends the live ↓/↑ rates to the status item title; OFF
    /// leaves icon + profile name only. The rates keep sampling
    /// either way — the dropdown's speed line and the Traffic
    /// window use them. Only the title text is gated.
    static let showSpeedDefaultsKey = "ShowSpeedInMenuBar"
    private(set) var showSpeedInTitle: Bool =
        UserDefaults.standard.object(forKey: MenuController.showSpeedDefaultsKey) as? Bool ?? true

    @MainActor
    func setShowSpeedInTitle(_ on: Bool) {
        showSpeedInTitle = on
        UserDefaults.standard.set(on, forKey: Self.showSpeedDefaultsKey)
        updateTitle()
    }

    /// Fred's "return ticket" rule, same as the speed toggle:
    /// whether the status item title carries the profile name
    /// ("Office-Overseas"). OFF leaves icon (+ rates, if their
    /// own toggle is on); both off leaves the icon alone. The
    /// icon itself is never hideable.
    static let showNameDefaultsKey = "ShowProfileNameInMenuBar"
    private(set) var showNameInTitle: Bool =
        UserDefaults.standard.object(forKey: MenuController.showNameDefaultsKey) as? Bool ?? true

    @MainActor
    func setShowProfileNameInTitle(_ on: Bool) {
        showNameInTitle = on
        UserDefaults.standard.set(on, forKey: Self.showNameDefaultsKey)
        updateTitle()
    }

    var onShowSettings: (() -> Void)?
    var onShowTraffic: (() -> Void)?
    var onAddProfile: (() -> Void)?
    var onEditProfile: ((Profile) -> Void)?
    var onEditProxy: (() -> Void)?

    init(service: NetworkService) {
        self.service = service
        super.init()
    }

    @MainActor
    func setup() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let symbol = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: "NetworkSwitch") {
                button.image = symbol
            }
            button.font = NSFont.menuBarFont(ofSize: 0)
            button.toolTip = "NetworkSwitch"
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        self.statusItem = item
        self.menu = menu

        refreshState()
        updateTitle()
        startSampling()
    }

    // MARK: - Live state

    private func refreshState() {
        service.reloadConfig()
        state = service.currentState()
    }

    private func startSampling() {
        sampleOnce()
        // .common so sampling keeps firing while the menu is open
        // (menu tracking runs the loop in a non-default mode; a
        // default-mode timer would freeze the menu's speed line).
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.sampleOnce()
        }
        RunLoop.main.add(timer, forMode: .common)
        speedTimer = timer
    }

    private func sampleOnce() {
        service.sampleSpeed { [weak self] text in
            DispatchQueue.main.async {
                self?.latestSpeed = text
                self?.updateTitle()
                if let text { self?.speedMenuItem?.title = text }
            }
        }
    }

    @MainActor
    private func updateTitle() {
        guard let button = statusItem?.button else { return }
        let name: String
        if service.config.profiles.isEmpty {
            name = NSLocalizedString("Not Configured", comment: "Status item title")
        } else if let idx = state.matchedIndex, let exit = state.matchedExit {
            let mode = exit == .direct
                ? NSLocalizedString("Direct", comment: "Exit name")
                : NSLocalizedString("Overseas", comment: "Exit name")
            name = "\(service.config.profiles[idx].name)-\(mode)"
        } else {
            name = NSLocalizedString("Unknown", comment: "Status item title")
        }
        var parts: [String] = []
        if showNameInTitle { parts.append(name) }
        if showSpeedInTitle, let speed = latestSpeed { parts.append(speed) }
        button.title = parts.joined(separator: "  ")
        // Tooltip carries the plugin's full status line.
        if !state.service.isEmpty {
            if let idx = state.matchedIndex, let exit = state.matchedExit {
                let mode = exit == .direct
                    ? NSLocalizedString("Direct", comment: "Exit name")
                    : NSLocalizedString("Overseas", comment: "Exit name")
                button.toolTip = String(
                    format: NSLocalizedString("Current: %@-%@, gateway %@, DNS %@, service %@ (%@)", comment: "Tooltip"),
                    service.config.profiles[idx].name, mode, state.gateway, state.dnsDisplay,
                    state.service, state.ipAddress)
            } else {
                button.toolTip = String(
                    format: NSLocalizedString("Current: Unknown, gateway %@, DNS %@, service %@ (%@)", comment: "Tooltip"),
                    state.gateway, state.dnsDisplay, state.service, state.ipAddress)
            }
        }
    }

    // MARK: - Menu construction

    @MainActor
    private func rebuildMenu() {
        guard let menu else { return }
        menu.removeAllItems()
        let config = service.config

        if config.profiles.isEmpty {
            menu.addItem(disabledItem(NSLocalizedString("No Profiles yet - add one first", comment: "Menu line")))
            menu.addItem(NSMenuItem.separator())
            menu.addItem(actionItem(NSLocalizedString("Add Profile...", comment: "Menu item"), #selector(addProfile)))
            addFleetGroup(to: menu)
            return
        }

        // Status line
        if let idx = state.matchedIndex, let exit = state.matchedExit {
            let mode = exit == .direct
                ? NSLocalizedString("Direct", comment: "Exit name")
                : NSLocalizedString("Overseas", comment: "Exit name")
            menu.addItem(disabledItem(String(
                format: NSLocalizedString("Current: %@-%@ (gateway %@, DNS %@)", comment: "Status line"),
                config.profiles[idx].name, mode, state.gateway, state.dnsDisplay)))
        } else {
            menu.addItem(disabledItem(String(
                format: NSLocalizedString("Current: Unknown (gateway %@, DNS %@)", comment: "Status line"),
                state.gateway, state.dnsDisplay)))
        }
        menu.addItem(NSMenuItem.separator())

        // Live speed + details (the item is kept and re-titled by
        // every new sample, so it stays live while the menu is open)
        if let speed = latestSpeed {
            let item = disabledItem(speed)
            speedMenuItem = item
            menu.addItem(item)
        }
        menu.addItem(actionItem(NSLocalizedString("Traffic Details...", comment: "Menu item"), #selector(showTraffic)))
        menu.addItem(NSMenuItem.separator())

        // Profiles
        for (i, profile) in config.profiles.enumerated() {
            let parent = NSMenuItem(title: profile.name, action: nil, keyEquivalent: "")
            parent.state = (i == state.matchedIndex) ? .on : .off
            let sub = NSMenu()

            let directTitle = String(
                format: NSLocalizedString("%@ (gateway %@, DNS %@)", comment: "Exit line"),
                NSLocalizedString("Direct", comment: "Exit name"), profile.directGateway, profile.directDNS)
            let direct = NSMenuItem(title: directTitle, action: #selector(switchExit(_:)), keyEquivalent: "")
            direct.target = self
            direct.representedObject = ExitRef(index: i, exit: .direct)
            if i == state.matchedIndex, state.matchedExit == .direct { direct.state = .on }
            let overseasTitle = String(
                format: NSLocalizedString("%@ (gateway %@, DNS %@)", comment: "Exit line"),
                NSLocalizedString("Overseas", comment: "Exit name"), profile.overseasGateway, profile.overseasDNS)
            let overseas = NSMenuItem(title: overseasTitle, action: #selector(switchExit(_:)), keyEquivalent: "")
            overseas.target = self
            overseas.representedObject = ExitRef(index: i, exit: .overseas)
            if i == state.matchedIndex, state.matchedExit == .overseas { overseas.state = .on }
            if state.proxyOn {
                // Proxy mode: this Mac's gateway must stay as-is
                // (the proxy borrows another device's network), so
                // both exits grey out — the plugin's rule.
                direct.isEnabled = false
                overseas.isEnabled = false
            }
            sub.addItem(direct)
            sub.addItem(overseas)
            sub.addItem(NSMenuItem.separator())

            let edit = NSMenuItem(title: NSLocalizedString("Edit this Profile...", comment: "Menu item"),
                                  action: #selector(editProfile(_:)), keyEquivalent: "")
            edit.target = self
            edit.representedObject = profile.name
            sub.addItem(edit)
            let delete = NSMenuItem(title: NSLocalizedString("Delete this Profile...", comment: "Menu item"),
                                    action: #selector(deleteProfile(_:)), keyEquivalent: "")
            delete.target = self
            delete.representedObject = profile.name
            sub.addItem(delete)

            parent.submenu = sub
            menu.addItem(parent)
        }
        menu.addItem(NSMenuItem.separator())

        // Proxy: mutually exclusive with gateway mode, both ways
        // pass through neutral — checked when on, greyed while a
        // gateway exit is matched, actionable otherwise.
        let proxy = NSMenuItem(title: "Proxy", action: #selector(toggleProxy), keyEquivalent: "")
        proxy.target = self
        if state.proxyOn {
            proxy.state = .on
        } else if state.matchedIndex != nil {
            proxy.isEnabled = false
        }
        menu.addItem(proxy)
        menu.addItem(actionItem(NSLocalizedString("Edit Proxy Address...", comment: "Menu item"), #selector(editProxy)))
        menu.addItem(NSMenuItem.separator())

        menu.addItem(actionItem(NSLocalizedString("Add Profile...", comment: "Menu item"), #selector(addProfile)))
        menu.addItem(actionItem(NSLocalizedString("Restore Automatic (DHCP)", comment: "Menu item"), #selector(restoreDHCP)))
        addFleetGroup(to: menu)
    }

    private func addFleetGroup(to menu: NSMenu) {
        menu.addItem(NSMenuItem.separator())
        menu.addItem(actionItem(NSLocalizedString("Settings…", comment: "Menu item"), #selector(showSettings)))
        menu.addItem(actionItem(NSLocalizedString("Check for Updates...", comment: "Menu item"), #selector(checkForAppUpdate)))
        menu.addItem(actionItem(NSLocalizedString("About…", comment: "Menu item"), #selector(showAbout)))
        let quit = NSMenuItem(title: NSLocalizedString("Quit", comment: "Menu item"),
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// Carries which profile + exit a submenu item switches to.
    private final class ExitRef: NSObject {
        let index: Int
        let exit: SwitchExit
        init(index: Int, exit: SwitchExit) {
            self.index = index
            self.exit = exit
        }
    }

    // MARK: - Actions

    @MainActor @objc private func switchExit(_ sender: NSMenuItem) {
        guard let ref = sender.representedObject as? ExitRef,
              service.config.profiles.indices.contains(ref.index) else { return }
        let profile = service.config.profiles[ref.index]
        // Selecting an exit also makes its profile the ACTIVE one
        // (the plugin's switch saves ACTIVE first, then switches).
        service.config.activeName = profile.name
        service.config.save()
        let gateway = ref.exit == .direct ? profile.directGateway : profile.overseasGateway
        let dns = ref.exit == .direct ? profile.directDNS : profile.overseasDNS
        service.switchTo(gateway: gateway, dns: dns) { [weak self] result in
            self?.service.reportPrivileged(result)
            self?.refreshState()
            self?.updateTitle()
        }
    }

    @MainActor @objc private func toggleProxy() {
        service.toggleProxy { [weak self] result in
            self?.service.reportPrivileged(result)
            self?.refreshState()
            self?.updateTitle()
        }
    }

    @MainActor @objc private func restoreDHCP() {
        service.restoreDHCP { [weak self] result in
            self?.service.reportPrivileged(result)
            self?.refreshState()
            self?.updateTitle()
        }
    }

    @objc private func addProfile() {
        onAddProfile?()
    }

    @objc private func editProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let idx = service.config.index(of: name) else { return }
        onEditProfile?(service.config.profiles[idx])
    }

    @MainActor @objc private func deleteProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        let config = service.config
        if config.profiles.count <= 1 {
            service.showAlert(
                title: NSLocalizedString("Cannot Delete", comment: "Alert title"),
                message: NSLocalizedString("At least one Profile must remain.", comment: "Alert text"))
            return
        }
        let alert = NSAlert()
        alert.messageText = String(format: NSLocalizedString("Delete the Profile %@?", comment: "Alert text"), name)
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Button"))
        let deleteButton = alert.addButton(withTitle: NSLocalizedString("Delete", comment: "Button"))
        deleteButton.hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        config.remove(named: name)
        if config.activeName == name {
            config.activeName = config.profiles.first?.name ?? ""
        }
        config.save()
        refreshState()
        updateTitle()
    }

    @objc private func editProxy() {
        onEditProxy?()
    }

    @objc private func showTraffic() {
        onShowTraffic?()
    }

    @objc private func showSettings() {
        onShowSettings?()
    }

    @objc private func checkForAppUpdate() {
        Task {
            await AppUpdateManager.checkForUpdate(notifyUserAboutNoNewVersion: true)
        }
    }

    // The house About, same as our other programs: the standard
    // panel shows name and version from the bundle; the credits
    // carry Idea: Otakun, Coding: Dash and a link labelled
    // "GitHub Repository" (never the raw URL as the link text).
    @objc private func showAbout() {
        let credits = NSMutableAttributedString()
        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor
        ]
        credits.append(NSAttributedString(string: "Idea: Otakun\nCoding: Dash\n", attributes: textAttrs))
        let linkAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .link: URL(string: "https://github.com/iam-otakun/NetworkSwitch-for-Mac")!
        ]
        credits.append(NSAttributedString(string: "GitHub Repository", attributes: linkAttrs))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

extension MenuController: NSMenuDelegate {
    @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
        refreshState()
        updateTitle()
        rebuildMenu()
    }
}
