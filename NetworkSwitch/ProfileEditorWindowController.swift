//
//  ProfileEditorWindowController.swift
//  NetworkSwitch
//
//  Add / edit a Profile as one form, replacing the plugin's chain
//  of AppleScript prompt dialogs (name, then the four addresses
//  one at a time). Same fields, same validation, same alerts:
//  name non-empty, no "|" in the name, no duplicate names, all
//  four addresses IPv4. Editing may rename; renaming the ACTIVE
//  profile moves ACTIVE along. A successful add makes the new
//  profile ACTIVE — the plugin's add_profile behaviour.
//

import Cocoa

class ProfileEditorWindowController: NSWindowController {
    private let service: NetworkService
    private var editingName: String? // nil = adding

    private let nameField = NSTextField(string: "")
    private let directGatewayField = NSTextField(string: "")
    private let directDNSField = NSTextField(string: "")
    private let overseasGatewayField = NSTextField(string: "")
    private let overseasDNSField = NSTextField(string: "")

    init(service: NetworkService) {
        self.service = service
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("programmatic only") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let grid = NSGridView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.columnSpacing = 10
        grid.rowSpacing = 8
        content.addSubview(grid)

        func row(_ labelKey: String, _ field: NSTextField) -> NSGridRow {
            let label = NSTextField(labelWithString: NSLocalizedString(labelKey, comment: "Field label"))
            label.alignment = .right
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
            return grid.addRow(with: [label, field])
        }

        _ = row("Profile name (e.g. Home, Office)", nameField)
        _ = row("Direct Gateway", directGatewayField)
        _ = row("Direct DNS", directDNSField)
        _ = row("Overseas Gateway", overseasGatewayField)
        _ = row("Overseas DNS", overseasDNSField)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false
        let cancel = NSButton(title: NSLocalizedString("Cancel", comment: "Button"), target: self, action: #selector(cancel))
        cancel.bezelStyle = .rounded
        let save = NSButton(title: NSLocalizedString("Save", comment: "Button"), target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        buttons.addArrangedSubview(cancel)
        buttons.addArrangedSubview(save)
        content.addSubview(buttons)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20)
        ])
    }

    func presentAdd() {
        editingName = nil
        window?.title = NSLocalizedString("Add Profile...", comment: "Window title")
        nameField.stringValue = ""
        directGatewayField.stringValue = ""
        directDNSField.stringValue = ""
        overseasGatewayField.stringValue = ""
        overseasDNSField.stringValue = ""
        showAndFocus()
    }

    func presentEdit(_ profile: Profile) {
        editingName = profile.name
        window?.title = NSLocalizedString("Edit this Profile...", comment: "Window title")
        nameField.stringValue = profile.name
        directGatewayField.stringValue = profile.directGateway
        directDNSField.stringValue = profile.directDNS
        overseasGatewayField.stringValue = profile.overseasGateway
        overseasDNSField.stringValue = profile.overseasDNS
        showAndFocus()
    }

    private func showAndFocus() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(nameField)
    }

    @objc private func cancel() {
        close()
    }

    @objc private func save() {
        let config = service.config
        let isAdd = editingName == nil
        let failTitle = NSLocalizedString(isAdd ? "Not Added" : "Not Saved", comment: "Alert title")
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)

        if name.isEmpty {
            service.showAlert(title: failTitle,
                              message: NSLocalizedString("The Profile name cannot be empty.", comment: "Alert text"))
            return
        }
        if name.contains("|") {
            service.showAlert(title: failTitle,
                              message: NSLocalizedString("The Profile name cannot contain the | character.", comment: "Alert text"))
            return
        }
        if name != editingName, config.nameExists(name) {
            service.showAlert(title: failTitle,
                              message: String(format: NSLocalizedString("A Profile named %@ already exists.", comment: "Alert text"), name))
            return
        }
        let values = [directGatewayField, directDNSField, overseasGatewayField, overseasDNSField]
            .map { $0.stringValue.trimmingCharacters(in: .whitespaces) }
        if values.contains(where: { !SwitchConfig.isValidIPv4($0) }) {
            service.showAlert(title: NSLocalizedString("Not Saved", comment: "Alert title"),
                              message: NSLocalizedString("One of the addresses is not in IPv4 form, e.g. 192.168.1.1.", comment: "Alert text"))
            return
        }

        let profile = Profile(name: name,
                              directGateway: values[0], directDNS: values[1],
                              overseasGateway: values[2], overseasDNS: values[3])
        if let old = editingName, let idx = config.index(of: old) {
            config.replace(at: idx, with: profile)
            if config.activeName == old {
                config.activeName = name
            }
        } else {
            config.add(profile)
            config.activeName = name
        }
        config.save()
        close()
    }
}
