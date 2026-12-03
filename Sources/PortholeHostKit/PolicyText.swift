// SPDX-License-Identifier: Apache-2.0
// A Tailscale policy file is HuJSON: JSON with comments and trailing commas. Edits are made
// to the text itself, so comments and layout stay as the person wrote them.

import Foundation

public enum PolicyError: Error, Equatable, LocalizedError {
    case unreadable
    /// No rules at all means "allow everything"; the first rule would cut the rest off.
    case noRules
    case repeatedKey(String)
    case unexpected(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable: return "Porthole can't read this policy file, so it won't change it."
        case .noRules: return "This policy has no access rules, which can mean everything is allowed. Adding a first rule could cut off your other connections, so Porthole won't. Your devices may already be able to connect."
        case .repeatedKey(let k): return "The policy has \u{201C}\(k)\u{201D} more than once, so Porthole won't change it."
        case .unexpected(let k): return "\u{201C}\(k)\u{201D} in the policy isn't what Porthole expects, so it won't change it."
        }
    }
}

struct PolicyText {
    struct Node {
        var range: Range<Int>
        var kind: Kind
        var trailingComma = false
        enum Kind {
            case object([(key: String, value: Node)])
            case array([Node])
            case scalar
        }
    }

    private(set) var bytes: [UInt8]
    private(set) var root: Node

    var text: String { String(decoding: bytes, as: UTF8.self) }

    init(_ text: String) throws { try self.init(bytes: Array(text.utf8)) }

    private init(bytes: [UInt8]) throws {
        var p = Parser(b: bytes)
        self.root = try p.document()
        self.bytes = bytes
        guard case .object = root.kind else { throw PolicyError.unreadable }
    }

    // MARK: Reading

    /// Tailscale matches field names without regard to case.
    func member(_ name: String) throws -> Node? {
        guard case .object(let members) = root.kind else { return nil }
        let found = members.filter { $0.key.lowercased() == name.lowercased() }
        if found.count > 1 { throw PolicyError.repeatedKey(name) }
        return found.first?.value
    }

    func value(_ node: Node) throws -> Any {
        switch node.kind {
        case .scalar:
            return try Self.decode(bytes[node.range])
        case .array(let items):
            return try items.map(value)
        case .object(let members):
            var out: [String: Any] = [:]
            for m in members {
                if out[m.key] != nil { throw PolicyError.repeatedKey(m.key) }
                out[m.key] = try value(m.value)
            }
            return out
        }
    }

    static func decode(_ raw: ArraySlice<UInt8>) throws -> Any {
        guard let v = try? JSONSerialization.jsonObject(with: Data(raw), options: [.fragmentsAllowed]) else { throw PolicyError.unreadable }
        return v
    }

    // MARK: Editing

    /// Adds one entry at the end of a top-level list, making the list if there is none.
    mutating func append(to name: String, item: String) throws {
        if let node = try member(name) {
            guard case .array(let items) = node.kind else { throw PolicyError.unexpected(name) }
            try insert(item, into: node, after: items.last)
        } else {
            try insert("\"\(name)\": [\n\t\t\(item),\n\t]", into: root, after: lastMember(root))
        }
    }

    /// Adds `"key": value` to a top-level object, making the object if there is none.
    mutating func set(_ key: String, _ value: String, in name: String) throws {
        if let node = try member(name) {
            guard case .object(let members) = node.kind else { throw PolicyError.unexpected(name) }
            if members.contains(where: { $0.key == key }) { return }
            try insert("\"\(key)\": \(value)", into: node, after: members.last?.value)
        } else {
            try insert("\"\(name)\": {\n\t\t\"\(key)\": \(value),\n\t}", into: root, after: lastMember(root))
        }
    }

    private func lastMember(_ n: Node) -> Node? {
        if case .object(let m) = n.kind { return m.last?.value }
        return nil
    }

    private mutating func insert(_ entry: String, into node: Node, after last: Node?) throws {
        let close = node.range.upperBound - 1
        var space = close
        while space > node.range.lowerBound + 1, Parser.isSpace(bytes[space - 1]) { space -= 1 }
        let outer = indent(at: node.range.lowerBound)
        var out = Array(bytes[..<space])
        if let last, !last.trailingComma { out.insert(UInt8(ascii: ","), at: last.range.upperBound) }
        let inner = last.map { indent(at: $0.range.lowerBound) } ?? outer + "\t"
        out += Array("\n\(inner.count > outer.count ? inner : outer + "\t")\(entry),\n\(outer)".utf8)
        out += bytes[close...]
        self = try PolicyText(bytes: out)
    }

