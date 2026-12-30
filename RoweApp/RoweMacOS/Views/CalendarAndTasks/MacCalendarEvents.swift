import AppKit
import EventKit
import RoweCore
import SwiftUI

struct CalendarSectionPicker: View {
    @Binding var showEvents: Bool
    var reduceMotion: Bool = false

    private var animatedSelection: Binding<Bool> {
        Binding(
            get: { showEvents },
            set: { next in
                guard next != showEvents else { return }
                HapticsManager.shared.tap()
                let anim: Animation = reduceMotion
                    ? .easeInOut(duration: 0.16)
                    : .spring(duration: 0.34, bounce: -0.08)
                withAnimation(anim) {
                    showEvents = next
                }
            }
        )
    }

    var body: some View {
        LiquidGlassSegmentedControl(
            items: [true, false],
            selection: animatedSelection,
            height: 32
        ) { $0 ? "Events" : "Tasks" }
        .frame(width: 154)
    }
}

struct MacCalendarEvents: View {
    let store: WorkspaceStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var phase
    @RoweMacReducedMotion private var macMotionReduced
    @State private var calendarIsVisible = false
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    @State private var eventManager = RoweEventKitManager()
    @State private var showDatePickerPopover = false
    @State private var scrollRequestID = UUID()

    private let hourHeight: CGFloat = 68
    private let gutterWidth: CGFloat = 62

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { macMotionReduced }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: isDark) ? Color.black.opacity(0.90) : .white
    }

    private var isToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    private var isSelectedDateInFuture: Bool {
        selectedDate > Calendar.current.startOfDay(for: Date())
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

    private func shiftDay(by delta: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        HapticsManager.shared.tap()
        let anim: Animation = reduceMotion ? .easeInOut(duration: 0.14) : .spring(duration: 0.28, bounce: -0.06)
        withAnimation(anim) {
            selectedDate = Calendar.current.startOfDay(for: next)
        }
        scrollRequestID = UUID()
    }

    private func selectDay(_ date: Date) {
        let normalized = Calendar.current.startOfDay(for: date)
        guard normalized != selectedDate else { return }
        HapticsManager.shared.tap()
        let anim: Animation = reduceMotion ? .easeInOut(duration: 0.14) : .spring(duration: 0.28, bounce: -0.06)
        withAnimation(anim) {
            selectedDate = normalized
        }
        scrollRequestID = UUID()
    }

    var body: some View {
        Group {
            if eventManager.hasAccess {
                authorizedDayBody
            } else {
                permissionPromptBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            calendarIsVisible = true
            if phase == .active { eventManager.startObserving(for: selectedDate) }
        }
        .onDisappear {
            calendarIsVisible = false
            eventManager.stopObserving()
        }
        .onChange(of: selectedDate) { _, day in
            eventManager.loadEvents(for: day)
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active, calendarIsVisible {
                eventManager.startObserving(for: selectedDate)
            } else {
                eventManager.stopObserving()
            }
        }
    }

    // MARK: - Authorized 1-Day Timeline (Ported from iOS Day Calendar View)

    private var authorizedDayBody: some View {
        let bucket = eventManager.bucket(for: selectedDate)
        let placed = RoweDayTimelineLayout.place(events: bucket.timed, on: selectedDate)
        let totalCount = bucket.allDay.count + bucket.timed.count

        return VStack(spacing: 0) {
            // Floating Liquid Glass Day Navigation Bar
            dayControlBar(totalCount: totalCount)
                .frame(maxWidth: 820)
                .padding(.horizontal, 36)
                .padding(.top, 8)
                .padding(.bottom, 6)

            Group {
                if isToday {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        timelineScrollContent(now: context.date, allDayEvents: bucket.allDay, placed: placed)
                    }
                } else {
                    timelineScrollContent(now: Date(), allDayEvents: bucket.allDay, placed: placed)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dayControlBar(totalCount: Int) -> some View {
        HStack(spacing: 10) {
            Button {
                shiftDay(by: -1)
            } label: {
                RoweIcon("chevron.left", size: 12, weight: .semibold)
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Previous Day")

            Button {
                showDatePickerPopover.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(dayPillTitle)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    RoweIcon("calendar", size: 12.5, weight: .medium)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 30)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDatePickerPopover, arrowEdge: .bottom) {
                VStack(spacing: 10) {
                    DatePicker(
                        "Select Date",
                        selection: Binding(
                            get: { selectedDate },
                            set: { newDate in
                                selectDay(newDate)
                                showDatePickerPopover = false
                            }
                        ),
                        displayedComponents: [.date]
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                }
                .padding(12)
            }

            Button {
                shiftDay(by: 1)
            } label: {
                RoweIcon("chevron.right", size: 12, weight: .semibold)
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Next Day")

            Spacer(minLength: 8)

            if !isToday {
                Button {
                    selectDay(Date())
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon(isSelectedDateInFuture ? "arrow.uturn.backward" : "arrow.uturn.forward", size: 11, weight: .bold)
                        Text("Today")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(resolvedAccent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(Capsule().fill(resolvedAccent.opacity(isDark ? 0.16 : 0.10)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            Text("\(totalCount) \(totalCount == 1 ? "event" : "events")")
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .padding(.trailing, 6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(isDark ? 0.12 : 0.08), lineWidth: 0.75)
                )
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selectedDate)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: totalCount)
    }

    private func timelineScrollContent(now: Date, allDayEvents: [RoweCalendarEvent], placed: [PlacedDayEvent]) -> some View {
        let activeEvent = isToday ? placed.first(where: { now >= $0.event.startDate && now < $0.event.endDate })?.event : nil

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 0) {
                    if let activeEvent {
                        nowBanner(for: activeEvent)
                            .padding(.bottom, 10)
                    }

                    if !allDayEvents.isEmpty {
                        allDayStrip(events: allDayEvents)
                            .padding(.bottom, 10)
                    }

                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { hour in
                                hourRow(hour: hour)
                                    .id("mac-hour-\(hour)")
                            }
                        }

                        GeometryReader { geo in
                            let trackX = gutterWidth + 10
                            let trackWidth = max(180, geo.size.width - trackX - 10)

                            ForEach(placed) { slot in
                                let colWidth = trackWidth / CGFloat(slot.totalColumns)
                                let cardX = trackX + CGFloat(slot.column) * colWidth
                                let cardW = max(80, colWidth - (slot.totalColumns > 1 ? 6 : 0))
                                let cardY = (slot.startMinute / 60.0) * hourHeight
                                let cardH = max(40, ((slot.endMinute - slot.startMinute) / 60.0) * hourHeight - 3)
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
                .frame(maxWidth: 820)
                .padding(.horizontal, 36)
                .padding(.top, 6)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                scrollToRelevantHour(proxy: proxy, placed: placed, now: now)
            }
            .onChange(of: scrollRequestID) { _, _ in
                scrollToRelevantHour(proxy: proxy, placed: placed, now: now)
            }
        }
    }

    private func scrollToRelevantHour(proxy: ScrollViewProxy, placed: [PlacedDayEvent], now: Date) {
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
            proxy.scrollTo("mac-hour-\(targetHour)", anchor: .top)
        }
    }

    private func nowBanner(for event: RoweCalendarEvent) -> some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(resolvedAccent)
                .frame(width: 4, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text("NOW")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(resolvedAccent)
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(timeRangeText(start: event.startDate, end: event.endDate))
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(resolvedAccent.opacity(isDark ? 0.14 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(resolvedAccent.opacity(0.28), lineWidth: 0.75)
                )
        )
    }

    private func allDayStrip(events: [RoweCalendarEvent]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(events) { event in
                    HStack(spacing: 6) {
                        RoweIsometricArtwork(
                            kind: event.artKind,
                            size: 18,
                            isPaused: true
                        )
                        Text(event.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 11)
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
        HStack(alignment: .top, spacing: 10) {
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
    }

    private func currentTimeAccentBar(now: Date, width: CGFloat) -> some View {
        HStack(spacing: 5) {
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
        .frame(width: width - 4, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func eventCard(
        event: RoweCalendarEvent,
        height: CGFloat,
        isCurrent: Bool,
        isPast: Bool
    ) -> some View {
        let isCompact = height < 54
        let artSize: CGFloat = height >= 84 ? 44 : (height >= 54 ? 32 : 22)

        return HStack(spacing: 0) {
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

                RoweIsometricArtwork(
                    kind: event.artKind,
                    size: artSize,
                    isPaused: true
                )
                .opacity(isCurrent ? 0.92 : 0.60)
            }
            .padding(.horizontal, 10)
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

    // MARK: - Permission Empty State

    private var permissionPromptBody: some View {
        let isDenied = eventManager.authStatus == .denied || eventManager.authStatus == .restricted
        return VStack {
            Spacer()
            RoweIsometricEmptyStateView(
                kind: .tasksClear,
                title: isDenied ? "Calendar Access Off" : "View Your Day",
                subtitleHeadline: isDenied ? "Enable access in System Settings." : "Connect Apple Calendar.",
                message: isDenied
                    ? "Allow Rowe to read your Apple Calendar in Privacy & Security settings to see today's schedule."
                    : "View your Apple Calendar events in Rowe.",
                actionTitle: isDenied ? "Open System Settings" : "Allow Calendar Access",
                isPaused: reduceMotion
            ) {
                HapticsManager.shared.tap()
                if isDenied {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                        NSWorkspace.shared.open(url)
                    }
                } else {
                    Task {
                        await eventManager.requestAccess()
                    }
                }
            }
            Spacer()
        }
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
