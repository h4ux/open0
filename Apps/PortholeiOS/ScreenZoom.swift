// SPDX-License-Identifier: Apache-2.0
// Where the Mac's picture sits while zoomed. Points on the picture are 0...1, so a zoom
// survives rotating, folding and resizing.

import AVFoundation
import UIKit

struct ScreenZoom: Equatable {
    static let maximum: CGFloat = 6

    private(set) var scale: CGFloat = 1
    /// The picture point wanted at the middle of the view.
    private(set) var center = CGPoint(x: 0.5, y: 0.5)
    var view = CGRect.zero
    var video = CGSize.zero
    /// Covered by the notch, buttons or keyboard. The picture's edges can be moved clear of these.
    var covered = UIEdgeInsets.zero

    var isZoomed: Bool { scale > 1 }

    private var fit: CGRect {
        video.width > 0 && video.height > 0 ? AVMakeRect(aspectRatio: video, insideRect: view) : view
    }

    /// The picture, in view coordinates.
    var picture: CGRect {
        let fit = fit
        guard isZoomed else { return fit }
        let w = fit.width * scale, h = fit.height * scale
        return CGRect(x: Self.origin(view.minX, view.width, w, center.x, covered.left, covered.right),
                      y: Self.origin(view.minY, view.height, h, center.y, covered.top, covered.bottom),
                      width: w, height: h)
    }

    /// The view's own rectangle, scaled the same way: the frame for an aspect-fit layer.
    var layerFrame: CGRect {
        let p = picture, f = fit
        return CGRect(x: p.minX - (f.minX - view.minX) * scale, y: p.minY - (f.minY - view.minY) * scale,
                      width: view.width * scale, height: view.height * scale)
    }

    private static func origin(_ start: CGFloat, _ length: CGFloat, _ size: CGFloat, _ c: CGFloat,
                               _ before: CGFloat, _ after: CGFloat) -> CGFloat {
        let first = before, last = length - after - size
        // Smaller than the space: stay centered. Larger: keep the space filled.
        let wanted = last >= first ? (length - size) / 2 : length / 2 - c * size
        return start + min(max(wanted, min(first, last)), max(first, last))
    }

    func point(at p: CGPoint) -> CGPoint {
        let r = picture
        guard r.width > 0, r.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 1), y: min(max((p.y - r.minY) / r.height, 0), 1))
    }

    func location(of p: CGPoint) -> CGPoint {
        let r = picture
        return CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height)
    }

    /// Zooms so the picture point that was at `from` ends up at `to`.
    mutating func zoom(to new: CGFloat, from: CGPoint, to p: CGPoint) {
        let anchor = point(at: from)
        scale = new.isFinite ? min(max(new, 1), Self.maximum) : 1
        guard isZoomed else { center = CGPoint(x: 0.5, y: 0.5); return }
        let size = picture.size
        guard size.width > 0, size.height > 0 else { return }
        center = CGPoint(x: anchor.x + (view.midX - p.x) / size.width, y: anchor.y + (view.midY - p.y) / size.height)
        settle()
    }

    mutating func pan(by d: CGPoint) {
        let size = picture.size
        guard isZoomed, size.width > 0, size.height > 0 else { return }
        center = CGPoint(x: center.x - d.x / size.width, y: center.y - d.y / size.height)
        settle()
    }

    mutating func reset() {
        scale = 1
        center = CGPoint(x: 0.5, y: 0.5)
    }

    /// The part of the view that is free of notch, buttons and keyboard.
    var open: CGRect {
        let r = view.inset(by: covered)
        return r.width > 40 && r.height > 40 ? r : view
    }

    /// What can be seen of the picture.
    var visible: CGRect {
        let r = picture.intersection(open)
        return r.isNull || r.isEmpty ? open : r
    }

    /// Moves as little as needed to bring a picture point into view.
    mutating func reveal(_ p: CGPoint) {
        guard isZoomed else { return }
        let at = location(of: p)
        let area = open.insetBy(dx: min(50, open.width / 4), dy: min(50, open.height / 4))
        pan(by: CGPoint(x: min(max(at.x, area.minX), area.maxX) - at.x, y: min(max(at.y, area.minY), area.maxY) - at.y))
    }

    /// Forgets movement past the edges, so turning back responds at once.
    private mutating func settle() {
        let r = picture
        guard r.width > 0, r.height > 0 else { return }
        center = CGPoint(x: (view.midX - r.minX) / r.width, y: (view.midY - r.minY) / r.height)
    }
}
