import Foundation

public enum HabitRotationMode: String, Codable, CaseIterable, Sendable {
    case daily = "Daily"
    case weekdays = "Weekdays"
    case cycle = "Cycle"
}

public struct HabitDayLog: Codable, Hashable, Sendable {
    public var isCompleted: Bool
    public var completedAt: Date?
    public var note: String
    public var updatedAt: Date

    public init(
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        note: String = "",
        updatedAt: Date = Date()
    ) {
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.note = note
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case isCompleted, completedAt, note, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isCompleted = try c.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date.distantPast
    }
}

public struct HabitMetadata: Codable, Hashable, Sendable {
    public var title: String
    public var rotationMode: HabitRotationMode
    public var dailyContent: String
    /// Keyed by Calendar weekday string ("1" = Sunday ... "7" = Saturday) for clean JSON object interop.
    public var weekdayEntries: [String: String]
    /// Ordered entries for N-day cycle rotation (Day 1, Day 2, ..., Day N).
    public var cycleEntries: [String]
    /// Local calendar date key ("yyyy-MM-dd") representing Day 1 of `cycleEntries`.
    public var cycleAnchorDateKey: String
    /// Per-day completion & quick note logs keyed by local calendar date key ("yyyy-MM-dd").
    public var logs: [String: HabitDayLog]
    public var sortOrder: Double
    public var createdAt: Date

    public init(
        title: String,
        rotationMode: HabitRotationMode = .daily,
        dailyContent: String = "",
        weekdayEntries: [String: String] = [:],
        cycleEntries: [String] = [],
        cycleAnchorDateKey: String? = nil,
        logs: [String: HabitDayLog] = [:],
        sortOrder: Double = Date().timeIntervalSince1970,
        createdAt: Date = Date()
    ) {
        self.title = title
        self.rotationMode = rotationMode
        self.dailyContent = dailyContent
        self.weekdayEntries = weekdayEntries
        self.cycleEntries = cycleEntries
        self.cycleAnchorDateKey = cycleAnchorDateKey ?? Self.dateKey(for: createdAt)
        self.logs = logs
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case title, rotationMode, dailyContent, weekdayEntries, cycleEntries, cycleAnchorDateKey, logs, sortOrder, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        rotationMode = try c.decodeIfPresent(HabitRotationMode.self, forKey: .rotationMode) ?? .daily
        dailyContent = try c.decodeIfPresent(String.self, forKey: .dailyContent) ?? ""
        weekdayEntries = try c.decodeIfPresent([String: String].self, forKey: .weekdayEntries) ?? [:]
        cycleEntries = try c.decodeIfPresent([String].self, forKey: .cycleEntries) ?? []
        let decodedCreatedAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdAt = decodedCreatedAt
        cycleAnchorDateKey = try c.decodeIfPresent(String.self, forKey: .cycleAnchorDateKey) ?? Self.dateKey(for: decodedCreatedAt)
        logs = try c.decodeIfPresent([String: HabitDayLog].self, forKey: .logs) ?? [:]
        sortOrder = try c.decodeIfPresent(Double.self, forKey: .sortOrder) ?? decodedCreatedAt.timeIntervalSince1970
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Habit" : trimmed
    }

    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2000
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func parseDateKey(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else {
            return nil
        }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return calendar.date(from: comps)
    }

    public func weekdayContent(for weekday: Int) -> String {
        weekdayEntries[String(weekday)] ?? ""
    }

    public mutating func setWeekdayContent(_ value: String, for weekday: Int) {
        let key = String(weekday)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            weekdayEntries.removeValue(forKey: key)
        } else {
            weekdayEntries[key] = value
        }
    }

    /// Calendar-day anchored index into `cycleEntries` (always advances by calendar day, never stalls on skip).
    public func cycleIndex(for date: Date, calendar: Calendar = .current) -> Int? {
        guard !cycleEntries.isEmpty else { return nil }
        let anchorDate = Self.parseDateKey(cycleAnchorDateKey, calendar: calendar) ?? calendar.startOfDay(for: createdAt)
        let anchorStart = calendar.startOfDay(for: anchorDate)
        let targetStart = calendar.startOfDay(for: date)
        let dayDiff = calendar.dateComponents([.day], from: anchorStart, to: targetStart).day ?? 0
        let count = cycleEntries.count
        return ((dayDiff % count) + count) % count
    }

    /// Resolves the habit's content/items string for a given calendar day.
    public func resolvedContent(for date: Date, calendar: Calendar = .current) -> String {
        switch rotationMode {
        case .daily:
            return dailyContent.trimmingCharacters(in: .whitespacesAndNewlines)
        case .weekdays:
            let weekday = calendar.component(.weekday, from: date)
            let specific = (weekdayEntries[String(weekday)] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !specific.isEmpty { return specific }
            return dailyContent.trimmingCharacters(in: .whitespacesAndNewlines)
        case .cycle:
            if let idx = cycleIndex(for: date, calendar: calendar), idx < cycleEntries.count {
                let specific = cycleEntries[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !specific.isEmpty { return specific }
            }
            return dailyContent.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Splits multiline resolved content into individual display lines/steps.
    public func resolvedLines(for date: Date, calendar: Calendar = .current) -> [String] {
        let raw = resolvedContent(for: date, calendar: calendar)
        guard !raw.isEmpty else { return [] }
        return raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public func log(for date: Date, calendar: Calendar = .current) -> HabitDayLog? {
        logs[Self.dateKey(for: date, calendar: calendar)]
    }

    public func isCompleted(on date: Date, calendar: Calendar = .current) -> Bool {
        log(for: date, calendar: calendar)?.isCompleted ?? false
    }

    public func note(on date: Date, calendar: Calendar = .current) -> String {
        log(for: date, calendar: calendar)?.note.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var allSearchableText: String {
        var parts: [String] = [title, dailyContent]
        parts.append(contentsOf: weekdayEntries.values)
        parts.append(contentsOf: cycleEntries)
        parts.append(contentsOf: logs.values.map(\.note))
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Per-day CRDT merge: takes habit definition fields from the newer document revision,
    /// while merging `logs` independently per date key by `HabitDayLog.updatedAt`.
    public static func merge(
        local: HabitMetadata,
        remote: HabitMetadata,
        localDocUpdatedAt: Date,
        remoteDocUpdatedAt: Date
    ) -> HabitMetadata {
        var result = remoteDocUpdatedAt >= localDocUpdatedAt ? remote : local
        var mergedLogs = local.logs
        for (dateKey, remoteLog) in remote.logs {
            if let localLog = mergedLogs[dateKey] {
                if remoteLog.updatedAt >= localLog.updatedAt {
                    mergedLogs[dateKey] = remoteLog
                }
            } else {
                mergedLogs[dateKey] = remoteLog
            }
        }
        result.logs = mergedLogs
        return result
    }
}
