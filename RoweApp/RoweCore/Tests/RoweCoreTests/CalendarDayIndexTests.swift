import Foundation
import XCTest
@testable import RoweCore

final class CalendarDayIndexTests: XCTestCase {
    private func index(_ month: Int, day: Int, count: Int, zone: String) throws -> CalendarDayIndex {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        let start = try XCTUnwrap(cal.date(from: .init(year: 2026, month: month, day: day)))
        let end = try XCTUnwrap(cal.date(byAdding: .day, value: count, to: start))
        return try XCTUnwrap(CalendarDayIndex(start: start, end: end, calendar: cal))
    }

    func testEndIsExclusiveAndStartIsInclusiveAcrossDST() throws {
        for (month, day, hours) in [(3, 7, 23), (10, 31, 25)] {
            let index = try index(month, day: day, count: 4, zone: "America/Los_Angeles")
            let b = index.boundaries
            XCTAssertEqual(b[2].timeIntervalSince(b[1]), Double(hours * 3600))
            for allDay in [true, false] {
                XCTAssertEqual(index.overlappingDays(start: b[1], end: b[2], allDay: allDay), 1..<2)
                XCTAssertEqual(index.overlappingDays(start: b[0].addingTimeInterval(-100), end: b[2], allDay: allDay), 0..<2)
                XCTAssertEqual(index.overlappingDays(start: b[4], end: b[4].addingTimeInterval(3600), allDay: allDay).count, 0)
            }
            XCTAssertEqual(index.overlappingDays(start: b[2], end: b[2], allDay: false), 2..<3)
            XCTAssertTrue(index.overlappingDays(start: b[2], end: b[2], allDay: true).isEmpty)
        }
    }

    func testDenseCalendarMatchesFullScanForEachOccurrence() throws {
        let index = try index(3, day: 1, count: 45, zone: "America/Los_Angeles")
        let b = index.boundaries
        var hits = 0
        for i in 0..<10_000 {
            let start = b[0].addingTimeInterval(Double((i * 499) % (50 * 86_400) - 86_400))
            let end = start.addingTimeInterval(Double((i * 337) % (3 * 86_400)))
            let allDay = i.isMultiple(of: 3) && end > start
            let reference = (0..<45).filter { d in
                (start < b[d + 1] && end > b[d]) || (!allDay && b[d] <= start && start < b[d + 1])
            }
            let range = index.overlappingDays(start: start, end: end, allDay: allDay)
            XCTAssertEqual(Array(range), reference)
            hits += range.count
        }
        XCTAssertGreaterThan(hits, 10_000)
    }
}
