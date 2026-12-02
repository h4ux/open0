// SPDX-License-Identifier: Apache-2.0
// Optional service behind the official apps: feature flags, anonymous usage
// counts and push. The host name comes from the gitignored Local.xcconfig via
// Info.plist. Builds without one never contact any Porthole service.

import Foundation

public struct Backend: Sendable {
    public let base: URL
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    public static let current = Backend(host: Bundle.main.object(forInfoDictionaryKey: "PortholeBackendHost") as? String)

    /// A bare host name only: always https, no port, path or user info.
    public init?(host: String?) {
        guard let host, host.range(of: "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\\.[a-z]{2,}$",
                                   options: .regularExpression) != nil,
              let url = URL(string: "https://\(host)") else { return nil }
        base = url
    }

    public func call(_ method: String, _ path: String, body: [String: Any]? = nil,
                     bearer: String? = nil) async throws -> (status: Int, data: Data) {
        guard let url = URL(string: base.absoluteString + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = method
        if let body {
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let bearer { r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        // The default value holds no personal data, but there is no reason to send OS build details.
        r.setValue("Porthole", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await Self.session.data(for: r)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    public static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}

/// Flags can only switch a feature off, never loosen access. Unknown or unreachable = on.
public enum FeatureFlags {
    public enum Feature: String, Sendable { case push, usage }
    private static let key = "flags.off"

    public static func isOn(_ f: Feature) -> Bool {
        !(UserDefaults.standard.stringArray(forKey: key) ?? []).contains(f.rawValue)
    }

    public static func refresh(platform: String) async {
        guard let backend = Backend.current,
              let r = try? await backend.call("GET", "/v1/flags?platform=\(platform)&version=\(Backend.appVersion)"),
              r.status == 200, let off = parse(r.data) else { return }
        UserDefaults.standard.set(off, forKey: key)
    }

    static func parse(_ data: Data) -> [String]? {
        struct Reply: Decodable { let off: [String] }
        return try? JSONDecoder().decode(Reply.self, from: data).off
    }
}

/// One anonymous count a day: a random ID, app version, OS major version and device type.
public enum Usage {
    private static let idKey = "usage.id", dayKey = "usage.day", offKey = "usage.off", deleteKey = "usage.delete"

    public static var enabled: Bool { !UserDefaults.standard.bool(forKey: offKey) }

    /// Turning it off also deletes this install's data from the backend.
    public static func setEnabled(_ on: Bool) async {
        let d = UserDefaults.standard
        d.set(!on, forKey: offKey)
        if !on {
            if let id = d.string(forKey: idKey) { d.set(id, forKey: deleteKey) }
            d.removeObject(forKey: idKey)
            d.removeObject(forKey: dayKey)
            await deletePending()
        }
    }

    /// Kept until the backend confirms, so a deletion made offline still happens.
    private static func deletePending() async {
        let d = UserDefaults.standard
        guard let id = d.string(forKey: deleteKey), let backend = Backend.current,
              let r = try? await backend.call("POST", "/v1/usage/delete", body: ["installId": id]), r.status == 204 else { return }
        if d.string(forKey: deleteKey) == id { d.removeObject(forKey: deleteKey) }
    }

    public static func countToday(platform: String, device: String) async {
        await deletePending()
        guard let backend = Backend.current, enabled, FeatureFlags.isOn(.usage) else { return }
        let d = UserDefaults.standard
        let today = Int(Date().timeIntervalSince1970 / 86_400)
        guard d.integer(forKey: dayKey) != today else { return }
        let id = d.string(forKey: idKey) ?? UUID().uuidString
        d.set(id, forKey: idKey)
        let body: [String: Any] = ["installId": id, "platform": platform, "version": Backend.appVersion,
                                   "os": ProcessInfo.processInfo.operatingSystemVersion.majorVersion, "device": device]
        if let r = try? await backend.call("POST", "/v1/usage", body: body), r.status == 204, enabled {
            d.set(today, forKey: dayKey)
        }
    }
}
