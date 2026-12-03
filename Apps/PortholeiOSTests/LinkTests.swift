// SPDX-License-Identifier: Apache-2.0

import Combine
import XCTest
@testable import Porthole

@MainActor
final class LinkTests: XCTestCase {
    private var saved: [ListedMac] = []
    override func setUp() async throws { saved = MacList.read() }
    override func tearDown() async throws { _ = MacList.write(saved); OpenRouter.shared.wanted = nil }

    func testLinksNeedTheKey() {
        let l = OpenLink(mac: "ab c&d=é", terminal: true)
        XCTAssertEqual(OpenLink(url: l.url), l)
        XCTAssertNil(OpenLink(url: URL(string: "porthole://open?mac=x&view=screen")!))
        XCTAssertNil(OpenLink(url: URL(string: "porthole://open?mac=x&view=screen&key=guess")!))
        XCTAssertNil(OpenLink(url: URL(string: "https://open?mac=x&key=\(MacList.secret)")!))
        XCTAssertNil(OpenLink(url: URL(string: "porthole://open?mac=&key=\(MacList.secret)")!))
        XCTAssertNil(OpenLink(url: URL(string: "porthole://pair?mac=x&key=\(MacList.secret)")!))
    }

    func testListHoldsNamesOnly() throws {
        let m = ListedMac(id: "1", name: "Studio", terminal: true, last: Date(timeIntervalSince1970: 5))
        _ = MacList.write([])
        XCTAssertTrue(MacList.write([m, ListedMac(id: "2", name: "Book", terminal: false)]))
        XCTAssertFalse(MacList.write(MacList.read()))
        XCTAssertEqual(MacList.recent.map(\.id), ["1", "2"])
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["id", "last", "name", "terminal"])
    }

    func testIntentsAskTheApp() async throws {
        _ = MacList.write([ListedMac(id: "1", name: "Studio", terminal: true)])
        let found = try await MacQuery().entities(matching: "stud")
        let mac = try XCTUnwrap(found.first)
        let missing = try await MacQuery().entities(for: ["nope"])
        XCTAssertTrue(missing.isEmpty)
        let i = OpenTerminalIntent()
        i.target = mac
        // The app's home screen may take it at once, so watch instead of reading afterwards.
        var asked: [OpenLink] = []
        let watch = OpenRouter.shared.$wanted.sink { if let w = $0 { asked.append(w) } }
        _ = try await i.perform()
        watch.cancel()
        XCTAssertEqual(asked, [OpenLink(mac: "1", terminal: true)])
    }
}
