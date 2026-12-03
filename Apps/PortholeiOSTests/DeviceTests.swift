// SPDX-License-Identifier: Apache-2.0
import PortholeCore
import UIKit
import XCTest
@testable import Porthole

final class DeviceTests: XCTestCase {
    func testEverySymbolExists() {
        for k in DeviceInfo.Kind.allCases {
            let s = DeviceInfo(kind: k, model: nil, os: nil).symbol
            XCTAssertNotNil(UIImage(systemName: s), s)
        }
    }

    func testCurrent() {
        XCTAssertTrue(["iphone", "ipad"].contains(DeviceInfo.current.kind))
        XCTAssertFalse(DeviceInfo.current.model?.isEmpty ?? true)
        print("DEVICE", DeviceInfo.current)
    }

    func testListsFromOlderVersionsLoad() throws {
        let old = #"{"id":"1","name":"Studio","routes":{},"port":7300,"pairedAt":0}"#
        XCTAssertEqual(try JSONDecoder().decode(PairedHost.self, from: Data(old.utf8)).symbol, "desktopcomputer")
        let w = #"{"id":"1","name":"Studio","terminal":true}"#
        XCTAssertEqual(try JSONDecoder().decode(ListedMac.self, from: Data(w.utf8)).icon, "desktopcomputer")
    }
}
