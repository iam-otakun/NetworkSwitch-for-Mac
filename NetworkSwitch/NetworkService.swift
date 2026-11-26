//
//  NetworkService.swift
//  NetworkSwitch
//
//  Everything that talks to the system, ported from the SwiftBar
//  plugin's shell functions:
//
//  - Service detection: the network service owning the default
//    route's interface (networksetup -listnetworkserviceorder),
//    falling back to "Wi-Fi", then the first listed service.
//  - Field reads from networksetup -getinfo / -getdnsservers /
//    -getwebproxy.
//  - Speed sampling: netstat -ib on the default interface, two
//    reads one second apart (the plugin's sample_speed).
//  - Top processes: lsof connection counts (the plugin's
//    show_traffic — per-process speed is never fabricated).
//  - Switching: /usr/sbin/networksetup run through an AppleScript
//    "do shell script ... with administrator privileges" prompt —
//    the plugin's run_priv mechanism, unchanged, including its
//    cancelled-vs-error alert split.
//

import Cocoa
import OSLog

private let logger = Logger(
    subsystem: Logging.subsystem,
    category: Logging.Category.Network.rawValue
)

struct NetworkState {
    var service: String = ""
    var gateway: String = ""
    var ipAddress: String = ""
    var subnetMask: String = ""
    var dnsDisplay: String = ""
    var matchedIndex: Int? = nil
    var matchedExit: SwitchExit? = nil
    var proxyOn: Bool = false
}

enum PrivilegedResult {
    case success
    case cancelled
    case failed(String)
}

final class NetworkService {
    let config = SwitchConfig()

    init() {
        config.load()
    }

    func reloadConfig() {
        config.load()
    }

    // MARK: - Shell plumbing

    /// Runs a command and returns its stdout (stderr discarded, like
    /// the plugin's 2>/dev/null reads). Never a shell: arguments go
    /// straight to exec, so service names with spaces are safe.
    @discardableResult
    static func run(_ path: String, _ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            logger.error("Failed to launch \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - Detection

    func defaultInterface() -> String {
        let out = Self.run("/sbin/route", ["-n", "get", "default"])
        for line in out.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("interface:") {
                return t.dropFirst("interface:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    func detectService() -> String {
        let iface = defaultInterface()
        if !iface.isEmpty {
            let out = Self.run("/usr/sbin/networksetup", ["-listnetworkserviceorder"])
            var currentName: String?
            for rawLine in out.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("("), line.contains(") ") {
                    currentName = line.components(separatedBy: ") ").dropFirst().joined(separator: ") ")
                } else if line.contains("Device: \(iface))") || line.contains("(Device: \(iface))") {
                    if let currentName { return currentName }
                }
            }
        }
        let all = Self.run("/usr/sbin/networksetup", ["-listallnetworkservices"])
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("An asterisk") }
        if all.contains("Wi-Fi") { return "Wi-Fi" }
        return all.first ?? ""
    }

    private func infoField(_ service: String, _ field: String) -> String {
        let out = Self.run("/usr/sbin/networksetup", ["-getinfo", service])
        for line in out.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: ": ")
            if parts.count >= 2, parts[0] == field {
                return parts.dropFirst().joined(separator: ": ")
            }
        }
        return ""
    }

    private func dnsServers(_ service: String) -> String {
        let out = Self.run("/usr/sbin/networksetup", ["-getdnsservers", service])
        let first = out.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if first.contains("aren't any") {
            return NSLocalizedString("Automatic (DHCP)", comment: "DNS display when none set")
        }
        return first
    }

    func proxyIsOn(service: String) -> Bool {
        let out = Self.run("/usr/sbin/networksetup", ["-getwebproxy", service])
        var enabled = false, server = "", port = ""
        for line in out.components(separatedBy: .newlines) {
            let parts = line.components(separatedBy: ": ")
            guard parts.count >= 2 else { continue }
            switch parts[0].trimmingCharacters(in: .whitespaces) {
            case "Enabled": enabled = (parts[1] == "Yes")
            case "Server": server = parts[1]
            case "Port": port = parts[1]
            default: break
            }
        }
        return enabled && server == config.proxyIP && port == config.proxyPort
    }

