// SPDX-License-Identifier: Apache-2.0
// What widgets, Siri and Spotlight may know: names and kinds of your Macs and when you used them.
// Never an address, key or secret. Shared with the widgets through an app group, if there is one.

import Foundation

struct ListedMac: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var terminal: Bool
    var last: Date?
    /// Nil = not known yet.
    var symbol: String?
    var icon: String { symbol ?? "desktopcomputer" }
}

enum MacList {
    static let group: String? = {
        let s = Bundle.main.object(forInfoDictionaryKey: "PortholeAppGroup") as? String ?? ""
        return s.hasPrefix("group.") ? s : nil
    }()
    /// Nil group: only this process sees it, so Siri works and widgets just open the app.
    static let store: UserDefaults = {
        guard let g = group, FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil,
              let d = UserDefaults(suiteName: g) else { return .standard }
        return d
    }()
    private static let key = "macs.v1", linkKey = "link.v1"

    static func read() -> [ListedMac] {
        store.data(forKey: key).flatMap { try? JSONDecoder().decode([ListedMac].self, from: $0) } ?? []
    }

    /// True if anything changed.
    static func write(_ macs: [ListedMac]) -> Bool {
        guard macs != read() else { return false }
        if macs.isEmpty { store.removeObject(forKey: key) } else if let d = try? JSONEncoder().encode(macs) { store.set(d, forKey: key) }
        return true
    }

    /// Most recently used first.
    static var recent: [ListedMac] { read().sorted { ($0.last ?? .distantPast, $1.name) > ($1.last ?? .distantPast, $0.name) } }

    /// Only links from this app's own widgets open a Mac, so a web page can't.
    static var secret: String {
        if let s = store.string(forKey: linkKey), s.count >= 32 { return s }
        let s = UUID().uuidString + UUID().uuidString
        store.set(s, forKey: linkKey)
        return s
    }
}

struct OpenLink: Equatable, Sendable {
    var mac: String
    var terminal: Bool

    var url: URL {
        var c = URLComponents()
        c.scheme = "porthole"
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "mac", value: mac), URLQueryItem(name: "view", value: terminal ? "terminal" : "screen"),
                        URLQueryItem(name: "key", value: MacList.secret)]
        return c.url ?? URL(string: "porthole://open")!
    }

    init(mac: String, terminal: Bool) {
        self.mac = mac
        self.terminal = terminal
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "porthole", url.host?.lowercased() == "open", url.absoluteString.count < 1000,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard let mac = value("mac"), !mac.isEmpty, value("key") == MacList.secret else { return nil }
        self.init(mac: mac, terminal: value("view") == "terminal")
    }
}

/// Where an intent or a link hands over to the app, which still asks for Premium and the app lock.
@MainActor
final class OpenRouter: ObservableObject {
    static let shared = OpenRouter()
    @Published var wanted: OpenLink?
}
