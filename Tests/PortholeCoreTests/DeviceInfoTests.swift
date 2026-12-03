// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import PortholeCore

final class DeviceInfoTests: XCTestCase {
    func testModelCodes() {
        let codes: [(String, DeviceInfo.Kind)] = [
            ("Mac16,12", .macbook), ("MacBookPro18,3", .macbook), ("Mac16,10", .macmini), ("Macmini9,1", .macmini), ("Mac14,13", .macstudio),
            ("Mac14,8", .macpro), ("iMac21,1", .imac), ("Mac16,3", .imac), ("iPhone17,1", .iphone), ("iPad16,3", .ipad),
            ("iPhone99,9", .iphone), ("Mac99,99", .mac), ("", .mac), ("VirtualMac2,1", .mac)]
        for (code, kind) in codes { XCTAssertEqual(DeviceInfo.describe(code: code).kind, kind, code) }
        XCTAssertEqual(DeviceInfo.describe(code: "Mac16,12").model, "MacBook Air")
        XCTAssertNil(DeviceInfo.describe(code: "Mac99,99").model)
    }

    func testCurrent() {
        XCTAssertTrue(DeviceInfo.current.os!.hasPrefix("macOS "))
        XCTAssertEqual(DeviceInfo.current, DeviceInfo.current.checked)
    }

    func testUntrustedIsCleaned() throws {
        let raw = #"{"kind":"toaster","model":"Mac‮\n<b>mini</b> \#(String(repeating: "x", count: 500))","os":"\n"}"#
        let d = try JSONDecoder().decode(DeviceInfo.self, from: Data(raw.utf8)).checked
        XCTAssertEqual(d.symbol, "desktopcomputer")
        XCTAssertEqual(d.kind, "")
        XCTAssertLessThanOrEqual(d.model!.count, 40)
        XCTAssertFalse(d.model!.contains { "<>\n\u{202e}".contains($0) })
        XCTAssertNil(d.os)
    }

    func testOlderVersionsStillWork() throws {
        let hello = try JSONDecoder().decode(Hello.self, from: Data(#"{"protocolVersion":1,"deviceName":"iPhone"}"#.utf8))
        XCTAssertNil(hello.device)
        let new = try JSONEncoder().encode(Hello(deviceID: nil, deviceName: "iPhone", device: .current))
        XCTAssertEqual(try JSONDecoder().decode(Hello.self, from: new).device, .current)
    }
}
