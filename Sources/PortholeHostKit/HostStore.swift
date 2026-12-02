// SPDX-License-Identifier: Apache-2.0
// Persistent host state: settings, Tailcat identity, pinned relay region,
// paired (Tailcat) devices.
//
// Stored as a 0600 JSON file in ~/Library/Application Support/Porthole.
// TODO(MVP): move the Tailcat private key and device secrets into the Keychain.

import Foundation
import PortholeCore

public struct HostSettings: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case auto, tailscale, tailcat, both
    }

    /// auto = Tailscale if it is running on this Mac, otherwise Tailcat.
    public var mode: Mode = .auto
    public var port: UInt16 = 7300
    /// Tailcat devices unused for this many days are revoked. 0 = never.
    public var autoRevokeDays: Int = 30
    /// Tailscale: on top of the ACL, only accept devices of this Mac's own Tailscale user.
    public var onlyMyTailnetUser = false
    public var bitrateMbps = 20
    public var fps = 60
    public var maxWidth = 3024
    /// Send access notices to phones that asked for them (official builds only).
    public var pushToPhones = true

    /// Devices on the tailnet may open a terminal. (Paired devices have their own switch.)
    public var tailnetTerminal = false

    public init() {}

    public init(from decoder: Decoder) throws {
        // Every field optional so older/newer state files still load.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HostSettings()
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? d.mode
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? d.port
        autoRevokeDays = try c.decodeIfPresent(Int.self, forKey: .autoRevokeDays) ?? d.autoRevokeDays
        onlyMyTailnetUser = try c.decodeIfPresent(Bool.self, forKey: .onlyMyTailnetUser) ?? d.onlyMyTailnetUser
        bitrateMbps = try c.decodeIfPresent(Int.self, forKey: .bitrateMbps) ?? d.bitrateMbps
        fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? d.fps
        maxWidth = try c.decodeIfPresent(Int.self, forKey: .maxWidth) ?? d.maxWidth
        pushToPhones = try c.decodeIfPresent(Bool.self, forKey: .pushToPhones) ?? d.pushToPhones
        tailnetTerminal = try c.decodeIfPresent(Bool.self, forKey: .tailnetTerminal) ?? d.tailnetTerminal
    }

    var streamConfig: ScreenStreamer.Config {
        ScreenStreamer.Config(maxWidth: maxWidth, fps: fps, bitrate: bitrateMbps * 1_000_000)
    }
}

/// A device paired over Tailcat. (Tailscale devices are never stored: the ACL decides.)
public struct PairedDevice: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    var secret: Data
    public var tailcatPublicKey: String?
    public var pairedAt: Date
    public var lastUsed: Date?
    /// Nil = not allowed.
    public var terminalAllowed: Bool?

    public var lastActivity: Date { lastUsed ?? pairedAt }

    /// When this device will be revoked for inactivity, or nil if never.
    public func expiry(autoRevokeDays: Int) -> Date? {
        guard autoRevokeDays > 0 else { return nil }
        return lastActivity.addingTimeInterval(TimeInterval(autoRevokeDays) * 86_400)
    }
}

struct HostState: Codable {
    var hostID = UUID().uuidString
    var settings = HostSettings()
    var tailcatIdentityJSON: String?
    /// Pinned after the first start so the Tailcat address stays the same.
    var tailcatRegionID: Int?
    var devices: [PairedDevice] = []
    var pushGrants: [StoredPushGrant] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostID = try c.decodeIfPresent(String.self, forKey: .hostID) ?? UUID().uuidString
        settings = try c.decodeIfPresent(HostSettings.self, forKey: .settings) ?? HostSettings()
        tailcatIdentityJSON = try c.decodeIfPresent(String.self, forKey: .tailcatIdentityJSON)
        tailcatRegionID = try c.decodeIfPresent(Int.self, forKey: .tailcatRegionID)
        devices = try c.decodeIfPresent([PairedDevice].self, forKey: .devices) ?? []
        pushGrants = try c.decodeIfPresent([StoredPushGrant].self, forKey: .pushGrants) ?? []
    }
}

final class HostStore: @unchecked Sendable {
    private let lock = NSLock()
    private var state: HostState
    let url: URL

    init() throws {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Porthole", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        url = dir.appendingPathComponent("host.json")
        if let data = try? Data(contentsOf: url) {
            state = try JSONDecoder().decode(HostState.self, from: data)
        } else {
            state = HostState()
            try write(state)
        }
    }

    var snapshot: HostState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    func update(_ change: (inout HostState) -> Void) {
        lock.lock()
        change(&state)
        let copy = state
        lock.unlock()
        do { try write(copy) } catch { hostLog("!! could not save state: \(error)") }
    }

    func device(id: String) -> PairedDevice? {
        snapshot.devices.first { $0.id == id }
    }

    private func write(_ s: HostState) throws {
        let data = try JSONEncoder().encode(s)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

func hostLog(_ message: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("[\(ts)] \(message)\n".utf8))
}
