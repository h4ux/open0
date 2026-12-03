// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import PortholeHostKit

final class TailscalePolicyTests: XCTestCase {
    let me = "alex@example.com"
    let open = """
    // Our network
    {
    \t"groups": {"group:eng": ["alex@example.com"]}, // keep, please
    \t"grants": [
    \t\t/* everyone, for now */
    \t\t{"src": ["*"], "dst": ["*"], "ip": ["*"]} // last
    \t],
    \t"ssh": [],
    }

    """

    private func change(_ p: String, _ rule: PolicyChange.Rule = .ownDevices, login: String? = "alex@example.com") throws -> PolicyChange {
        try PolicyChange(policy: p, rule: rule, login: login, port: 7300)
    }

    func testAddsOneGrantAndKeepsComments() throws {
        let c = try change(open)
        XCTAssertTrue(c.wideOpen)
        for kept in ["// Our network", "// keep, please", "/* everyone, for now */", "// last"] { XCTAssertTrue(c.after.contains(kept)) }
        XCTAssertTrue(c.after.contains("\"ip\": [\"*\"]}, // last\n\t\t{\"src\": [\"\(me)\"], \"dst\": [\"autogroup:self\"], \"ip\": [\"tcp:7300\"]},\n\t],"), c.after)
        XCTAssertEqual(c.lines.filter { $0.kind == .added }.count, 2)        // the comma, and the rule
        let again = try change(c.after)
        XCTAssertTrue(again.isEmpty)
    }

