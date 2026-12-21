import Foundation

/// A private comparison of this profile's earned badges. Never reads workspace content
/// or another user's records, and never interprets a partial achievement event ledger
/// as a general productivity score.
public enum RoweBadgePodium {
    public struct EarnedBadge: Sendable {
        public let id: String
        public let category: String
        public let date: Date

        public init(id: String, category: String, date: Date) {
            self.id = id
            self.category = category
            self.date = date
        }
    }

    public struct Count: Equatable, Sendable {
        public let category: String
        public let count: Int
    }

    /// Returns only nonzero categories, ranked by count then stable category name.
    /// The calendar determines week starts and DST; future / invalid dates do not count.
    public static func periods(for earned: [EarnedBadge], now: Date = .now,
                               calendar: Calendar = .autoupdatingCurrent) -> [String: [Count]] {
        // Repeated sync records for an ID count once, at its earliest earned instant.
        var unique: [String: EarnedBadge] = [:]
        for badge in earned where badge.date <= now && !badge.category.isEmpty {
            if let prior = unique[badge.id], prior.date <= badge.date { continue }
            unique[badge.id] = badge
        }

        let components: [(String, Calendar.Component)] = [
            ("week", .weekOfYear), ("month", .month), ("year", .year)
        ]
        var result: [String: [Count]] = [:]
        for (key, component) in components {
            guard let interval = calendar.dateInterval(of: component, for: now) else {
                result[key] = []
                continue
            }
            var tally: [String: Int] = [:]
            for badge in unique.values where badge.date >= interval.start && badge.date < interval.end {
                tally[badge.category, default: 0] += 1
            }
            result[key] = tally.map { Count(category: $0.key, count: $0.value) }.sorted {
                $0.count == $1.count ? $0.category < $1.category : $0.count > $1.count
            }
        }
        return result
    }
}
