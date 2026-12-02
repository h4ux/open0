// SPDX-License-Identifier: Apache-2.0
// Paired Macs, kept in the Keychain (they contain the device secret and the
// Mac's Tailcat address, which are both credentials), plus pairing/connecting.

import Foundation
import PortholeCore
import Security
#if os(iOS)
import UIKit
#endif

struct PairedHost: Codable, Identifiable, Hashable {
    var id: String              // host ID
    var name: String
    /// Only for Tailcat pairings. Tailscale-only Macs need no secret: the ACL decides.
    var deviceID: String?
    var deviceSecret: Data?
    var routes: HostRoutes
    var port: UInt16
    var pairedAt: Date
    var lastConnected: Date?
    /// Nil = automatic: Tailscale first, then Tailcat.
    var preferredRoute: ConnectionMode?
    /// Porthole on this Mac can't open terminals (App Store version). Nil = not known to.
    var noTerminal: Bool?

    var usesTailscale: Bool { routes.tailscaleEndpoint != nil }
    var usesTailcat: Bool { routes.tailcatAddress != nil && deviceSecret != nil }

    /// Routes to try. A preference that isn't available for this Mac is ignored.
    var activeRoutes: HostRoutes {
        switch preferredRoute {
        case .tailscale where usesTailscale: return HostRoutes(tailcatAddress: nil, tailscaleEndpoint: routes.tailscaleEndpoint)
        case .tailcat where usesTailcat: return HostRoutes(tailcatAddress: routes.tailcatAddress, tailscaleEndpoint: nil)
        default: return routes
        }
    }
}

enum Keychain {
    private static let service = "app.porthole"

