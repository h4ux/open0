// SPDX-License-Identifier: Apache-2.0
// Is Tailscale running on this Mac? Who is a given tailnet peer (WhoIs)?

import Foundation
import PortholeCore

public struct TailscaleStatus: Equatable, Sendable {
    public var installed: Bool
    public var running: Bool
    public var dnsName: String?       // "studio.example.ts.net"
    public var ipv4: String?          // "100.x.y.z"
    public var loginName: String?     // this Mac's Tailscale user

    public var shortName: String? { dnsName?.split(separator: ".").first.map(String.init) }

    public var summary: String {
        if running { return "Tailscale is running (\(dnsName ?? ipv4 ?? "?"))" }
        if installed { return "Tailscale is installed but not connected" }
        return "Tailscale is not installed"
    }

    public static let unknown = TailscaleStatus(installed: false, running: false)

    public init(installed: Bool, running: Bool, dnsName: String? = nil, ipv4: String? = nil, loginName: String? = nil) {
        self.installed = installed
        self.running = running
        self.dnsName = dnsName
        self.ipv4 = ipv4
        self.loginName = loginName
    }
}

/// The tailnet identity behind a connection.
public struct TailnetPeer: Equatable, Sendable {
    public var loginName: String?
    public var displayName: String?
    public var deviceName: String?

    public var description: String {
        [displayName ?? loginName, deviceName].compactMap { $0 }.joined(separator: " · ")
            .filter { !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
    }
}

public enum TailscaleDetector {
    static let cliPaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",   // Mac App Store / standalone app
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ]

    static var cliPath: String? {
        Sandbox.active ? nil : cliPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func detect() -> TailscaleStatus {
        let appInstalled = FileManager.default.fileExists(atPath: "/Applications/Tailscale.app")
        if let path = cliPath, let data = run(path, ["status", "--json"]),
           let s = try? JSONDecoder().decode(StatusJSON.self, from: data) {
            var dns = s.me?.DNSName
            if dns?.hasSuffix(".") == true { dns?.removeLast() }
            let login = s.me?.UserID.flatMap { s.User?[String($0)]?.LoginName }
            return TailscaleStatus(installed: true, running: s.BackendState == "Running",
                                   dnsName: dns?.isEmpty == true ? nil : dns,
                                   ipv4: s.me?.TailscaleIPs?.first { !$0.contains(":") },
                                   loginName: login)
        }
        // CLI unavailable: fall back to the interfaces.
        if let ip = TailscaleInterface.tailnetIPv4() {
            return TailscaleStatus(installed: true, running: true, ipv4: ip)
        }
        return TailscaleStatus(installed: appInstalled, running: false)
    }

    /// Whether `whois` can answer at all (never in the App Store version).
    public static var canIdentifyPeers: Bool { cliPath != nil }

    private static let whoisQueue = DispatchQueue(label: "porthole.whois")
    private static var recent: [String: (peer: TailnetPeer, at: Date)] = [:]      // on whoisQueue

    /// One at a time, off Swift's shared threads: peers decide how often this runs.
    public static func whois(_ ip: String) async -> TailnetPeer? {
        await withCheckedContinuation { cont in
            whoisQueue.async {
                recent = recent.filter { Date().timeIntervalSince($0.value.at) < 10 }
                if let known = recent[ip] { cont.resume(returning: known.peer); return }
                let peer = lookUp(ip)
                if let peer { recent[ip] = (peer, Date()) }
                cont.resume(returning: peer)
            }
        }
    }

    /// `tailscale whois --json <ip>`. nil if the CLI isn't available.
    private static func lookUp(_ ip: String) -> TailnetPeer? {
        guard let path = cliPath, let data = run(path, ["whois", "--json", ip]),
              let w = try? JSONDecoder().decode(WhoIsJSON.self, from: data) else { return nil }
        var device = w.Node?.ComputedName ?? w.Node?.Hostinfo?.Hostname ?? w.Node?.Name
        if device?.hasSuffix(".") == true { device = device.map { String($0.dropLast()) } }
        return TailnetPeer(loginName: w.UserProfile?.LoginName, displayName: w.UserProfile?.DisplayName, deviceName: device)
    }

    /// Other Macs of this Mac's own Tailscale user that are online. Nil = can't tell.
    public static func myMacs() async -> [TailnetMac]? {
        await withCheckedContinuation { cont in
            whoisQueue.async {
                if let r = recentMacs, Date().timeIntervalSince(r.at) < 10 { cont.resume(returning: r.macs); return }
                var macs: [TailnetMac]?
                if let path = cliPath, let data = run(path, ["status", "--json"]) { macs = parseMacs(data) }
                if let macs { recentMacs = (macs, Date()) }
                cont.resume(returning: macs)
            }
        }
    }
    private static var recentMacs: (macs: [TailnetMac], at: Date)?      // on whoisQueue

    static func parseMacs(_ data: Data) -> [TailnetMac]? {
        guard let s = try? JSONDecoder().decode(StatusJSON.self, from: data), let mine = s.me?.UserID, mine != 0,
              s.me?.Tags?.isEmpty != false else { return nil }
        return (s.Peer ?? [:]).values
            .filter { $0.UserID == mine && $0.OS == "macOS" && $0.Online == true && $0.Tags?.isEmpty != false && $0.ShareeNode != true }
            .compactMap { p in
                var name = p.DNSName ?? ""
                if name.hasSuffix(".") { name.removeLast() }
                return TailnetMac.isValidName(name) ? TailnetMac(name: name) : nil
            }
            .sorted { $0.name < $1.name }
    }

    // MARK: JSON

    private struct StatusJSON: Decodable {
        struct Node: Decodable {
            var DNSName: String?
            var TailscaleIPs: [String]?
            var UserID: Int64?
            var OS: String?
            var Online: Bool?
            var Tags: [String]?
            var ShareeNode: Bool?
        }
        struct UserInfo: Decodable { var LoginName: String? }
        var BackendState: String?
        var me: Node?
        var User: [String: UserInfo]?
        var Peer: [String: Node]?
        enum CodingKeys: String, CodingKey {
            case BackendState, User, Peer
            case me = "Self"
        }
    }

    private struct WhoIsJSON: Decodable {
        struct NodeInfo: Decodable {
            struct HostinfoInfo: Decodable { var Hostname: String? }
            var Name: String?
            var ComputedName: String?
            var Hostinfo: HostinfoInfo?
        }
        struct Profile: Decodable {
            var LoginName: String?
            var DisplayName: String?
        }
        var Node: NodeInfo?
        var UserProfile: Profile?
    }

    /// Runs a CLI command with a 5 s timeout, reading output concurrently
    /// (status JSON can exceed the pipe buffer).
    private static func run(_ path: String, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        // The Tailscale app's binary acts as the CLI only when it sees a terminal (TERM or a tty).
        // Without one, as from an app or login item, it tries to open its GUI and prints no JSON.
        var env = ProcessInfo.processInfo.environment
        env["TAILSCALE_BE_CLI"] = "1"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + 5) == .timedOut {
            p.terminate()
            return nil
        }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? box.data : nil
    }
}
