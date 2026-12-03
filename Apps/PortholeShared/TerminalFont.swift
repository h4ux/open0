// SPDX-License-Identifier: Apache-2.0
// The terminal's font: the system monospaced font, falling back to the bundled Symbols Nerd
// Font Mono for the icons that shell prompts (oh-my-zsh, starship, powerlevel10k) draw.

import CoreText
import SwiftTerm

#if os(iOS)
import UIKit
typealias TerminalNativeFont = UIFont
#else
import AppKit
typealias TerminalNativeFont = NSFont
#endif

enum TerminalFont {
    static let size: CGFloat = 13
    private static let symbolsName = "SymbolsNFM"

    /// Registered once, for this process only.
    private static let symbols: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "SymbolsNerdFontMono-Regular", withExtension: "ttf") else { return nil }
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            // Already registered is fine; anything else means no icons, not a broken terminal.
            let code = (error?.takeRetainedValue()).map(CFErrorGetCode) ?? 0
            guard code == CTFontManagerError.alreadyRegistered.rawValue else { return nil }
        }
        return CTFontDescriptorCreateWithNameAndSize(symbolsName as CFString, size)
    }()

    /// `font` with the icon font behind it.
    static func withSymbols(_ font: TerminalNativeFont) -> TerminalNativeFont {
        guard let symbols else { return font }
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(font as CTFont),
                                                                  [kCTFontCascadeListAttribute: [symbols]] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, font.pointSize, nil) as TerminalNativeFont
    }

    static func apply(to view: TerminalView) {
        #if os(iOS)
        let regular = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let bold = UIFont.monospacedSystemFont(ofSize: size, weight: .bold)
        func italic(_ f: UIFont) -> UIFont {
            f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: size) } ?? f
        }
        view.setFonts(normal: withSymbols(regular), bold: withSymbols(bold),
                      italic: withSymbols(italic(regular)), boldItalic: withSymbols(italic(bold)))
        #else
        // SwiftTerm 1.10 derives bold and italic itself on the Mac, without the fallback, so the
        // icons show in regular text only there.
        view.font = withSymbols(.monospacedSystemFont(ofSize: size, weight: .regular))
        #endif
    }
}
