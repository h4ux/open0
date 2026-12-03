// SPDX-License-Identifier: Apache-2.0
// Which keys type a character with the Mac's current layout. The lock screen's password box
// takes keys, not the text events used elsewhere.

import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum KeyStrokes {
    struct Stroke: Equatable { var code: CGKeyCode; var shift: Bool; var option: Bool }

    static func current() -> [Character: Stroke] {
        // Text Input Sources must be asked on the main thread.
        let data: Data? = Thread.isMainThread ? layoutData() : DispatchQueue.main.sync { layoutData() }
        return data.map(table) ?? [:]
    }

    private static func layoutData() -> Data? {
        for source in [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()] {
            guard let s = source?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { continue }
            return Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        }
        return nil
    }

    static func table(_ layout: Data) -> [Character: Stroke] {
        var out: [Character: Stroke] = [:]
        layout.withUnsafeBytes { raw in
            guard let keys = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for (shift, option) in [(false, false), (true, false), (false, true), (true, true)] {
                let mods = UInt32(((shift ? shiftKey : 0) | (option ? optionKey : 0)) >> 8)
                for code in 0..<UInt16(128) {
                    var dead: UInt32 = 0, length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    guard UCKeyTranslate(keys, code, UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                         OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars) == noErr, length > 0 else { continue }
                    let text = String(utf16CodeUnits: chars, count: length)
                    guard text.count == 1, let c = text.first, out[c] == nil, !c.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { continue }
                    // The number pad repeats the digits; the main keys come first.
                    if code >= 65 && code <= 92 && c.isASCII { continue }
                    out[c] = Stroke(code: code, shift: shift, option: option)
                }
            }
        }
        return out
    }
}