    static func set(_ data: Data, for account: String) {
        delete(account)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(_ account: String) -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(_ account: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
final class HostsModel: ObservableObject {
    @Published private(set) var hosts: [PairedHost] = []

    init() {
        if let data = Keychain.get("hosts"), let saved = try? JSONDecoder().decode([PairedHost].self, from: data) {
            hosts = saved
        }
    }

    /// Tailcat QR/link → pair. Tailscale-only link → just add (no secret).
    func add(_ invite: PairingInvite) async throws -> PairedHost {
        let host = invite.isTailcatPairing
            ? try await Connector.pair(invite)
            : try await Connector.addTailnetMac(endpoint: invite.tailscaleEndpoint ?? "", port: invite.port)
        try upsert(host)
        return host
    }

    /// Adds a Mac on your tailnet by name ("studio", "studio.example.ts.net") or 100.x IP.
    func addTailnetMac(name: String) async throws -> PairedHost {
        var target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var port: UInt16 = 7300
        if let colon = target.lastIndex(of: ":"), let p = UInt16(target[target.index(after: colon)...]) {
            port = p
            target = String(target[..<colon])
        }
        let host = try await Connector.addTailnetMac(endpoint: "\(target):\(port)", port: port)
        try upsert(host)
        return host
    }

    func markConnected(_ host: PairedHost) {
        guard let i = hosts.firstIndex(where: { $0.id == host.id }) else { return }
        hosts[i].lastConnected = Date()
        save()
    }

    func setHostsTerminal(_ value: Bool, for host: PairedHost) {
        guard let i = hosts.firstIndex(where: { $0.id == host.id }), (hosts[i].noTerminal != true) != value else { return }
        hosts[i].noTerminal = value ? nil : true
        save()
    }

    func setPreferredRoute(_ route: ConnectionMode?, for host: PairedHost) {
        guard let i = hosts.firstIndex(where: { $0.id == host.id }) else { return }
        hosts[i].preferredRoute = route
        save()
    }

    /// The Mac this app runs on, which can't control itself.
    var ownHostID: String?

    private func upsert(_ host: PairedHost) throws {
        guard host.id != ownHostID else { throw ConnectorError.noRoute("That's this Mac.") }
        if let i = hosts.firstIndex(where: { $0.id == host.id }) {
            // Merge: a Mac can be reachable both ways.
            var merged = hosts[i]
            merged.name = host.name
            if host.routes.tailscaleEndpoint != nil { merged.routes.tailscaleEndpoint = host.routes.tailscaleEndpoint }
            if host.deviceSecret != nil {
                merged.deviceID = host.deviceID
                merged.deviceSecret = host.deviceSecret
                merged.routes.tailcatAddress = host.routes.tailcatAddress
            }
            merged.port = host.port
            merged.noTerminal = host.noTerminal
            hosts[i] = merged
        } else {
            hosts.append(host)
        }
        save()
    }

    func remove(_ host: PairedHost) {
        #if os(iOS)
        AccessReminder.cancel(hostID: host.id)
        Task { await PushModel.shared.forget(hostID: host.id) }
        #endif
        hosts.removeAll { $0.id == host.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) { Keychain.set(data, for: "hosts") }
    }
}

/// An authenticated connection to a Mac.
struct OpenedSession {
    let channel: MessageChannel
    let tailcatClient: TailcatClient?
    let route: String
    let authOK: AuthOK
}

enum ConnectorError: LocalizedError {
    case noRoute(String)
    case notPaired
    case noTerminal(String)
    var errorDescription: String? {
        switch self {
        case .noRoute(let why), .noTerminal(let why): return why
        case .notPaired: return "This Mac needs a pairing code for Tailcat. Scan one from the Mac's Porthole menu."
        }
    }
}

enum Connector {
    /// This device's Tailcat identity (WireGuard key). The Mac allowlists its
    /// public key at pairing time. Kept in the Keychain, never leaves the device.
    static func deviceIdentity() throws -> Identity {
        if let data = Keychain.get("tailcat.identity"), let json = String(data: data, encoding: .utf8),
           let identity = try? Identity(json: json) {
            return identity
        }
        let identity = try Identity.generate()
        Keychain.set(Data(identity.json.utf8), for: "tailcat.identity")
        return identity
    }

    static func deviceName() async -> String {
        #if os(iOS)
        return await MainActor.run { UIDevice.current.name }
        #else
        return Host.current().localizedName ?? "Mac"
        #endif
    }

    /// Tailscale first (if this device is on a tailnet and the Mac offers it), then Tailcat.
    static func open(tailscaleEndpoint: String?, tailcatAddress: String?, port: UInt16,
                     identity: Identity) async throws -> (ByteStream, TailcatClient?, String) {
        var lastError: Error?
        if tailscaleEndpoint != nil && tailcatAddress == nil && TailscaleInterface.tailnetIPv4() == nil {
            throw ConnectorError.noRoute("Turn on Tailscale on this device (same tailnet as the Mac), then try again.")
        }
        if let endpoint = tailscaleEndpoint, TailscaleInterface.tailnetIPv4() != nil,
           let colon = endpoint.lastIndex(of: ":"), let p = UInt16(endpoint[endpoint.index(after: colon)...]) {
            let host = String(endpoint[..<colon])
            do {
                return (try await NWStream.connect(host: host, port: p, timeout: 6), nil, "Tailscale")
            } catch {
                lastError = error
            }
        }
        if let text = tailcatAddress, let address = TailcatAddress(rawValue: text) {
            let client = try TailcatClient(address: address, identity: identity)
            do {
                let conn = try await client.connect(port: port, timeout: .seconds(20))
                return (TailcatStream(conn, owner: client), client, "Tailcat")
            } catch {
                await client.close()
                throw error
            }
        }
        if let lastError { throw lastError }
        throw ConnectorError.noRoute(tailscaleEndpoint != nil
            ? "This Mac uses Tailscale. Turn on Tailscale on this device (same tailnet) and try again."
            : "No way to reach this Mac. Pair it again.")
    }

    /// Tailcat pairing: always over the throwaway pairing address in the QR.
    static func pair(_ invite: PairingInvite) async throws -> PairedHost {
        guard let token = invite.token, let pairingAddress = invite.pairingTailcatAddress else {
            throw ConnectorError.noRoute("That isn't a Tailcat pairing code.")
        }
        let identity = try deviceIdentity()
        let (stream, client, _) = try await open(tailscaleEndpoint: nil, tailcatAddress: pairingAddress,
                                                 port: invite.port, identity: identity)
        let channel = MessageChannel(stream)
        defer {
            channel.close()
            if let client { Task { await client.close() } }
        }
        let name = await deviceName()
        channel.send(.pairRequest, json: PairRequest(token: token, deviceName: name,
                                                     tailcatPublicKey: identity.publicKey.rawValue))
        let r = try await channel.expect(.pairResponse, as: PairResponse.self, timeout: .seconds(20))
        return PairedHost(id: r.hostID, name: r.hostName, deviceID: r.deviceID, deviceSecret: r.deviceSecret,
                          routes: r.routes, port: r.port, pairedAt: Date(), noTerminal: r.hostsTerminal == false ? true : nil)
    }

    /// Tailscale: no pairing. Connect once to learn the Mac's ID and name.
    static func addTailnetMac(endpoint: String, port: UInt16) async throws -> PairedHost {
        let probe = PairedHost(id: "", name: endpoint, deviceID: nil, deviceSecret: nil,
                               routes: HostRoutes(tailcatAddress: nil, tailscaleEndpoint: endpoint),
                               port: port, pairedAt: Date())
        let session = try await connect(probe, probeOnly: true)
        session.channel.close()
        if let c = session.tailcatClient { await c.close() }
        return PairedHost(id: session.authOK.hostID, name: session.authOK.hostName, deviceID: nil, deviceSecret: nil,
                          routes: HostRoutes(tailcatAddress: nil, tailscaleEndpoint: endpoint),
                          port: port, pairedAt: Date(), noTerminal: session.authOK.hostsTerminal == false ? true : nil)
    }

    static func connect(_ host: PairedHost, kind: SessionKind = .screen, size: TerminalSize? = nil,
                        probeOnly: Bool = false) async throws -> OpenedSession {
        let identity = try deviceIdentity()
        let (stream, client, route) = try await open(tailscaleEndpoint: host.activeRoutes.tailscaleEndpoint,
                                                     tailcatAddress: host.activeRoutes.tailcatAddress,
                                                     port: host.port, identity: identity)
        let channel = MessageChannel(stream)
        do {
            let name = await deviceName()
            channel.send(.hello, json: Hello(deviceID: host.deviceID, deviceName: name, probe: probeOnly ? true : nil,
                                           kind: kind, terminalSize: size))
            // Over Tailscale the host answers authOK right away (the ACL already
            // let us in). Over Tailcat it challenges for the paired secret.
            var frame = try await withTimeout(.seconds(20)) { try await channel.nextFrame() }
            if frame.type == .challenge {
                guard let deviceID = host.deviceID, let secret = host.deviceSecret else { throw ConnectorError.notPaired }
                let challenge = try frame.decodeJSON(Challenge.self)
                channel.send(.auth, json: Auth(deviceID: deviceID, mac: SessionAuth.mac(secret: secret, nonce: challenge.nonce)))
                frame = try await withTimeout(.seconds(20)) { try await channel.nextFrame() }
            }
            if frame.type == .refused {
                let refused = try? frame.decodeJSON(Refused.self)
                let why = refused?.reason ?? "The Mac refused the connection."
                throw refused?.noTerminal == true ? ConnectorError.noTerminal(why) : ConnectorError.noRoute(why)
            }
            guard frame.type == .authOK else { throw WireError.unexpected("unexpected \(frame.type)") }
            let ok = try frame.decodeJSON(AuthOK.self)
            if kind == .terminal, !probeOnly, ok.kind != .terminal {
                throw ConnectorError.noRoute("Update Porthole on the Mac to use the terminal.")
            }
            return OpenedSession(channel: channel, tailcatClient: client, route: route, authOK: ok)
        } catch {
            channel.close()
            if let client { await client.close() }
            throw error
        }
    }
}
