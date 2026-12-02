// SPDX-License-Identifier: Apache-2.0
// Control messages (JSON payloads).

import Foundation

public enum ConnectionMode: String, Codable, Sendable {
    case tailscale
    case tailcat
}

// MARK: Handshake

public struct Hello: Codable, Sendable {
    public var protocolVersion: Int
    /// Set for Tailcat-paired devices. Over Tailscale the tailnet ACL is the
    /// gate, so a device may connect without ever pairing (deviceID = nil).
    public var deviceID: String?
    public var deviceName: String
    /// Probe only: authenticate and return AuthOK (Mac name/ID), no session.
    public var probe: Bool?
    public init(protocolVersion: Int = portholeProtocolVersion, deviceID: String?, deviceName: String, probe: Bool? = nil) {
        self.protocolVersion = protocolVersion
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.probe = probe
    }
}

public struct Challenge: Codable, Sendable {
    public var protocolVersion: Int
    public var hostName: String
    public var nonce: Data      // 32 random bytes
    public init(protocolVersion: Int = portholeProtocolVersion, hostName: String, nonce: Data) {
        self.protocolVersion = protocolVersion
        self.hostName = hostName
        self.nonce = nonce
    }
}

public struct Auth: Codable, Sendable {
    public var deviceID: String
    public var mac: Data        // HMAC-SHA256(deviceSecret, nonce || context)
    public init(deviceID: String, mac: Data) {
        self.deviceID = deviceID
        self.mac = mac
    }
}

public struct AuthOK: Codable, Sendable {
    public var hostID: String
    public var hostName: String
    public var via: ConnectionMode
    /// How the host identified you (e.g. "you@example.com · iPhone"), for display.
    public var peerDescription: String?
    public var displays: [DisplayInfo]
    public init(hostID: String, hostName: String, via: ConnectionMode, peerDescription: String?, displays: [DisplayInfo]) {
        self.hostID = hostID
        self.hostName = hostName
        self.via = via
        self.peerDescription = peerDescription
        self.displays = displays
    }
}

public struct DisplayInfo: Codable, Sendable, Hashable {
    public var id: UInt32
    public var name: String
    public var pixelWidth: Int
    public var pixelHeight: Int
    public init(id: UInt32, name: String, pixelWidth: Int, pixelHeight: Int) {
        self.id = id
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public struct PairRequest: Codable, Sendable {
    public var protocolVersion: Int
    public var token: Data              // one-time token from the QR code
    public var deviceName: String
    /// The device's Tailcat node key ("nodekey:…"). The host adds it to the
    /// WireGuard allowlist, so only paired devices can even reach the Mac.
    public var tailcatPublicKey: String?
    public init(protocolVersion: Int = portholeProtocolVersion, token: Data, deviceName: String, tailcatPublicKey: String?) {
        self.protocolVersion = protocolVersion
        self.token = token
        self.deviceName = deviceName
        self.tailcatPublicKey = tailcatPublicKey
    }
}

public struct HostRoutes: Codable, Sendable, Hashable {
    /// Main (long-lived) Tailcat address. Secret: treat like a password.
    public var tailcatAddress: String?
    /// "studio.example.ts.net:7300" or "100.x.y.z:7300", when Tailscale is on.
    public var tailscaleEndpoint: String?
    public init(tailcatAddress: String?, tailscaleEndpoint: String?) {
        self.tailcatAddress = tailcatAddress
        self.tailscaleEndpoint = tailscaleEndpoint
    }
}

public struct PairResponse: Codable, Sendable {
    public var hostID: String
    public var hostName: String
    public var deviceID: String
    public var deviceSecret: Data       // 32 bytes; stored in the iOS Keychain
    public var routes: HostRoutes
    public var port: UInt16
    public init(hostID: String, hostName: String, deviceID: String, deviceSecret: Data, routes: HostRoutes, port: UInt16) {
        self.hostID = hostID
        self.hostName = hostName
        self.deviceID = deviceID
        self.deviceSecret = deviceSecret
        self.routes = routes
        self.port = port
    }
}

public struct Refused: Codable, Sendable {
    public var reason: String
    public init(reason: String) { self.reason = reason }
}

// MARK: Session

public struct Ping: Codable, Sendable {
    /// Sender's monotonic clock in microseconds; echoed back unchanged in Pong.
    public var t: UInt64
    public init(t: UInt64) { self.t = t }

    public static func nowMicros() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds / 1_000
    }
}

public enum MouseButton: String, Codable, Sendable {
    case left, right, middle
}

public enum ScrollPhase: String, Codable, Sendable {
    case began, changed, ended, momentum
}

/// Input from the client. Positions are normalized (0…1) to the streamed display.
public enum InputEvent: Codable, Sendable, Equatable {
    /// Absolute pointer move (direct touch, Pencil, iPad pointer hover).
    case pointerMove(x: Double, y: Double)
    /// Relative pointer move in display points (trackpad mode, captured mouse).
    case pointerDelta(dx: Double, dy: Double)
    /// Button press/release at the current pointer position.
    case button(MouseButton, down: Bool, clickCount: Int)
    /// Pixel-precise scroll in points. dy > 0 means the fingers moved down, which
    /// (with natural scrolling) reveals content above — like a Mac trackpad.
    case scroll(dx: Double, dy: Double, phase: ScrollPhase)
    /// Physical key by USB HID usage (page 7). The host applies its own layout.
    case key(hidUsage: UInt16, down: Bool)
    /// Text from the soft keyboard, dictation or an IME.
    case text(String)
    /// Release every key and button the host believes is down.
    case releaseAll
}
