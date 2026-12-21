import Foundation
import XCTest
@testable import RoweCore

final class PinFlightGeometryTests: XCTestCase {
    private let board = CGSize(width: 1000, height: 700)
    private let panel = CGRect(x: 0, y: 0, width: 520, height: 420)

    /// Project the local clipping shape through the transform actually used by the view.
    private func paintedFrame(_ origin: PinFlightOrigin, at progress: CGFloat) -> CGRect {
        let clip = origin.aperture(in: panel, progress: progress).rect
        let pose = origin.pose(for: panel.size, in: board, progress: progress)
        return CGRect(x: (board.width - panel.width) / 2 + clip.minX * pose.scale + pose.translation.x,
                      y: (board.height - panel.height) / 2 + clip.minY * pose.scale + pose.translation.y,
                      width: clip.width * pose.scale, height: clip.height * pose.scale)
    }

    private func assertEqualRect(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.00001, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 0.00001, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 0.00001, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 0.00001, file: file, line: line)
    }

    func testOpeningAndReturningUseExactVisibleTileForEveryAspect() throws {
        let viewport = CGRect(x: 0, y: 63, width: 1000, height: 637)
        for card in [CGRect(x: 605, y: 110, width: 164, height: 69),
                     CGRect(x: 15, y: 23, width: 135, height: 245),
                     CGRect(x: 780, y: 680, width: 240, height: 220)] {
            let flight = try XCTUnwrap(PinFlightOrigin(card: card, viewport: viewport))
            assertEqualRect(paintedFrame(flight, at: 0), card.intersection(viewport))
            assertEqualRect(paintedFrame(flight, at: 1), CGRect(x: 240, y: 140, width: 520, height: 420))
            let returning = flight.pose(for: panel.size, in: board, progress: 0.4)
            XCTAssertGreaterThan(returning.scale, 0)
            XCTAssertLessThan(returning.scale, 1)
        }
    }

    func testOvershootUsesUniformScaleAndKeepsFullAperture() throws {
        let flight = try XCTUnwrap(PinFlightOrigin(card: CGRect(x: 15, y: 90, width: 120, height: 70),
                                                   viewport: CGRect(origin: .zero, size: board)))
        let pose = flight.pose(for: panel.size, in: board, progress: 1.015)
        XCTAssertGreaterThan(pose.scale, 1)
        assertEqualRect(flight.aperture(in: panel, progress: 1.015).rect, panel)
        let frame = paintedFrame(flight, at: 1.015)
        XCTAssertEqual(frame.width / frame.height, panel.width / panel.height, accuracy: 0.00001)
    }

    func testNoFlightForOffscreenZeroOrSubpixelSources() {
        for rect in [CGRect(x: 120, y: -100, width: 150, height: 15),
                     CGRect(x: 3, y: 3, width: 0, height: 12),
                     CGRect(x: 999.5, y: 1, width: 200, height: 30)] {
            XCTAssertNil(PinFlightOrigin(card: rect, viewport: CGRect(origin: .zero, size: board)))
        }
    }
}
