// SPDX-License-Identifier: Apache-2.0
// Pairing invite (what the Mac shows as a QR code) and session authentication.

import CryptoKit
import Foundation

/// porthole://pair?v=1&name=Studio&port=7300&t=<token>&tc=<pairing tailcat addr>&ts=<host:port>
///
/// * Tailcat: `tc` is a short-lived address used only for pairing (it dies
///   after a few minutes); the long-lived address is sent over that channel.
///   A one-time token `t` is required.
/// * Tailscale only (`ts`, no `tc`): nothing secret in the link at all; the
///   tailnet ACL decides who may connect. `t` is omitted.
public struct PairingInvite: Sendable, Equatable {
    public var hostName: String
    public var port: UInt16
    public var token: Data?
    public var pairingTailcatAddress: String?
    public var tailscaleEndpoint: String?

    /// True when this link pairs over Tailcat (needs the one-time token).
    public var isTailcatPairing: Bool { pairingTailcatAddress != nil }

    public init(hostName: String, port: UInt16, token: Data?, pairingTailcatAddress: String?, tailscaleEndpoint: String?) {
        self.hostName = hostName
        self.port = port
        self.token = token
        self.pairingTailcatAddress = pairingTailcatAddress
        self.tailscaleEndpoint = tailscaleEndpoint
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = "porthole"
        c.host = "pair"
        var items = [
            URLQueryItem(name: "v", value: String(portholeProtocolVersion)),
            URLQueryItem(name: "name", value: hostName),
            URLQueryItem(name: "port", value: String(port)),
        ]
        if let token { items.append(URLQueryItem(name: "t", value: token.base64URLEncoded())) }
        if let pairingTailcatAddress { items.append(URLQueryItem(name: "tc", value: pairingTailcatAddress)) }
        if let tailscaleEndpoint { items.append(URLQueryItem(name: "ts", value: tailscaleEndpoint)) }
        c.queryItems = items
        return c.url!
    }

    public init?(url: URL) {
        guard url.scheme == "porthole", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let name = value("name"),
              let portText = value("port"), let port = UInt16(portText)
        else { return nil }
        let tc = value("tc"), ts = value("ts")
        guard tc != nil || ts != nil else { return nil }
        var token: Data?
        if let tokenText = value("t") {
            guard let t = Data(base64URLEncoded: tokenText), t.count >= 16 else { return nil }
            token = t
        }
        if tc != nil && token == nil { return nil }     // Tailcat pairing needs the token
        self.init(hostName: name, port: port, token: token, pairingTailcatAddress: tc, tailscaleEndpoint: ts)
    }

    public init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }
}

/// Shown on both devices while pairing: the Mac allows only the device with the same code.
public enum PairingCode {
    public static func digits(token: Data, deviceKey: String) -> String {
        let h = Array(SHA256.hash(data: Data("porthole-v1-pairing-code".utf8) + token + Data(deviceKey.utf8)))
        let n = h.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return String(format: "%04u", n % 10_000)
    }
}

public enum SessionAuth {
    static let context = Data("porthole-v1-session".utf8)

    public static func randomBytes(_ count: Int = 32) -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &g) })
    }

    public static func mac(secret: Data, nonce: Data) -> Data {
        let code = HMAC<SHA256>.authenticationCode(for: nonce + context, using: SymmetricKey(data: secret))
        return Data(code)
    }

    /// Constant-time verification.
    public static func verify(mac: Data, secret: Data, nonce: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: nonce + context, using: SymmetricKey(data: secret))
    }

    /// Constant-time comparison for pairing tokens.
    public static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}

extension Data {
    public func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public init?(base64URLEncoded s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        self.init(base64Encoded: b)
    }
}

/// Proves which Mac answered: a signature by the Mac's own key over the device's nonce and the
/// Mac's ID. The device pins the key the first time and checks it every time after, so something
/// else answering at a Mac's address can't pass for it.
public enum HostProof {
    static let context = Data("porthole-v1-host".utf8)
    public static let nonceLength = 32

    static func message(nonce: Data, hostID: String) -> Data { context + nonce + Data(hostID.utf8) }

    public static func newKey() -> Data { Curve25519.Signing.PrivateKey().rawRepresentation }

    /// Nil if `privateKey` isn't a signing key.
    public static func publicKey(_ privateKey: Data) -> Data? {
        (try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKey))?.publicKey.rawRepresentation
    }

    public static func sign(privateKey: Data, nonce: Data, hostID: String) -> Data? {
        guard nonce.count == nonceLength, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKey) else { return nil }
        return try? key.signature(for: message(nonce: nonce, hostID: hostID))
    }

    public static func verify(publicKey: Data, signature: Data, nonce: Data, hostID: String) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: message(nonce: nonce, hostID: hostID))
    }
}
