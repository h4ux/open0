// SPDX-License-Identifier: Apache-2.0
// Tells phones that asked for it about access events. Sends only a kind and the
// phone's own send token: no names, addresses or identifiers of this Mac.

import Foundation
import PortholeCore

struct StoredPushGrant: Codable, Equatable {
    var id: String
    var token: String
    var deviceID: String?       // Tailcat pairing it came from, if any
    var lastSeen: Date
}

enum PushKind: String { case connected, paired, removed, restarted }

struct PushSender {
    let store: HostStore
    static let maxGrants = 20
    static let maxAge: TimeInterval = 90 * 86_400

    static var available: Bool { Backend.current != nil && FeatureFlags.isOn(.push) }

    func remember(_ g: PushGrant, deviceID: String?) {
        guard Self.available, g.isValid else { return }
        store.update { s in
            s.pushGrants.removeAll { $0.id == g.id || $0.lastSeen < Date(timeIntervalSinceNow: -Self.maxAge) }
            s.pushGrants.append(StoredPushGrant(id: g.id, token: g.token, deviceID: deviceID, lastSeen: Date()))
            s.pushGrants = Array(s.pushGrants.suffix(Self.maxGrants))
        }
    }

    /// Removes the grants of revoked devices and returns them for a last message.
    func take(deviceIDs: Set<String>) -> [StoredPushGrant] {
        let mine = store.snapshot.pushGrants.filter { $0.deviceID.map(deviceIDs.contains) ?? false }
        if !mine.isEmpty {
            let ids = Set(mine.map(\.id))
            store.update { $0.pushGrants.removeAll { ids.contains($0.id) } }
        }
        return mine
    }

    func notifyAll(_ kind: PushKind, except id: String? = nil) {
        let oldest = Date(timeIntervalSinceNow: -Self.maxAge)
        send(kind, to: store.snapshot.pushGrants.filter { $0.id != id && $0.lastSeen > oldest })
    }

    func send(_ kind: PushKind, to grants: [StoredPushGrant]) {
        guard Self.available, store.snapshot.settings.pushToPhones, !grants.isEmpty, let backend = Backend.current else { return }
        let store = store
        Task {
            for g in grants {
                guard let r = try? await backend.call("POST", "/v1/notify", body: ["kind": kind.rawValue], bearer: g.token) else { continue }
                if r.status == 410 { store.update { $0.pushGrants.removeAll { $0.id == g.id } } }
                if r.status != 204 { hostLog("Push not sent (\(r.status))") }
            }
        }
    }
}
