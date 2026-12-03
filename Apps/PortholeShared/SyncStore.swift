// SPDX-License-Identifier: Apache-2.0
// The shared list of Macs: one iCloud Keychain item per Mac, which Apple encrypts end to end.

import Foundation
import PortholeCore
import Security

/// Only in builds signed with a keychain group the person's apps share (PORTHOLE_SYNC_GROUP).
struct SyncStore {
    enum Failure: Error { case keychain(OSStatus) }

    static let enabledKey = "sync.on"
    private static let service = "app.porthole.sync"
    let group: String

    static let shared: SyncStore? = {
        let group = Bundle.main.object(forInfoDictionaryKey: "PortholeSyncGroup") as? String ?? ""
        // An empty or half-filled setting ("" or ".app.porthole.sync") means this build has no sync.
        guard !group.isEmpty, !group.hasPrefix("."), !group.contains("$") else { return nil }
        return SyncStore(group: group)
    }()

    private func query(_ account: String? = nil) -> [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccessGroup: group,
                                  kSecAttrSynchronizable: true, kSecUseDataProtectionKeychain: true]
        if let account { q[kSecAttrAccount] = account }
        return q
    }

    /// `unreadable`: entries this version doesn't understand.
    func read() throws -> (macs: [SyncedMac], unreadable: Set<String>) {
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query().merging([kSecReturnData: true, kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 } as CFDictionary, &out)
        if status == errSecItemNotFound { return ([], []) }
        guard status == errSecSuccess, let items = out as? [[CFString: Any]] else { throw Failure.keychain(status) }
        var macs: [SyncedMac] = [], unreadable: Set<String> = []
        for item in items {
            guard let id = item[kSecAttrAccount] as? String else { continue }
            if let data = item[kSecValueData] as? Data, let mac = try? JSONDecoder().decode(SyncedMac.self, from: data), mac.id == id {
                macs.append(mac)
            } else {
                unreadable.insert(id)
            }
        }
        return (macs, unreadable)
    }

    func write(_ mac: SyncedMac) throws {
        let value: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(mac), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(query(mac.id) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(mac.id).merging(value) { $1 }.merging([kSecAttrLabel: "Porthole Mac"]) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    func removeAll() throws {
        let status = SecItemDelete(query() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }
}
