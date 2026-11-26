//
//  ProxyEditorWindowController.swift
//  NetworkSwitch
//
//  Edit the proxy address as one small form, replacing the
//  plugin's two AppleScript prompts. Same validation (IPv4 +
//  port 1-65535), same follow-through: the new address is saved,
//  and if the proxy is currently on it is immediately re-pointed
//  at the new address (with the usual administrator prompt).
//

import Cocoa

class ProxyEditorWindowController: NSWindowController {
    private let service: NetworkService
    private let ipField = NSTextField(string: "")
    private let portField = NSTextField(string: "")

    init(service: NetworkService) {
        self.service = service
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 190),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = NSLocalizedString("Network Switch - Proxy", comment: "Window title")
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

        let ipLabel = NSTextField(labelWithString: NSLocalizedString("Proxy IP (e.g. 172.20.10.1, a phone hotspot)", comment: "Field label"))
        ipLabel.alignment = .right
        ipField.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        grid.addRow(with: [ipLabel, ipField])

        let portLabel = NSTextField(labelWithString: NSLocalizedString("Proxy port (e.g. 7890)", comment: "Field label"))
        portLabel.alignment = .right
        grid.addRow(with: [portLabel, portField])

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

    func present() {
        ipField.stringValue = service.config.proxyIP
        portField.stringValue = service.config.proxyPort
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(ipField)
    }

    @objc private func cancel() {
        close()
    }

    @objc private func save() {
        let ip = ipField.stringValue.trimmingCharacters(in: .whitespaces)
        let port = portField.stringValue.trimmingCharacters(in: .whitespaces)
        guard SwitchConfig.isValidIPv4(ip) else {
            service.showAlert(title: NSLocalizedString("Not Saved", comment: "Alert title"),
                              message: NSLocalizedString("One of the addresses is not in IPv4 form, e.g. 192.168.1.1.", comment: "Alert text"))
            return
        }
        guard SwitchConfig.isValidPort(port) else {
            service.showAlert(title: NSLocalizedString("Not Saved", comment: "Alert title"),
                              message: NSLocalizedString("The port must be a number between 1 and 65535.", comment: "Alert text"))
            return
        }
        let wasOn = service.proxyIsOn(service: service.detectService())
        service.config.proxyIP = ip
        service.config.proxyPort = port
        service.config.save()
        close()
        if wasOn {
            service.repointProxy { [weak self] result in
                self?.service.reportPrivileged(result)
            }
        }
    }
}
