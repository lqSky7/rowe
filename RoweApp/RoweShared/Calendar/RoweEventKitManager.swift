import EventKit
import Observation
import RoweCore
import SwiftUI

// MARK: - Event Model & EventKit Manager

struct RoweCalendarEvent: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let location: String?
    let calendarTitle: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let artKind: RoweIsometricKind

    private static let artPool: [RoweIsometricKind] = [
        .documents,
        .tasksClear,
        .sharedSpace,
        .connections,
        .mcpNode,
        .apiNode,
        .syncOrbit,
        .focusPatterns,
        .spaceStats,
        .welcome,
        .pinboardEmpty,
        .foldersEmpty,
        .attachmentsEmpty,
        .globalSearch
    ]

    static func deterministicArt(for seed: String) -> RoweIsometricKind {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return artPool[Int(hash % UInt64(artPool.count))]
    }
}

struct CalendarDayBucket: Sendable {
    var allDay: [RoweCalendarEvent] = []
    var timed: [RoweCalendarEvent] = []
}

struct PlacedDayEvent: Identifiable {
    let event: RoweCalendarEvent
    let startMinute: CGFloat
    let endMinute: CGFloat
    let column: Int
    let totalColumns: Int

    var id: String { event.id }
}

enum RoweDayTimelineLayout {
    static func place(events: [RoweCalendarEvent], on day: Date) -> [PlacedDayEvent] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        struct RawSlot {
            let event: RoweCalendarEvent
            let startMin: CGFloat
            let endMin: CGFloat
        }

        let slots: [RawSlot] = events.compactMap { event in
            let clampedStart = max(event.startDate, dayStart)
            let clampedEnd = min(event.endDate, dayEnd)
            let sMin = CGFloat(clampedStart.timeIntervalSince(dayStart) / 60.0)
            let eMin = max(sMin + 24, CGFloat(clampedEnd.timeIntervalSince(dayStart) / 60.0))
            return RawSlot(event: event, startMin: sMin, endMin: min(1440, eMin))
        }

        guard !slots.isEmpty else { return [] }

        var result: [PlacedDayEvent] = []
        var cluster: [RawSlot] = []
        var clusterMaxEnd: CGFloat = -1

        func flushCluster() {
            guard !cluster.isEmpty else { return }
            var colEndTimes: [CGFloat] = []
            var assigned: [(RawSlot, Int)] = []

            for slot in cluster {
                if let reusableCol = colEndTimes.firstIndex(where: { $0 <= slot.startMin }) {
                    colEndTimes[reusableCol] = slot.endMin
                    assigned.append((slot, reusableCol))
                } else {
                    let newCol = colEndTimes.count
                    colEndTimes.append(slot.endMin)
                    assigned.append((slot, newCol))
                }
            }

            let colCount = max(1, colEndTimes.count)
            for (slot, col) in assigned {
                result.append(
                    PlacedDayEvent(
                        event: slot.event,
                        startMinute: slot.startMin,
                        endMinute: slot.endMin,
                        column: col,
                        totalColumns: colCount
                    )
                )
            }
            cluster.removeAll()
            clusterMaxEnd = -1
        }

        for slot in slots {
            if cluster.isEmpty || slot.startMin < clusterMaxEnd {
                cluster.append(slot)
                clusterMaxEnd = max(clusterMaxEnd, slot.endMin)
            } else {
                flushCluster()
                cluster.append(slot)
                clusterMaxEnd = slot.endMin
            }
        }
        flushCluster()

        return result
    }
}

