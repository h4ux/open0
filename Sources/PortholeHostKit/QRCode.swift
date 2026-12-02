// SPDX-License-Identifier: Apache-2.0
// QR codes as images (Mac app) or as terminal text (CLI).

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum QRCode {
    /// Crisp QR image with `scale` pixels per module (no smoothing).
    public static func cgImage(_ text: String, scale: CGFloat = 12) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }

    /// Black-on-white QR using half blocks (two modules per text line).
    public static func terminal(_ text: String) -> String? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let image = filter.outputImage else { return nil }

        let w = Int(image.extent.width), h = Int(image.extent.height)
        guard let cg = CIContext().createCGImage(image, from: image.extent),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = ctx.bytesPerRow

        let quiet = 2
        func dark(_ x: Int, _ y: Int) -> Bool {
            let mx = x - quiet, my = y - quiet
            guard mx >= 0, my >= 0, mx < w, my < h else { return false }
            return base[my * stride + mx] < 128
        }

        let cols = w + 2 * quiet, rows = h + 2 * quiet
        var out = ""
        var y = 0
        while y < rows {
            for x in 0..<cols {
                let fg = dark(x, y) ? "30" : "97"
                let bg = dark(x, y + 1) ? "40" : "107"
                out += "\u{1B}[\(fg);\(bg)m▀"
            }
            out += "\u{1B}[0m\n"
            y += 2
        }
        return out
    }
}
