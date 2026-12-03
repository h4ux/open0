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

    public enum KeepAwake: String, Codable, CaseIterable, Sendable {
        case never, onPower, always
    }
    /// Stop the Mac from going to sleep by itself. Sessions always do, while they last.
    public var keepAwake = KeepAwake.never

    /// What a connected device may do besides seeing and controlling the screen.
    public var shareClipboard = true
    public var shareAudio = true
    public var allowResize = true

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
        keepAwake = (try? c.decodeIfPresent(KeepAwake.self, forKey: .keepAwake)) ?? d.keepAwake
        tailnetTerminal = try c.decodeIfPresent(Bool.self, forKey: .tailnetTerminal) ?? d.tailnetTerminal
        shareClipboard = try c.decodeIfPresent(Bool.self, forKey: .shareClipboard) ?? d.shareClipboard
        shareAudio = try c.decodeIfPresent(Bool.self, forKey: .shareAudio) ?? d.shareAudio
        allowResize = try c.decodeIfPresent(Bool.self, forKey: .allowResize) ?? d.allowResize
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
    /// What the device said it is. Only for show.
    public var info: DeviceInfo?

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
    var unlockKeys: [StoredUnlockKey] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hostID = try c.decodeIfPresent(String.self, forKey: .hostID) ?? UUID().uuidString
        settings = try c.decodeIfPresent(HostSettings.self, forKey: .settings) ?? HostSettings()
        tailcatIdentityJSON = try c.decodeIfPresent(String.self, forKey: .tailcatIdentityJSON)
        tailcatRegionID = try c.decodeIfPresent(Int.self, forKey: .tailcatRegionID)
        devices = try c.decodeIfPresent([PairedDevice].self, forKey: .devices) ?? []
        pushGrants = try c.decodeIfPresent([StoredPushGrant].self, forKey: .pushGrants) ?? []
        unlockKeys = (try? c.decodeIfPresent([StoredUnlockKey].self, forKey: .unlockKeys)) ?? []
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
        try Self.claim(dir.appendingPathComponent("host.lock"))
        if let data = try? Data(contentsOf: url) {
            state = try JSONDecoder().decode(HostState.self, from: data)
        } else {
            state = HostState()
            try write(state)
        }
    }

    /// The menu bar app and the CLI share this state, so only one runs at a time.
    private static func claim(_ lockFile: URL) throws {
        let fd = open(lockFile.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw WireError.unexpected("Can't open Porthole's state folder.") }
        for _ in 0..<30 {                       // an update relaunches while the old copy quits
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return }     // held until the process ends
            usleep(100_000)
        }
        Darwin.close(fd)
        throw WireError.unexpected("Porthole is already running on this Mac.")
    }

    var snapshot: HostState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    func update(_ change: (inout HostState) -> Void) {
        // Written under the lock: an older copy landing last could bring back a removed device.
        lock.lock(); defer { lock.unlock() }
        change(&state)
        do { try write(state) } catch { hostLog("!! could not save state: \(error)") }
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
