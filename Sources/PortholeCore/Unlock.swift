// SPDX-License-Identifier: Apache-2.0
// Logging in to a locked Mac with a password saved on the device. The device and the Mac share a key made
// when the password is saved, so the password is readable only by that Mac and only in that session,
// whoever answers at its address.

import CryptoKit
import Foundation

/// Host -> client, at the start of a screen session and when it changes.
public struct LockState: Codable, Sendable, Equatable {
    public var locked: Bool
    /// 32 random bytes, the same for the whole session.
    public var nonce: Data
    public init(locked: Bool, nonce: Data) { (self.locked, self.nonce) = (locked, nonce) }
}

/// Client -> host: the key for a password being saved. The host answers `unlockReady`.
public struct UnlockKey: Codable, Sendable, Equatable {
    public var id: String
    public var key: Data
    public init(id: String = UUID().uuidString, key: Data = SessionAuth.randomBytes(32)) { (self.id, self.key) = (id, key) }
    public var isValid: Bool { UUID(uuidString: id) != nil && key.count == 32 }
}

/// Host -> client: the key with this ID is stored.
public struct UnlockReady: Codable, Sendable, Equatable {
    public var id: String
    public init(id: String) { self.id = id }
}

/// Client -> host, at most once per session.
public struct UnlockRequest: Codable, Sendable, Equatable {
    public var id: String
    public var sealed: Data
    public init(id: String, sealed: Data) { (self.id, self.sealed) = (id, sealed) }
}

public struct UnlockResult: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        case unlocked
        case wrongPassword      // typed, and the Mac is still locked
        case notLocked
        case unknownKey         // removed on the Mac
        case cantType           // a character this Mac's keyboard layout doesn't have
        case refused
    }
    public var outcome: Outcome
    public init(_ outcome: Outcome) { self.outcome = outcome }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .outcome)
        outcome = Outcome(rawValue: raw) ?? .refused
    }
}

public enum UnlockSeal {
    public static let maxPassword = 256
    private static let size = maxPassword + 2

    /// Something that can be typed on one line.
    public static func isUsable(_ password: String) -> Bool {
        !password.isEmpty && password.utf8.count <= maxPassword
            && !password.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029 }
    }

    private static func key(_ k: UnlockKey, _ nonce: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: k.key), salt: nonce, info: Data("porthole-v1-unlock".utf8), outputByteCount: 32)
    }

    private static func context(_ k: UnlockKey, _ hostID: String) -> Data { Data("\(k.id)\n\(hostID)".utf8) }

    /// The same size for every password.
    public static func seal(_ password: String, key k: UnlockKey, nonce: Data, hostID: String) throws -> Data {
        guard isUsable(password), k.isValid, nonce.count == 32 else { throw WireError.unexpected("That password can't be used.") }
        let text = Data(password.utf8)
        var plain = Data([UInt8(text.count >> 8), UInt8(text.count & 0xff)]) + text
        plain.append(Data(count: size - plain.count))
        guard let out = try AES.GCM.seal(plain, using: key(k, nonce), authenticating: context(k, hostID)).combined else {
            throw WireError.unexpected("That password can't be used.")
        }
        return out
    }

    public static func open(_ sealed: Data, key k: UnlockKey, nonce: Data, hostID: String) -> String? {
        guard sealed.count == size + 28, let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? Array(AES.GCM.open(box, using: key(k, nonce), authenticating: context(k, hostID))) else { return nil }
        let count = Int(plain[0]) << 8 | Int(plain[1])
        guard count <= maxPassword, let s = String(bytes: plain[2..<(2 + count)], encoding: .utf8), isUsable(s) else { return nil }
        return s
    }
}
