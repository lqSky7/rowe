import Foundation

public enum RepeatFrequency: String, Codable, CaseIterable, Sendable {
    case daily = "Daily"
    case weekdays = "Weekdays"
    case weekly = "Weekly"
    case biweekly = "Every 2 Weeks"
    case monthly = "Monthly"
    case yearly = "Yearly"
}

public enum TaskSource: String, Codable, CaseIterable, Hashable, Sendable {
    case teams = "teams"
    case craft = "craft"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch raw {
        case "teams", "microsoft_teams", "ms_teams":
            self = .teams
        case "craft", "craft_docs", "craftdocs":
            self = .craft
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown TaskSource: \(raw)")
        }
    }
}

public struct RepeatRule: Codable, Hashable, Sendable {
    public var frequency: RepeatFrequency
    public var weekdayIndex: Int?
    public var startDate: Date?
    /// Optional inclusive end date (calendar day). When set, daily/recurring tasks stop spawning
    /// after this calendar day and preserve any fixed `deadlineDate` verbatim instead of shifting it.
    public var endDate: Date?

    public init(
        frequency: RepeatFrequency,
        weekdayIndex: Int? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil
    ) {
        self.frequency = frequency
        self.weekdayIndex = weekdayIndex
        self.startDate = startDate
        self.endDate = endDate
    }

    private enum CodingKeys: String, CodingKey {
        case frequency, weekdayIndex, startDate, endDate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        frequency = try c.decode(RepeatFrequency.self, forKey: .frequency)
        weekdayIndex = try c.decodeIfPresent(Int.self, forKey: .weekdayIndex)
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate)
        endDate = try c.decodeIfPresent(Date.self, forKey: .endDate)
    }

    private static let untilDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    public var displayLabel: String {
        let base: String = {
            switch frequency {
            case .weekly:
                if let weekday = weekdayIndex, (1...7).contains(weekday) {
                    let symbols = Calendar.current.weekdaySymbols
                    return "Weekly on \(symbols[weekday - 1])"
                }
                return "Weekly"
            default:
                return frequency.rawValue
            }
        }()
        if let endDate {
            return "\(base) until \(Self.untilDateFormatter.string(from: endDate))"
        }
        return base
    }

    /// Returns true if `candidateDay` is strictly after the inclusive `endDate` calendar day.
    public func isPastEndDate(_ candidateDay: Date, calendar: Calendar = .current) -> Bool {
        guard let endDate else { return false }
        return calendar.startOfDay(for: candidateDay) > calendar.startOfDay(for: endDate)
    }

    /// Computes the next calendar day strictly after `referenceDate` according to this repeat rule.
    public func nextOccurrenceDate(after referenceDate: Date, calendar: Calendar = .current) -> Date {
        let baseDay = calendar.startOfDay(for: referenceDate)
        switch frequency {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: baseDay) ?? baseDay.addingTimeInterval(86_400)
        case .weekdays:
            var candidate = calendar.date(byAdding: .day, value: 1, to: baseDay) ?? baseDay.addingTimeInterval(86_400)
            while calendar.isDateInWeekend(candidate) {
                candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate.addingTimeInterval(86_400)
            }
            return candidate
        case .weekly:
            if let targetWeekday = weekdayIndex, (1...7).contains(targetWeekday) {
                for offset in 1...7 {
                    if let d = calendar.date(byAdding: .day, value: offset, to: baseDay),
                       calendar.component(.weekday, from: d) == targetWeekday {
                        return d
                    }
                }
            }
            return calendar.date(byAdding: .day, value: 7, to: baseDay) ?? baseDay.addingTimeInterval(7 * 86_400)
        case .biweekly:
            return calendar.date(byAdding: .day, value: 14, to: baseDay) ?? baseDay.addingTimeInterval(14 * 86_400)
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: baseDay) ?? baseDay.addingTimeInterval(30 * 86_400)
        case .yearly:
            return calendar.date(byAdding: .year, value: 1, to: baseDay) ?? baseDay.addingTimeInterval(365 * 86_400)
        }
    }
}

