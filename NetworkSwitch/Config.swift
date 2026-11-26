//
//  Config.swift
//  NetworkSwitch
//
//  The shared profile store, a faithful port of the SwiftBar
//  plugin's conf handling. The file is ~/.network-switch.conf, in
//  the exact format the plugin (and the Windows app) reads and
//  writes:
//
//      # network-switch profiles (v2)
//      ACTIVE=Home
//      PROFILE|Home|DIRECT_GW|192.168.52.1
//      PROFILE|Home|DIRECT_DNS|192.168.52.1
//      PROFILE|Home|OVERSEAS_GW|192.168.52.2
//      PROFILE|Home|OVERSEAS_DNS|192.168.52.2
//      APP|PROXY_IP|172.20.10.1
//      APP|PROXY_PORT|7890
//
//  A v1 conf (SCHOOL_*/OVERSEAS_* keys, no PROFILE lines) migrates
//  to a single profile named "默认" on load, exactly like the
//  plugin. Other APP| lines (e.g. the Windows app's AUTOSTART /
//  AUTOUPDATE) survive a save untouched.
//

import Foundation

struct Profile: Equatable {
    var name: String
    var directGateway: String
    var directDNS: String
    var overseasGateway: String
    var overseasDNS: String
}

enum SwitchExit {
    case direct
    case overseas
}

final class SwitchConfig {
    private(set) var profiles: [Profile] = []
    var activeName: String = ""
    var proxyIP: String = "172.20.10.1"
    var proxyPort: String = "7890"

    static var confURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".network-switch.conf")
    }

    var activeProfile: Profile? {
        profiles.first { $0.name == activeName } ?? profiles.first
    }

    func index(of name: String) -> Int? {
        profiles.firstIndex { $0.name == name }
    }

    func nameExists(_ name: String) -> Bool {
        index(of: name) != nil
    }

    func add(_ profile: Profile) {
        profiles.append(profile)
    }

    func replace(at index: Int, with profile: Profile) {
        profiles[index] = profile
    }

    func remove(named name: String) {
        profiles.removeAll { $0.name == name }
    }

    // MARK: - Load

    func load() {
        profiles = []
        activeName = ""
        proxyIP = "172.20.10.1"
        proxyPort = "7890"

        let url = Self.confURL
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: .newlines)

        // v1 migration: no PROFILE lines but SCHOOL_GW present.
        let hasProfiles = lines.contains { $0.hasPrefix("PROFILE|") }
        if !hasProfiles, lines.contains(where: { $0.hasPrefix("SCHOOL_GW=") }) {
            var values: [String: String] = [:]
            for line in lines {
                guard let eq = line.firstIndex(of: "=") else { continue }
                values[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
            let migrated = Profile(
                name: "默认",
                directGateway: values["SCHOOL_GW"] ?? "",
                directDNS: values["SCHOOL_DNS"] ?? "",
                overseasGateway: values["OVERSEAS_GW"] ?? "",
                overseasDNS: values["OVERSEAS_DNS"] ?? "")
            profiles = [migrated]
            activeName = migrated.name
            save()
            return
        }

        var order: [String] = []
        var fields: [String: [String: String]] = [:]
        for line in lines {
            if line.hasPrefix("ACTIVE=") {
                activeName = String(line.dropFirst("ACTIVE=".count))
                continue
            }
            let parts = line.components(separatedBy: "|")
            if parts.count == 4, parts[0] == "PROFILE" {
                let name = parts[1], key = parts[2], value = parts[3]
                if fields[name] == nil {
                    fields[name] = [:]
                    order.append(name)
                }
                fields[name]?[key] = value
            } else if parts.count == 3, parts[0] == "APP" {
                if parts[1] == "PROXY_IP" { proxyIP = parts[2] }
                if parts[1] == "PROXY_PORT" { proxyPort = parts[2] }
            }
        }
        profiles = order.map { name in
            let f = fields[name] ?? [:]
            return Profile(
                name: name,
                directGateway: f["DIRECT_GW"] ?? "",
                directDNS: f["DIRECT_DNS"] ?? "",
                overseasGateway: f["OVERSEAS_GW"] ?? "",
                overseasDNS: f["OVERSEAS_DNS"] ?? "")
        }
        // ACTIVE not in the list falls back to the first profile.
        if index(of: activeName) == nil {
            activeName = profiles.first?.name ?? ""
        }
    }

    // MARK: - Save

    func save() {
        var out: [String] = ["# network-switch profiles (v2)", "ACTIVE=\(activeName)"]
        for p in profiles {
            out.append("PROFILE|\(p.name)|DIRECT_GW|\(p.directGateway)")
            out.append("PROFILE|\(p.name)|DIRECT_DNS|\(p.directDNS)")
            out.append("PROFILE|\(p.name)|OVERSEAS_GW|\(p.overseasGateway)")
            out.append("PROFILE|\(p.name)|OVERSEAS_DNS|\(p.overseasDNS)")
        }
        out.append("APP|PROXY_IP|\(proxyIP)")
        out.append("APP|PROXY_PORT|\(proxyPort)")
        // Preserve other APP| lines (Windows app's keys) as-is.
        if let text = try? String(contentsOf: Self.confURL, encoding: .utf8) {
            for line in text.components(separatedBy: .newlines) {
                guard line.hasPrefix("APP|") else { continue }
                if line.hasPrefix("APP|PROXY_IP|") || line.hasPrefix("APP|PROXY_PORT|") { continue }
                out.append(line)
            }
        }
        let tmp = Self.confURL.appendingPathExtension("tmp")
        let body = out.joined(separator: "\n") + "\n"
        do {
            try body.write(to: tmp, atomically: true, encoding: .utf8)
            if FileManager.default.fileExists(atPath: Self.confURL.path) {
                _ = try FileManager.default.replaceItemAt(Self.confURL, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: Self.confURL)
            }
        } catch {
            // Fall back to a direct write if the rename dance failed.
            try? body.write(to: Self.confURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Validation (plugin rules)

    static func isValidIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy { $0.isNumber }
        }
    }

    static func isValidPort(_ s: String) -> Bool {
        guard !s.isEmpty, s.allSatisfy({ $0.isNumber }), let n = Int(s) else { return false }
        return (1...65535).contains(n)
    }
}
