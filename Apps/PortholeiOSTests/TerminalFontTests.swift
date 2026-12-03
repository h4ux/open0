// SPDX-License-Identifier: Apache-2.0

import CoreText
import SwiftTerm
import UIKit
import XCTest
@testable import Porthole

@MainActor
final class TerminalFontTests: XCTestCase {
    private func drawn(_ s: String, with font: UIFont) -> String {
        let f = CTFontCreateForString(font as CTFont, s as CFString, CFRange(location: 0, length: (s as NSString).length))
        return CTFontCopyPostScriptName(f) as String
    }

    func testPromptIconsHaveAGlyphInEveryStyle() {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        TerminalFont.apply(to: view)
        let regular = view.font
        XCTAssertNotEqual(drawn("a", with: regular), "SymbolsNFM", "letters stay in the system font")
        let bold = TerminalFont.withSymbols(.monospacedSystemFont(ofSize: 13, weight: .bold))
        for icon in ["\u{E0B0}", "\u{F015}", "\u{F07B}", "\u{E718}"] {     // powerline, home, folder, node
            XCTAssertEqual(drawn(icon, with: regular), "SymbolsNFM")
            XCTAssertEqual(drawn(icon, with: bold), "SymbolsNFM")
        }
    }
}
