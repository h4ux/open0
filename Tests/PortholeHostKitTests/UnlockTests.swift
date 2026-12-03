// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import PortholeCore
@testable import PortholeHostKit

final class UnlockTests: XCTestCase {
    private let key = UnlockKey(), nonce = SessionAuth.randomBytes(32)

    func testOnlyThatMacAndSessionCanRead() throws {
        let sealed = try UnlockSeal.seal("pä55 word", key: key, nonce: nonce, hostID: "mac")
        XCTAssertEqual(UnlockSeal.open(sealed, key: key, nonce: nonce, hostID: "mac"), "pä55 word")
        XCTAssertNil(UnlockSeal.open(sealed, key: UnlockKey(id: key.id), nonce: nonce, hostID: "mac"))
        XCTAssertNil(UnlockSeal.open(sealed, key: UnlockKey(key: key.key), nonce: nonce, hostID: "mac"))
        XCTAssertNil(UnlockSeal.open(sealed, key: key, nonce: SessionAuth.randomBytes(32), hostID: "mac"))
        XCTAssertNil(UnlockSeal.open(sealed, key: key, nonce: nonce, hostID: "other"))
        for bad in [Data(), sealed.dropLast(), sealed + [0]] { XCTAssertNil(UnlockSeal.open(Data(bad), key: key, nonce: nonce, hostID: "mac")) }
    }

    func testLengthIsHidden() throws {
        let sizes = try ["a", String(repeating: "x", count: 256)].map { try UnlockSeal.seal($0, key: key, nonce: nonce, hostID: "m").count }
        XCTAssertEqual(sizes[0], sizes[1])
    }

    /// No Return, escape or other control key can be smuggled in.
    func testOnlyOneLineOfText() {
        for bad in ["", "a\nb", "a\r", "\u{1b}", "\t", "a\u{7f}", "a\u{2028}", String(repeating: "x", count: 257)] {
            XCTAssertFalse(UnlockSeal.isUsable(bad))
            XCTAssertThrowsError(try UnlockSeal.seal(bad, key: key, nonce: nonce, hostID: "m"))
        }
    }

    func testTypingStopsWhenTheLockScreenGoes() {
        var typed: [Int] = []
        XCTAssertFalse(Unlocker.type(0..<10, isLocked: { typed.count < 3 }, press: { typed.append($0) }))
        XCTAssertEqual(typed, [0, 1, 2])
        typed = []
        XCTAssertFalse(Unlocker.type(0..<10, isLocked: { false }, press: { typed.append($0) }))
        XCTAssertEqual(typed, [])
        XCTAssertTrue(Unlocker.type(0..<2, isLocked: { true }, press: { typed.append($0) }))
    }

    func testStoringKeys() throws {
        var list = try XCTUnwrap(StoredUnlockKey.adding(key, name: "iPhone", deviceID: "d", to: []))
        XCTAssertEqual(StoredUnlockKey.adding(key, name: "iPhone", deviceID: "d", to: list), list)
        XCTAssertNil(StoredUnlockKey.adding(UnlockKey(id: key.id), name: "x", deviceID: "d", to: list))      // another key
        XCTAssertNil(StoredUnlockKey.adding(key, name: "x", deviceID: "other", to: list))                   // another device
        XCTAssertNil(StoredUnlockKey.adding(UnlockKey(id: "x"), name: "x", deviceID: nil, to: []))
        XCTAssertNil(StoredUnlockKey.adding(UnlockKey(key: Data(count: 3)), name: "x", deviceID: nil, to: []))
        for _ in 0..<60 { list = try XCTUnwrap(StoredUnlockKey.adding(UnlockKey(), name: "n", deviceID: nil, to: list)) }
        XCTAssertEqual(list.count, StoredUnlockKey.limit)
    }

    func testOldStateAndNewResultsLoad() throws {
        XCTAssertEqual(try JSONDecoder().decode(HostState.self, from: Data("{}".utf8)).unlockKeys, [])
        XCTAssertEqual(try JSONDecoder().decode(UnlockResult.self, from: Data(#"{"outcome":"later"}"#.utf8)).outcome, .refused)
    }
}
