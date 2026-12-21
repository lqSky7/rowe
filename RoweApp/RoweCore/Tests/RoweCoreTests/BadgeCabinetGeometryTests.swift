import XCTest
@testable import RoweCore

final class BadgeCabinetGeometryTests: XCTestCase {
    private typealias G = BadgeCabinetGeometry

    func testDetentsClampAndFollowFingerBothWays() {
        for travel: CGFloat in [1, 108, 540, 812] {
            let travelSteps = (0...10).map { CGFloat($0) / 10 }
            for p in travelSteps {
                XCTAssertEqual(G.phase(open: false, drag: -travel * p, travel: travel, reduced: false), p, accuracy: 0.001)
                XCTAssertEqual(G.phase(open: true, drag: travel * (1 - p), travel: travel, reduced: false), p, accuracy: 0.001)
            }
            XCTAssertEqual(G.phase(open: false, drag: 80, travel: travel, reduced: false), 0)
            XCTAssertEqual(G.phase(open: true, drag: -80, travel: travel, reduced: false), 1)
        }
    }

    func testFlightCanReverseOnTheSamePath() {
        let samples = (-1...11).map { G.flightFraction(CGFloat($0) / 10) }
        XCTAssertEqual(samples, samples.sorted())
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last, 1)
        XCTAssertEqual(G.detailsFraction(0.65), 0)
        XCTAssertEqual(G.detailsFraction(0.85), 0.5, accuracy: 0.001)
        XCTAssertEqual(G.detailsFraction(1), 1, accuracy: 0.001)
        for i in 0...10 {
            let p = CGFloat(i) / 10
            XCTAssertEqual(G.flightFraction(p), 1 - G.flightFraction(1 - p), accuracy: 0.001)
        }
    }

    func testCancelledDragFlingReversalAndClose() {
        XCTAssertFalse(G.settledOpen(open: false, dy: -6, projected: -450, travel: 600))
        XCTAssertFalse(G.settledOpen(open: false, dy: -30, projected: -40, travel: 600))
        XCTAssertTrue(G.settledOpen(open: false, dy: -32, projected: -150, travel: 600))
        XCTAssertFalse(G.settledOpen(open: false, dy: -113, projected: 32, travel: 600))
        XCTAssertEqual(G.phase(open: false, drag: 0, travel: 600, reduced: false), 0)
        XCTAssertFalse(G.settledOpen(open: true, dy: 130, projected: 150, travel: 600))
    }

    func testSquareHeroRaisedNeighborsAndEdgeResistance() {
        for pair: (CGFloat, CGFloat) in [(52, 52), (108, 117), (212, 180), (0, 0)] {
            XCTAssertEqual(G.squareSide(pair.0, pair.1), max(1, min(pair.0, pair.1)))
        }
        let hero = G.pose(item: 1, selected: 1, count: 3, drag: 0, pitch: 100, height: 200, reduced: false)
        let side = G.pose(item: 2, selected: 1, count: 3, drag: 0, pitch: 100, height: 200, reduced: false)
        XCTAssertLessThan(hero.y, side.y)
        XCTAssertGreaterThan(hero.scale, side.scale)
        XCTAssertEqual(hero.angle, 0)
        for (index, direction): (Int, CGFloat) in [(0, 1), (2, -1)] {
            let edge = G.pose(item: index, selected: index, count: 3, drag: 1000 * direction, pitch: 100, height: 200, reduced: false)
            XCTAssertEqual(edge.x, 20 * direction, accuracy: 0.001)
        }
    }

    func testGalleryHitTargetsDoNotOverlapAtPhoneOrDesktopWidths() {
        for width: CGFloat in [240, 264, 300, 320, 375, 430, 550, 644] {
            let boxes = (0..<15).map { G.bookSlot(index: $0, width: width) }
            for (i, box) in boxes.enumerated() {
                XCTAssertGreaterThanOrEqual(box.width, 44)
                XCTAssertEqual(box.width, box.height)
                XCTAssertGreaterThanOrEqual(box.minX, 0)
                XCTAssertLessThanOrEqual(box.maxX, width)
                for other in boxes.dropFirst(i + 1) { XCTAssertFalse(box.intersects(other)) }
            }
        }
    }

    func testReducedMotionIsStaticAndSwipeStillSelects() {
        XCTAssertEqual(G.phase(open: true, drag: 30, travel: 200, reduced: true), 1)
        for i in 0..<3 {
            let plain = G.pose(item: i, selected: 1, count: 3, drag: 0, pitch: 100, height: 200, reduced: true)
            let pulled = G.pose(item: i, selected: 1, count: 3, drag: -89, pitch: 100, height: 200, reduced: true)
            XCTAssertEqual(plain.x, pulled.x)
            XCTAssertEqual(plain.y, pulled.y)
            XCTAssertEqual(plain.scale, pulled.scale)
            XCTAssertEqual(pulled.angle, 0)
        }
    }
}
