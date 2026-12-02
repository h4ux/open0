// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import PortholeHostKit

final class TextFocusTests: XCTestCase {
    private func typing(_ role: String?, web: Bool = false, inside: Bool = false, new: Bool = false) -> Bool? {
        TextFocus.typing(.init(role: role, editableWeb: web, containsClick: inside, isNew: new))
    }

    func testDecisions() {
        XCTAssertEqual(typing("AXTextField", inside: true), true)
        XCTAssertEqual(typing("AXTextArea", new: true), true)          // a search button that opens a field
        XCTAssertEqual(typing("AXWebArea", web: true, inside: true), true)
        XCTAssertNil(typing("AXTextField"))                            // a button, while the field keeps the focus
        XCTAssertEqual(typing("AXButton", inside: true), false)
        XCTAssertEqual(typing(nil), false)
    }
}
