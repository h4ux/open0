// SPDX-License-Identifier: Apache-2.0
// swift background.swift <out.tiff>: the DMG window's background, at 1x and 2x.
import AppKit

let size = NSSize(width: 660, height: 420)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func draw() {
    NSGradient(starting: color(0xE9FAF0), ending: color(0xBFEBD3))!.draw(in: NSRect(origin: .zero, size: size), angle: -90)

    // The horizon, as in the logo. Finder draws the icon names in black or white depending on
    // the appearance, so the sea behind them is a middle green that both can be read on.
    let sea = NSBezierPath()
    sea.move(to: NSPoint(x: 0, y: 176))
    sea.curve(to: NSPoint(x: 330, y: 190), controlPoint1: NSPoint(x: 110, y: 160), controlPoint2: NSPoint(x: 220, y: 166))
    sea.curve(to: NSPoint(x: 660, y: 204), controlPoint1: NSPoint(x: 440, y: 214), controlPoint2: NSPoint(x: 550, y: 218))
    sea.line(to: NSPoint(x: 660, y: 0))
    sea.line(to: .zero)
    sea.close()
    color(0x2E8662).setFill()
    sea.fill()

    let centered = NSMutableParagraphStyle()
    centered.alignment = .center
    ("Drag Porthole to Applications" as NSString).draw(in: NSRect(x: 0, y: 334, width: 660, height: 40), withAttributes: [
        .font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: color(0x08261A), .paragraphStyle: centered, .kern: -0.5])
    ("Then open it. Porthole lives in the menu bar." as NSString).draw(in: NSRect(x: 0, y: 308, width: 660, height: 24), withAttributes: [
        .font: NSFont.systemFont(ofSize: 14), .foregroundColor: color(0x26503D), .paragraphStyle: centered])

    let arrow = NSBezierPath()
    arrow.lineWidth = 9
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 276, y: 215))
    arrow.line(to: NSPoint(x: 382, y: 215))
    arrow.move(to: NSPoint(x: 354, y: 243))
    arrow.line(to: NSPoint(x: 384, y: 215))
    arrow.line(to: NSPoint(x: 354, y: 187))
    color(0x053F2B).setStroke()
    arrow.stroke()
}

let image = NSImage(size: size)
for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    image.addRepresentation(rep)
}
try! image.tiffRepresentation(using: .lzw, factor: 1)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