/// The store, EKCalendar and EKEvent instances stay on a single serial executor.
/// Only Sendable values cross back into SwiftUI.
actor CalendarReader {
    private lazy var store: EKEventStore = {
        // This reader is created *after* full access is granted, never by constructing
        // a SwiftUI view. Refresh once for each authorization lifetime, off the UI thread.
        let store = EKEventStore()
        store.refreshSourcesIfNecessary()
        return store
    }()

    private func makeItem(_ event: EKEvent, end: Date) -> RoweCalendarEvent {
        let stableKey = "\(event.eventIdentifier ?? "")|\(event.title ?? "")|\(Int(event.startDate.timeIntervalSince1970))"
        return RoweCalendarEvent(
            id: stableKey,
            title: (event.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? event.title! : "Untitled Event",
            location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines),
            calendarTitle: event.calendar.title,
            startDate: event.startDate,
            endDate: end,
            isAllDay: event.isAllDay,
            artKind: RoweCalendarEvent.deterministicArt(for: event.eventIdentifier ?? event.title ?? stableKey)
        )
    }

    /// iPhone Home's ambient pill only needs non-all-day events for this day.
    func ambientEvents(in day: DateInterval) -> [RoweCalendarEvent] {
        guard !Task.isCancelled else { return [] }
        let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .map { makeItem($0, end: max($0.endDate, $0.startDate.addingTimeInterval(15 * 60))) }
            .sorted { $0.startDate < $1.startDate }
    }

    fileprivate func read(month: DateInterval, calendar cal: Calendar) -> CalendarSnapshot? {
        guard !Task.isCancelled,
              let start = cal.date(byAdding: .day, value: -7, to: month.start),
              let end = cal.date(byAdding: .day, value: 7, to: month.end),
              let index = CalendarDayIndex(start: start, end: end, calendar: cal) else { return nil }
        let calendars = store.calendars(for: .event)
        let predicate = store.predicateForEvents(withStart: start, end: end,
                                                  calendars: calendars.isEmpty ? nil : calendars)
        let raw = store.events(matching: predicate)
        var buckets: [Date: CalendarDayBucket] = [:]
        var monthIDs = Set<String>()
        for event in raw {
            guard !Task.isCancelled else { return nil }
            let safeEnd = max(event.endDate, event.startDate)
            let slots = index.overlappingDays(start: event.startDate, end: safeEnd, allDay: event.isAllDay)
            guard !slots.isEmpty else { continue }
            let item = makeItem(event, end: safeEnd)
            if index.boundaries[slots.lowerBound] < month.end && index.boundaries[slots.upperBound] > month.start {
                monthIDs.insert(item.id)
            }
            for slot in slots {
                let day = index.boundaries[slot]
                if item.isAllDay { buckets[day, default: .init()].allDay.append(item) }
                else { buckets[day, default: .init()].timed.append(item) }
            }
        }
        for day in index.boundaries.dropLast() where buckets[day] != nil {
            buckets[day]?.allDay.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            buckets[day]?.timed.sort {
                $0.startDate != $1.startDate ? $0.startDate < $1.startDate : $0.endDate < $1.endDate
            }
        }
        return CalendarSnapshot(month: month, days: buckets, count: monthIDs.count)
    }
}

fileprivate struct CalendarSnapshot: Sendable {
    let month: DateInterval
    let days: [Date: CalendarDayBucket]
    let count: Int
}

@MainActor
@Observable
final class RoweEventKitManager {
    private(set) var authStatus = EKEventStore.authorizationStatus(for: .event)
    private(set) var isRequesting = false
    private var snapshot: CalendarSnapshot?
    @ObservationIgnored private var reader = CalendarReader()
    @ObservationIgnored private var storeChangeObserver: NSObjectProtocol?
    @ObservationIgnored private var observedDate = Date()
    @ObservationIgnored private var pendingMonth: DateInterval?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var revision: UInt = 0

    var hasAccess: Bool { authStatus == .fullAccess }

    func bucket(for date: Date) -> CalendarDayBucket {
        snapshot?.days[Calendar.current.startOfDay(for: date)] ?? CalendarDayBucket()
    }

    func count(forMonthStarting start: Date) -> Int? {
        guard let snapshot, snapshot.month.start == start else { return nil }
        return snapshot.count
    }

    func startObserving(for date: Date) {
        observedDate = date
        guard storeChangeObserver == nil else { return }
        storeChangeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.storeChangeObserver != nil else { return }
                self.loadEvents(for: self.observedDate, force: true)
            }
        }
        loadEvents(for: date, force: true)
    }

    func stopObserving() {
        if let observer = storeChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            storeChangeObserver = nil
        }
        cancelLoad()
    }

    private func cancelLoad() {
        revision &+= 1
        loadTask?.cancel()
        loadTask = nil
        pendingMonth = nil
    }

    private func refreshAuthorizationStatus() {
        let latest = EKEventStore.authorizationStatus(for: .event)
        if latest != authStatus {
            authStatus = latest
            cancelLoad()
            snapshot = nil
            reader = CalendarReader()
        }
    }

    func requestAccess() async {
        guard !isRequesting else { return }
        isRequesting = true
        defer { isRequesting = false }
        let permissionStore = EKEventStore()
        _ = try? await permissionStore.requestFullAccessToEvents()
        refreshAuthorizationStatus()
        // The user may have paged, backgrounded, or left the Calendar while the prompt was up.
        if storeChangeObserver != nil { loadEvents(for: observedDate, force: true) }
    }

    func loadEvents(for date: Date, force: Bool = false) {
        observedDate = date
        guard storeChangeObserver != nil else { return }
        refreshAuthorizationStatus()
        let cal = Calendar.current
        guard hasAccess, let month = cal.dateInterval(of: .month, for: date) else { return }
        if !force, pendingMonth == month { return }
        if !force, snapshot?.month == month {
            if pendingMonth != nil { cancelLoad() }
            return
        }

        cancelLoad()
        let token = revision
        pendingMonth = month
        loadTask = Task { [weak self, reader] in
            // Coalesce a burst of store notifications or wheel notches into the latest
            // visible month. EventKit's synchronous fetch cannot itself be interrupted.
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            let result = await reader.read(month: month, calendar: cal)
            guard !Task.isCancelled, let self, self.revision == token else { return }
            self.refreshAuthorizationStatus()
            guard self.revision == token, self.hasAccess else { return }
            self.pendingMonth = nil
            self.loadTask = nil
            if let result { self.snapshot = result }
        }
    }
}
