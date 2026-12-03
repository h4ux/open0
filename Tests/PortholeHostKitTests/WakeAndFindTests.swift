// SPDX-License-Identifier: Apache-2.0
import Carbon.HIToolbox
import XCTest
import PortholeCore
@testable import PortholeHostKit

final class WakeAndFindTests: XCTestCase {
    func testKeepAwakeFollowsPower() {
        XCTAssertFalse(KeepAwake.wanted(.never, onPower: true))
        XCTAssertTrue(KeepAwake.wanted(.onPower, onPower: true))
        XCTAssertFalse(KeepAwake.wanted(.onPower, onPower: false))
        XCTAssertTrue(KeepAwake.wanted(.always, onPower: false))
    }

    func testOldSettingsStillLoad() throws {
        let s = try JSONDecoder().decode(HostSettings.self, from: Data(#"{"port":7300,"keepAwake":"someday"}"#.utf8))
        XCTAssertEqual(s.keepAwake, .never)
    }

    func testKeysTypeUSText() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource], let us = list.first,
              let p = TISGetInputSourceProperty(us, kTISPropertyUnicodeKeyLayoutData) else { throw XCTSkip("no US layout") }
        let keys = KeyStrokes.table(Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data)
        XCTAssertEqual(keys["a"], .init(code: 0, shift: false, option: false))
        XCTAssertEqual(keys["A"], .init(code: 0, shift: true, option: false))
        XCTAssertEqual(keys["1"], .init(code: 18, shift: false, option: false))
        XCTAssertEqual(keys["!"], .init(code: 18, shift: true, option: false))
        XCTAssertEqual(keys[" "]?.code, 49)
        for v in 32..<127 { XCTAssertNotNil(keys[Character(UnicodeScalar(UInt8(v)))], "\(v)") }
    }

    func testOnlyMyOnlineMacsAreNamed() throws {
        func peer(_ n: String, user: Int = 1, os: String = "macOS", online: Bool = true, extra: String = "") -> String {
            #""\#(n)":{"DNSName":"\#(n).example.ts.net.","UserID":\#(user),"OS":"\#(os)","Online":\#(online)\#(extra)}"#
        }
        let peers = [peer("mini"), peer("studio"), peer("theirs", user: 2), peer("phone", os: "iOS"), peer("off", online: false),
                     peer("server", extra: #","Tags":["tag:ci"]"#), peer("shared", extra: #","ShareeNode":true"#), peer("bad name")]
        let json = #"{"BackendState":"Running","Self":{"UserID":1,"DNSName":"me.example.ts.net."},"Peer":{\#(peers.joined(separator: ","))}}"#
        XCTAssertEqual(TailscaleDetector.parseMacs(Data(json.utf8))?.map(\.name), ["mini.example.ts.net", "studio.example.ts.net"])
        XCTAssertNil(TailscaleDetector.parseMacs(Data(#"{"Self":{"UserID":1,"Tags":["tag:x"]},"Peer":{}}"#.utf8)))
    }

    func testOnlyNamesAreAccepted() {
        XCTAssertTrue(TailnetMac.isValidName("studio.example.ts.net"))
        for bad in ["studio", "100.64.0.1", "a.b:22", "a.b/c", "", "-a.b", "a..b", "x@y.z", "a.b\n", String(repeating: "a.", count: 200) + "b"] {
            XCTAssertFalse(TailnetMac.isValidName(bad), bad)
        }
    }

    func testTurnsDoNotOverlap() async {
        let turn = AsyncTurn()
        let box = Box()
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<20 { g.addTask { await turn.take { await box.enter(); try? await Task.sleep(for: .milliseconds(2)); await box.leave() } } }
        }
        let worst = await box.worst
        XCTAssertEqual(worst, 1)
    }

    private actor Box {
        var now = 0, worst = 0
        func enter() { now += 1; worst = max(worst, now) }
        func leave() { now -= 1 }
    }
}
