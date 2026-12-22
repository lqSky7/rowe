import Foundation

/// Half-open local-day buckets for one visible calendar window. The sentinel boundary
/// after the final day is required: a midnight end must not color the following day.
public struct CalendarDayIndex: Sendable {
    public let boundaries: [Date]

    public init?(start: Date, end: Date, calendar: Calendar) {
        guard start < end else { return nil }
        var dates = [start]
        var current = start
        while current < end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: current), next > current else { return nil }
            current = min(end, calendar.startOfDay(for: next))
            guard current > dates[dates.count - 1] else { return nil }
            dates.append(current)
        }
        boundaries = dates
    }

    /// Takes two binary searches, not one check against every day of the window.
    /// Instantaneous timed events occupy their start day; empty all-day events do not.
    public func overlappingDays(start: Date, end: Date, allDay: Bool) -> Range<Int> {
        let last = boundaries.count - 1
        guard start < boundaries[last] else { return 0..<0 }
        let firstIndex = max(0, partition { $0 <= start } - 1)
        if end <= start {
            guard !allDay, start >= boundaries[0] else { return 0..<0 }
            return firstIndex..<(firstIndex + 1)
        }
        guard end > boundaries[0] else { return 0..<0 }
        return firstIndex..<min(last, partition { $0 < end })
    }

    private func partition(_ precedes: (Date) -> Bool) -> Int {
        var low = 0, high = boundaries.count
        while low < high {
            let mid = low + (high - low) / 2
            if precedes(boundaries[mid]) { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
