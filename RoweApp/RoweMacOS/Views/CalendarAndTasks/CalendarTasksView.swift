import SwiftUI
import RoweCore

struct CalendarTasksView: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var flightCoordinator: MacTaskFlightCoordinator? = nil
    var downsyncWaveCoordinator: MacDownsyncWaveCoordinator? = nil
    @AppStorage("rowe.calendar.showEvents") private var showEvents = true
    @State private var showCompleted = false
    @State private var showPreviousDays = false
    @State private var expandedCompletedDays: Set<Date> = []
    @State private var expandedDayLimits: [Date: Int] = [:]
    @State private var lingeringTaskIds: Set<String> = []
    @State private var lingerTimers: [String: Task<Void, Never>] = [:]
    @State private var lingeringHabitKeys: Set<String> = []
    @State private var habitLingerTimers: [String: Task<Void, Never>] = [:]
    @State private var dropTargetedTaskId: String?
    @State private var dropTargetedDay: Date?
    @State private var dropEndHint = ""
    @State private var showTodayCelebration = false
    @State private var celebrationBurstProgress: CGFloat = 0

    private let calendar = Calendar.current

    private var reduceMotion: Bool {
        macMotionReduced
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var dullAccent: Color {
        Color(hex: store.settings.accentColor.dullHex)
    }

    private var visibleDays: [Date] {
        let today = calendar.startOfDay(for: Date())
        let startOffset = showPreviousDays ? -3 : 0
        return (startOffset...6).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        let bucketed = tasksBucketedByDay()
        let todayStart = calendar.startOfDay(for: Date())
        let todayTasksUnique: [ResolvedTaskItem] = {
            var seen: Set<String> = []
            return (bucketed[todayStart] ?? []).filter { seen.insert($0.block.id).inserted }
        }()
        let todayCompletedCount = todayTasksUnique.filter { ($0.block.task?.state ?? .pending) != .pending }.count
        let todayRemainingCount = todayTasksUnique.count - todayCompletedCount
        let todayDateLabel = todayStart.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let headerSubtitle = showEvents
            ? todayDateLabel
            : (todayRemainingCount == 0
                ? "\(todayDateLabel) · All clear"
                : "\(todayDateLabel) · \(todayRemainingCount) remaining")

        let eventsTransition: AnyTransition = reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: .leading).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        let tasksTransition: AnyTransition = reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .trailing).combined(with: .opacity)
            )

        ZStack {
            if showEvents {
                MacCalendarEvents(store: store)
                    .transition(eventsTransition)
            } else {
                taskPlanner(
                    bucketed: bucketed,
                    todayCompletedCount: todayCompletedCount,
                    todayRemainingCount: todayRemainingCount
                )
                .transition(tasksTransition)
            }
        }
        .clipped()
        .animation(
            reduceMotion ? .easeInOut(duration: 0.16) : .spring(duration: 0.34, bounce: -0.08),
            value: showEvents
        )
        .safeAreaInset(edge: .top, spacing: 0) {
            topBar(subtitle: headerSubtitle)
                .roweStickyTopBarGlass()
        }
    }

    @ViewBuilder
    private func taskPlanner(
        bucketed: [Date: [ResolvedTaskItem]],
        todayCompletedCount: Int,
        todayRemainingCount: Int
    ) -> some View {
        ScrollView {

            LazyVStack(alignment: .leading, spacing: 18) {
                    DailyTaskSummaryHeader(
                        completedCount: todayCompletedCount,
                        remainingCount: todayRemainingCount,
                        fontSize: 21,
                        ringSize: 46,
                        reduceMotion: reduceMotion,
                        mascotShape: store.settings.mascotShape,
                        mascotStyle: store.settings.mascotStyle,
                        mascotPlushTransition: store.settings.mascotPlushTransition,
                        mascotColor: BloubMascotView.resolvedColor(
                            for: store.settings.mascotColor,
                            accent: selectedAccent,
                            isDark: colorScheme == .dark
                        )
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                    .padding(.bottom, 4)

                    Button {
                        HapticsManager.shared.tap()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            showPreviousDays.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            RoweIcon("clock.arrow.circlepath", size: 11.5)
                            Text(showPreviousDays ? "Hide Previous Days" : "Show Previous Days")
                                .font(.system(size: 12.5))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transaction { $0.animation = nil }
                    .padding(.leading, 18)

                    ForEach(visibleDays, id: \.self) { day in
                        dayCard(for: day, tasks: bucketed[day] ?? [])
                    }
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 36)
                .padding(.top, 8)
                .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .taskMascotCaptionOverlay(reduceMotion: reduceMotion)
        .macFlightAnchor(.tasksViewport)
    }

    private func topBar(subtitle: String) -> some View {
        RowePageHeader(
            title: "Calendar",
            subtitle: subtitle,
            isSidebarVisible: store.isLeftSidebarVisible,
            reduceMotion: reduceMotion,
            leading: {
                if !showEvents {
                    GlassCircleButton(systemImage: "plus", helpText: "New Task (⌘L / ⌘J)") {
                        let today = calendar.startOfDay(for: Date())
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.activeTaskEditor = .create(defaultDate: today)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
                }
            }
        ) {

            CalendarSectionPicker(showEvents: $showEvents, reduceMotion: reduceMotion)

            GlassCircleButton(systemImage: "magnifyingglass", helpText: "Global Search (⌘K)") {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.isQuickOpenPresented = true
                }
            }

            if !showEvents {
                RoweGlassCircleMenu(
                    systemImage: "ellipsis",
                    helpText: "Calendar Options",
                    size: 36,
                    mascotStore: store,
                    items: [
                        RoweGlassActionMenuItem(
                            title: "Show Completed",
                            isSelected: showCompleted
                        ) {
                            showCompleted.toggle()
                        },
                        RoweGlassActionMenuItem(
                            title: "Show Previous Days",
                            isSelected: showPreviousDays
                        ) {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                showPreviousDays.toggle()
                            }
                        },
                        RoweGlassActionMenuItem(
                            title: "Add Habit",
                            icon: "repeat.circle"
                        ) {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.activeHabitEditor = .create
                            }
                        }
                    ]
                )
                .transition(.opacity.combined(with: .scale(scale: 0.88)))
            }
        }
        .onDisappear {
            for timer in lingerTimers.values { timer.cancel() }
            lingerTimers.removeAll()
            lingeringTaskIds.removeAll()
        }
        .onChange(of: showCompleted) { _, enabled in
            if !enabled {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    expandedCompletedDays.removeAll()
                }
            }
        }
    }


    private func dayCard(for day: Date, tasks: [ResolvedTaskItem]) -> some View {
        let isToday = calendar.isDateInToday(day)
        let showDayCompleted = showCompleted && expandedCompletedDays.contains(day)
        var seenIds: Set<String> = []
        let uniqueTasks = tasks.filter { seenIds.insert($0.block.id).inserted }
        let pendingTasks = uniqueTasks.filter {
            ($0.block.task?.state ?? .pending) == .pending || (!showDayCompleted && lingeringTaskIds.contains($0.block.id))
        }
        let pinnedPendingTasks = pendingTasks.filter {
            ($0.block.task?.isEffectivelyPinned(on: day) ?? false) && (($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id))
        }
        let pinnedIdSet = Set(pinnedPendingTasks.map(\.block.id))
        let regularPendingTasks = pendingTasks.filter { !pinnedIdSet.contains($0.block.id) }
        let pendingIdSet = Set(pendingTasks.map(\.block.id))
        let finishedTasks = uniqueTasks.filter {
            ($0.block.task?.state ?? .pending) != .pending && !pendingIdSet.contains($0.block.id)
        }
        let dayKey = HabitMetadata.dateKey(for: day)
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let todayStart = cal.startOfDay(for: Date())
        let dayHabits: [RoweDocument] = {
            if dayStart > todayStart { return [] }
            if dayStart == todayStart { return store.allHabits() }
            return store.allHabits().filter { doc in
                cal.startOfDay(for: doc.createdAt) <= dayStart || doc.habitMetadata?.log(for: day) != nil
            }
        }()
        let pendingHabits = dayHabits.filter { doc in
            let completed = doc.habitMetadata?.isCompleted(on: day) ?? false
            let lingerKey = "\(doc.id)|\(dayKey)"
            return !completed || (!showDayCompleted && lingeringHabitKeys.contains(lingerKey))
        }
        let finishedHabits = dayHabits.filter { doc in
            let completed = doc.habitMetadata?.isCompleted(on: day) ?? false
            let lingerKey = "\(doc.id)|\(dayKey)"
            return completed && !(!showDayCompleted && lingeringHabitKeys.contains(lingerKey))
        }
        let totalFinishedCount = finishedTasks.count + finishedHabits.count

        return HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dayNumberTitle(day))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(isToday ? selectedAccent : .primary)
                if let relative = relativeDayLabel(day) {
                    Text(relative)
                        .font(.system(size: 13, weight: isToday ? .semibold : .medium))
                        .foregroundStyle(isToday ? selectedAccent : .secondary)
                }
                Text(weekdayName(day))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 112, alignment: .topLeading)
            .frame(minHeight: isToday ? 160 : 88)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(dullAccent.opacity(isToday ? 0.22 : 0.10))
            )

            VStack(alignment: .leading, spacing: 10) {
                if !pendingHabits.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(pendingHabits) { habitDoc in
                                MacHabitCardView(
                                    store: store,
                                    habitDoc: habitDoc,
                                    day: day,
                                    isHighlighted: store.highlightedHabitId == habitDoc.id,
                                    onToggleComplete: {
                                        handleHabitToggle(habitDoc: habitDoc, on: day)
                                    },
                                    onCompleteWithNote: { note in
                                        handleHabitCompleteWithNote(habitDoc: habitDoc, on: day, note: note)
                                    },
                                    onEdit: {
                                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                            store.activeHabitEditor = .edit(habitDoc.id)
                                        }
                                    },
                                    onDelete: {
                                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                            store.deleteHabit(id: habitDoc.id)
                                        }
                                    }
                                )
                                .id("habit-pending-\(habitDoc.id)-\(dayKey)")
                                .transition(.roweUnblur)
                            }
                        }
                    }

                    if !pinnedPendingTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(pinnedPendingTasks) { item in
                                let isDownsynced = downsyncWaveCoordinator?.highlightedTaskIds.contains(item.block.id) == true
                                let isHiddenForReveal = downsyncWaveCoordinator?.shouldHidePendingReveal(item.block.id) == true
                                calendarTaskRow(item, day: day, isPinnedRow: true, isDownsynced: isDownsynced, isHiddenForReveal: isHiddenForReveal)
                                    .id("pinned-\(item.block.id)")
                                    .transition((isDownsynced || isHiddenForReveal) ? .opacity : .roweUnblur)
                            }
                        }
                    }

                    let pendingLimit = expandedDayLimits[day] ?? 120
                    let visibleRegularPending = Array(regularPendingTasks.prefix(pendingLimit))
                    let remainingPending = max(0, regularPendingTasks.count - visibleRegularPending.count)
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(visibleRegularPending) { item in
                            let isDownsynced = downsyncWaveCoordinator?.highlightedTaskIds.contains(item.block.id) == true
                            let isHiddenForReveal = downsyncWaveCoordinator?.shouldHidePendingReveal(item.block.id) == true
                            calendarTaskRow(item, day: day, isPinnedRow: false, isDownsynced: isDownsynced, isHiddenForReveal: isHiddenForReveal)
                                .id("pending-\(item.block.id)")
                                .transition((isDownsynced || isHiddenForReveal) ? .opacity : .roweUnblur)
                        }
                        if remainingPending > 0 {
                            Button {
                                expandedDayLimits[day] = pendingLimit + 120
                            } label: {
                                Text("Show more (\(remainingPending) remaining)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if showCompleted && totalFinishedCount > 0 {
                        Button {
                            HapticsManager.shared.tap()
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                if showDayCompleted {
                                    expandedCompletedDays.remove(day)
                                } else {
                                    expandedCompletedDays.insert(day)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                RoweIcon("tray.full", size: 11.5)
                                Text(showDayCompleted ? "Hide Completed (\(totalFinishedCount))" : "View Completed (\(totalFinishedCount))")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity.combined(with: .move(edge: .top)))

                        if showDayCompleted {
                            ForEach(finishedHabits) { habitDoc in
                                MacHabitCardView(
                                    store: store,
                                    habitDoc: habitDoc,
                                    day: day,
                                    isHighlighted: store.highlightedHabitId == habitDoc.id,
                                    onToggleComplete: {
                                        handleHabitToggle(habitDoc: habitDoc, on: day)
                                    },
                                    onCompleteWithNote: { note in
                                        handleHabitCompleteWithNote(habitDoc: habitDoc, on: day, note: note)
                                    },
                                    onEdit: {
                                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                            store.activeHabitEditor = .edit(habitDoc.id)
                                        }
                                    },
                                    onDelete: {
                                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                            store.deleteHabit(id: habitDoc.id)
                                        }
                                    }
                                )
                                .id("habit-done-\(habitDoc.id)-\(dayKey)")
                                .transition(.roweUnblur)
                            }

                            let finishedLimit = expandedDayLimits[day] ?? 120
                            let visibleFinished = Array(finishedTasks.prefix(finishedLimit))
                            let remainingFinished = max(0, finishedTasks.count - visibleFinished.count)
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(visibleFinished) { item in
                                    calendarTaskRow(item, day: day)
                                        .id("done-\(item.block.id)")
                                        .transition(.roweUnblur)
                                }
                                if remainingFinished > 0 {
                                    Button {
                                        expandedDayLimits[day] = finishedLimit + 120
                                    } label: {
                                        Text("Show more completed (\(remainingFinished) remaining)")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if isToday {
                        HStack(spacing: 8) {
                            GlassPillButton("Add Task", systemImage: "checkmark.square", tint: selectedAccent) {
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                    store.activeTaskEditor = .create(defaultDate: day)
                                }
                            }
                            GlassPillButton("Add Habit", systemImage: "repeat.circle") {
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                    store.activeHabitEditor = .create
                                }
                            }
                        }
                        .padding(.top, 4)
                    }

                    endOfDayDropTarget(day, empty: tasks.isEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: pendingTasks.map(taskVisualSignature))
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: finishedTasks.map(taskVisualSignature))
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: pendingHabits.map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)" })
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: finishedHabits.map(\.id))
            .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: showDayCompleted)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, isToday ? 18 : 10)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isToday ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                .shadow(color: isToday ? .black.opacity(0.07) : .clear, radius: 18, y: 6)
        )
    }

    private func commitTaskDrop(_ items: [RoweCalendarDrag], before target: String?, on day: Date) -> Bool {
        guard let drag = items.first, drag.session == RoweCalendarDrag.active?.session else { return false }
        defer {
            RoweCalendarDrag.finish(drag.session)
            dropTargetedTaskId = nil
            dropTargetedDay = nil
        }
        let moved = withAnimation(reduceMotion ? nil : .spring(response: 0.29, dampingFraction: 0.89)) {
            store.reorderOrRescheduleTask(sourceBlockId: drag.blockID, targetBlockId: target, targetDay: day)
        }
        guard moved else { return false }
        HapticsManager.shared.boundarySnap()
        RoweMascotReactionBus.shared.reactTaskRescheduled()
        return true
    }

    private func showDropTarget(_ targeted: Bool, before target: String?, on day: Date) {
        let valid: Bool
        if targeted, let drag = RoweCalendarDrag.active {
            valid = store.canReorderOrRescheduleTask(sourceBlockId: drag.blockID, targetBlockId: target, targetDay: day)
        } else {
            valid = false
        }
        if let target {
            if valid { dropTargetedTaskId = target; dropTargetedDay = nil }
            else if dropTargetedTaskId == target { dropTargetedTaskId = nil }
        } else {
            if valid {
                dropTargetedDay = day
                dropTargetedTaskId = nil
                let task = store.allTasks().first { $0.block.id == RoweCalendarDrag.active?.blockID }?.block.task
                dropEndHint = (task?.state ?? .pending) != .pending ? "End of finished tasks" :
                    (task?.isEffectivelyPinned(on: day) == true ? "End of pinned tasks" : "End of tasks")
            }
            else if dropTargetedDay == day { dropTargetedDay = nil }
        }
    }

    /// Separate, non-overlapping end target; a rejected/self row drop cannot fall through to append.
    private func endOfDayDropTarget(_ day: Date, empty: Bool) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: empty ? 40 : 22)
            .contentShape(Rectangle())
            .overlay {
                Text(dropEndHint)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(selectedAccent)
                    .padding(.horizontal, 9)
                    .background(Capsule().fill(selectedAccent.opacity(0.10)))
                    .opacity(dropTargetedDay == day ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: dropTargetedDay == day)
                    .allowsHitTesting(false)
            }
            .dropDestination(for: RoweCalendarDrag.self) { items, _ in
                commitTaskDrop(items, before: nil, on: day)
            } isTargeted: { targeted in
                showDropTarget(targeted, before: nil, on: day)
            }
            .accessibilityHidden(true)
    }

    private func handleHabitToggle(habitDoc: RoweDocument, on day: Date) {
        let wasCompleted = habitDoc.habitMetadata?.isCompleted(on: day) ?? false
        let lingerKey = "\(habitDoc.id)|\(HabitMetadata.dateKey(for: day))"
        habitLingerTimers[lingerKey]?.cancel()
        if !wasCompleted {
            lingeringHabitKeys.insert(lingerKey)
            store.toggleHabitCompletion(id: habitDoc.id, on: day)
            RoweMascotReactionBus.shared.reactHabitCompleted()
            habitLingerTimers[lingerKey] = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    _ = lingeringHabitKeys.remove(lingerKey)
                }
                habitLingerTimers.removeValue(forKey: lingerKey)
            }
        } else {
            _ = lingeringHabitKeys.remove(lingerKey)
            habitLingerTimers.removeValue(forKey: lingerKey)
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                store.toggleHabitCompletion(id: habitDoc.id, on: day)
            }
        }
    }

    private func handleHabitCompleteWithNote(habitDoc: RoweDocument, on day: Date, note: String) {
        if habitDoc.habitMetadata?.isCompleted(on: day) == true {
            // Editing a note on a finished habit is not another completion or a second celebration.
            store.setHabitLog(id: habitDoc.id, on: day, isCompleted: true, note: note)
            return
        }
        let lingerKey = "\(habitDoc.id)|\(HabitMetadata.dateKey(for: day))"
        habitLingerTimers[lingerKey]?.cancel()
        lingeringHabitKeys.insert(lingerKey)
        store.setHabitLog(id: habitDoc.id, on: day, isCompleted: true, note: note)
        RoweMascotReactionBus.shared.reactHabitCompleted()
        habitLingerTimers[lingerKey] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                _ = lingeringHabitKeys.remove(lingerKey)
            }
            habitLingerTimers.removeValue(forKey: lingerKey)
        }
    }

    private var todayCelebrationBanner: some View {
        ZStack(alignment: .leading) {
            // Subtle radial particle burst on clear
            if !reduceMotion && celebrationBurstProgress > 0 && celebrationBurstProgress < 1 {
                ForEach(0..<10, id: \.self) { idx in
                    let angle = Double(idx) * (360.0 / 10.0) * .pi / 180.0
                    let radius = 16.0 + celebrationBurstProgress * 34.0
                    Circle()
                        .fill(idx.isMultiple(of: 2) ? selectedAccent : Color.green)
                        .frame(width: 4.5, height: 4.5)
                        .offset(x: 18 + cos(angle) * radius, y: sin(angle) * radius)
                        .opacity(Double(1.0 - celebrationBurstProgress))
                }
                .allowsHitTesting(false)
            }

            HStack(spacing: 7) {
                RoweIcon("sparkles", size: 12.5, weight: .medium)
                    .foregroundStyle(selectedAccent)
                Text("All clear for today")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func taskVisualSignature(_ item: ResolvedTaskItem) -> String {
        let state = item.block.task?.state.rawValue ?? 0
        let imgs = item.block.task?.attachedImagesBase64.count ?? 0
        let rep = item.block.task?.repeatRule?.frequency.rawValue ?? ""
        let notes = item.block.task?.notes.isEmpty == false ? "1" : "0"
        let rem = item.block.task?.reminderDate != nil ? "1" : "0"
        let pin = (item.block.task?.isPinned ?? false) ? "1" : "0"
        let autoPin = item.block.task?.autoPinWithinDays.map(String.init) ?? ""
        let dl = item.block.task?.deadlineDate.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        let src = item.block.task?.source?.rawValue ?? ""
        return "\(item.id)|\(item.block.content)|\(state)|\(imgs)|\(rep)|\(notes)|\(rem)|\(pin)|\(autoPin)|\(dl)|\(src)"
    }

    private func calendarTaskRow(_ item: ResolvedTaskItem, day: Date, isPinnedRow: Bool = false, isDownsynced: Bool = false, isHiddenForReveal: Bool = false) -> some View {
        let state = item.block.task?.state ?? .pending
        let isDone = state != .pending
        let images = item.block.task?.attachedImagesBase64 ?? []
        let isDropTarget = dropTargetedTaskId == item.block.id
        let isTeams = item.block.task?.isTeamsTask ?? false
        let isEffectivelyPinned = item.block.task?.isEffectivelyPinned(on: day) ?? false
        let showPinnedHighlight = isPinnedRow || (isEffectivelyPinned && !isDone)
        let pinAccent: Color = isTeams ? RoweTeamsBrand.accentColor(isDark: colorScheme == .dark) : selectedAccent
        let deadlineLabel = item.block.task?.deadlineCountdownLabel(from: day)
        let isEditingThisRow = flightCoordinator?.isEditingRow(item.block.id) == true

        return VStack(alignment: .leading, spacing: 0) {

            HStack(spacing: 8) {
                let hideCheckboxForFlight = flightCoordinator?.shouldHideCheckbox(item.block.id) == true
                let holdContentForUnfurl = flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true

                TaskCheckboxControl(
                    state: state,
                    prefersDarkCheckmark: isTeams ? false : store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark),
                    accentOverride: showPinnedHighlight ? pinAccent : nil,
                    reduceMotion: store.settings.reduceAnimations
                ) { newState in
                    handleTaskStateChange(item: item, newState: newState, day: day)
                }
                .opacity(hideCheckboxForFlight ? 0 : 1)
                .macFlightAnchor(.checkbox(item.block.id))

                // Keep .draggable strictly on the title/badges area so micro-movements while clicking
                // TaskCheckboxControl never get swallowed as cancelled drags.
                HStack(spacing: 7) {
                    if isTeams {
                        RoweTeamsIcon(size: 15)
                            .help(item.block.task?.courseName?.isEmpty == false ? "Microsoft Teams · \(item.block.task!.courseName!)" : "Microsoft Teams Assignment")
                    }

                    AnimatedStrikethroughText(
                        item.block.content,
                        isStruck: isDone && store.settings.completedTaskStyle == .strikethrough,
                        font: .system(size: 13.5, weight: showPinnedHighlight ? .semibold : .medium),
                        lineLimit: 2,
                        reduceMotion: reduceMotion
                    )
                    .onTapGesture {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.activeTaskEditor = .edit(item)
                        }
                    }

                    ForEach(Array(images.enumerated()), id: \.offset) { idx, b64 in
                        TaskImageChip(index: idx + 1, base64: b64)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }

                    if !(item.block.task?.notes.isEmpty ?? true) {
                        RoweIcon("doc.text", size: 10.5)
                            .foregroundStyle(.tertiary)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }

                    if !item.isInbox {
                        Text(item.documentTitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.05)))
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }

                    if item.block.task?.reminderDate != nil {
                        RoweIcon("alarm", size: 11)
                            .foregroundStyle(.secondary)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }

                    if item.block.task?.repeatRule != nil {
                        RoweIcon("repeat", size: 11)
                            .foregroundStyle(showPinnedHighlight ? pinAccent.opacity(0.85) : Color.secondary)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }

                    Spacer(minLength: 4)

                    if let deadlineLabel {
                        Text(deadlineLabel)
                            .font(.system(size: 11, weight: showPinnedHighlight ? .semibold : .medium))
                            .foregroundStyle(showPinnedHighlight ? pinAccent : Color.secondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(showPinnedHighlight ? pinAccent.opacity(colorScheme == .dark ? 0.22 : 0.14) : Color.primary.opacity(0.06))
                            )
                            .lineLimit(1)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }

                    if showPinnedHighlight {
                        RoweIcon("pin.fill", size: 10.5)
                            .foregroundStyle(pinAccent)
                            .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }
                }
                .opacity(holdContentForUnfurl ? 0 : 1)
                .blur(radius: holdContentForUnfurl ? 6 : 0)
                .offset(x: holdContentForUnfurl ? -10 : 0)
                .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: taskVisualSignature(item))
                .contentShape(Rectangle())
                .onDrag { RoweCalendarDrag.provider(id: item.block.id) } preview: {
                    HStack(spacing: 6) {
                        if isTeams {
                            RoweTeamsIcon(size: 12)
                        } else {
                            RoweIcon("checkmark.square", size: 11)
                                .foregroundStyle(.secondary)
                        }
                        Text(item.block.content.isEmpty ? "Task" : String(item.block.content.prefix(36)))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }
            }
        }
        .padding(.vertical, showPinnedHighlight ? 6.5 : 3)
        .padding(.horizontal, showPinnedHighlight ? 9 : 6)
        .background(
            RoundedRectangle(cornerRadius: showPinnedHighlight ? 10 : 8, style: .continuous)
                .fill(
                    isEditingThisRow
                        ? pinAccent.opacity(0.16)
                        : (showPinnedHighlight ? pinAccent.opacity(colorScheme == .dark ? 0.17 : 0.12) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: showPinnedHighlight ? 10 : 8, style: .continuous)
                        .strokeBorder(
                            showPinnedHighlight ? pinAccent.opacity(colorScheme == .dark ? 0.36 : 0.26) : Color.clear,
                            lineWidth: showPinnedHighlight ? 0.9 : 0
                        )
                )
        )
        .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: isEditingThisRow)
        .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: showPinnedHighlight)
        .opacity(((flightCoordinator?.shouldHideRow(item.block.id) == true) || isHiddenForReveal) ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("macWindowSpace"))
        } action: { frame in
            flightCoordinator?.reportRowFrame(frame, for: item.block.id)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                HapticsManager.shared.tap()
                let nextPinned = !isEffectivelyPinned
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.setTaskPinned(docId: item.documentId, blockId: item.block.id, isPinned: nextPinned)
                }
                RoweMascotReactionBus.shared.reactTaskPinned(isPinned: nextPinned)
            } label: {
                RoweMacIconLabel(Text(isEffectivelyPinned ? "Unpin Task" : "Pin Task"), icon: isEffectivelyPinned ? "pin.slash" : "pin")
            }

            Button {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.activeTaskEditor = .edit(item)
                }
            } label: {
                RoweMacIconLabel(Text("Edit Task…"), icon: "pencil")
            }

            if let urlStr = item.block.task?.externalURL, let url = URL(string: urlStr) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    RoweMacIconLabel(Text("Open in Teams"), icon: "arrow.up.right.square")
                }
            }

            Divider()

            Button(role: .destructive) {
                HapticsManager.shared.taskCrossOutBuzz()
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.deleteBlock(in: item.documentId, blockId: item.block.id)
                }
                RoweMascotReactionBus.shared.reactTaskDeleted()
            } label: {
                RoweMacIconLabel(Text("Delete Task"), icon: "trash")
            }
        }
        .overlay(alignment: .top) {
            RoweTaskInsertionMark(active: isDropTarget, tint: selectedAccent, reduced: reduceMotion)
        }
        .dropDestination(for: RoweCalendarDrag.self) { items, _ in
            commitTaskDrop(items, before: item.block.id, on: day)
        } isTargeted: { targeted in
            showDropTarget(targeted, before: item.block.id, on: day)
        }
    }

    private func handleTaskStateChange(item: ResolvedTaskItem, newState: TaskCompletionState, day: Date) {
        let id = item.block.id
        lingerTimers[id]?.cancel()
        lingerTimers.removeValue(forKey: id)

        if newState == .pending {
            lingeringTaskIds.remove(id)
            showTodayCelebration = false
            store.setTaskState(docId: item.documentId, blockId: id, state: newState)
            RoweMascotReactionBus.shared.reactTaskUncompleted()
            return
        }

        // Stay visible for 3s so double-click cross-out or quick undo never races with removal.
        lingeringTaskIds.insert(id)
        store.setTaskState(docId: item.documentId, blockId: id, state: newState)
        if newState == .canceled {
            RoweMascotReactionBus.shared.reactTaskCanceled()
        } else {
            let todayStart = calendar.startOfDay(for: Date())
            let todayTasks = tasksBucketedByDay()[todayStart] ?? []
            let remaining = todayTasks.filter { ($0.block.task?.state ?? .pending) == .pending }.count
            RoweMascotReactionBus.shared.reactTaskCompleted(remaining: remaining, total: todayTasks.count)
        }

        lingerTimers[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            _ = withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                lingeringTaskIds.remove(id)
            }
            lingerTimers.removeValue(forKey: id)
            checkTodayCelebration(for: day)
        }
    }

    private func checkTodayCelebration(for day: Date) {
        guard calendar.isDateInToday(day) else { return }
        let todayTasks = store.allTasks().filter { item in
            guard let sched = item.block.task?.scheduleDate else { return false }
            return calendar.isDate(sched, inSameDayAs: day)
        }
        let remaining = todayTasks.filter { ($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id) }
        if !todayTasks.isEmpty && remaining.isEmpty {
            HapticsManager.shared.taskComplete()
            SoundManager.shared.playComplete()
            celebrationBurstProgress = 0
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                showTodayCelebration = true
            }
            withAnimation(.easeOut(duration: 0.75)) {
                celebrationBurstProgress = 1.0
            }
        }
    }

    private func tasksBucketedByDay() -> [Date: [ResolvedTaskItem]] {
        let allTasks = store.allTasks()
        let startOfToday = calendar.startOfDay(for: Date())
        var buckets: [Date: [ResolvedTaskItem]] = [:]
        buckets.reserveCapacity(16)
        for item in allTasks {
            let isPending = (item.block.task?.state ?? .pending) == .pending
            if let sched = item.block.task?.scheduleDate {
                let schedDay = calendar.startOfDay(for: sched)
                let targetDay = (schedDay < startOfToday && isPending) ? startOfToday : schedDay
                buckets[targetDay, default: []].append(item)
            } else {
                buckets[startOfToday, default: []].append(item)
            }
        }
        return buckets
    }

    private static let dayNumberFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE"
        return f
    }()

    private func dayNumberTitle(_ date: Date) -> String {
        Self.dayNumberFormatter.string(from: date)
    }

    private func weekdayName(_ date: Date) -> String {
        Self.weekdayFormatter.string(from: date)
    }

    private func relativeDayLabel(_ date: Date) -> String? {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return nil
    }
}