public struct TaskMetadata: Codable, Hashable, Sendable {
    public var state: TaskCompletionState
    public var scheduleDate: Date?
    public var deadlineDate: Date?
    public var reminderDate: Date?
    public var repeatRule: RepeatRule?
    public var checkedDate: Date?
    public var notes: String
    public var isInbox: Bool
    public var attachedImagesBase64: [String]
    /// Explicitly pinned to the top of the task list (directly below Habits).
    public var isPinned: Bool
    /// Automatically pins the task when fewer than `autoPinWithinDays` calendar days remain before `deadlineDate`
    /// (e.g. `3` pins the task at 2 days left, 1 day left, due today, and overdue).
    public var autoPinWithinDays: Int?
    /// Optional external origin (e.g. `.teams` for Microsoft Teams Assignments).
    public var source: TaskSource?
    /// Stable external deduplication identifier (e.g. `teams:<assignment-id>`).
    public var externalId: String?
    /// Optional deep link back to the external assignment/item.
    public var externalURL: String?
    /// Optional course/class label for external assignments.
    public var courseName: String?
    public var canceledDate: Date?
    public var originDocumentTitle: String?

    public init(
        state: TaskCompletionState = .pending,
        scheduleDate: Date? = nil,
        deadlineDate: Date? = nil,
        reminderDate: Date? = nil,
        repeatRule: RepeatRule? = nil,
        checkedDate: Date? = nil,
        notes: String = "",
        isInbox: Bool = false,
        attachedImagesBase64: [String] = [],
        isPinned: Bool = false,
        autoPinWithinDays: Int? = nil,
        source: TaskSource? = nil,
        externalId: String? = nil,
        externalURL: String? = nil,
        courseName: String? = nil,
        canceledDate: Date? = nil,
        originDocumentTitle: String? = nil
    ) {
        self.state = state
        self.scheduleDate = scheduleDate
        self.deadlineDate = deadlineDate
        self.reminderDate = reminderDate
        self.repeatRule = repeatRule
        self.checkedDate = checkedDate
        self.notes = notes
        self.isInbox = isInbox
        self.attachedImagesBase64 = attachedImagesBase64
        self.isPinned = isPinned
        self.autoPinWithinDays = autoPinWithinDays
        self.source = source
        self.externalId = externalId
        self.externalURL = externalURL
        self.courseName = courseName
        self.canceledDate = canceledDate
        self.originDocumentTitle = originDocumentTitle
    }

    private enum CodingKeys: String, CodingKey {
        case state, scheduleDate, deadlineDate, reminderDate, repeatRule, checkedDate, notes, isInbox, attachedImagesBase64
        case isPinned, autoPinWithinDays, source, externalId, externalURL, courseName, canceledDate, originDocumentTitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try c.decodeIfPresent(TaskCompletionState.self, forKey: .state) ?? .pending
        scheduleDate = try c.decodeIfPresent(Date.self, forKey: .scheduleDate)
        deadlineDate = try c.decodeIfPresent(Date.self, forKey: .deadlineDate)
        reminderDate = try c.decodeIfPresent(Date.self, forKey: .reminderDate)
        repeatRule = try c.decodeIfPresent(RepeatRule.self, forKey: .repeatRule)
        checkedDate = try c.decodeIfPresent(Date.self, forKey: .checkedDate)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isInbox = try c.decodeIfPresent(Bool.self, forKey: .isInbox) ?? false
        attachedImagesBase64 = try c.decodeIfPresent([String].self, forKey: .attachedImagesBase64) ?? []
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        autoPinWithinDays = try c.decodeIfPresent(Int.self, forKey: .autoPinWithinDays)
        source = try? c.decodeIfPresent(TaskSource.self, forKey: .source)
        externalId = try c.decodeIfPresent(String.self, forKey: .externalId)
        externalURL = try c.decodeIfPresent(String.self, forKey: .externalURL)
        courseName = try c.decodeIfPresent(String.self, forKey: .courseName)
        canceledDate = try c.decodeIfPresent(Date.self, forKey: .canceledDate)
        originDocumentTitle = try c.decodeIfPresent(String.self, forKey: .originDocumentTitle)
    }