    func testOldStylePolicyGetsAGrantsList() throws {
        let c = try change(#"{"ACLs": [{"action": "accept", "src": ["group:eng"], "dst": ["tag:db:5432"]}]}"#)
        XCTAssertFalse(c.wideOpen)
        let p = try PolicyText(c.after)
        XCTAssertNotNil(try p.member("grants"))
        XCTAssertNotNil(try p.member("acls"))
        XCTAssertTrue(try change(#"{"acls":[{"action":"accept","users":["*"],"ports":["*:*"]}]}"#).wideOpen)
    }

    func testNeverAddsTheFirstRule() {
        for p in ["{}", "{\"groups\": {}}", "// nothing\n{}"] {
            XCTAssertThrowsError(try change(p)) { XCTAssertEqual($0 as? PolicyError, .noRules) }
        }
        XCTAssertNoThrow(try change("{\"acls\": []}"))        // Deny all: adding is safe.
    }

    func testTag() throws {
        let c = try change("{\"grants\": [], \"tagOwners\": {\"tag:web\": [\"group:eng\"]}}", .tag)
        let p = try PolicyText(c.after)
        let owners = try p.value(try p.member("tagowners")!) as? [String: [String]]
        XCTAssertEqual(owners, ["tag:web": ["group:eng"], "tag:porthole": ["autogroup:admin"]])
        XCTAssertTrue(c.after.contains("\"dst\": [\"tag:porthole\"]"))
        XCTAssertTrue(try change(c.after, .tag).isEmpty)
        XCTAssertThrowsError(try change("{\"grants\": []}", .tag, login: nil))
    }

    func testWithoutALoginOnlyOwnDevices() throws {
        XCTAssertTrue(try change("{\"grants\":[]}", login: nil).after.contains("\"src\": [\"autogroup:member\"], \"dst\": [\"autogroup:self\"]"))
    }

    func testRefusesWhatItCannotRead() {
        for p in ["", "[]", "{\"grants\": [}", "{\"grants\": [] \"x\": 1}", "{\"grants\": {}}", "{\"grants\": []} x", "{\"grants\": [], \"Grants\": []}",
                  "{\"grants\": [], /* open", "{\"grants\": [\"x\"]}", "{\"a\": \"line\nbreak\", \"grants\": []}", "{\"grants\": [,]}",
                  String(repeating: "[", count: 5000)] {
            XCTAssertThrowsError(try change(p), p)
        }
    }

    func testStringsThatLookLikeSyntax() throws {
        let c = try change(#"{"hosts": {"a": "// ] } , \" /*"}, "grants": [ ] /* ] */ }"#)
        XCTAssertTrue(c.after.contains(#""// ] } , \" /*""#))
        XCTAssertNoThrow(try PolicyText(c.after))
        let quoted = try change("{\"grants\": []}", login: "a\"]},{\"src\":[\"*\"@x")
        XCTAssertEqual((try PolicyText(quoted.after).value(try PolicyText(quoted.after).member("grants")!) as? [Any])?.count, 1)
    }

    // MARK: API

    final class Server: @unchecked Sendable {
        var policy = "{\"grants\": []}", version = "\"1\"", managed = false, devices: String? = "studio.example.ts.net"
        var validation = "{}", status: Int?, log: [String] = []
        func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = r.url!.path
            log.append("\(r.httpMethod!) \(path)")
            XCTAssertEqual(r.url!.host, "api.tailscale.com")
            XCTAssertEqual(r.url!.scheme, "https")
            XCTAssertNil(r.url!.query)
            func reply(_ code: Int, _ body: String, _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
                (Data(body.utf8), HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: headers)!)
            }
            if let status { return reply(status, "{\"message\":\"no\"}") }
            switch (r.httpMethod!, path) {
            case ("POST", "/api/v2/oauth/token"): return reply(200, "{\"access_token\":\"short-token-short-token\"}")
            case ("GET", "/api/v2/tailnet/-/settings"): return reply(200, "{\"aclsExternallyManagedOn\":\(managed)}")
            case ("GET", "/api/v2/tailnet/-/devices"):
                return devices.map { reply(200, "{\"devices\":[{\"name\":\"\($0)\"}]}") } ?? reply(403, "{}")
            case ("GET", "/api/v2/tailnet/-/acl"): return reply(200, policy, ["ETag": version])
            case ("POST", "/api/v2/tailnet/-/acl/validate"): return reply(200, validation)
            case ("POST", "/api/v2/tailnet/-/acl"):
                guard r.value(forHTTPHeaderField: "If-Match") == version else { return reply(412, "{}") }
                policy = String(decoding: r.httpBody!, as: UTF8.self)
                version = "\"2\""
                return reply(200, policy, ["ETag": version])
            default: return reply(404, "{}")
            }
        }
    }

    let mac = TailscaleStatus(installed: true, running: true, dnsName: "studio.example.ts.net")
    private func api(_ s: Server, key: String = "a-plain-access-token") async throws -> TailscaleAPI { try await TailscaleAPI(key: key) { try await s.send($0) } }

    func testReadChangeSaveAndUndo() async throws {
        let s = Server(), a = try await api(s)
        let p = try await a.policy(thisMac: mac)
        XCTAssertTrue(p.networkChecked)
        let c = try change(p.text)
        try await a.validate(c.after)
        XCTAssertEqual(s.policy, p.text)                        // Nothing saved yet.
        let v = try await a.save(c.after, replacing: p.version)
        XCTAssertEqual(s.policy, c.after)
        _ = try await a.save(c.before, replacing: v!)
        XCTAssertEqual(s.policy, p.text)
    }

    func testNeverOverwritesSomeoneElse() async throws {
        let s = Server(), a = try await api(s)
        let p = try await a.policy(thisMac: mac)
        s.version = "\"other\""
        await expect(.changed) { _ = try await a.save("{}", replacing: p.version) }
        XCTAssertEqual(s.policy, p.text)
    }

    func testRefusals() async throws {
        let s = Server(), a = try await api(s)
        s.managed = true
        await expect(.managedElsewhere(nil)) { _ = try await a.policy(thisMac: self.mac) }
        s.managed = false; s.devices = "elsewhere.example.ts.net"
        await expect(.wrongNetwork) { _ = try await a.policy(thisMac: self.mac) }
        s.devices = nil
        let p = try await a.policy(thisMac: mac)
        XCTAssertFalse(p.networkChecked)
        s.validation = "{\"message\":\"test(s) failed\",\"data\":[{\"errors\":[\"denied\"]}]}"
        await expect(.rejected("test(s) failed. denied")) { try await a.validate("{}") }
        s.version = ""
        await expect(.noVersion) { _ = try await a.policy(thisMac: self.mac) }
        for (code, e) in [(401, TailscaleAPIError.badKey), (403, .notAllowed)] { s.status = code; await expect(e) { try await a.validate("{}") } }
        s.status = 503
        await expect(.unsure) { _ = try await a.save("{}", replacing: "\"1\"") }
    }

    func testClientSecretBecomesAShortToken() async throws {
        let s = Server()
        _ = try await api(s, key: ["tskey", "client", "abc", "secretsecret"].joined(separator: "-"))
        XCTAssertEqual(s.log, ["POST /api/v2/oauth/token"])
        for bad in ["", "short", "has space in the middle of it", "line\nbreakbreakbreakbreak"] {
            await expect(.badKey) { _ = try await self.api(s, key: bad) }
        }
    }

    private func expect(_ e: TailscaleAPIError, _ work: () async throws -> Void, line: UInt = #line) async {
        do { try await work(); XCTFail("No error", line: line) } catch { XCTAssertEqual(error as? TailscaleAPIError, e, line: line) }
    }
}
