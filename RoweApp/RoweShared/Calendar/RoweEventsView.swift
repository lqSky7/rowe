import EventKit
import RoweCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

private enum CalendarLens: Int, CaseIterable {
    case wheel, poster, year, month, day
    var title: String { ["Month wheel", "Month cover", "Year", "Month", "Agenda"][rawValue] }
    var symbol: String { ["dial.medium", "rectangle.split.3x1", "square.grid.3x3", "calendar", "list.bullet"][rawValue] }
}

struct RoweEventsView: View {
    let store: WorkspaceStore
    let manager: RoweEventKitManager
    @Binding var date: Date
    @State private var lens = CalendarLens.wheel
    @State private var expanded: String?
    @State private var turns = 0
    @State private var rotation = 0.0
    @State private var lastAngle: Double?
    @Namespace private var cards
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.openURL) private var openURL

    private var calm: Bool { reduced || store.settings.reduceAnimations }
    private var pageSettle: Animation? { calm ? nil : .spring(.rowePanel(duration: 0.42)) }
    private var spring: Animation? { calm ? nil : .spring(response: 0.48, dampingFraction: 0.83) }
    private var cal: Calendar { .autoupdatingCurrent }
    private var month: Int { cal.component(.month, from: date) - 1 }
    private var first: Date { cal.dateInterval(of: .month, for: date)?.start ?? date }
    private var days: [Date] {
        let calendar = cal
        let start = first
        return (0..<(calendar.range(of: .day, in: .month, for: date)?.count ?? 0)).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start)
        }
    }
    private var offset: Int { (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7 }
    private var events: [RoweCalendarEvent] { items(date) }
    private func items(_ day: Date) -> [RoweCalendarEvent] {
        let bucket = manager.bucket(for: day)
        return bucket.allDay + bucket.timed
    }
    private var theme: Color { CalendarPaper.tint(month) }
    private var summary: String {
        let dayCount = cal.range(of: .day, in: .month, for: date)?.count ?? 0
        guard manager.hasAccess, let count = manager.count(forMonthStarting: first) else { return "\(dayCount) days" }
        return "\(dayCount) days, \(count) \(count == 1 ? "event" : "events")"
    }

    var body: some View {
        VStack(spacing: 10) {
            controls
            if !manager.hasAccess { connect }
            GeometryReader { geo in
                ScrollView {
                    ZStack {
                        switch lens {
                        case .wheel: wheel(geo.size)
                        case .poster: cover(geo.size)
                        case .year, .month: grid(geo.size)
                        case .day: agenda(geo.size)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .id(lens == .day)
                .transition(calm ? .identity : .scale(scale: 0.92).combined(with: .opacity))
                .simultaneousGesture(swipe, isEnabled: lens != .wheel && expanded == nil)
            }
        }
        .fontDesign(.rounded)
        .buttonStyle(.plain)
        .frame(maxWidth: 820)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: month)
        #endif
        .onChange(of: expanded.map { id in !events.contains { $0.id == id } } ?? false) { _, isMissing in
            if isMissing { expanded = nil }
        }
    }

    private func show(_ next: CalendarLens) {
        withAnimation(pageSettle) {
            expanded = nil
            lens = next
        }
    }

    private func move(_ amount: Int) {
        guard amount != 0 else { return }
        let component: Calendar.Component = lens == .day ? .day : .month
        guard let target = cal.date(byAdding: component, value: amount, to: date) else { return }
        withAnimation(lens == .wheel ? spring : pageSettle) {
            expanded = nil
            date = target
            if component == .month { turns += amount }
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 22).onEnded { drag in
            let dx = drag.translation.width
            guard abs(dx) > 38, abs(dx) > abs(drag.translation.height) * 1.4 else { return }
            move(dx < 0 ? 1 : -1)
        }
    }

    private var controls: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Button { move(-1) } label: { icon("chevron.left") }.accessibilityLabel("Previous")
                Text(date.formatted(.dateTime.year())).font(.title3.bold()).contentTransition(.numericText())
                Button { move(1) } label: { icon("chevron.right") }.accessibilityLabel("Next")
                Spacer()
                Button {
                    withAnimation(pageSettle) {
                        date = cal.startOfDay(for: .now)
                        expanded = nil
                        lens = .day
                    }
                } label: {
                    Text("Today").font(.callout.bold()).padding(.horizontal, 16).frame(height: 44)
                        .contentShape(Capsule()).calendarGlass()
                }
            }
            #if os(macOS)
            RoweLiquidGlassLensSegmentedBar(
                items: CalendarLens.allCases,
                selection: Binding(
                    get: { lens },
                    set: { show($0) }
                ),
                height: 48,
                reduceMotion: calm,
                descriptorForItem: { .symbol($0.symbol, accessibilityLabel: $0.title) },
                labelBuilder: { mode, isSelected in
                    AnyView(
                        RoweInlineGlyph(mode.symbol, size: 16, relativeTo: .headline, weight: .semibold)
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(mode.title)
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { show(mode) }
                    )
                }
            )
            .frame(width: CGFloat(CalendarLens.allCases.count) * 44 + 6, height: 48)
            #else
            HStack(spacing: 0) {
                ForEach(CalendarLens.allCases, id: \.self) { mode in
                    Button { show(mode) } label: {
                        icon(mode.symbol)
                            .background(.primary.opacity(lens == mode ? 0.12 : 0), in: Circle())
                    }
                    .accessibilityLabel(mode.title)
                    .accessibilityAddTraits(lens == mode ? .isSelected : [])
                    .help(mode.title)
                }
            }
            .padding(2).calendarGlass()
            #endif
        }
    }

    private func icon(_ name: String) -> some View {
        RoweInlineGlyph(name, size: 16, relativeTo: .headline, weight: .semibold).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var connect: some View {
        let denied = manager.authStatus == .denied || manager.authStatus == .restricted
        return Button {
            if denied {
                #if os(iOS)
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                #else
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { openURL(url) }
                #endif
            } else {
                Task { await manager.requestAccess() }
            }
        } label: {
            RoweFunctionalLabel(Text(denied ? "Calendar access off · Open Settings" : "Connect Apple Calendar"), symbol: "calendar.badge.plus")
                .font(.callout.bold()).padding(.horizontal, 14).frame(minHeight: 44).contentShape(Capsule())
                .calendarGlass()
        }
        .disabled(manager.isRequesting)
    }

    private func mascot(_ size: CGFloat, active: Bool = false) -> some View {
        let settings = store.settings
        let dark = scheme == .dark
        let accent = Color(hex: settings.accentColor.resolvedHex(isDark: dark))
        return BloubMascotView(state: active ? .play : .idle, expression: active ? .excited : .curious,
            shape: settings.mascotShape, style: settings.mascotStyle, plushTransition: settings.mascotPlushTransition,
            color: BloubMascotView.resolvedColor(for: settings.mascotColor, accent: accent, isDark: dark),
            size: size, frozenAt: active ? nil : BloubStateId.idle.previewPoseTime,
            reducedMotion: calm, interactive: false)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func heading(_ size: CGFloat) -> some View {
        VStack(spacing: 4) {
            Text(date.formatted(.dateTime.month(.wide)))
                .font(.system(size: size, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(summary).font(.callout).foregroundStyle(.secondary).contentTransition(.numericText())
        }
    }

    private func wheel(_ size: CGSize) -> some View {
        let side = min(size.width, max(285, size.height - 118), 490)
        let angle = Double(-turns * 30) + rotation
        return VStack(spacing: 22) {
            heading(40)
            ZStack {
                CalendarPaper(index: month).clipShape(Circle()).padding(side * 0.055)
                    .shadow(color: theme.opacity(0.22), radius: 15, y: 9)
                Canvas { context, bounds in
                    context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
                    for tick in 0..<120 {
                        let major = tick.isMultiple(of: 10)
                        let rect = CGRect(x: -0.7, y: -side * 0.49, width: 1.4, height: side * (major ? 0.035 : 0.018))
                        context.fill(Path(rect), with: .color(.primary.opacity(major ? 0.85 : 0.32)))
                        context.rotate(by: .degrees(3))
                    }
                }
                .rotationEffect(.degrees(angle))
                RoweInlineGlyph("arrowtriangle.down.fill").offset(y: -side * 0.52)
                ForEach(0..<12, id: \.self) { slot in
                    let index = ((slot + month - turns) % 12 + 12) % 12
                    let degrees = Double(slot * 30) + angle
                    Button {
                        if index == month { show(.poster) }
                        else { move((index - month + 18) % 12 - 6) }
                    } label: {
                        CalendarIllustration(sheet: .months, index: index)
                            .frame(width: side * 0.122, height: side * 0.122)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                            .overlay(Circle().stroke(.primary.opacity(index == month ? 1 : 0), lineWidth: 2))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                    }
                    .rotationEffect(.degrees(-degrees))
                    .offset(y: -side * 0.365)
                    .rotationEffect(.degrees(degrees))
                    .accessibilityLabel(cal.standaloneMonthSymbols[index])
                    .help(cal.standaloneMonthSymbols[index])
                }
                Button { show(.poster) } label: {
                    ZStack {
                        CalendarIllustration(sheet: .months, index: month)
                            .frame(width: side * 0.52, height: side * 0.52)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
                            .id(month).transition(.scale.combined(with: .opacity))
                        mascot(side * 0.19).offset(x: side * 0.14, y: side * 0.115)
                    }.contentShape(Circle())
                }.accessibilityLabel("Open month cover")
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .highPriorityGesture(spin(side))
            .onDisappear {
                lastAngle = nil
                rotation = 0
            }
        }
    }

    private func spin(_ side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5).onChanged { drag in
            let angle = atan2(drag.location.y - side / 2, drag.location.x - side / 2)
            if let lastAngle {
                let delta = angle - lastAngle
                rotation += atan2(sin(delta), cos(delta)) * 180 / .pi
                // Carry whole notches into the selected month without jumping at ±π.
                let steps = Int((-rotation / 30).rounded())
                if steps != 0 {
                    rotation += Double(steps * 30)
                    move(steps)
                }
            }
            lastAngle = angle
        }.onEnded { _ in
            lastAngle = nil
            withAnimation(spring) { rotation = 0 }
        }
    }

    private func cover(_ size: CGSize) -> some View {
        let height = max(330, size.height - 65)
        let side = min(size.width, height - 70)
        return VStack {
            Button { show(.year) } label: {
                ZStack {
                    CalendarIllustration(sheet: .months, index: month)
                    VStack {
                        heading(32).padding(.horizontal, 20).padding(.vertical, 10)
                            .background(.regularMaterial, in: .rect(cornerRadius: 22))
                        Spacer()
                        HStack {
                            Spacer()
                            mascot(side * 0.34, active: true)
                                .shadow(color: .black.opacity(0.25), radius: 5, y: 4)
                        }
                    }.padding(16)
                }
                .frame(height: height)
                .id(first)
                .transition(calm ? .identity : .modifier(active: Fold(progress: 1), identity: Fold(progress: 0)))
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 30))
                .contentShape(Rectangle())
            }.accessibilityLabel("Open year overview")
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(0..<12, id: \.self) { i in
                            Button { move(i - month) } label: {
                                Text(cal.veryShortStandaloneMonthSymbols[i]).font(.headline)
                                    .frame(width: max(44, size.width / 12), height: 44)
                                    .background(CalendarPaper.tint(i).opacity(month == i ? 0.4 : 0), in: Capsule())
                                    .contentShape(Rectangle())
                            }.id(i).accessibilityLabel(cal.standaloneMonthSymbols[i])
                        }
                    }
                }.onChange(of: month, initial: true) { _, i in reader.scrollTo(i, anchor: .center) }
            }
        }
    }

    private func grid(_ size: CGSize) -> some View {
        let dates = days
        let start = offset
        let rows = (start + dates.count + 6) / 7
        let overview = lens == .year
        let height = max(44, (size.height - (overview ? 295 : 103)) / CGFloat(rows))
        return VStack(spacing: 6) {
            heading(30)
            if !overview {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(cal.veryShortStandaloneWeekdaySymbols[(cal.firstWeekday - 1 + i) % 7])
                            .font(.caption.bold()).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
            }
            ZStack {
                if overview {
                    CalendarIllustration(sheet: .months, index: month)
                    .frame(height: height * CGFloat(rows))
                    .mask {
                        Canvas { ctx, bounds in
                            let w = bounds.width / 7
                            for slot in start..<(start + dates.count) {
                                let frame = CGRect(x: CGFloat(slot % 7) * w, y: CGFloat(slot / 7) * height, width: w, height: height)
                                ctx.fill(Path(roundedRect: frame.insetBy(dx: 2, dy: 2), cornerRadius: 9), with: .color(.white))
                            }
                        }
                    }
                    .id(month).transition(.scale(scale: 0.86).combined(with: .opacity))
                }
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { col in
                                let i = row * 7 + col - start
                                if dates.indices.contains(i) {
                                    dayTile(dates[i], height: height, overview: overview)
                                } else {
                                    Color.clear.frame(maxWidth: .infinity).frame(height: height)
                                }
                            }
                        }
                    }
                }
            }
            if overview {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 6) {
                    ForEach(0..<12, id: \.self) { i in
                        miniMonth(i)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func miniMonth(_ index: Int) -> some View {
        let start = cal.date(byAdding: .month, value: index - month, to: first) ?? first
        let leading = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: start)?.count ?? 0
        return Button {
            if month == index { show(.month) } else { move(index - month) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(cal.shortStandaloneMonthSymbols[index]).font(.caption.bold())
                Canvas { ctx, bounds in
                    let w = bounds.width / 7
                    for i in leading..<(leading + count) {
                        let rect = CGRect(x: CGFloat(i % 7) * w, y: CGFloat(i / 7) * 6, width: w - 1, height: 5)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1.6), with: .color(CalendarPaper.tint(index)))
                    }
                }.frame(height: 36)
            }
            .padding(5).background(.primary.opacity(month == index ? 0.1 : 0), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }.accessibilityLabel(cal.standaloneMonthSymbols[index])
    }

    private func dayTile(_ day: Date, height: CGFloat, overview: Bool) -> some View {
        let list = items(day)
        let today = cal.isDateInToday(day)
        return Button {
            withAnimation(pageSettle) {
                date = day
                lens = overview ? .month : .day
            }
        } label: {
            VStack(spacing: 1) {
                if !overview {
                    Text(day.formatted(.dateTime.day())).font(.callout.bold())
                    Spacer(minLength: 0)
                    if !list.isEmpty {
                        if height > 64 {
                            CalendarIllustration(sheet: .events, index: list[0].illustration)
                                .frame(width: min(36, height - 33), height: min(36, height - 33))
                                .clipShape(.rect(cornerRadius: 8))
                        }
                        HStack(spacing: 2) {
                            ForEach(list.prefix(4)) { event in
                                Capsule().fill(CalendarPaper.tint(event.colorIndex)).frame(width: 6, height: 4)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height - 4, maxHeight: height - 4)
            .background(overview ? Color.clear : CalendarPaper.tint(list.first?.colorIndex ?? month).opacity(list.isEmpty ? 0.08 : 0.25), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(!overview && today ? 1 : 0), lineWidth: 2))
            .padding(2).contentShape(Rectangle())
        }
        .accessibilityLabel("\(day.formatted(date: .complete, time: .omitted)), \(list.count) events")
    }

    private func agenda(_ size: CGSize) -> some View {
        let list = events
        // Precompute running max endDate in O(N) instead of O(N²) prefix scans inside ForEach.
        var precedingMaxEnd: [Date?] = Array(repeating: nil, count: list.count)
        var runningMax: Date? = nil
        for i in list.indices {
            precedingMaxEnd[i] = runningMax
            if !list[i].isAllDay {
                if let existing = runningMax {
                    if list[i].endDate > existing { runningMax = list[i].endDate }
                } else {
                    runningMax = list[i].endDate
                }
            }
        }
        return VStack(spacing: 12) {
            Button { show(.month) } label: {
                HStack {
                    RoweInlineGlyph("chevron.left")
                    Text(date.formatted(.dateTime.month(.wide))).font(.title2.bold())
                    Spacer()
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            HStack {
                Text(date.formatted(.dateTime.day())).font(.system(size: 62, weight: .bold, design: .rounded))
                Spacer()
                VStack(alignment: .trailing) {
                    Text(date.formatted(.dateTime.weekday(.wide))).font(.headline)
                    if manager.hasAccess { Text("\(list.count) \(list.count == 1 ? "event" : "events")").foregroundStyle(.secondary) }
                }
            }.contentTransition(.numericText())
            if list.isEmpty {
                RoweIsometricArtwork(kind: .tasksClear, size: 124, isPaused: calm)
                Text(manager.hasAccess ? "No events this day" : "Connect to see your events").font(.headline)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { index, event in
                if expanded == nil || expanded == event.id {
                    if expanded == nil, !event.isAllDay,
                       let end = precedingMaxEnd[index],
                       event.startDate.timeIntervalSince(end) >= 60 {
                        let minutes = Int(event.startDate.timeIntervalSince(end) / 60)
                        Text("\(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes]))) free")
                            .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.thinMaterial, in: Capsule()).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    eventCard(event, size: size)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(minHeight: size.height)
        .background(theme.opacity(0.09), in: .rect(cornerRadius: 32))
    }

    private func eventCard(_ event: RoweCalendarEvent, size: CGSize) -> some View {
        let open = event.id == expanded
        let side = open ? min(size.width * 0.7, max(155, size.height - 375)) : min(126, size.width * 0.32)
        return Button {
            withAnimation(spring) { expanded = open ? nil : event.id }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title).font(open ? .largeTitle.bold() : .title2.bold()).lineLimit(open ? nil : 3)
                        Text(event.timeLabel).font(.subheadline.weight(.medium))
                    }
                    Spacer()
                    if open { icon("xmark") }
                    else {
                        CalendarIllustration(sheet: .events, index: event.illustration)
                            .frame(width: side, height: side)
                            .clipShape(.rect(cornerRadius: 20))
                            .rotationEffect(.degrees(-5))
                            .shadow(color: .black.opacity(0.15), radius: 5, y: 4)
                    }
                }
                if open {
                    ZStack {
                        CalendarIllustration(sheet: .events, index: event.illustration)
                            .frame(width: side, height: side)
                            .clipShape(.rect(cornerRadius: 28))
                            .rotationEffect(.degrees(-3))
                        mascot(side * 0.43, active: true).offset(x: side * 0.31, y: side * 0.2)
                    }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 12) {
                        RoweFunctionalLabel(Text(event.calendarTitle), symbol: "calendar")
                        if let location = event.location, !location.isEmpty {
                            RoweFunctionalLabel(Text(location), symbol: "mappin.and.ellipse")
                        }
                        Divider()
                        Text(event.startDate.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        if !event.isAllDay {
                            Text(Duration.seconds(event.endDate.timeIntervalSince(event.startDate)).formatted(.units(allowed: [.hours, .minutes])))
                                .font(.headline)
                        }
                    }
                    .padding(18).background(.regularMaterial, in: .rect(cornerRadius: 18))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CalendarPaper(index: event.colorIndex))
            .clipShape(.rect(cornerRadius: 26)).contentShape(Rectangle())
            .matchedGeometryEffect(id: event.id, in: cards)
        }.accessibilityHint(open ? "Collapse event" : "Show event details")
    }
}

private extension RoweCalendarEvent {
    var colorIndex: Int { [0, 7, 8, 3, 4, 6, 2, 5, 9, 1, 3, 11][illustration] }
    var timeLabel: String {
        if isAllDay { return "All day" }
        let style: Date.FormatStyle = Calendar.current.isDate(startDate, inSameDayAs: endDate)
            ? .dateTime.hour().minute() : .dateTime.month().day().hour().minute()
        return startDate.formatted(style) + " – " + endDate.formatted(style)
    }
}

private struct CalendarPaper: View {
    let index: Int
    static func tint(_ i: Int) -> Color {
        let palette: [Color] = [.cyan, .pink, .orange, .blue, .purple, .teal, .red, .yellow, .green, .indigo, .brown, .mint]
        return palette[i % palette.count]
    }
    var body: some View {
        Canvas { ctx, bounds in
            for x in stride(from: -bounds.height, to: bounds.width, by: 28) {
                var line = Path()
                line.move(to: CGPoint(x: x, y: bounds.height))
                line.addLine(to: CGPoint(x: x + bounds.height, y: 0))
                ctx.stroke(line, with: .color(Self.tint(index).opacity(0.11)), lineWidth: 14)
            }
        }
        .background(Self.tint(index).opacity(0.28)).background(.background)
    }
}

private extension View {
    @ViewBuilder func calendarGlass() -> some View {
        if #available(iOS 26, macOS 26, *) { glassEffect(.regular, in: Capsule()) }
        else { background(.regularMaterial, in: Capsule()) }
    }
}

// Crop the same cover into seven vanes and turn each about its own vertical axis.
private struct Fold: ViewModifier, Animatable {
    var progress: Double
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        if progress <= 0 {
            content
        } else {
            GeometryReader { geo in
                vanes(content, size: geo.size)
            }
        }
    }

    private func vanes(_ content: Content, size: CGSize) -> some View {
        let w = size.width / 7
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                let phase = min(1, max(0, progress * 1.6 - Double(column) * 0.1))
                content.frame(width: size.width, height: size.height)
                    .offset(x: -CGFloat(column) * w)
                    .frame(width: w, alignment: .leading).clipped()
                    .overlay(.black.opacity(phase * 0.34))
                    .rotation3DEffect(.degrees(phase * 90), axis: (0, 1, 0))
                    .opacity(1 - pow(phase, 6))
            }
        }
    }
}
