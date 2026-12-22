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

    func testCachedProjectionHandoffNeverDimsTheSameSticker() {
        for i in 0...100 {
            let phase = CGFloat(i) / 100
            let reveal = G.detailsFraction(phase)
            let opacity = G.projectedStickerOpacity(phase: phase, reveal: reveal,
                                                    sourceVisible: true, hasHero: true)
            XCTAssertEqual(opacity + reveal, 1, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(opacity, 0)
        }
        XCTAssertEqual(G.projectedStickerOpacity(phase: 0, reveal: 0, sourceVisible: false, hasHero: true), 0)
        XCTAssertEqual(G.projectedStickerOpacity(phase: 1, reveal: 1, sourceVisible: true, hasHero: false), 0)
        XCTAssertEqual(G.projectedStickerOpacity(phase: 0, reveal: 0, sourceVisible: true, hasHero: false), 1)
        XCTAssertLessThan(G.projectedStickerOpacity(phase: 0.5, reveal: 0, sourceVisible: true, hasHero: false), 1)
    }

    func testThumbnailsMeetCarouselBeforeCrossfade() {
        let source = CGRect(x: 289, y: 46, width: 52, height: 52)
        let film = CGRect(x: 14, y: 65, width: 348, height: 254)
        for item in 6...10 {
            func frame(_ phase: CGFloat) -> (box: CGRect, angle: CGFloat) {
                G.flight(source: source, film: film, item: item, selected: 8,
                         count: 20, phase: phase, reduced: false)
            }
            XCTAssertEqual(frame(0).box, source)
            XCTAssertNotEqual(frame(0.35).box, source)
            XCTAssertNotEqual(frame(0.35).box, frame(1).box)
            for step in 0...100 {
                let phase = CGFloat(step) / 100
                if G.detailsFraction(phase) > 0 {
                    XCTAssertEqual(frame(phase).box, frame(1).box)
                    XCTAssertEqual(frame(phase).angle, frame(1).angle)
                }
            }
        }
    }

    func testFixedTextureTransformMatchesBothMeasuredEndpoints() {
        let canonical: CGFloat = 180
        let source = CGRect(x: 93, y: 84, width: 52, height: 52)
        for height: CGFloat in [178, 218] {
            let film = CGRect(x: 14, y: 146, width: 331, height: height)
            for i in 0...20 {
                let phase = CGFloat(i) / 20
                let flight = G.flight(source: source, film: film, item: 2, selected: 2,
                                      count: 15, phase: phase, reduced: false)
                let scale = flight.box.width / canonical
                XCTAssertEqual(canonical * scale, flight.box.height, accuracy: 0.0001)
                XCTAssertEqual(flight.box.width, flight.box.height, accuracy: 0.0001)
                XCTAssertGreaterThan(scale, 0)
            }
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

    func testMeasuredFlightMeetsRenderedFilmstripAcrossTypeSizesAndScrollOffsets() {
        let source = CGRect(x: 37, y: 51, width: 52, height: 52)
        // Destination Y is intentionally different: wrapping or scrolling moves
        // the actual filmstrip; a hard-coded header estimate cannot pass this.
        for (height, y): (CGFloat, CGFloat) in [(218, 61), (178, 121), (178, -47)] {
            let film = CGRect(x: 14, y: y, width: 331, height: height)
            let metrics = G.filmstripMetrics(film.size)
            XCTAssertEqual(metrics.side, height * 0.76, accuracy: 0.001)
            for item in 0..<3 {
                let target = G.pose(item: item, selected: 1, count: 3, drag: 0,
                                    pitch: metrics.pitch, height: height, reduced: false)
                let start = G.flight(source: source, film: film, item: item, selected: 1, count: 3, phase: 0, reduced: false)
                let end = G.flight(source: source, film: film, item: item, selected: 1, count: 3, phase: 1, reduced: false)
                XCTAssertEqual(start.box, source)
                XCTAssertEqual(end.box.width, metrics.side * target.scale, accuracy: 0.001)
                XCTAssertEqual(end.box.height, end.box.width, accuracy: 0.001)
                XCTAssertEqual(end.box.midX, film.midX + target.x, accuracy: 0.001)
                XCTAssertEqual(end.box.midY, film.midY + target.y, accuracy: 0.001)
                XCTAssertEqual(end.angle, target.angle, accuracy: 0.001)
            }
        }
        XCTAssertEqual(G.flight(source: source, film: nil, item: 0, selected: 0, count: 1, phase: 1, reduced: false).box, source)
    }

    func testReopeningAfterGalleryAlwaysAllowsProgressiveDrag() {
        XCTAssertFalse(G.projectsDrag(open: true, gallery: true, pull: 35, reduced: false))
        XCTAssertTrue(G.projectsDrag(open: false, gallery: true, pull: -35, reduced: false))
        XCTAssertTrue(G.projectsDrag(open: false, gallery: false, pull: -35, reduced: false))
        XCTAssertFalse(G.projectsDrag(open: false, gallery: false, pull: 0, reduced: false))
        XCTAssertFalse(G.projectsDrag(open: false, gallery: false, pull: -35, reduced: true))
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
