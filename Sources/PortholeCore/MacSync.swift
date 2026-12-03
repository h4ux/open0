// SPDX-License-Identifier: Apache-2.0
// What iCloud sync shares about a Mac, and how two lists combine. No secrets: a device key, pairing
// secret or Tailcat address is never in here, so every device still needs its own access.

import Foundation

public struct SyncedMac: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// The Mac's own name, when `name` is one the person chose.
    public var ownName: String?
    public var tailscaleEndpoint: String?
    public var port: UInt16
    /// The Mac accepts pairing. The pairing itself isn't shared.
    public var tailcat: Bool
    public var changed: Date
    /// Forgotten. Kept, because a missing entry never removes anything: it can also mean iCloud is off.
    public var deleted: Bool

    public init(id: String, name: String, ownName: String? = nil, tailscaleEndpoint: String?, port: UInt16,
                tailcat: Bool, changed: Date, deleted: Bool = false) {
        (self.id, self.name, self.ownName, self.tailscaleEndpoint, self.port) = (id, name, ownName, tailscaleEndpoint, port)
        (self.tailcat, self.changed, self.deleted) = (tailcat, changed, deleted)
    }

    /// Only an entry that could have come from Porthole.
    public var isValid: Bool {
        guard !id.isEmpty, id.utf8.count <= 128, name.count <= 60, (ownName?.count ?? 0) <= 255, port > 0 else { return false }
        guard deleted || !name.isEmpty else { return false }
        guard let e = tailscaleEndpoint else { return true }
        guard e.utf8.count <= 260, let colon = e.lastIndex(of: ":"), colon != e.startIndex else { return false }
        return UInt16(e[e.index(after: colon)...]) != nil && !e.contains(where: { $0.isWhitespace })
    }
}

public enum MacSync {
    public struct Local: Equatable, Sendable {
        public var mac: SyncedMac
        /// This device has its own pairing with the Mac.
        public var paired: Bool
        /// It came from another device, so its address follows the list. One added here never changes by itself.
        public var fromSync: Bool

        public init(mac: SyncedMac, paired: Bool, fromSync: Bool) {
            (self.mac, self.paired, self.fromSync) = (mac, paired, fromSync)
        }
    }

    public struct Result: Equatable, Sendable {
        public var add: [SyncedMac] = []
        public var update: [SyncedMac] = []
        public var remove: [String] = []
        public var upload: [SyncedMac] = []
        public init() {}
    }

    /// Whether a saved address is this Mac's own, by its tailnet name or address.
    public static func isOwn(_ endpoint: String?, own: [String]) -> Bool {
        guard let host = host(endpoint), !host.isEmpty else { return false }
        return own.contains { o in
            guard let mine = Self.host(o), !mine.isEmpty else { return false }
            return mine == host || (!host.contains(".") && mine.contains(where: \.isLetter) && mine.split(separator: ".").first.map(String.init) == host)
        }
    }
    private static func host(_ endpoint: String?) -> String? {
        guard var s = endpoint?.lowercased() else { return nil }
        if let colon = s.lastIndex(of: ":") { s = String(s[..<colon]) }
        return s.hasSuffix(".") ? String(s.dropLast()) : s
    }

    /// `unreadable` are entries from a newer version: left alone.
    public static func merge(local: [Local], remote: [SyncedMac], unreadable: Set<String> = []) -> Result {
        var out = Result()
        let mine = Dictionary(local.map { ($0.mac.id, $0) }, uniquingKeysWith: { a, _ in a })
        let theirs = Dictionary(remote.filter(\.isValid).map { ($0.id, $0) }, uniquingKeysWith: { $0.changed >= $1.changed ? $0 : $1 })
        for l in local where theirs[l.mac.id] == nil && !unreadable.contains(l.mac.id) {
            if l.mac.isValid { out.upload.append(l.mac) }
        }
        for r in theirs.values.sorted(by: { $0.id < $1.id }) where !unreadable.contains(r.id) {
            guard let l = mine[r.id] else {
                if !r.deleted { out.add.append(r) }
                continue
            }
            var m = l.mac
            if r.deleted {
                if r.changed < m.changed { out.upload.append(m) }
                else if !l.paired { out.remove.append(r.id) }
                continue                                // paired here: stays, on this device only
            }
            let newer = r.changed > m.changed
            if newer {
                (m.name, m.ownName, m.changed) = (r.name, r.ownName, r.changed)
                // An entry that came from the list has that list's address.
                if l.fromSync, let e = r.tailscaleEndpoint { (m.tailscaleEndpoint, m.port) = (e, r.port) }
            }
            if m.tailscaleEndpoint == nil { m.tailscaleEndpoint = r.tailscaleEndpoint }
            m.tailcat = m.tailcat || r.tailcat
            if m != l.mac { out.update.append(m) }
            if !newer, m != r, m.changed > r.changed || (r.tailscaleEndpoint == nil && m.tailscaleEndpoint != nil) || (m.tailcat && !r.tailcat) {
                out.upload.append(m)
            }
        }
        return out
    }
}
