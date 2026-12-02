// SPDX-License-Identifier: Apache-2.0
import XCTest
@testable import Porthole

final class ScreenZoomTests: XCTestCase {
    private func make(landscape: Bool = false) -> ScreenZoom {
        var z = ScreenZoom()
        z.view = landscape ? CGRect(x: 0, y: 0, width: 852, height: 393) : CGRect(x: 0, y: 0, width: 393, height: 852)
        z.video = CGSize(width: 3024, height: 1964)
        z.covered = UIEdgeInsets(top: 100, left: 0, bottom: 100, right: 0)
        return z
    }

    func testUnzoomedFillsLayer() {
        let z = make()
        XCTAssertEqual(z.layerFrame, z.view)
        XCTAssertEqual(z.picture.width, 393, accuracy: 0.5)
    }

    func testPinchKeepsThePointUnderTheFingers() {
        for landscape in [false, true] {
            var z = make(landscape: landscape)
            z.zoom(to: 3, from: CGPoint(x: z.view.midX, y: z.view.midY), to: CGPoint(x: z.view.midX, y: z.view.midY))
            let p = CGPoint(x: z.view.midX + 20, y: z.view.midY + 10)
            let before = z.point(at: p)
            z.zoom(to: 4, from: p, to: p)
            XCTAssertEqual(z.location(of: before).x, p.x, accuracy: 0.5)
            XCTAssertEqual(z.location(of: before).y, p.y, accuracy: 0.5)
        }
    }

    func testEdgesStayInReachAndDoNotDrift() {
        var z = make()
        z.zoom(to: 4, from: CGPoint(x: 196, y: 426), to: CGPoint(x: 196, y: 426))
        z.pan(by: CGPoint(x: 9000, y: 9000))
        XCTAssertEqual(z.picture.minX, 0, accuracy: 0.5)
        XCTAssertEqual(z.picture.minY, 100, accuracy: 0.5)       // clear of the controls
        z.pan(by: CGPoint(x: -10, y: 0))
        XCTAssertEqual(z.picture.minX, -10, accuracy: 0.5)       // responds at once
    }

    func testRevealBringsEveryPointIntoView() {
        for landscape in [false, true] {
            var z = make(landscape: landscape)
            z.zoom(to: 5, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 100, y: 200))
            for (x, y) in [(0.0, 0.0), (0, 1), (1, 0), (1, 1), (0.5, 0.5)] {
                z.reveal(CGPoint(x: x, y: y))
                XCTAssertTrue(z.open.insetBy(dx: -1, dy: -1).contains(z.location(of: CGPoint(x: x, y: y))), "\(x) \(y)")
            }
        }
    }

    func testLimitsAndReset() {
        var z = make()
        z.zoom(to: 100, from: .zero, to: .zero)
        XCTAssertEqual(z.scale, ScreenZoom.maximum)
        z.zoom(to: 0.1, from: .zero, to: .zero)
        XCTAssertFalse(z.isZoomed)
        XCTAssertEqual(z.layerFrame, z.view)
        z.zoom(to: .nan, from: .zero, to: .zero)
        XCTAssertFalse(z.isZoomed)
        var empty = ScreenZoom()
        empty.zoom(to: 2, from: .zero, to: .zero)
        XCTAssertEqual(empty.point(at: .zero), CGPoint(x: 0.5, y: 0.5))
    }
}
