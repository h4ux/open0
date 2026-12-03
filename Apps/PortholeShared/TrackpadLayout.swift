// SPDX-License-Identifier: Apache-2.0
// Where the on-screen trackpad goes: docked under the picture on tall screens,
// in the bottom right corner on wide ones.

import CoreGraphics

enum TrackpadLayout {
    static let key = "showTrackpad"
    static let buttons: CGFloat = 48, margin: CGFloat = 12

    static func docked(in size: CGSize) -> Bool { size.height > size.width }

    /// The whole panel, buttons included.
    static func panel(in size: CGSize, bottomInset: CGFloat = 0, trailingInset: CGFloat = 0) -> CGRect {
        let w: CGFloat, h: CGFloat
        if docked(in: size) {
            w = min(size.width - 2 * margin, 520)
            h = min(max(size.height * 0.36, 200), 360)
            return CGRect(x: (size.width - w) / 2, y: size.height - bottomInset - margin - h, width: w, height: h)
        }
        w = min(max(size.width * 0.36, 200), 360)
        h = min(max(size.height * 0.5, 160), 270)
        return CGRect(x: size.width - trailingInset - margin - w, y: size.height - bottomInset - margin - h, width: w, height: h)
    }

    /// The part that moves the pointer.
    static func pad(_ panel: CGRect) -> CGRect {
        CGRect(x: panel.minX, y: panel.minY, width: panel.width, height: max(panel.height - buttons, 0))
    }
}
