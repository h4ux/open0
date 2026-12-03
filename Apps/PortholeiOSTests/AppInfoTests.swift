// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import Porthole

final class AppInfoTests: XCTestCase {
    func testSource() {
        XCTAssertEqual(AppInfo.source(hasProfile: true, receipt: "sandboxReceipt"), .development)
        XCTAssertEqual(AppInfo.source(hasProfile: false, receipt: "sandboxReceipt"), .testFlight)
        XCTAssertEqual(AppInfo.source(hasProfile: false, receipt: "receipt"), .store)
    }
}
