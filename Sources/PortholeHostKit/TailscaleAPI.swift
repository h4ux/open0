// SPDX-License-Identifier: Apache-2.0
// Tailscale's own API, used only from Settings › Access › Tailscale › Advanced, with a key the
// person pastes. The key and the policy stay in memory and go only to api.tailscale.com.

import Foundation

public enum TailscaleAPIError: Error, Equatable, LocalizedError {
    case badKey, notAllowed, changed, wrongNetwork, managedElsewhere(String?), rejected(String), unsure, noVersion

    public var errorDescription: String? {
        switch self {
        case .badKey: return "Tailscale didn't accept this key. It may be mistyped, expired or revoked."
        case .notAllowed: return "This key can't do that. It needs the Policy File permission, from an admin of this tailnet."
        case .changed: return "The policy changed on Tailscale in the meantime. Nothing was saved. Show the changes again."
        case .wrongNetwork: return "This key is for a different tailnet than the one this Mac is on. Nothing was changed."
        case .managedElsewhere(let link): return "Your policy is managed somewhere else\(link.map { " (\($0))" } ?? ""), so Porthole won't change it here."
        case .rejected(let why): return "Tailscale refused: \(why)"
        case .unsure: return "Tailscale didn't answer, so the change may or may not have been saved. Check Access Controls before trying again."
        case .noVersion: return "Tailscale didn't say which version of the policy this is, so Porthole can't change it safely."
        }
    }
}

public struct TailscaleAPI: Sendable {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public struct Policy: Equatable, Sendable {
        public let text: String
        public let version: String
        /// False = the key can't list devices, so we couldn't check it is this Mac's tailnet.
        public let networkChecked: Bool
    }

    static let base = URL(string: "https://api.tailscale.com/api/v2/")!
    private let token: String
    private let send: Send

    /// Takes an API access token, or an OAuth client secret (which it trades for a short token).
    public init(key: String, send: Send? = nil) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...512).contains(key.utf8.count), key.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { throw TailscaleAPIError.badKey }
        let send = send ?? Self.network
        self.send = send
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[1] == "client" else { token = key; return }
        var r = URLRequest(url: Self.base.appending(path: "oauth/token"))
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        func form(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        r.httpBody = Data("client_id=\(form(String(parts[2])))&client_secret=\(form(key))&grant_type=client_credentials".utf8)
        let (data, response) = try await send(r)
        struct Token: Decodable { let access_token: String }
        guard response.statusCode == 200, let t = try? JSONDecoder().decode(Token.self, from: data) else { throw TailscaleAPIError.badKey }
        token = t.access_token
    }

    /// Reads the policy, after checking it can be changed here and belongs to this Mac's tailnet.
    public func policy(thisMac: TailscaleStatus) async throws -> Policy {
        struct Settings: Decodable { let aclsExternallyManagedOn: Bool?; let aclsExternalLink: String? }
        let (s, _) = try await call("GET", "tailnet/-/settings")
        guard let settings = try? JSONDecoder().decode(Settings.self, from: s) else { throw TailscaleAPIError.rejected("unexpected settings") }
        if settings.aclsExternallyManagedOn == true {
            let link = settings.aclsExternalLink.flatMap { $0.isEmpty ? nil : Self.clean($0) }
            throw TailscaleAPIError.managedElsewhere(link)
        }
        let checked = try await isThisNetwork(thisMac)
        let (data, response) = try await call("GET", "tailnet/-/acl", accept: "application/hujson")
        guard let version = response.value(forHTTPHeaderField: "ETag"), !version.isEmpty else { throw TailscaleAPIError.noVersion }
        guard let text = String(data: data, encoding: .utf8) else { throw PolicyError.unreadable }
        return Policy(text: text, version: version, networkChecked: checked)
    }

    /// Tailscale checks the policy and runs its tests. Saves nothing.
    public func validate(_ text: String) async throws {
        let (data, _) = try await call("POST", "tailnet/-/acl/validate", body: text)
        if let why = Self.message(data) { throw TailscaleAPIError.rejected(why) }
    }

    /// Saves only if the policy is still the version that was read. Returns the new version.
    public func save(_ text: String, replacing version: String) async throws -> String? {
        do {
            let (_, response) = try await call("POST", "tailnet/-/acl", body: text, version: version)
            return response.value(forHTTPHeaderField: "ETag")
        } catch let e as TailscaleAPIError { throw e } catch { throw TailscaleAPIError.unsure }
    }

    private func isThisNetwork(_ mac: TailscaleStatus) async throws -> Bool {
        guard mac.dnsName != nil || mac.ipv4 != nil else { return false }
        struct Devices: Decodable { struct D: Decodable { let name: String?; let addresses: [String]? }; let devices: [D] }
        let data: Data
        do { data = try await call("GET", "tailnet/-/devices").0 } catch TailscaleAPIError.notAllowed { return false }
        guard let list = try? JSONDecoder().decode(Devices.self, from: data) else { return false }
        // Names are unique to a tailnet; addresses usually are.
        let here = list.devices.contains { d in
            if let dns = mac.dnsName { return d.name?.lowercased() == dns.lowercased() }
            return d.addresses?.contains(mac.ipv4 ?? "") == true
        }
        guard here else { throw TailscaleAPIError.wrongNetwork }
        return true
    }

    private func call(_ method: String, _ path: String, accept: String = "application/json", body: String? = nil,
                      version: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: Self.base.appending(path: path))
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            r.httpBody = Data(body.utf8)
            r.setValue("application/hujson", forHTTPHeaderField: "Content-Type")
        }
        if let version { r.setValue(version, forHTTPHeaderField: "If-Match") }
        let (data, response) = try await send(r)
        switch response.statusCode {
        case 200..<300: return (data, response)
        case 401: throw TailscaleAPIError.badKey
        case 403: throw TailscaleAPIError.notAllowed
        case 412: throw TailscaleAPIError.changed
        case 500...: throw version == nil ? TailscaleAPIError.rejected("error \(response.statusCode)") : TailscaleAPIError.unsure
        default: throw TailscaleAPIError.rejected(Self.message(data) ?? "error \(response.statusCode)")
        }
    }

    private static func message(_ data: Data) -> String? {
        struct E: Decodable { struct D: Decodable { let errors: [String]? }; let message: String?; let data: [D]? }
        guard let e = try? JSONDecoder().decode(E.self, from: data) else { return nil }
        let all = ([e.message] + (e.data ?? []).flatMap { $0.errors ?? [] }).compactMap { $0 }.filter { !$0.isEmpty }
        return all.isEmpty ? nil : clean(all.joined(separator: ". "))
    }

    private static func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(300))
    }

    // MARK: Network

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                        newRequest: URLRequest) async -> URLRequest? { nil }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpCookieStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static let network: Send = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 8 << 20 else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
