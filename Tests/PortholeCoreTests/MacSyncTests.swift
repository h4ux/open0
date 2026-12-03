// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import PortholeCore

final class MacSyncTests: XCTestCase {
    private func mac(_ id: String = "a", _ name: String = "Studio", at t: Double = 100, endpoint: String? = "studio.example.ts.net:7300",
                     tailcat: Bool = false, deleted: Bool = false) -> SyncedMac {
        SyncedMac(id: id, name: name, tailscaleEndpoint: endpoint, port: 7300, tailcat: tailcat,
                  changed: Date(timeIntervalSinceReferenceDate: t), deleted: deleted)
    }
    private func local(_ m: SyncedMac, paired: Bool = false, fromSync: Bool = false) -> MacSync.Local {
        .init(mac: m, paired: paired, fromSync: fromSync)
    }

    func testBothWays() {
        let r = MacSync.merge(local: [local(mac("a"))], remote: [mac("b")])
        XCTAssertEqual(r.upload.map(\.id), ["a"])
        XCTAssertEqual(r.add.map(\.id), ["b"])
    }

    func testNothingToDoIsStable() {
        XCTAssertEqual(MacSync.merge(local: [local(mac())], remote: [mac()]), .init())
    }

    /// Signing out of iCloud, or a failed sync, must not empty the list.
    func testMissingNeverRemoves() {
        XCTAssertEqual(MacSync.merge(local: [local(mac(), fromSync: true)], remote: []).remove, [])
    }

    func testForgetReachesOtherDevicesButKeepsTheirPairings() {
        let gone = mac(at: 200, deleted: true)
        XCTAssertEqual(MacSync.merge(local: [local(mac())], remote: [gone]).remove, ["a"])
        XCTAssertEqual(MacSync.merge(local: [local(mac(), paired: true)], remote: [gone]), .init())
        XCTAssertEqual(MacSync.merge(local: [], remote: [gone]), .init())
    }

    func testAddingAgainAfterForgetting() {
        let r = MacSync.merge(local: [local(mac(at: 300))], remote: [mac(at: 200, deleted: true)])
        XCTAssertEqual(r.upload.map(\.deleted), [false])
        XCTAssertEqual(r.remove, [])
    }

    func testNewerNameWins() {
        XCTAssertEqual(MacSync.merge(local: [local(mac())], remote: [mac("a", "Office", at: 200)]).update.first?.name, "Office")
        let up = MacSync.merge(local: [local(mac("a", "Office", at: 200))], remote: [mac()])
        XCTAssertEqual(up.upload.first?.name, "Office")
        XCTAssertEqual(up.update, [])
    }

    func testAnAddressAddedHereNeverChanges() {
        let moved = mac(at: 200, endpoint: "other.example.ts.net:7300")
        XCTAssertEqual(MacSync.merge(local: [local(mac())], remote: [moved]).update.first?.tailscaleEndpoint, "studio.example.ts.net:7300")
        XCTAssertEqual(MacSync.merge(local: [local(mac(), fromSync: true)], remote: [moved]).update.first?.tailscaleEndpoint, "other.example.ts.net:7300")
    }

    func testMergesRoutesAndSettles() {
        let here = mac(endpoint: nil, tailcat: true), there = mac(at: 100)
        let r = MacSync.merge(local: [local(here, paired: true)], remote: [there])
        XCTAssertEqual(r.upload.first?.tailcat, true)
        XCTAssertEqual(r.upload.first?.tailscaleEndpoint, there.tailscaleEndpoint)
        XCTAssertEqual(MacSync.merge(local: [local(r.update[0], paired: true)], remote: r.upload), .init())
    }

    func testOwnMacAndNewerFormatAreLeftAlone() {
        let own = ["studio.example.ts.net:7300", "100.101.102.103:7300"]
        for e in ["studio.example.ts.net:7300", "Studio.example.ts.net.:7300", "studio:7300", "100.101.102.103:7300"] { XCTAssertTrue(MacSync.isOwn(e, own: own), e) }
        for e in ["studio.example.net:7300", "studio.example.com:7300", "100:7300", "203.0.113.5:7300", ":7300", ""] { XCTAssertFalse(MacSync.isOwn(e, own: own), e) }
        XCTAssertFalse(MacSync.isOwn(nil, own: own))
        XCTAssertFalse(MacSync.isOwn("studio:7300", own: []))
        XCTAssertEqual(MacSync.merge(local: [local(mac())], remote: [], unreadable: ["a"]), .init())
    }

    func testRefusesBadEntries() {
        for bad in [mac(""), mac("a", ""), mac(endpoint: "nope"), mac(endpoint: ":7300"), mac(endpoint: "a b:7300"), mac(endpoint: "a:99999")] {
            XCTAssertEqual(MacSync.merge(local: [], remote: [bad]), .init())
        }
    }

    func testCarriesNoSecrets() throws {
        let keys = try JSONSerialization.jsonObject(with: JSONEncoder().encode(mac())) as? [String: Any]
        XCTAssertEqual(Set(keys?.keys.map { $0 } ?? []), ["id", "name", "tailscaleEndpoint", "port", "tailcat", "changed", "deleted"])
    }
}