    /// The whitespace that starts the line holding this position.
    private func indent(at i: Int) -> String {
        var start = i
        while start > 0, bytes[start - 1] != 0x0A { start -= 1 }
        var end = start
        while end < i, bytes[end] == 0x20 || bytes[end] == 0x09 { end += 1 }
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }

    private struct Parser {
        let b: [UInt8]
        var i = 0
        var depth = 0

        init(b: [UInt8]) { self.b = b }

        static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

        mutating func document() throws -> Node {
            try skip()
            let n = try node()
            try skip()
            guard i == b.count else { throw PolicyError.unreadable }
            return n
        }

        mutating func skip() throws {
            while i < b.count {
                if Self.isSpace(b[i]) { i += 1; continue }
                guard b[i] == UInt8(ascii: "/") else { return }
                guard i + 1 < b.count else { throw PolicyError.unreadable }
                if b[i + 1] == UInt8(ascii: "/") {
                    while i < b.count, b[i] != 0x0A { i += 1 }
                } else if b[i + 1] == UInt8(ascii: "*") {
                    i += 2
                    while i + 1 < b.count, !(b[i] == UInt8(ascii: "*") && b[i + 1] == UInt8(ascii: "/")) { i += 1 }
                    guard i + 1 < b.count else { throw PolicyError.unreadable }
                    i += 2
                } else { throw PolicyError.unreadable }
            }
        }

        mutating func node() throws -> Node {
            guard i < b.count, depth < 64 else { throw PolicyError.unreadable }
            depth += 1
            defer { depth -= 1 }
            let start = i
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var members: [(key: String, value: Node)] = []
                while true {
                    try skip()
                    if peek("}") { i += 1; return Node(range: start..<i, kind: .object(members)) }
                    if let l = members.last, !l.value.trailingComma { throw PolicyError.unreadable }
                    let ks = i
                    guard peek("\"") else { throw PolicyError.unreadable }
                    try string()
                    guard let key = try PolicyText.decode(b[ks..<i]) as? String else { throw PolicyError.unreadable }
                    try skip()
                    guard peek(":") else { throw PolicyError.unreadable }
                    i += 1
                    try skip()
                    var v = try node()
                    try comma(&v)
                    members.append((key, v))
                }
            case UInt8(ascii: "["):
                i += 1
                var items: [Node] = []
                while true {
                    try skip()
                    if peek("]") { i += 1; return Node(range: start..<i, kind: .array(items)) }
                    if let l = items.last, !l.trailingComma { throw PolicyError.unreadable }
                    var v = try node()
                    try comma(&v)
                    items.append(v)
                }
            case UInt8(ascii: "\""):
                try string()
            default:
                while i < b.count, !Self.isSpace(b[i]), !",]}/:\"[{".utf8.contains(b[i]) { i += 1 }
            }
            guard i > start else { throw PolicyError.unreadable }
            _ = try PolicyText.decode(b[start..<i])
            return Node(range: start..<i, kind: .scalar)
        }

        private func peek(_ c: Unicode.Scalar) -> Bool { i < b.count && b[i] == UInt8(ascii: c) }

        private mutating func comma(_ v: inout Node) throws {
            try skip()
            if peek(",") { v.trailingComma = true; i += 1 }
        }

        private mutating func string() throws {
            i += 1
            while i < b.count, b[i] != UInt8(ascii: "\"") {
                if b[i] == 0x0A { throw PolicyError.unreadable }
                i += b[i] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard i < b.count else { throw PolicyError.unreadable }
            i += 1
        }
    }
}

/// What Porthole would add to a tailnet policy, and what the person should know first.
public struct PolicyChange: Equatable, Sendable {
    public enum Rule: String, CaseIterable, Sendable { case ownDevices, tag }
    public struct Line: Equatable, Sendable {
        public enum Kind: Sendable { case same, added, removed, skipped }
        public let kind: Kind
        public let text: String
    }

    public static let tag = "tag:porthole"

    public let before: String
    public let after: String
    /// A rule that already lets everything reach everything.
    public let wideOpen: Bool

    public var isEmpty: Bool { before == after }

