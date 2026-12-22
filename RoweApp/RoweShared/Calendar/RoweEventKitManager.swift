import EventKit
import Observation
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

@MainActor
@Observable
final class RoweEventKitManager {
    var authStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    var eventsByDay: [Date: CalendarDayBucket] = [:]
    var isRequesting: Bool = false

    @ObservationIgnored private var eventStore = EKEventStore()
    @ObservationIgnored private var storeChangeObserver: NSObjectProtocol?
    @ObservationIgnored private var observedDate: Date = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored private var wasAuthorized: Bool = false
    @ObservationIgnored private var loadedRange: ClosedRange<Date>?

    var hasAccess: Bool {
        authStatus == .fullAccess
    }

    func bucket(for date: Date) -> CalendarDayBucket {
        let dayStart = Calendar.current.startOfDay(for: date)
        return eventsByDay[dayStart] ?? CalendarDayBucket()
    }

    init() {
        refreshAuthorizationStatus()
        wasAuthorized = hasAccess
    }

    func startObserving() {
        stopObserving()
        storeChangeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.loadEvents(for: self.observedDate, force: true)
            }
        }
    }

    func stopObserving() {
        if let observer = storeChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            storeChangeObserver = nil
        }
    }

    func refreshAuthorizationStatus() {
        let latest = EKEventStore.authorizationStatus(for: .event)
        authStatus = latest
        let nowAuthorized = (latest == .fullAccess)
        // Crucial on iOS 17+: an EKEventStore created BEFORE permission was granted
        // returns empty calendars until recreated/reset after authorization flips to granted.
        if nowAuthorized && !wasAuthorized {
            wasAuthorized = true
            loadedRange = nil
            eventStore = EKEventStore()
            eventStore.refreshSourcesIfNecessary()
        } else if !nowAuthorized {
            wasAuthorized = false
            eventsByDay = [:]
            loadedRange = nil
        }
    }

    func requestAccess(thenLoad date: Date) async {
        guard !isRequesting else { return }
        isRequesting = true
        defer { isRequesting = false }
        var granted = false
        do {
            granted = try await eventStore.requestFullAccessToEvents()
        } catch {
            granted = false
        }
        if granted {
            eventStore = EKEventStore()
            eventStore.refreshSourcesIfNecessary()
            wasAuthorized = true
            loadedRange = nil
        }
        refreshAuthorizationStatus()
        if hasAccess {
            loadEvents(for: date, force: true)
        }
    }

    /// Keep the full displayed month and adjacent timeline pages in one bounded cache.
    func loadEvents(for date: Date, force: Bool = false) {
        let cal = Calendar.current
        let centerStart = cal.startOfDay(for: date)
        observedDate = centerStart
        refreshAuthorizationStatus()
        guard hasAccess else {
            eventsByDay = [:]
            loadedRange = nil
            return
        }

        guard let month = cal.dateInterval(of: .month, for: centerStart),
              let windowStart = cal.date(byAdding: .day, value: -7, to: month.start),
              let windowEnd = cal.date(byAdding: .day, value: 7, to: month.end),
              let windowLastDay = cal.date(byAdding: .day, value: -1, to: windowEnd) else { return }
        if !force, loadedRange == windowStart...windowLastDay { return }

        let calendars = eventStore.calendars(for: .event)
        let predicate = eventStore.predicateForEvents(
            withStart: windowStart,
            end: windowEnd,
            calendars: calendars.isEmpty ? nil : calendars
        )
        let rawEvents = eventStore.events(matching: predicate)

        var updated: [Date: CalendarDayBucket] = [:]
        var windowDays: [(start: Date, end: Date)] = []
        for delta in 0..<(cal.dateComponents([.day], from: windowStart, to: windowEnd).day ?? 0) {
            if let dStart = cal.date(byAdding: .day, value: delta, to: windowStart),
               let dEnd = cal.date(byAdding: .day, value: 1, to: dStart) {
                windowDays.append((dStart, dEnd))
                updated[dStart] = CalendarDayBucket()
            }
        }

        for event in rawEvents {
            let safeEnd = max(event.endDate, event.startDate)
            let stableKey = "\(event.eventIdentifier ?? "")|\(event.title ?? "")|\(Int(event.startDate.timeIntervalSince1970))"
            let item = RoweCalendarEvent(
                id: stableKey,
                title: (event.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? event.title!
                    : "Untitled Event",
                location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines),
                calendarTitle: event.calendar.title,
                startDate: event.startDate,
                endDate: safeEnd,
                isAllDay: event.isAllDay,
                artKind: RoweCalendarEvent.deterministicArt(for: event.eventIdentifier ?? event.title ?? stableKey)
            )
            for day in windowDays {
                let intersects: Bool
                if event.isAllDay {
                    intersects = event.startDate < day.end && event.endDate > day.start
                } else {
                    intersects = (event.startDate < day.end && safeEnd > day.start)
                        || (event.startDate >= day.start && event.startDate < day.end)
                }
                guard intersects else { continue }
                var bucket = updated[day.start] ?? CalendarDayBucket()
                if item.isAllDay {
                    bucket.allDay.append(item)
                } else {
                    bucket.timed.append(item)
                }
                updated[day.start] = bucket
            }
        }

        for day in windowDays {
            guard var bucket = updated[day.start] else { continue }
            bucket.allDay.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            bucket.timed.sort {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return $0.endDate < $1.endDate
            }
            updated[day.start] = bucket
        }

        loadedRange = windowStart...windowLastDay
        eventsByDay = updated
    }
}
