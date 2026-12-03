// SPDX-License-Identifier: Apache-2.0
// The Mac's secrets — Tailcat identity, signing key, device secrets, push send tokens, unlock keys —
// live in one login-Keychain item. host.json keeps everything else.

import Foundation
import Security

struct HostSecrets: Codable, Equatable {
    var identity: String?
    var signing: Data?
    var devices: [String: Data] = [:]
    var push: [String: String] = [:]
    var unlock: [String: Data] = [:]
}

extension HostState {
    var secrets: HostSecrets {
        HostSecrets(identity: tailcatIdentityJSON, signing: signingKey,
                    devices: Dictionary(devices.map { ($0.id, $0.secret) }) { a, _ in a },
                    push: Dictionary(pushGrants.map { ($0.id, $0.token) }) { a, _ in a },
                    unlock: Dictionary(unlockKeys.map { ($0.id, $0.key) }) { a, _ in a })
    }

    /// True when a secret is still written in the state itself (an older host.json, or the
    /// Keychain wasn't available).
    var hasInlineSecrets: Bool {
        tailcatIdentityJSON != nil || signingKey != nil || devices.contains { !$0.secret.isEmpty }
            || pushGrants.contains { !$0.token.isEmpty } || unlockKeys.contains { !$0.key.isEmpty }
    }

    /// What goes to disk: the same state with every secret blanked.
    var withoutSecrets: HostState {
        var s = self
        s.tailcatIdentityJSON = nil
        s.signingKey = nil
        for i in s.devices.indices { s.devices[i].secret = Data() }
        for i in s.pushGrants.indices { s.pushGrants[i].token = "" }
        for i in s.unlockKeys.indices { s.unlockKeys[i].key = Data() }
        return s
    }

    /// Puts the secrets back. Anything whose secret is missing is dropped: it can't work
    /// without one, and a removal that reached the Keychain but not the file stays a removal.
    mutating func fill(_ s: HostSecrets) {
        if tailcatIdentityJSON == nil { tailcatIdentityJSON = s.identity }
        if signingKey == nil { signingKey = s.signing }
        devices = devices.compactMap { d in
            if !d.secret.isEmpty { return d }
            guard let secret = s.devices[d.id], !secret.isEmpty else { return nil }
            var d = d; d.secret = secret; return d
        }
        pushGrants = pushGrants.compactMap { g in
            if !g.token.isEmpty { return g }
            guard let token = s.push[g.id], !token.isEmpty else { return nil }
            var g = g; g.token = token; return g
        }
        unlockKeys = unlockKeys.compactMap { k in
            if !k.key.isEmpty { return k }
            guard let key = s.unlock[k.id], !key.isEmpty else { return nil }
            var k = k; k.key = key; return k
        }
    }
}

/// One generic-password item in the login keychain, named after the host ID.
///
/// The login keychain (not the data protection keychain) because the CLI and builds from source
/// have no keychain entitlement. The item is readable by the app that made it, and by later
/// versions signed by the same developer.
struct SecretVault {
    enum Failure: Error, CustomStringConvertible {
        case keychain(OSStatus)
        var description: String {
            guard case .keychain(let status) = self else { return "" }
            let text = SecCopyErrorMessageString(status, nil) as String? ?? ""
            return "Keychain error \(status) \(text)"
        }
    }

    static let defaultService = "app.porthole.host"
    let service: String
    let account: String

    init(account: String, service: String = SecretVault.defaultService) {
        self.account = account
        self.service = service
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    /// Nil when there is no item.
    func read() throws -> HostSecrets? {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = out as? Data else { throw Failure.keychain(status) }
        return try JSONDecoder().decode(HostSecrets.self, from: data)
    }

    func write(_ secrets: HostSecrets) throws {
        let data = try JSONEncoder().encode(secrets)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            let add = query.merging([kSecValueData: data, kSecAttrLabel: "Porthole host keys",
                                     kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