    public var isTeamsTask: Bool {
        source == .teams
    }

    /// Calendar days from `referenceDate`'s start-of-day to `deadlineDate`'s start-of-day.
    /// Returns `0` when due today, `1` when due tomorrow, negative when overdue.
    public func daysUntilDeadline(from referenceDate: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let deadlineDate else { return nil }
        let refStart = calendar.startOfDay(for: referenceDate)
        let dueStart = calendar.startOfDay(for: deadlineDate)
        return calendar.dateComponents([.day], from: refStart, to: dueStart).day
    }

    /// True when the task is explicitly pinned OR within its `autoPinWithinDays` window before `deadlineDate`
    /// (e.g., `autoPinWithinDays == 3` auto-pins when under 3 days remain: 2d, 1d, today, or overdue).
    public func isEffectivelyPinned(on referenceDate: Date = Date(), calendar: Calendar = .current) -> Bool {
        if isPinned { return true }
        if let threshold = autoPinWithinDays, threshold > 0,
           let days = daysUntilDeadline(from: referenceDate, calendar: calendar) {
            return days < threshold
        }
        return false
    }

    private static let deadlineShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    private static let deadlineTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// Compact human-readable deadline badge label (e.g. "Due today 23:59", "Due tomorrow", "2d left", "Due 5 Jan", "Overdue").
    public func deadlineCountdownLabel(from referenceDate: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let deadlineDate, let days = daysUntilDeadline(from: referenceDate, calendar: calendar) else {
            return nil
        }
        let comps = calendar.dateComponents([.hour, .minute], from: deadlineDate)
        let hasExplicitTime = (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0
        let timeSuffix = hasExplicitTime ? " \(Self.deadlineTimeFormatter.string(from: deadlineDate))" : ""
        if days < 0 {
            return days == -1 ? "Overdue 1d" : "Overdue \(-days)d"
        }
        switch days {
        case 0:
            return "Due today\(timeSuffix)"
        case 1:
            return "Due tomorrow\(timeSuffix)"
        case 2...6:
            return "\(days)d left"
        default:
            return "Due \(Self.deadlineShortFormatter.string(from: deadlineDate))"
        }
    }

    /// Mirrors Craft's `realmSetTaskProperties`: fills `repeatRule.startDate` from `scheduleDate`
    /// and stamps `checkedDate` when transitioning out of pending.
    public mutating func applyStateTransition(to newState: TaskCompletionState, now: Date = Date()) {
        if var rule = repeatRule, rule.startDate == nil, let sched = scheduleDate {
            rule.startDate = sched
            repeatRule = rule
        }
        switch newState {
        case .pending:
            checkedDate = nil
            canceledDate = nil
        case .completed:
            checkedDate = checkedDate ?? now
            canceledDate = nil
        case .canceled:
            checkedDate = checkedDate ?? now
            canceledDate = canceledDate ?? now
        }
        state = newState
    }
}

public struct ResolvedTaskItem: Identifiable, Hashable, Sendable {
    public var id: String { block.id }
    public var block: Block
    public var documentId: String
    public var documentTitle: String
    public var isInbox: Bool

    public init(block: Block, documentId: String, documentTitle: String, isInbox: Bool) {
        self.block = block
        self.documentId = documentId
        self.documentTitle = documentTitle
        self.isInbox = isInbox
    }
}

public enum TaskScopeFilter: String, Codable, CaseIterable, Sendable {
    case inbox = "Inbox"
    case active = "Active"
    case upcoming = "Upcoming"
    case logbook = "Logbook"
    case all = "All"
}
