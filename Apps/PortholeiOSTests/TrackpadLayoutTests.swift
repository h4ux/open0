// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import Porthole

final class TrackpadLayoutTests: XCTestCase {
    func testFitsEveryScreen() {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 667, height: 375), CGSize(width: 440, height: 956),
                     CGSize(width: 669, height: 951), CGSize(width: 1376, height: 1032)] {
            let panel = TrackpadLayout.panel(in: size, bottomInset: 34)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(panel), "\(size)")
            let pad = TrackpadLayout.pad(panel)
            XCTAssertGreaterThan(pad.height, 100)
            XCTAssertLessThanOrEqual(pad.maxY + TrackpadLayout.buttons, panel.maxY + 0.01)
        }
    }
}
