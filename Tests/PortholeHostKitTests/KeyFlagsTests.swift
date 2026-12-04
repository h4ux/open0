// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import XCTest
@testable import PortholeHostKit

final class KeyFlagsTests: XCTestCase {
    /// Control-Up only opens Mission Control when Up carries Fn and keypad, as from a real keyboard.
    func testArrowsLookLikeARealKeyboard() {
        XCTAssertEqual(InputInjector.keyFlags(macCode: 0x7E), [.maskSecondaryFn, .maskNumericPad])   // Up
        XCTAssertEqual(InputInjector.keyFlags(macCode: 0x7D), [.maskSecondaryFn, .maskNumericPad])   // Down
        XCTAssertEqual(InputInjector.keyFlags(macCode: 0x73), .maskSecondaryFn)                      // Home
        XCTAssertEqual(InputInjector.keyFlags(macCode: 0x00), [])                                    // a
    }
}
