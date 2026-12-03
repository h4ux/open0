// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import PortholeCore

final class HostProofTests: XCTestCase {
    private let key = HostProof.newKey()
    private let nonce = SessionAuth.randomBytes(HostProof.nonceLength)

    func testOnlyTheKeyForThatNonceAndMacPasses() throws {
        let pub = try XCTUnwrap(HostProof.publicKey(key))
        let sig = try XCTUnwrap(HostProof.sign(privateKey: key, nonce: nonce, hostID: "mac-1"))
        XCTAssertTrue(HostProof.verify(publicKey: pub, signature: sig, nonce: nonce, hostID: "mac-1"))
        XCTAssertFalse(HostProof.verify(publicKey: pub, signature: sig, nonce: SessionAuth.randomBytes(32), hostID: "mac-1"), "replayed")
        XCTAssertFalse(HostProof.verify(publicKey: pub, signature: sig, nonce: nonce, hostID: "mac-2"), "another Mac's ID")
        let other = try XCTUnwrap(HostProof.publicKey(HostProof.newKey()))
        XCTAssertFalse(HostProof.verify(publicKey: other, signature: sig, nonce: nonce, hostID: "mac-1"), "another key")
        XCTAssertFalse(HostProof.verify(publicKey: Data([1, 2, 3]), signature: sig, nonce: nonce, hostID: "mac-1"))
    }

    func testRefusesToSignOddNoncesOrKeys() {
        XCTAssertNil(HostProof.sign(privateKey: key, nonce: Data(count: 8), hostID: "mac"))
        XCTAssertNil(HostProof.sign(privateKey: Data(count: 5), nonce: nonce, hostID: "mac"))
        XCTAssertNil(HostProof.publicKey(Data(count: 5)))
    }

    func testOlderPeersStillDecode() throws {
        let hello = try JSONDecoder().decode(Hello.self, from: Data(#"{"protocolVersion":1,"deviceName":"Phone"}"#.utf8))
        XCTAssertNil(hello.hostNonce)
        let ok = try JSONDecoder().decode(AuthOK.self, from: Data(#"{"hostID":"m","hostName":"Mac","via":"tailscale","displays":[]}"#.utf8))
        XCTAssertNil(ok.hostKey)
        XCTAssertNil(ok.hostProof)
    }
}
