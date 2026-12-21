import Foundation

/// An endpoint's position is presentation, not its identity. If the selected
/// endpoint disappears, prefer its nearest surviving successor, then predecessor.
public enum WorkspaceNavigationPolicy {
    public static func connectionID(selected: String?, previous: [String], current: [String]) -> String? {
        guard let selected, !current.contains(selected),
              let removed = previous.firstIndex(of: selected) else {
            return selected.flatMap { current.contains($0) ? $0 : nil } ?? current.first
        }
        let remaining = Set(current)
        return previous.dropFirst(removed + 1).first(where: remaining.contains)
            ?? previous.prefix(removed).reversed().first(where: remaining.contains)
            ?? current.first
    }

    /// The Tasks timeline carries overdue pending tasks forward to today,
    /// but keeps completed tasks on their actual date.
    public static func taskDisplayDay(scheduled: Date?, pending: Bool, today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: today)
        guard let scheduled else { return start }
        let day = calendar.startOfDay(for: scheduled)
        return pending ? max(day, start) : day
    }

    /// Only keyboard movement calls this. A visible result never requests scrolling.
    public static func paletteStep(from selection: Int, by delta: Int, ids: [String],
                                   visible: Set<String>) -> (index: Int, revealID: String?)? {
        guard !ids.isEmpty else { return nil }
        let current = min(max(0, selection), ids.count - 1)
        let next = (current + delta % ids.count + ids.count) % ids.count
        return (next, visible.contains(ids[next]) ? nil : ids[next])
    }
}
