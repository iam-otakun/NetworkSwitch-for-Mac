//
//  SettingsWindowController.swift
//  NetworkSwitch
//
//  A programmatic settings window (no storyboard), following the
//  NASA APOD standalone's shape: launch at login, the menu-bar
//  speed read-out toggle, plus a note on where the profiles
//  live. Profiles themselves are managed from the menu, like in
//  the plugin.
//

import Cocoa
import OSLog

private let logger = Logger(
    subsystem: Logging.subsystem,
    category: Logging.Category.Settings.rawValue
)

class SettingsWindowController: NSWindowController {
    private let settings = Settings()
    private let loginCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let approvalNote = NSTextField(labelWithString: "")
    private let openLoginItemsButton = NSButton(title: "", target: nil, action: nil)
    private let speedCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let nameCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    /// Called when the "Show speed in menu bar" checkbox changes,
    /// so the menu controller can re-render the status item title.
    var onToggleShowSpeed: ((Bool) -> Void)?

    /// Called when the "Show profile name in menu bar" checkbox
    /// changes, same re-render path as the speed toggle.
    var onToggleShowProfileName: ((Bool) -> Void)?

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = NSLocalizedString("NetworkSwitch Settings", comment: "Settings window title")
        self.init(window: window)
        buildUI()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        loginCheckbox.title = NSLocalizedString("Launch at login", comment: "Settings checkbox")
        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLogin)
        stack.addArrangedSubview(loginCheckbox)

        approvalNote.font = NSFont.systemFont(ofSize: 11)
        approvalNote.textColor = .secondaryLabelColor
        approvalNote.stringValue = NSLocalizedString("Approve NetworkSwitch in Login Items", comment: "Settings note")
        stack.addArrangedSubview(approvalNote)

        openLoginItemsButton.title = NSLocalizedString("Open Login Items", comment: "Button")
        openLoginItemsButton.bezelStyle = .rounded
        openLoginItemsButton.target = self
        openLoginItemsButton.action = #selector(openLoginItems)
        stack.addArrangedSubview(openLoginItemsButton)

        let separator = NSBox()
        separator.boxType = .separator
        stack.addArrangedSubview(separator)

        speedCheckbox.title = NSLocalizedString("Show speed in menu bar", comment: "Settings checkbox")
        speedCheckbox.target = self
        speedCheckbox.action = #selector(toggleShowSpeed)
        stack.addArrangedSubview(speedCheckbox)

        nameCheckbox.title = NSLocalizedString("Show profile name in menu bar", comment: "Settings checkbox")
        nameCheckbox.target = self
        nameCheckbox.action = #selector(toggleShowProfileName)
        stack.addArrangedSubview(nameCheckbox)

        let hint = NSTextField(wrappingLabelWithString: NSLocalizedString("Profiles are stored in ~/.network-switch.conf, shared with the SwiftBar plugin and the Windows app. Add, edit and delete them from the menu.", comment: "Settings hint"))
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 3
        stack.addArrangedSubview(hint)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        refreshUI()
    }

    override func showWindow(_ sender: Any?) {
        refreshUI()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refreshUI() {
        loginCheckbox.state = settings.launchAtLogin ? .on : .off
        let needsApproval = settings.launchAtLoginRequiresApproval
        approvalNote.isHidden = !needsApproval
        openLoginItemsButton.isHidden = !needsApproval
        let showSpeed = UserDefaults.standard.object(forKey: MenuController.showSpeedDefaultsKey) as? Bool ?? true
        speedCheckbox.state = showSpeed ? .on : .off
        let showName = UserDefaults.standard.object(forKey: MenuController.showNameDefaultsKey) as? Bool ?? true
        nameCheckbox.state = showName ? .on : .off
    }

    @objc private func toggleShowSpeed() {
        onToggleShowSpeed?(speedCheckbox.state == .on)
    }

    @objc private func toggleShowProfileName() {
        onToggleShowProfileName?(nameCheckbox.state == .on)
    }

    @objc private func toggleLogin() {
        let newValue = loginCheckbox.state == .on
        do {
            try settings.setLaunchAtLogin(newValue)
        } catch {
            logger.error("Failed to set launch at login: \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Couldn't update Launch at Login", comment: "Alert title")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.addButton(withTitle: NSLocalizedString("OK", comment: "Button"))
            alert.runModal()
        }
        refreshUI()
    }

    @objc private func openLoginItems() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
