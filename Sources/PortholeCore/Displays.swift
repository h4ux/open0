// SPDX-License-Identifier: Apache-2.0
// Choosing which display to watch, and a size that suits the device.

import Foundation

public struct DisplayList: Codable, Sendable, Equatable {
    public var displays: [DisplayInfo]
    public var current: UInt32
    /// The display was resized for this session.
    public var fitted: Bool
    public init(displays: [DisplayInfo], current: UInt32, fitted: Bool = false) {
        self.displays = displays
        self.current = current
        self.fitted = fitted
    }
}

/// Asks for a display, a size, or both.
public struct DisplayRequest: Codable, Sendable, Equatable {
    public var id: UInt32?
    /// The client's picture area in points. Zero by zero gives the display its own size back.
    public var fitWidth: Double?
    public var fitHeight: Double?
    public init(id: UInt32? = nil, fitWidth: Double? = nil, fitHeight: Double? = nil) {
        self.id = id
        self.fitWidth = fitWidth
        self.fitHeight = fitHeight
    }
}

public enum DisplayFit {
    public struct Mode: Equatable, Sendable {
        public var width: Int, height: Int          // points
        public var pixelWidth: Int
        public init(width: Int, height: Int, pixelWidth: Int) {
            self.width = width
            self.height = height
            self.pixelWidth = pixelWidth
        }
    }

    /// The index of the mode that fills the client's area best and stays readable there, or nil to keep the current one.
    public static func best(_ modes: [Mode], width: Double, height: Double) -> Int? {
        guard width >= 100, height >= 100, width.isFinite, height.isFinite else { return nil }
        let ratio = width / height
        // Below 1024 x 600 many Mac windows don't fit.
        let usable = modes.indices.filter { modes[$0].width >= 1024 && modes[$0].height >= 600 }
        func score(_ m: Mode) -> Double {
            let r = Double(m.width) / Double(m.height)
            let fill = min(r, ratio) / max(r, ratio)                // 1 = fills the screen
            let scale = min(width / Double(m.width), height / Double(m.height))
            let readable = min(1, scale / 0.8)                      // text at 80% is comfortable
            let sharp = m.pixelWidth >= m.width * 2 ? 1 : 0.9
            return fill * (0.4 + 0.6 * readable) * sharp
        }
        return usable.max { score(modes[$0]) < score(modes[$1]) }
    }
}
