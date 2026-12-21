import XCTest
@testable import RoweCore

final class DocumentMotionIdentityTests: XCTestCase {
    func testOnlyOriginalTabAndLibraryCanReverse() throws {
        let trip = try XCTUnwrap(DocumentCardTrip(document: "A", tab: "window-tab", library: .folder("f"), locked: false))
        XCTAssertTrue(trip.presents(.document("A"), in: "window-tab"))
        XCTAssertTrue(trip.retains(.folder("f"), in: "window-tab"))
        XCTAssertFalse(trip.retains(.document("A"), in: "other-tab"))
        XCTAssertFalse(trip.retains(.document("B"), in: "window-tab"))
        XCTAssertFalse(trip.retains(.folder("g"), in: "window-tab"))
        XCTAssertFalse(trip.presents(.folder("f"), in: "window-tab"))
    }

    func testLockedSourceAndNonLibraryAreNotFlightOrigins() {
        XCTAssertNil(DocumentCardTrip(document: "secret", tab: "a", library: .allDocs, locked: true))
        XCTAssertNil(DocumentCardTrip(document: "a", tab: "a", library: .trash, locked: false))
        XCTAssertNil(DocumentCardTrip(document: "a", tab: "a", library: .document("b"), locked: false))
    }

    func testStyleChangesPreserveVisibleIdentityRatherThanRecycledIndex() {
        let visible: Set<String> = ["b", "d"]
        XCTAssertEqual(DocumentCardTrip.anchor(ordered: ["a","d","b"], visible: visible, selected: [], recent: nil), "d")
        XCTAssertEqual(DocumentCardTrip.anchor(ordered: ["a","d","b"], visible: visible, selected: ["b"], recent: "a"), "b")
        XCTAssertEqual(DocumentCardTrip.anchor(ordered: ["a","d","b"], visible: visible, selected: ["d"], recent: "b"), "b")
        XCTAssertNil(DocumentCardTrip.anchor(ordered: ["a"], visible: visible, selected: ["d"], recent: "b"))
    }
}
