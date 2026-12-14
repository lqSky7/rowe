import EventKit
import Observation
import Portal
import SwiftUI
import UIKit
import RoweCore

// MARK: - Event Model & EventKit Manager

struct IOSCalendarEventItem: Identifiable, Hashable, Sendable {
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

struct IOSDayEventsBucket: Sendable {
    var allDay: [IOSCalendarEventItem] = []
    var timed: [IOSCalendarEventItem] = []
}

@MainActor
@Observable
final class IOSEventKitManager {
    var authStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    var eventsByDay: [Date: IOSDayEventsBucket] = [:]
    var isRequesting: Bool = false

    @ObservationIgnored private var eventStore = EKEventStore()
    @ObservationIgnored private var storeChangeObserver: NSObjectProtocol?
    @ObservationIgnored private var observedDate: Date = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored private var wasAuthorized: Bool = false
    @ObservationIgnored private var loadedRange: ClosedRange<Date>?

    var hasAccess: Bool {
        authStatus == .fullAccess || authStatus == .authorized
    }

    func bucket(for date: Date) -> IOSDayEventsBucket {
        let dayStart = Calendar.current.startOfDay(for: date)
        return eventsByDay[dayStart] ?? IOSDayEventsBucket()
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
        let nowAuthorized = (latest == .fullAccess || latest == .authorized)
        // Crucial on iOS 17+: an EKEventStore created BEFORE permission was granted
        // returns empty calendars until recreated/reset after authorization flips to granted.
        if nowAuthorized && !wasAuthorized {
            wasAuthorized = true
            loadedRange = nil
            eventStore = EKEventStore()
            eventStore.refreshSourcesIfNecessary()
        } else if !nowAuthorized {
            wasAuthorized = false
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

    /// Loads a ±21 day window around `date` in a single EventKit query and skips
    /// redundant fetches while swiping inside the already-cached window so day
    /// paging stays locked at 120fps with zero main-thread EventKit IPC stalls.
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

        if !force,
           let range = loadedRange,
           let safeLower = cal.date(byAdding: .day, value: 6, to: range.lowerBound),
           let safeUpper = cal.date(byAdding: .day, value: -6, to: range.upperBound),
           centerStart >= safeLower && centerStart <= safeUpper {
            return
        }

        let radius = 21
        guard let windowStart = cal.date(byAdding: .day, value: -radius, to: centerStart),
              let windowLastDay = cal.date(byAdding: .day, value: radius, to: centerStart),
              let windowEnd = cal.date(byAdding: .day, value: radius + 1, to: centerStart) else {
            return
        }

        let calendars = eventStore.calendars(for: .event)
        let predicate = eventStore.predicateForEvents(
            withStart: windowStart,
            end: windowEnd,
            calendars: calendars.isEmpty ? nil : calendars
        )
        let rawEvents = eventStore.events(matching: predicate)

        var updated = force ? [:] : eventsByDay
        var windowDays: [(start: Date, end: Date)] = []
        windowDays.reserveCapacity(radius * 2 + 1)
        for delta in -radius...radius {
            if let dStart = cal.date(byAdding: .day, value: delta, to: centerStart),
               let dEnd = cal.date(byAdding: .day, value: 1, to: dStart) {
                windowDays.append((dStart, dEnd))
                updated[dStart] = IOSDayEventsBucket()
            }
        }

        for event in rawEvents {
            let safeEnd = max(event.endDate, event.startDate.addingTimeInterval(15 * 60))
            let stableKey = "\(event.eventIdentifier ?? "")|\(event.title ?? "")|\(Int(event.startDate.timeIntervalSince1970))"
            let item = IOSCalendarEventItem(
                id: stableKey,
                title: (event.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? event.title!
                    : "Untitled Event",
                location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines),
                calendarTitle: event.calendar.title,
                startDate: event.startDate,
                endDate: safeEnd,
                isAllDay: event.isAllDay,
                artKind: IOSCalendarEventItem.deterministicArt(for: event.eventIdentifier ?? event.title ?? stableKey)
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
                var bucket = updated[day.start] ?? IOSDayEventsBucket()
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

// MARK: - Overlap Layout Helper

private struct PlacedDayEvent: Identifiable {
    let event: IOSCalendarEventItem
    let startMinute: CGFloat
    let endMinute: CGFloat
    let column: Int
    let totalColumns: Int

    var id: String { event.id }
}

private enum DayTimelineLayout {
    static func place(events: [IOSCalendarEventItem], on day: Date) -> [PlacedDayEvent] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        struct RawSlot {
            let event: IOSCalendarEventItem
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

        // Group into overlapping clusters, then assign columns greedily (Apple Calendar style)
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

// MARK: - Minimal Apple Calendar-Inspired Day View

struct IOSDayCalendarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var onOpenSettings: @MainActor () -> Void

    @State private var eventManager = IOSEventKitManager()
    @State private var anchorDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var scrolledDayOffset: Int? = 0
    @State private var isDatePickerLifted: Bool = false

    private let hourHeight: CGFloat = 68
    private let gutterWidth: CGFloat = 54
    private let dayPageRadius: Int = 180

    private var isDark: Bool { colorScheme == .dark }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: isDark) ? Color.black.opacity(0.90) : .white
    }

    private var activeDayOffset: Int {
        scrolledDayOffset ?? 0
    }

    private func date(forOffset offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: anchorDate) ?? anchorDate
    }

    private var selectedDate: Date {
        date(forOffset: activeDayOffset)
    }

    private var selectedDateBinding: Binding<Date> {
        Binding(
            get: { selectedDate },
            set: { newDate in
                selectDate(newDate, animated: false)
            }
        )
    }

    private func selectDate(_ date: Date, animated: Bool) {
        let normalized = Calendar.current.startOfDay(for: date)
        let diff = Calendar.current.dateComponents([.day], from: anchorDate, to: normalized).day ?? 0
        let apply = {
            if abs(diff) <= dayPageRadius {
                scrolledDayOffset = diff
            } else {
                anchorDate = normalized
                scrolledDayOffset = 0
            }
        }
        if animated {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                apply()
            }
        } else {
            apply()
        }
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    private var isSelectedDateInFuture: Bool {
        let today = Calendar.current.startOfDay(for: Date())
        return selectedDate > today
    }

    private var dayPillTitle: String {
        if Calendar.current.isDateInToday(selectedDate) {
            return "Today · \(selectedDate.formatted(.dateTime.month(.abbreviated).day()))"
        }
        if Calendar.current.isDateInTomorrow(selectedDate) {
            return "Tomorrow · \(selectedDate.formatted(.dateTime.month(.abbreviated).day()))"
        }
        if Calendar.current.isDateInYesterday(selectedDate) {
            return "Yesterday · \(selectedDate.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    var body: some View {
        Group {
            if eventManager.hasAccess {
                authorizedDayBody
            } else {
                permissionPromptBody
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            ToolbarItem(placement: .topBarTrailing) {
                if eventManager.hasAccess && !isToday {
                    Button {
                        IOSHaptics.shared.tap()
                        isDatePickerLifted = false
                        selectDate(Date(), animated: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelectedDateInFuture ? "arrow.uturn.backward" : "arrow.uturn.forward")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("Today")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(resolvedAccent)
                    }
                    .accessibilityLabel("Back to Today")
                }
            }
        }
        .onAppear {
            eventManager.refreshAuthorizationStatus()
            if eventManager.hasAccess {
                eventManager.loadEvents(for: selectedDate, force: true)
            }
            eventManager.startObserving()
        }
        .onDisappear {
            isDatePickerLifted = false
            eventManager.stopObserving()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                eventManager.refreshAuthorizationStatus()
                if eventManager.hasAccess {
                    eventManager.loadEvents(for: selectedDate, force: true)
                }
            } else {
                isDatePickerLifted = false
            }
        }
        .onChange(of: scrolledDayOffset) { oldOffset, newOffset in
            if oldOffset != nil, oldOffset != newOffset, !isDatePickerLifted {
                IOSHaptics.shared.toggle()
            }
            eventManager.loadEvents(for: selectedDate)
        }
        .onChange(of: anchorDate) { _, _ in
            eventManager.loadEvents(for: selectedDate)
        }
    }

    // MARK: - Authorized Paged 1-Day Timeline + Right-Middle Portal Lift Date Wheel

    private var authorizedDayBody: some View {
        let currentBucket = eventManager.bucket(for: selectedDate)
        let totalCount = currentBucket.allDay.count + currentBucket.timed.count

        // 120fps Apple Calendar-style horizontal day paging (lazy: only visible + adjacent day rendered)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(-dayPageRadius...dayPageRadius, id: \.self) { offset in
                    IOSCalendarDayPageView(
                        dayDate: date(forOffset: offset),
                        eventManager: eventManager,
                        hourHeight: hourHeight,
                        gutterWidth: gutterWidth,
                        resolvedAccent: resolvedAccent,
                        onAccentForeground: onAccentForeground,
                        isDark: isDark,
                        reduceMotion: store.settings.reduceAnimations,
                        isQuickOpenPresented: $store.isQuickOpenPresented
                    )
                    .containerRelativeFrame(.horizontal)
                    .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolledDayOffset)
        // Floating Liquid Glass Day Header overlaid above the scrolling timeline
        .overlay(alignment: .top) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(dayPillTitle)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.22), value: activeDayOffset)

                Spacer()

                Text("\(totalCount) \(totalCount == 1 ? "event" : "events")")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.22), value: totalCount)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .roweIOSGlassCapsule(interactive: false)
            .padding(.horizontal, 14)
            .padding(.top, 4)
        }
        // Portal Lift vertical date wheel docked at right-aligned middle of screen over the calendar
        .overlay(alignment: .trailing) {
            IOSLiftToolbarDatePicker(
                selection: selectedDateBinding,
                isExpanded: $isDatePickerLifted,
                vertical: true,
                accentColor: resolvedAccent
            )
            .padding(.trailing, 12)
        }
    }

    // MARK: - Permission Empty State

    private var permissionPromptBody: some View {
        let isDenied = eventManager.authStatus == .denied || eventManager.authStatus == .restricted
        return VStack {
            Spacer()
            RoweIsometricEmptyStateView(
                kind: .tasksClear,
                title: isDenied ? "Calendar Access Off" : "View Your Day",
                subtitleHeadline: isDenied ? "Enable access in iOS Settings." : "Connect Apple Calendar.",
                message: isDenied
                    ? "Allow Rowe to read your Apple Calendar in Settings to see today's schedule."
                    : "Rowe only reads your events to show one minimal day at a time.",
                actionTitle: isDenied ? "Open Settings" : "Allow Calendar Access",
                isPaused: store.settings.reduceAnimations
            ) {
                IOSHaptics.shared.tap()
                if isDenied {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } else {
                    Task {
                        await eventManager.requestAccess(thenLoad: selectedDate)
                    }
                }
            }
            Spacer()
        }
        .padding(.bottom, 80)
    }
}

