// SPDX-License-Identifier: Apache-2.0
// A moving generated picture, for tests and the simulator.

import CoreVideo
import Foundation

public final class TestPicture {
    private var pool: CVPixelBufferPool?
    private var n = 0
    private let width: Int, height: Int

    public init(width: Int = 720, height: Int = 1560) {
        self.width = width
        self.height = height
        let attrs: [CFString: Any] = [kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                                      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    public func next() -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let b = out else { return nil }
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let stride = CVPixelBufferGetBytesPerRow(b)
        let base = CVPixelBufferGetBaseAddress(b)!
        let bar = (n * 12) % height
        for y in 0..<height {
            let on = y >= bar && y < bar + 120
            var pixel: UInt32 = on ? 0xFFFF_FFFF : 0xFF00_2040 + UInt32(y * 160 / height)
            memset_pattern4(base + y * stride, &pixel, width * 4)
        }
        n += 1
        return b
    }
}