    /// One measured snapshot: live gateway matched against every
    /// profile (the plugin's v2.4 rule — an unmatched gateway is
    /// "Unknown", never borrowed from the ACTIVE profile).
    func currentState() -> NetworkState {
        var state = NetworkState()
        state.service = detectService()
        guard !state.service.isEmpty else { return state }
        state.gateway = infoField(state.service, "Router")
        state.ipAddress = infoField(state.service, "IP address")
        state.subnetMask = infoField(state.service, "Subnet mask")
        state.dnsDisplay = dnsServers(state.service)
        for (i, p) in config.profiles.enumerated() {
            if state.gateway == p.directGateway {
                state.matchedIndex = i
                state.matchedExit = .direct
                break
            }
            if state.gateway == p.overseasGateway {
                state.matchedIndex = i
                state.matchedExit = .overseas
                break
            }
        }
        state.proxyOn = proxyIsOn(service: state.service)
        return state
    }

    // MARK: - Speed

    private func ifaceBytes(_ iface: String) -> (Int64, Int64)? {
        let out = Self.run("/usr/sbin/netstat", ["-ib", "-I", iface])
        for line in out.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
            guard cols.count >= 10, cols[2].hasPrefix("<Link") else { continue }
            if let ibytes = Int64(cols[6]), let obytes = Int64(cols[9]) {
                return (ibytes, obytes)
            }
        }
        return nil
    }

    static func formatRate(_ bytesPerSec: Int64) -> String {
        let b = Double(bytesPerSec)
        if b >= 1_048_576 { return String(format: "%.1f MB/s", b / 1_048_576) }
        if b >= 1024 { return String(format: "%.1f KB/s", b / 1024) }
        return "\(bytesPerSec) B/s"
    }

    /// Two samples one second apart on the default interface —
    /// the plugin's sample_speed, on a background queue.
    func sampleSpeed(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { completion(nil); return }
            let iface = self.defaultInterface()
            guard !iface.isEmpty, let first = self.ifaceBytes(iface) else {
                completion(nil)
                return
            }
            Thread.sleep(forTimeInterval: 1.0)
            guard let second = self.ifaceBytes(iface) else {
                completion(nil)
                return
            }
            let down = max(Int64(0), second.0 - first.0)
            let up = max(Int64(0), second.1 - first.1)
            completion("↓ \(Self.formatRate(down))  ↑ \(Self.formatRate(up))")
        }
    }

    /// Top 10 processes by TCP+UDP connection count (lsof), the
    /// plugin's measure: counts only, never per-process speeds.
    func topProcesses() -> [(name: String, count: Int)] {
        let out = Self.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-iUDP"])
        var counts: [String: Int] = [:]
        for (i, line) in out.components(separatedBy: .newlines).enumerated() where i > 0 {
            guard let name = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { continue }
            counts[String(name), default: 0] += 1
        }
        return counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(10)
            .map { (name: $0.key, count: $0.value) }
    }

    // MARK: - Privileged actions (the plugin's run_priv)

    /// Escapes a value for a single-quoted shell string.
    private func shq(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs a networksetup command line with administrator
    /// privileges via AppleScript — the same prompt, and the same
    /// cancelled-vs-error distinction, as the plugin.
    func runPrivileged(_ command: String, completion: @escaping (PrivilegedResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.runPrivilegedSync(command)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func runPrivilegedSync(_ command: String) -> PrivilegedResult {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 0 { return .success }
        let errText = (String(data: errData, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if errText.contains("User canceled") || errText.contains("User cancelled") {
            return .cancelled
        }
        return .failed(errText)
    }

    /// Reports a privileged result the plugin's way: silence on
    /// success, a specific alert on cancel, the system error text
    /// on failure.
    func reportPrivileged(_ result: PrivilegedResult) {
        switch result {
        case .success:
            break
        case .cancelled:
            showAlert(
                title: NSLocalizedString("Switch Failed", comment: "Alert title"),
                message: NSLocalizedString("Cancelled at the password prompt - nothing was switched.", comment: "Alert text"))
        case .failed(let error):
            showAlert(
                title: NSLocalizedString("Switch Failed", comment: "Alert title"),
                message: String(format: NSLocalizedString("The switch command failed, so the network was left unchanged. System error: %@", comment: "Alert text"), error))
        }
    }

    func showAlert(title: String, message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: NSLocalizedString("OK", comment: "Button"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: - The switches themselves

    /// do_switch: keep the current IP and mask, set gateway + DNS.
    func switchTo(gateway: String, dns: String, completion: @escaping (PrivilegedResult) -> Void) {
        let state = currentState()
        let svc = state.service
        guard !state.ipAddress.isEmpty, !state.subnetMask.isEmpty else {
            showAlert(
                title: NSLocalizedString("Switch Failed", comment: "Alert title"),
                message: String(format: NSLocalizedString("The current service (%@) has no IP address, so switching is not possible.", comment: "Alert text"), svc))
            completion(.failed("no-ip"))
            return
        }
        let cmd = "/usr/sbin/networksetup -setmanual \(shq(svc)) \(state.ipAddress) \(state.subnetMask) \(gateway)"
            + " && /usr/sbin/networksetup -setdnsservers \(shq(svc)) \(dns)"
        runPrivileged(cmd, completion: completion)
    }

    /// do_dhcp: back to DHCP and clear manual DNS.
    func restoreDHCP(completion: @escaping (PrivilegedResult) -> Void) {
        let svc = detectService()
        let cmd = "/usr/sbin/networksetup -setdhcp \(shq(svc))"
            + " && /usr/sbin/networksetup -setdnsservers \(shq(svc)) Empty"
        runPrivileged(cmd, completion: completion)
    }

    /// do_proxy: HTTP/HTTPS/SOCKS all point at the configured
    /// address, or all off — one toggle, like the plugin.
    func toggleProxy(completion: @escaping (PrivilegedResult) -> Void) {
        let svc = detectService()
        let cmd: String
        if proxyIsOn(service: svc) {
            cmd = "/usr/sbin/networksetup -setwebproxystate \(shq(svc)) off"
                + " && /usr/sbin/networksetup -setsecurewebproxystate \(shq(svc)) off"
                + " && /usr/sbin/networksetup -setsocksfirewallproxystate \(shq(svc)) off"
        } else {
            let ip = config.proxyIP, port = config.proxyPort
            cmd = "/usr/sbin/networksetup -setwebproxy \(shq(svc)) \(ip) \(port)"
                + " && /usr/sbin/networksetup -setsecurewebproxy \(shq(svc)) \(ip) \(port)"
                + " && /usr/sbin/networksetup -setsocksfirewallproxy \(shq(svc)) \(ip) \(port)"
                + " && /usr/sbin/networksetup -setwebproxystate \(shq(svc)) on"
                + " && /usr/sbin/networksetup -setsecurewebproxystate \(shq(svc)) on"
                + " && /usr/sbin/networksetup -setsocksfirewallproxystate \(shq(svc)) on"
        }
        runPrivileged(cmd, completion: completion)
    }

    /// After a proxy-address edit while the proxy is on: re-point
    /// all three at the new address (the plugin's edit_proxy tail).
    func repointProxy(completion: @escaping (PrivilegedResult) -> Void) {
        let svc = detectService()
        let ip = config.proxyIP, port = config.proxyPort
        let cmd = "/usr/sbin/networksetup -setwebproxy \(shq(svc)) \(ip) \(port)"
            + " && /usr/sbin/networksetup -setsecurewebproxy \(shq(svc)) \(ip) \(port)"
            + " && /usr/sbin/networksetup -setsocksfirewallproxy \(shq(svc)) \(ip) \(port)"
        runPrivileged(cmd, completion: completion)
    }
}
