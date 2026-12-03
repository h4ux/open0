// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import XCTest
@testable import Porthole

@MainActor
final class HostPinTests: XCTestCase {
    private let key = HostProof.newKey()
    private let nonce = SessionAuth.randomBytes(HostProof.nonceLength)

    private func answer(hostID: String = "mac", signingFor signedID: String? = nil, nonce signedNonce: Data? = nil) -> AuthOK {
        var ok = AuthOK(hostID: hostID, hostName: "Mac", via: .tailscale, peerDescription: nil, displays: [])
        ok.hostKey = HostProof.publicKey(key)
        ok.hostProof = HostProof.sign(privateKey: key, nonce: signedNonce ?? nonce, hostID: signedID ?? hostID)
        return ok
    }

    func testAMacThatSignsOurNonceIsProven() {
        XCTAssertEqual(Connector.provenKey(answer(), nonce: nonce), HostProof.publicKey(key))
    }

    func testReplaysAndBorrowedProofsAreNot() {
        XCTAssertNil(Connector.provenKey(answer(nonce: SessionAuth.randomBytes(32)), nonce: nonce), "an old answer")
        XCTAssertNil(Connector.provenKey(answer(hostID: "mac", signingFor: "other"), nonce: nonce), "another Mac's ID")
        var unsigned = answer()
        unsigned.hostProof = nil
        XCTAssertNil(Connector.provenKey(unsigned, nonce: nonce), "an older Mac, or one that won't prove it")
    }

    func testAPinnedKeyIsKeptAndAChangedOneRefused() throws {
        let hosts = HostsModel()
        var mac = PairedHost(id: "pin-test-\(UUID().uuidString)", name: "Mac", deviceID: nil, deviceSecret: nil,
                             routes: HostRoutes(tailcatAddress: nil, tailscaleEndpoint: "studio.example.ts.net:7300"), port: 7300, pairedAt: Date())
        defer { hosts.remove(mac) }
        try hosts.upsert(mac)
        let first = try XCTUnwrap(HostProof.publicKey(key))
        hosts.markConnected(mac, hostKey: first)
        hosts.markConnected(mac, hostKey: HostProof.publicKey(HostProof.newKey()))     // never replaced
        XCTAssertEqual(hosts.hosts.first { $0.id == mac.id }?.hostKey, first)

        mac.hostKey = HostProof.publicKey(HostProof.newKey())
        XCTAssertThrowsError(try hosts.upsert(mac), "re-adding it with another key")
    }
}

@MainActor
final class DuplicateMacTests: XCTestCase {
    private func mac(_ id: String, _ endpoint: String?, used: TimeInterval) -> PairedHost {
        var h = PairedHost(id: id, name: "Studio", deviceID: nil, deviceSecret: nil,
                           routes: HostRoutes(tailcatAddress: nil, tailscaleEndpoint: endpoint), port: 7300,
                           pairedAt: Date(timeIntervalSinceReferenceDate: 0))
        h.lastConnected = Date(timeIntervalSinceReferenceDate: used)
        return h
    }

    func testTheEntryUsedLastStays() {
        let old = mac("old", "Studio.example.ts.net.:7300", used: 10)
        let new = mac("new", "studio.example.ts.net:7300", used: 20)
        let other = mac("other", "den.example.ts.net:7300", used: 5)
        XCTAssertEqual(HostsModel.staleDuplicates([old, new, other]).map(\.id), ["old"])
        XCTAssertTrue(HostsModel.staleDuplicates([other, mac("tc", nil, used: 1), mac("tc2", nil, used: 2)]).isEmpty)
    }

    func testAddingAgainReplacesTheOldEntry() throws {
        let hosts = HostsModel()
        let a = mac("dup-a-\(UUID().uuidString)", "studio.example.ts.net:7300", used: 10)
        let b = mac("dup-b-\(UUID().uuidString)", "studio.example.ts.net:7300", used: 20)
        defer { hosts.remove(a); hosts.remove(b) }
        try hosts.upsert(a)
        try hosts.upsert(b)
        XCTAssertEqual(hosts.hosts.filter { HostsModel.sameAddress($0.routes.tailscaleEndpoint, a.routes.tailscaleEndpoint) }.map(\.id), [b.id])
    }
}
