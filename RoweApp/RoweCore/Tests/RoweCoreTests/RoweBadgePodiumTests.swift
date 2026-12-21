import Foundation
import Testing
@testable import RoweCore

@Suite("Private badge podium")
struct RoweBadgePodiumTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 19_800)!
        calendar.firstWeekday = 2
        return calendar
    }

    private func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test("Uses the profile's actual dated badges and local calendar boundaries")
    func calendarBoundaries() {
        typealias Badge = RoweBadgePodium.EarnedBadge
        let now = localDate(2026, 1, 7, 12)
        let rows = RoweBadgePodium.periods(for: [
            Badge(id: "A", category: "Notes", date: localDate(2026, 1, 5)),
            Badge(id: "A", category: "Notes", date: now),
            Badge(id: "B", category: "Pins", date: localDate(2026, 1, 4, 23)),
            Badge(id: "C", category: "Pins", date: localDate(2026, 1, 1)),
            Badge(id: "D", category: "Tasks", date: localDate(2025, 12, 31)),
            Badge(id: "E", category: "Tasks", date: now.addingTimeInterval(1))
        ], now: now, calendar: calendar)
        #expect(rows["week"]?.map(\.category) == ["Notes"])
        #expect(rows["week"]?.map(\.count) == [1])
        #expect(rows["month"]?.map(\.category) == ["Pins", "Notes"])
        #expect(rows["month"]?.map(\.count) == [2, 1])
        #expect(rows["year"] == rows["month"])
    }

    @Test("Ranks ties deterministically and keeps empty profiles empty")
    func rankingAndEmptyState() {
        let now = localDate(2026, 12, 21)
        let rows = RoweBadgePodium.periods(for: [
            .init(id: "habit", category: "Habits", date: now),
            .init(id: "draft", category: "Writing", date: now),
            .init(id: "archive", category: "Archive", date: localDate(2026, 4, 19))
        ], now: now, calendar: calendar)
        #expect(rows["month"]?.map(\.category) == ["Habits", "Writing"])
        #expect(rows["year"]?.map(\.category) == ["Archive", "Habits", "Writing"])
        let empty = RoweBadgePodium.periods(for: [], now: now, calendar: calendar)
        #expect(empty.count == 3)
        let allEmpty = empty.values.allSatisfy { $0.isEmpty }
        #expect(allEmpty)
    }
}