// MARK: - Single Day Timeline Page

private struct IOSCalendarDayPageView: View {
    let dayDate: Date
    let eventManager: IOSEventKitManager
    let hourHeight: CGFloat
    let gutterWidth: CGFloat
    let resolvedAccent: Color
    let onAccentForeground: Color
    let isDark: Bool
    let reduceMotion: Bool
    @Binding var isQuickOpenPresented: Bool

    @State private var hasAutoScrolled: Bool = false

    private var isToday: Bool {
        Calendar.current.isDateInToday(dayDate)
    }

    var body: some View {
        let bucket = eventManager.bucket(for: dayDate)
        let placed = DayTimelineLayout.place(events: bucket.timed, on: dayDate)

        Group {
            if isToday {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    pageContent(now: context.date, allDayEvents: bucket.allDay, placed: placed)
                }
            } else {
                pageContent(now: Date(), allDayEvents: bucket.allDay, placed: placed)
            }
        }
    }

    private func pageContent(now: Date, allDayEvents: [IOSCalendarEventItem], placed: [PlacedDayEvent]) -> some View {
        let activeEvent = isToday ? placed.first(where: { now >= $0.event.startDate && now < $0.event.endDate })?.event : nil

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    if let activeEvent {
                        nowBanner(for: activeEvent)
                            .padding(.horizontal, 16)
                            .padding(.top, 2)
                            .padding(.bottom, 6)
                    }

                    if !allDayEvents.isEmpty {
                        allDayStrip(events: allDayEvents)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    }

                    ZStack(alignment: .topLeading) {
                        // 24-hour Apple Calendar grid
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { hour in
                                hourRow(hour: hour)
                                    .id("hour-\(hour)")
                            }
                        }

                        // Placed timed event cards
                        GeometryReader { geo in
                            let trackX = gutterWidth + 8
                            let trackWidth = max(120, geo.size.width - trackX - 14)

                            ForEach(placed) { slot in
                                let colWidth = trackWidth / CGFloat(slot.totalColumns)
                                let cardX = trackX + CGFloat(slot.column) * colWidth
                                let cardW = max(60, colWidth - (slot.totalColumns > 1 ? 4 : 0))
                                let cardY = (slot.startMinute / 60.0) * hourHeight
                                let cardH = max(38, ((slot.endMinute - slot.startMinute) / 60.0) * hourHeight - 2)
                                let isCurrent = isToday && now >= slot.event.startDate && now < slot.event.endDate
                                let isPast = isToday && now >= slot.event.endDate

                                eventCard(
                                    event: slot.event,
                                    height: cardH,
                                    isCurrent: isCurrent,
                                    isPast: isPast
                                )
                                .frame(width: cardW, height: cardH)
                                .offset(x: cardX, y: cardY)
                            }

                            // Live accent current-time indicator bar (Today only)
                            if isToday {
                                let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
                                let minutesNow = CGFloat((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
                                let lineY = (minutesNow / 60.0) * hourHeight
                                currentTimeAccentBar(now: now, width: geo.size.width)
                                    .offset(y: lineY - 9)
                            }
                        }
                        .frame(height: hourHeight * 24)
                    }
                    .padding(.top, 10)
                }
                .padding(.top, 58)
                .padding(.bottom, 120)
            }
            .iosPullDownToSearch(isPresented: $isQuickOpenPresented, reduceMotion: reduceMotion)
            .onAppear {
                scrollToRelevantHour(proxy: proxy, placed: placed, now: now)
            }
        }
    }

    private func scrollToRelevantHour(proxy: ScrollViewProxy, placed: [PlacedDayEvent], now: Date) {
        guard !hasAutoScrolled else { return }
        hasAutoScrolled = true
        let targetHour: Int
        if isToday {
            let currentHour = Calendar.current.component(.hour, from: now)
            targetHour = max(0, currentHour - 2)
        } else if let first = placed.first {
            targetHour = max(0, Int(first.startMinute / 60.0) - 1)
        } else {
            targetHour = 8
        }
        DispatchQueue.main.async {
            proxy.scrollTo("hour-\(targetHour)", anchor: .top)
        }
    }

    private func nowBanner(for event: IOSCalendarEventItem) -> some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(resolvedAccent)
                .frame(width: 4, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text("NOW")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(resolvedAccent)
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(timeRangeText(start: event.startDate, end: event.endDate))
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(resolvedAccent.opacity(isDark ? 0.14 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(resolvedAccent.opacity(0.28), lineWidth: 0.75)
                )
        )
    }

    private func allDayStrip(events: [IOSCalendarEventItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(events) { event in
                    HStack(spacing: 6) {
                        RoweIsometricArtwork(
                            kind: event.artKind,
                            size: 18,
                            isPaused: reduceMotion
                        )
                        Text(event.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(isDark ? 0.10 : 0.055))
                    )
                }
            }
        }
    }

    private func hourRow(hour: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(hourLabel(hour))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
                .frame(width: gutterWidth, alignment: .trailing)
                .offset(y: -6)

            Rectangle()
                .fill(Color.primary.opacity(isDark ? 0.09 : 0.07))
                .frame(height: 0.5)
                .frame(maxWidth: .infinity)
        }
        .frame(height: hourHeight, alignment: .top)
        .padding(.trailing, 14)
    }

    private func currentTimeAccentBar(now: Date, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(now.formatted(.dateTime.hour().minute()))
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(onAccentForeground)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(resolvedAccent))
                .frame(width: gutterWidth + 2, alignment: .trailing)

            Circle()
                .fill(resolvedAccent)
                .frame(width: 7, height: 7)

            Rectangle()
                .fill(resolvedAccent)
                .frame(height: 2)
                .frame(maxWidth: .infinity)
        }
        .frame(width: width - 10, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func eventCard(
        event: IOSCalendarEventItem,
        height: CGFloat,
        isCurrent: Bool,
        isPast: Bool
    ) -> some View {
        let isCompact = height < 54
        let artSize: CGFloat = height >= 84 ? 44 : (height >= 54 ? 32 : 22)

        return HStack(spacing: 0) {
            // Left vertical bar — highlighted in resolvedAccent when this is the active event
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isCurrent ? resolvedAccent : Color.primary.opacity(isDark ? 0.28 : 0.22))
                .frame(width: isCurrent ? 3.5 : 2.5)
                .padding(.vertical, 5)
                .padding(.leading, 5)

            HStack(alignment: isCompact ? .center : .top, spacing: 8) {
                VStack(alignment: .leading, spacing: isCompact ? 0 : 2) {
                    HStack(spacing: 5) {
                        Text(event.title)
                            .font(.system(size: isCompact ? 12.5 : 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(isCompact ? 1 : 2)

                        if isCurrent {
                            Circle()
                                .fill(resolvedAccent)
                                .frame(width: 6, height: 6)
                        }
                    }

                    if !isCompact {
                        Text(timeRangeText(start: event.startDate, end: event.endDate))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(isCurrent ? resolvedAccent : .secondary)
                            .lineLimit(1)
                    }

                    if height >= 74, let loc = event.location, !loc.isEmpty {
                        Text(loc)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Deterministic pure black-and-white isometric artwork assigned to each event card
                RoweIsometricArtwork(
                    kind: event.artKind,
                    size: artSize,
                    isPaused: reduceMotion
                )
                .opacity(isCurrent ? 0.92 : 0.60)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, isCompact ? 4 : 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    isCurrent
                        ? resolvedAccent.opacity(isDark ? 0.17 : 0.10)
                        : Color.primary.opacity(isDark ? 0.07 : 0.045)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isCurrent
                                ? resolvedAccent.opacity(0.35)
                                : Color.primary.opacity(isDark ? 0.09 : 0.06),
                            lineWidth: isCurrent ? 1.0 : 0.6
                        )
                )
        )
        .opacity(isPast ? 0.56 : 1.0)
    }

    private func hourLabel(_ hour: Int) -> String {
        if hour == 0 { return "12 AM" }
        if hour < 12 { return "\(hour) AM" }
        if hour == 12 { return "12 PM" }
        return "\(hour - 12) PM"
    }

    private func timeRangeText(start: Date, end: Date) -> String {
        "\(start.formatted(.dateTime.hour().minute())) – \(end.formatted(.dateTime.hour().minute()))"
    }
}