    /// `login` is this Mac's Tailscale user; nil means any member, to their own devices only.
    public init(policy: String, rule: Rule, login: String?, port: UInt16) throws {
        var p = try PolicyText(policy)
        let acls = try p.member("acls"), grants = try p.member("grants")
        guard acls != nil || grants != nil else { throw PolicyError.noRules }
        let oldGrants = try grants.map { try Self.list(p, $0, "grants") } ?? []
        let oldACLs = try acls.map { try Self.list(p, $0, "acls") } ?? []
        wideOpen = Self.isWideOpen(oldGrants + oldACLs)
        let original = try p.value(p.root) as? [String: Any] ?? [:]

        let src: String, dst: String
        switch rule {
        case .ownDevices: (src, dst) = (login ?? "autogroup:member", "autogroup:self")
        case .tag:
            guard let login else { throw PolicyError.unexpected("Tailscale user") }
            (src, dst) = (login, Self.tag)
        }
        let ip = "tcp:\(port)"
        let grant: [String: Any] = ["src": [src], "dst": [dst], "ip": [ip]]
        if rule == .tag {
            try p.set(Self.tag, "[\"autogroup:admin\"]", in: "tagOwners")
        }
        if !oldGrants.contains(where: { NSDictionary(dictionary: $0).isEqual(to: grant) }) {
            try p.append(to: "grants", item: "{\"src\": [\(try Self.quote(src))], \"dst\": [\"\(dst)\"], \"ip\": [\"\(ip)\"]}")
        }

        // Belt and braces: the result must be the old policy plus exactly these entries.
        let now = try p.value(p.root) as? [String: Any] ?? [:]
        for (key, value) in original where !["grants", "tagowners"].contains(key.lowercased()) {
            guard let same = now[key], (same as AnyObject).isEqual(value) else { throw PolicyError.unreadable }
        }
        let newGrants = try p.member("grants").map { try Self.list(p, $0, "grants") } ?? []
        guard newGrants.starts(with: oldGrants, by: { NSDictionary(dictionary: $0).isEqual(to: $1) }),
              newGrants.count - oldGrants.count <= 1,
              Set(now.keys.map { $0.lowercased() }).subtracting(original.keys.map { $0.lowercased() }).isSubset(of: ["grants", "tagowners"])
        else { throw PolicyError.unreadable }
        if let owners = original.first(where: { $0.key.lowercased() == "tagowners" })?.value as? [String: Any] {
            let after = now.first { $0.key.lowercased() == "tagowners" }?.value as? [String: Any] ?? [:]
            for (k, v) in owners { guard let same = after[k], (same as AnyObject).isEqual(v) else { throw PolicyError.unreadable } }
            guard Set(after.keys).subtracting(owners.keys).isSubset(of: [Self.tag]) else { throw PolicyError.unreadable }
        }
        before = policy
        after = p.text
    }

    private static func list(_ p: PolicyText, _ node: PolicyText.Node, _ name: String) throws -> [[String: Any]] {
        guard let l = try p.value(node) as? [[String: Any]] else { throw PolicyError.unexpected(name) }
        return l
    }

    private static func quote(_ s: String) throws -> String {
        let d = try JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: d, as: UTF8.self)
    }

    static func isWideOpen(_ rules: [[String: Any]]) -> Bool {
        rules.contains { raw in
            var r: [String: [String]] = [:]
            for (k, v) in raw { if let l = v as? [String] { r[k.lowercased()] = l } }
            let everyone = !Set(r["src"] ?? r["users"] ?? []).isDisjoint(with: ["*", "autogroup:member", "autogroup:members"])
            let dst = r["dst"] ?? r["ports"] ?? []
            return everyone && (dst.contains("*:*") || (dst.contains("*") && (r["ip"] ?? []).contains("*")))
        }
    }

    /// The changed lines, with two lines around each change.
    public var lines: [Line] {
        let a = before.components(separatedBy: "\n"), b = after.components(separatedBy: "\n")
        let diff = b.difference(from: a)
        var gone = Set<Int>(), new = Set<Int>()
        for c in diff {
            switch c {
            case .remove(let o, _, _): gone.insert(o)
            case .insert(let o, _, _): new.insert(o)
            }
        }
        var all: [Line] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, gone.contains(i) { all.append(Line(kind: .removed, text: a[i])); i += 1 }
            else if j < b.count, new.contains(j) { all.append(Line(kind: .added, text: b[j])); j += 1 }
            else { all.append(Line(kind: .same, text: b[j])); i += 1; j += 1 }
        }
        let changed = all.indices.filter { all[$0].kind != .same }
        var out: [Line] = [], skipping = false
        for k in all.indices {
            if changed.contains(where: { abs($0 - k) <= 2 }) { out.append(all[k]); skipping = false }
            else if !skipping { out.append(Line(kind: .skipped, text: "…")); skipping = true }
        }
        return out
    }
}
