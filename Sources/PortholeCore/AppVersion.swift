// SPDX-License-Identifier: Apache-2.0
// Versions of Porthole and its releases on GitHub.

import Foundation

public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    /// "0.2.1" or "v0.2.1"; nil for anything else.
    public init?(_ text: String) {
        let t = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let p = t.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(p.count) else { return nil }
        var out: [Int] = []
        for s in p {
            guard !s.isEmpty, s.count < 10, s.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(s) else { return nil }
            out.append(n)
        }
        parts = out
    }
    private func at(_ i: Int) -> Int { i < parts.count ? parts[i] : 0 }
    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<4 where a.at(i) != b.at(i) { return a.at(i) < b.at(i) }
        return false
    }
    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
    public var description: String { parts.map(String.init).joined(separator: ".") }
}

public struct GitHubRelease: Decodable, Sendable {
    public struct Asset: Decodable, Sendable {
        public var name: String
        public var browser_download_url: String
    }
    public var tag_name: String
    public var draft: Bool
    public var assets: [Asset]

    public static let repository = "h4ux/open0"
    /// Where a release may live. The repo is moving to the open0dev organization; GitHub then
    /// redirects `repository`, and the releases it lists link to the new owner.
    public static let repositories = [repository, "open0dev/open0"]
    public static let list = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=20")!
    public static let page = URL(string: "https://github.com/\(repository)/releases")!

    /// The newest release with a Mac app, and where to get it.
    public static func newest(in releases: [GitHubRelease]) -> (version: AppVersion, download: URL)? {
        releases.compactMap { r -> (version: AppVersion, download: URL)? in
            guard !r.draft, let v = AppVersion(r.tag_name) else { return nil }
            let expected = repositories.map { "https://github.com/\($0)/releases/download/\(r.tag_name)/Open0-\(v)-mac.zip" }
            guard let found = r.assets.first(where: { expected.contains($0.browser_download_url) }),
                  let u = URL(string: found.browser_download_url) else { return nil }
            return (version: v, download: u)
        }.max { $0.version < $1.version }
    }
}
