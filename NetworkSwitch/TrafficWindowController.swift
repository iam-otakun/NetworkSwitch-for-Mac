//
//  TrafficWindowController.swift
//  NetworkSwitch
//
//  The "Traffic Details" window: the live total speed plus the
//  top 10 processes by connection count, drawn as horizontal
//  bars (Fred's call, after seeing Neko Master's Top Domains
//  chart: a plain text list works, but it is crude — bars show
//  the proportions at a glance). While the window is open both
//  re-sample on a one-second timer; the Refresh button stays
//  for an immediate re-sample. The timer stops when the window
//  closes, so lsof never runs in the background.
//

import Cocoa

/// One bar row: process name, a proportional bar, and its
/// connection count at the trailing edge.
private class BarRow: NSView {
    let nameLabel = NSTextField(labelWithString: "")
    let countLabel = NSTextField(labelWithString: "")
    private let barBack = NSView()
    private let barFill = NSView()
    private var fillWidth: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        nameLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.alignment = .right

        barBack.wantsLayer = true
        barBack.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        barBack.layer?.cornerRadius = 4
        barFill.wantsLayer = true
        barFill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        barFill.layer?.cornerRadius = 4
        barBack.addSubview(barFill)

        let row = NSStackView(views: [nameLabel, barBack, countLabel])
        row.orientation = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        let fill = barFill.widthAnchor.constraint(equalToConstant: 0)
        fillWidth = fill
        barFill.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameLabel.widthAnchor.constraint(equalToConstant: 108),
            countLabel.widthAnchor.constraint(equalToConstant: 30),
            barBack.heightAnchor.constraint(equalToConstant: 14),
            barFill.topAnchor.constraint(equalTo: barBack.topAnchor),
            barFill.bottomAnchor.constraint(equalTo: barBack.bottomAnchor),
            barFill.leadingAnchor.constraint(equalTo: barBack.leadingAnchor),
            fill
        ])
    }

    required init?(coder: NSCoder) { fatalError("programmatic only") }

    /// fraction is this row's count relative to the top row's.
    func update(name: String, count: Int, fraction: Double) {
        nameLabel.stringValue = name
        countLabel.stringValue = "\(count)"
        let w = barBack.bounds.width
        fillWidth?.constant = w > 0 ? CGFloat(fraction) * w : 0
    }
}

class TrafficWindowController: NSWindowController, NSWindowDelegate {
    private let service: NetworkService
    private let totalField = NSTextField(labelWithString: "")
    private var rows: [BarRow] = []
    private var refreshTimer: Timer?
    /// Process counting runs on its own serial queue, never
    /// queued behind other work, and never overlaps itself.
    private let processQueue = DispatchQueue(label: "NetworkSwitch.traffic", qos: .userInitiated)
    private var processInFlight = false

    init(service: NetworkService) {
        self.service = service
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = NSLocalizedString("Network Switch - Traffic", comment: "Window title")
        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("programmatic only") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        let totalRow = NSStackView()
        totalRow.orientation = .horizontal
        totalRow.spacing = 8
        let totalLabel = NSTextField(labelWithString: NSLocalizedString("Total", comment: "Label"))
        totalLabel.font = NSFont.boldSystemFont(ofSize: 13)
        totalField.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        totalRow.addArrangedSubview(totalLabel)
        totalRow.addArrangedSubview(totalField)
        stack.addArrangedSubview(totalRow)

        let separator = NSBox()
        separator.boxType = .separator
        stack.addArrangedSubview(separator)

        let header = NSTextField(labelWithString: NSLocalizedString("Top processes by connections (top 10)", comment: "Label"))
        header.font = NSFont.boldSystemFont(ofSize: 12)
        stack.addArrangedSubview(header)

        for _ in 0..<10 {
            let row = BarRow()
            row.isHidden = true
            rows.append(row)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let refresh = NSButton(title: NSLocalizedString("Refresh", comment: "Button"), target: self, action: #selector(reload))
        refresh.bezelStyle = .rounded
        stack.addArrangedSubview(refresh)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reload()
        startAutoRefresh()
    }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func startAutoRefresh() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    /// One automatic re-sample: values update in place, without
    /// the "Loading…" flash of the initial load.
    private func refreshTick() {
        service.sampleSpeed { [weak self] text in
            DispatchQueue.main.async {
                if let text { self?.totalField.stringValue = text }
            }
        }
        guard processInFlight == false else { return }
        processInFlight = true
        processQueue.async { [weak self] in
            guard let self else { return }
            let top = self.service.topProcesses()
            DispatchQueue.main.async {
                self.processInFlight = false
                self.updateRows(top)
            }
        }
    }

    private func updateRows(_ top: [(name: String, count: Int)]) {
        let maxCount = max(top.first?.count ?? 0, 1)
        for (i, row) in rows.enumerated() {
            if i < top.count {
                row.isHidden = false
                row.update(name: top[i].name, count: top[i].count,
                           fraction: Double(top[i].count) / Double(maxCount))
            } else {
                row.isHidden = true
            }
        }
    }

    @objc private func reload() {
        totalField.stringValue = NSLocalizedString("Loading…", comment: "Sampling")
        refreshTick()
    }
}
