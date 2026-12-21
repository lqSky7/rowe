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

    func testForwardUsesTapEvenIfOpeningResortsTheListButReturnRemeasures() throws {
        let viewport = CGRect(x: 0, y: 25, width: 600, height: 440)
        let tapped = try XCTUnwrap(PinFlightOrigin(card: CGRect(x: 50, y: 10, width: 150, height: 220), viewport: viewport))
        let moved = try XCTUnwrap(PinFlightOrigin(card: CGRect(x: 170, y: 180, width: 350, height: 46), viewport: viewport))
        let geometry = DocumentFlightGeometry(tapped: tapped)
        XCTAssertEqual(geometry.resolve(returning: false, current: moved, eligible: true)?.visible, tapped.visible)
        XCTAssertEqual(geometry.resolve(returning: true, current: moved, eligible: true)?.visible, moved.visible)
        XCTAssertNil(geometry.resolve(returning: true, current: nil, eligible: true))
        XCTAssertNil(geometry.resolve(returning: false, current: moved, eligible: false))
        XCTAssertNil(geometry.resolve(returning: true, current: moved, eligible: false))
    }

    func testReturnRevisionIgnoresOpeningButRejectsChangedTitleOrCover() {
        var doc = RoweDocument(spaceId: "s", title: "Original")
        let original = DocumentPreviewRevision(doc)
        doc.lastViewedAt = doc.lastViewedAt.addingTimeInterval(60)
        XCTAssertEqual(DocumentPreviewRevision(doc), original)
        doc.title = "Edited"
        XCTAssertNotEqual(DocumentPreviewRevision(doc), original)
        doc.title = "Original"
        doc.style.coverImageName = "nordic_mist"
        XCTAssertNotEqual(DocumentPreviewRevision(doc), original)
    }

    func testAccountAndServerAreSeparatePrivacyBoundaries() {
        let a = DocumentFlightOwner(server: "a", sessionServer: "a", user: "alice")
        XCTAssertNotEqual(a, DocumentFlightOwner(server: "b", sessionServer: "a", user: "alice"))
        XCTAssertNotEqual(a, DocumentFlightOwner(server: "a", sessionServer: "b", user: "alice"))
        XCTAssertNotEqual(a, DocumentFlightOwner(server: "a", sessionServer: "a", user: "bob"))
        XCTAssertNotEqual(a, DocumentFlightOwner(server: "a", sessionServer: nil, user: nil))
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
