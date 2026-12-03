// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import XCTest
@testable import Porthole

/// The real Keychain. Needs a simulator with Face ID enrolled; skipped otherwise.
@MainActor
final class UnlockTests: XCTestCase {
    private let id = "test-mac"

    override func setUp() async throws {
        UnlockStore.remove(id)
        guard UnlockStore.available else { throw XCTSkip("no biometrics") }
    }
    override func tearDown() async throws { UnlockStore.remove(id) }

    func testSaveIsPendingAndProtected() throws {
        try UnlockStore.save("secret", for: id)
        XCTAssertTrue(UnlockStore.isSaved(id))
        XCTAssertFalse(UnlockStore.isPaused(id))
        let key = try XCTUnwrap(UnlockStore.pendingKey(id))
        UnlockStore.keyDelivered(id, id: "another")
        XCTAssertNotNil(UnlockStore.pendingKey(id))
        UnlockStore.keyDelivered(id, id: key.id)
        XCTAssertNil(UnlockStore.pendingKey(id))
        // Not readable without asking.
        let c = LAContextNoUI.make()
        var out: CFTypeRef?
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.porthole.unlock", kSecAttrAccount: id,
                                  kSecReturnData: true, kSecUseAuthenticationContext: c]
        #if !targetEnvironment(simulator)     // the simulator's Keychain doesn't enforce it
        XCTAssertNotEqual(SecItemCopyMatching(q as CFDictionary, &out), errSecSuccess)
        #endif
        UnlockStore.pause(id)
        XCTAssertTrue(UnlockStore.isPaused(id))
        UnlockStore.remove(id)
        XCTAssertFalse(UnlockStore.isSaved(id))
        XCTAssertNil(UnlockStore.pendingKey(id))
    }

    func testRefusesUnusablePasswords() {
        for bad in ["", "a\nb", String(repeating: "x", count: 300)] { XCTAssertThrowsError(try UnlockStore.save(bad, for: id)) }
        XCTAssertFalse(UnlockStore.isSaved(id))
    }

    /// Run with a Face ID match posted to the simulator.
    func testSealsForTheMac() async throws {
        guard ProcessInfo.processInfo.environment["PORTHOLE_FACE"] == "1" else { throw XCTSkip("needs a Face ID match") }
        try UnlockStore.save("secret", for: id)
        let key = try XCTUnwrap(UnlockStore.pendingKey(id)), nonce = SessionAuth.randomBytes(32)
        let r = try await UnlockStore.sealed(for: id, name: "Studio", nonce: nonce)
        XCTAssertEqual(UnlockSeal.open(r.sealed, key: key, nonce: nonce, hostID: id), "secret")
    }
}

import LocalAuthentication
private enum LAContextNoUI {
    static func make() -> LAContext { let c = LAContext(); c.interactionNotAllowed = true; return c }
}
