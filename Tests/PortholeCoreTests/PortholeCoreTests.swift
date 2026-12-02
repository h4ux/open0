// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import PortholeCore

final class WireTests: XCTestCase {
    func testRoundTripAcrossArbitraryChunking() throws {
        let frames: [(MessageType, Data)] = [
            (.ping, Data("{\"t\":1}".utf8)),
            (.requestKeyframe, Data()),
            (.videoFrame, Data((0..<70_000).map { UInt8($0 & 0xff) })),
        ]
        var stream = Data()
        for (t, p) in frames { stream.append(Wire.encode(t, p)) }

        for chunkSize in [1, 3, 7, 4096, stream.count] {
            var decoder = FrameDecoder()
            var out: [Frame] = []
            var i = 0
            while i < stream.count {
                let end = min(i + chunkSize, stream.count)
                decoder.append(stream.subdata(in: i..<end))
                while let f = try decoder.next() { out.append(f) }
                i = end
            }
            XCTAssertEqual(out.map(\.type), frames.map(\.0), "chunk \(chunkSize)")
            XCTAssertEqual(out.map(\.payload), frames.map(\.1), "chunk \(chunkSize)")
        }
    }

    func testRejectsOversizedFrame() {
        var decoder = FrameDecoder()
        decoder.append(Data([0x7f, 0xff, 0xff, 0xff, 1]))
        XCTAssertThrowsError(try decoder.next())
    }

    func testSkipsUnknownTypes() throws {
        var decoder = FrameDecoder()
        var d = Data([0, 0, 0, 2, 200, 9])          // unknown type 200
        d.append(Wire.encode(.pong, Data("x".utf8)))
        decoder.append(d)
        XCTAssertEqual(try decoder.next()?.type, .pong)
    }
}

final class VideoTests: XCTestCase {
    func testFormatRoundTrip() throws {
        let f = VideoFormat(codec: .hevc, width: 2880, height: 1864,
                            parameterSets: [Data([1, 2, 3]), Data([4]), Data(repeating: 9, count: 300)])
        XCTAssertEqual(try VideoFormat(decoding: f.encoded()), f)
    }

    func testFrameRoundTrip() throws {
        let f = VideoFrame(ptsMicros: 123_456_789, isKeyframe: true, sample: Data([0, 0, 0, 1, 0x26]))
        let g = try VideoFrame(decoding: f.encoded())
        XCTAssertEqual(g.ptsMicros, f.ptsMicros)
        XCTAssertEqual(g.isKeyframe, true)
        XCTAssertEqual(g.sample, f.sample)
    }
}

final class PairingTests: XCTestCase {
    func testInviteRoundTrip() {
        let invite = PairingInvite(hostName: "Example Studio", port: 7300, token: SessionAuth.randomBytes(),
                                   pairingTailcatAddress: "tcABCdef_123", tailscaleEndpoint: "studio.example.ts.net:7300")
        XCTAssertEqual(PairingInvite(url: invite.url), invite)
        XCTAssertEqual(PairingInvite(string: " \(invite.url.absoluteString)\n"), invite)
    }

    func testInviteRequiresARoute() {
        XCTAssertNil(PairingInvite(string: "porthole://pair?v=1&name=x&port=7300&t=" + String(repeating: "A", count: 22)))
    }

    func testTailscaleLinkNeedsNoToken() {
        let invite = PairingInvite(hostName: "Studio", port: 7300, token: nil,
                                   pairingTailcatAddress: nil, tailscaleEndpoint: "studio:7300")
        let parsed = PairingInvite(url: invite.url)
        XCTAssertEqual(parsed, invite)
        XCTAssertEqual(parsed?.isTailcatPairing, false)
    }

    func testTailcatLinkRequiresToken() {
        XCTAssertNil(PairingInvite(string: "porthole://pair?v=1&name=x&port=7300&tc=tcABC"))
    }

    func testSessionMAC() {
        let secret = SessionAuth.randomBytes(), nonce = SessionAuth.randomBytes()
        let mac = SessionAuth.mac(secret: secret, nonce: nonce)
        XCTAssertTrue(SessionAuth.verify(mac: mac, secret: secret, nonce: nonce))
        XCTAssertFalse(SessionAuth.verify(mac: mac, secret: secret, nonce: SessionAuth.randomBytes()))
        XCTAssertFalse(SessionAuth.verify(mac: mac, secret: SessionAuth.randomBytes(), nonce: nonce))
    }

    func testInputEventCodable() throws {
        let events: [InputEvent] = [.pointerMove(x: 0.5, y: 0.25), .button(.right, down: true, clickCount: 2),
                                    .scroll(dx: 0, dy: -12.5, phase: .changed), .key(hidUsage: 0x04, down: true),
                                    .text("שלום"), .releaseAll]
        for e in events {
            XCTAssertEqual(try JSONDecoder().decode(InputEvent.self, from: JSONEncoder().encode(e)), e)
        }
    }
}

final class MiscTests: XCTestCase {
    func testTailnetRange() {
        XCTAssertTrue(TailscaleInterface.isTailnet(0x6440_0001))   // 100.64.0.1
        XCTAssertTrue(TailscaleInterface.isTailnet(0x647F_FFFF))   // 100.127.255.255
        XCTAssertFalse(TailscaleInterface.isTailnet(0x6480_0000))  // 100.128.0.0
        XCTAssertFalse(TailscaleInterface.isTailnet(0xC0A8_0001))  // 192.168.0.1
    }

    func testKeyMap() {
        XCTAssertEqual(KeyMap.macKeyCode(forHIDUsage: 0x04), 0x00)   // a
        XCTAssertEqual(KeyMap.macKeyCode(forHIDUsage: 0x1D), 0x06)   // z
        XCTAssertEqual(KeyMap.macKeyCode(forHIDUsage: 0x28), 0x24)   // return
        XCTAssertEqual(KeyMap.macKeyCode(forHIDUsage: 0xE3), 0x37)   // left command
        XCTAssertTrue(KeyMap.isModifier(hidUsage: 0xE1))
    }
}
