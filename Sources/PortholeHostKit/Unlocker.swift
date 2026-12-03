// SPDX-License-Identifier: Apache-2.0
// Types a saved password into this Mac's lock screen, and nowhere else.

import CoreGraphics
import Foundation
import PortholeCore

/// A key shared with a device that saved this Mac's password. The password itself isn't here.
public struct StoredUnlockKey: Codable, Sendable, Equatable {
    var id: String
    var key: Data
    public var name: String
    /// Tailcat-paired device, if any: removed with it.
    var deviceID: String?
    var addedAt: Date

    static let limit = 50

    /// Nil = not accepted. A known ID never gets another key.
    static func adding(_ k: UnlockKey, name: String, deviceID: String?, to list: [StoredUnlockKey], now: Date = Date()) -> [StoredUnlockKey]? {
        guard k.isValid else { return nil }
        if let old = list.first(where: { $0.id == k.id }) {
            return SessionAuth.constantTimeEqual(old.key, k.key) && old.deviceID == deviceID ? list : nil
        }
        return Array((list + [StoredUnlockKey(id: k.id, key: k.key, name: String(name.prefix(80)), deviceID: deviceID, addedAt: now)]).suffix(limit))
    }
}

enum Unlocker {
    /// Types while the lock screen stays up. False = it went away, and nothing more was typed.
    static func type<S: Sequence>(_ keys: S, isLocked: () -> Bool, press: (S.Element) -> Void) -> Bool {
        for k in keys {
            guard isLocked() else { return false }
            press(k)
        }
        return true
    }
}
