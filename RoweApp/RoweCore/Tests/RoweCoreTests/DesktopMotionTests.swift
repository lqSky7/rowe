import Foundation
import XCTest
@testable import RoweCore

final class DesktopMotionTests: XCTestCase {
    func testFingerOwnsSidebarAndCanReturnBeforeRelease() {
        XCTAssertEqual(RoweDesktopMotion.pageProgress(from: 1, translation: 66, width: 220), 0.7, accuracy: 0.0001)
        XCTAssertEqual(RoweDesktopMotion.pageProgress(from: 1, translation: 0, width: 220), 1)
        XCTAssertEqual(RoweDesktopMotion.pageProgress(from: 0, translation: 900, width: 220), 0)
        XCTAssertEqual(RoweDesktopMotion.pageProgress(from: 0, translation: -900, width: 220), 1)
        XCTAssertEqual(RoweDesktopMotion.landingPage(start: 1, progress: 0.01, velocity: 500, width: 220, cancelled: true), 1)
        XCTAssertEqual(RoweDesktopMotion.landingPage(start: 1, progress: 0.49, velocity: 0, width: 220, cancelled: false), 0)
        XCTAssertEqual(RoweDesktopMotion.landingPage(start: 1, progress: 0.60, velocity: 0, width: 220, cancelled: false), 1)
        // Release velocity affects a close call, never throws a barely started page.
        XCTAssertEqual(RoweDesktopMotion.landingPage(start: 0, progress: 0.42, velocity: -300, width: 220, cancelled: false), 1)
        XCTAssertEqual(RoweDesktopMotion.landingPage(start: 0, progress: 0.04, velocity: -9000, width: 220, cancelled: false), 0)
    }

    func testReleaseEndpointsAndInterruptContinuity() {
        for to in [0.0, 1.0] {
            for velocity in [-12.0, -0.2, 0.0, 0.2, 12.0] {
                XCTAssertEqual(RoweDesktopMotion.spring(from: 0.47, to: to, velocity: velocity, elapsed: 0), 0.47)
                XCTAssertEqual(RoweDesktopMotion.spring(from: 0.47, to: to, velocity: velocity, elapsed: 0.42), to)
                for tick in 1...49 {
                    let p = RoweDesktopMotion.spring(from: 0.47, to: to, velocity: velocity, elapsed: Double(tick)/120)
                    XCTAssertTrue((-0.015 ... 1.015).contains(p))
                    if (0...1).contains(p) {
                        XCTAssertEqual(RoweDesktopMotion.pageProgress(from: p, translation: 0, width: 300), p)
                    }
                }
            }
        }
    }

    func testRulerPreviewsContinuouslyButCommitsADetent() {
        XCTAssertEqual(RoweDesktopMotion.scale(at: -1, snapped: true), 0.85)
        XCTAssertEqual(RoweDesktopMotion.scale(at: 1.5, snapped: true), 1.35)
        XCTAssertEqual(RoweDesktopMotion.scale(at: .nan, snapped: true), 1)
        XCTAssertEqual(RoweDesktopMotion.scale(at: 0.34, snapped: false), 1.02, accuracy: 0.00001)
        XCTAssertEqual(RoweDesktopMotion.scale(at: 0.34, snapped: true), 1, accuracy: 0.00001)
        XCTAssertEqual(RoweDesktopMotion.scale(at: 0.4, snapped: true), 1.05, accuracy: 0.00001)
    }

    func testReorderSideDoesNotDependOnWhereDragStarted() {
        XCTAssertFalse(RoweDesktopMotion.insertsAfter(pointer: 4, extent: 40))
        XCTAssertFalse(RoweDesktopMotion.insertsAfter(pointer: 19.9, extent: 40))
        XCTAssertTrue(RoweDesktopMotion.insertsAfter(pointer: 20, extent: 40))
        XCTAssertTrue(RoweDesktopMotion.insertsAfter(pointer: 39, extent: 40))
        XCTAssertFalse(RoweDesktopMotion.insertsAfter(pointer: 1, extent: 0))
    }

    func testLandingRequiresTheWholeDestinationWithinVisibleScrollAndWindowBounds() {
        let viewport = CGRect(x: 25, y: 60, width: 200, height: 150)
        let checkbox = CGRect(x: 35, y: 67, width: 16, height: 16)
        XCTAssertTrue(RoweDesktopMotion.containsTarget(checkbox, viewport: viewport))
        for offset in [CGPoint(x: -20, y: 0), CGPoint(x: 186, y: 0),
                       CGPoint(x: 0, y: -10), CGPoint(x: 0, y: 130)] {
            XCTAssertFalse(RoweDesktopMotion.containsTarget(checkbox.offsetBy(dx: offset.x, dy: offset.y), viewport: viewport))
        }
        XCTAssertFalse(RoweDesktopMotion.containsTarget(.zero, viewport: viewport))
        XCTAssertFalse(RoweDesktopMotion.containsTarget(checkbox, viewport: .null))
    }
}
