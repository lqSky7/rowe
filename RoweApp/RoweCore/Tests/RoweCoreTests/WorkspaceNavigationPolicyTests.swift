import XCTest
@testable import RoweCore

final class WorkspaceNavigationPolicyTests: XCTestCase {
    func testPrependAndEqualLengthReorderingKeepTheActualEndpoint() {
        let before = ["a", "b", "c"]
        for update in [["new"] + before, ["c", "a", "b"]] {
            XCTAssertEqual(WorkspaceNavigationPolicy.connectionID(selected: "b", previous: before, current: update), "b")
        }
    }

    func testDeletingSelectionPicksSurvivingSiblingInsteadOfReusedOffset() {
        let ids = ["a", "b", "c", "d"]
        XCTAssertEqual(WorkspaceNavigationPolicy.connectionID(selected: "b", previous: ids, current: ["d", "new", "a"]), "d")
        XCTAssertEqual(WorkspaceNavigationPolicy.connectionID(selected: "d", previous: ids, current: ["a", "new", "b"]), "b")
        XCTAssertNil(WorkspaceNavigationPolicy.connectionID(selected: "a", previous: ids, current: []))
        XCTAssertEqual(WorkspaceNavigationPolicy.connectionID(selected: nil, previous: [], current: ["fresh"]), "fresh")
    }

    func testKeyboardMovesOnlyScrollWhenTargetIsOutsideViewport() {
        let ids = ["a", "b", "c"]
        let move = WorkspaceNavigationPolicy.paletteStep(from: 0, by: 1, ids: ids, visible: ["a", "b"])
        XCTAssertEqual(move?.index, 1)
        XCTAssertNil(move?.revealID)
        XCTAssertEqual(WorkspaceNavigationPolicy.paletteStep(from: 0, by: -1, ids: ids, visible: ["a", "b"])?.revealID, "c")
        XCTAssertEqual(WorkspaceNavigationPolicy.paletteStep(from: 2, by: 1, ids: ids, visible: ["c"])?.revealID, "a")
        XCTAssertNil(WorkspaceNavigationPolicy.paletteStep(from: 3, by: -1, ids: [], visible: []))
    }

    func testTaskAndSearchUseTheSameCivilDayAcrossDST() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 1)))
        let yesterday = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1)))
        let today = cal.startOfDay(for: now), past = cal.startOfDay(for: yesterday)
        let future = try XCTUnwrap(cal.date(byAdding: .day, value: 30, to: today))
        let cases: [(Date?, Bool, Date)] = [(yesterday, true, today), (yesterday, false, past), (nil, true, today), (future, true, future)]
        for (schedule, pending, expected) in cases {
            XCTAssertEqual(WorkspaceNavigationPolicy.taskDisplayDay(scheduled: schedule, pending: pending, today: now, calendar: cal), expected)
        }
    }
}
