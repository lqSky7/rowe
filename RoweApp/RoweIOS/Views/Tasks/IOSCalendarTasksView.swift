import Photos
import PhotosUI
import Portal
import SwiftUI
import UIKit
import RoweCore

enum IOSTaskViewMode {
    case calendar
    case allTasks
}

/// iOS Calendar & Tasks view:
/// - Date-grouped timeline with crisp hairline separators under every day header
/// - Progressive blur fade on top and bottom edges
/// - Bolder, easy-to-read multiline task titles with red-cross glow and accent tick glow
/// - "View Completed" shown only once all tasks for a day are completed
/// - "Show Previous Days" cleanly tucked inside the ••• menu (no accidental down-scroll reveal)
/// - Unified floating Task Composer supporting Today/Tomorrow/Calendar, Daily/Weekly/Monthly repeat, and pasting/attaching photos.
struct IOSCalendarTasksView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let mode: IOSTaskViewMode
    let zoomNamespace: Namespace.ID
    var searchReveal: IOSCalendarSearchReveal? = nil
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var mountedDays: Set<Date> = []
    @State private var resolvedSearchTicket: UUID?
    @AccessibilityFocusState private var focusedResult: IOSCalendarSearchAnchor?
    var flightCoordinator: IOSTaskFlightCoordinator? = nil
    var downsyncWaveCoordinator: IOSDownsyncWaveCoordinator? = nil
    var onOpenSettings: @MainActor () -> Void
    var onOpenQuickAdd: (Date?) -> Void
    var onEditTask: (ResolvedTaskItem) -> Void

    @State private var showCompleted: Bool = false
    @State private var showPreviousDays: Bool = false
    @State private var expandedCompletedDays: Set<Date> = []
    @State private var lingeringTaskIds: Set<String> = []
    @State private var lingerTimers: [String: Task<Void, Never>] = [:]
    @State private var lingeringHabitKeys: Set<String> = []
    @State private var habitLingerTimers: [String: Task<Void, Never>] = [:]
    @State private var cachedTasksById: [String: ResolvedTaskItem] = [:]
    @State private var exitingDeletedTasks: [ResolvedTaskItem] = []
    @State private var deletedExitTask: Task<Void, Never>? = nil
    @State private var dropTargetedTaskId: String? = nil
    @State private var dropTargetedDay: Date? = nil

    private var reduceMotion: Bool {
        systemReduceMotion || store.settings.reduceAnimations
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var allTasks: [ResolvedTaskItem] {
        store.allTasks()
    }

    private var visibleDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let startOffset = showPreviousDays ? -5 : 0
        var days = (startOffset...6).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        // Search can reveal one historical or distant result without materializing all intervening days.
        if let day = searchReveal?.request?.anchor.day, !days.contains(day) { days.append(day); days.sort() }
        return days
    }

    private func tasksBucketedByDay() -> [Date: [ResolvedTaskItem]] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        var buckets: [Date: [ResolvedTaskItem]] = [:]
        for item in allTasks {
            let isPending = (item.block.task?.state ?? .pending) == .pending
            let day = WorkspaceNavigationPolicy.taskDisplayDay(scheduled: item.block.task?.scheduleDate,
                pending: isPending, today: startOfToday, calendar: cal)
            buckets[day, default: []].append(item)
        }
        return buckets
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if searchReveal?.missing == true {
                        Label("This search result is no longer available.", systemImage: "magnifyingglass")
                            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18)
                    }
                    if mode == .calendar {
                        let cal = Calendar.current
                        let buckets = tasksBucketedByDay()
                        let todayStart = cal.startOfDay(for: Date())
                        let todayTasksUnique: [ResolvedTaskItem] = {
                            var seen: Set<String> = []
                            return (buckets[todayStart] ?? []).filter { seen.insert($0.block.id).inserted }
                        }()
                        let todayCompletedCount = todayTasksUnique.filter { ($0.block.task?.state ?? .pending) != .pending }.count
                        let todayRemainingCount = todayTasksUnique.count - todayCompletedCount

                        DailyTaskSummaryHeader(
                            completedCount: todayCompletedCount,
                            remainingCount: todayRemainingCount,
                            fontSize: 20,
                            ringSize: 48,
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
                        .padding(.top, 4)

                        LazyVStack(alignment: .leading, spacing: 34) {
                            ForEach(visibleDays, id: \.self) { day in
                                daySection(for: day, dayTasks: buckets[cal.startOfDay(for: day)] ?? [])
                                    .id(day)
                                    .onAppear { mountedDays.insert(day) }
                                    .onDisappear { mountedDays.remove(day) }
                                    .transition(.opacity)
                            }
                        }
                    } else {
                        allTasksBody
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 124)
            }
            .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: reduceMotion)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: searchReveal?.request, initial: true) { _, request in
                guard let request else { return }
                if request.isFinished {
                    showCompleted = true
                    expandedCompletedDays.insert(request.anchor.day)
                }
                if !mountedDays.contains(request.anchor.day) {
                    // Materialize the lazy day first. Never animate across months of unrelated rows.
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { proxy.scrollTo(request.anchor.day, anchor: .top) }
                }
            }
            .onPreferenceChange(IOSCalendarVisibleSearchTicket.self) { ticket in
                guard let ticket, ticket != resolvedSearchTicket,
                      let request = searchReveal?.request, request.ticket == ticket else { return }
                resolvedSearchTicket = ticket
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    proxy.scrollTo(request.anchor)
                } completion: {
                    guard searchReveal?.request?.ticket == ticket else { return }
                    if UIAccessibility.isVoiceOverRunning { focusedResult = request.anchor }
                }
            }
        }
        .navigationTitle(mode == .calendar ? "" : "Tasks")
        .navigationBarTitleDisplayMode(mode == .calendar ? .inline : .large)
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Show Completed", isOn: $showCompleted)
                    if mode == .calendar {
                        Toggle("Show Previous Days", isOn: $showPreviousDays)
                    }
                    Divider()
                    Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                        IOSHaptics.shared.tap()
                        store.triggerManualSync()
                    }
                    Button("Add Task", systemImage: "plus") { onOpenQuickAdd(nil) }
                    Button("Add Habit", systemImage: "repeat.circle") {
                        IOSHaptics.shared.tap()
                        store.activeHabitEditor = .create
                    }
                } label: {
                    RoweIcon("ellipsis", size: 15)
                }
            }
        }
        .onAppear {
            refreshCachedTasks()
        }
        .onChange(of: allTasks.map(\.id)) {
            refreshCachedTasks()
        }
        .onChange(of: showCompleted) { _, enabled in
            if !enabled {
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    expandedCompletedDays.removeAll()
                }
            }
        }
        .onChange(of: store.downsyncWaveId) {
            handleRemoteTaskDownsyncAnimations()
        }
        .onDisappear {
            showPreviousDays = false
            deletedExitTask?.cancel()
            for timer in habitLingerTimers.values { timer.cancel() }
            habitLingerTimers.removeAll()
        }
        .sheet(item: $store.activeHabitEditor) { req in
            switch req {
            case .create:
                IOSHabitEditorSheet(store: store, editingHabitId: nil)
            case .edit(let habitId):
                IOSHabitEditorSheet(store: store, editingHabitId: habitId)
            }
        }
    }

    private func daySection(for day: Date, dayTasks: [ResolvedTaskItem]) -> some View {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let isToday = cal.isDateInToday(day)
        let isTomorrow = cal.isDateInTomorrow(day)
        let isYesterday = cal.isDateInYesterday(day)

        let livePendingTasks = dayTasks.filter {
            ($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id)
        }
        let liveIds = Set(livePendingTasks.map(\.block.id))
        let dayExitingDeleted = exitingDeletedTasks.filter { item in
            guard !liveIds.contains(item.block.id) else { return false }
            if let sched = item.block.task?.scheduleDate {
                let schedDay = cal.startOfDay(for: sched)
                if isToday { return cal.isDate(schedDay, inSameDayAs: day) || schedDay < startOfToday }
                return cal.isDate(schedDay, inSameDayAs: day)
            }
            return isToday
        }
        let pendingTasks = livePendingTasks + dayExitingDeleted
        let pinnedPendingTasks = pendingTasks.filter { $0.block.task?.isEffectivelyPinned(on: day) == true }
        let pinnedPendingIds = Set(pinnedPendingTasks.map(\.block.id))
        let regularPendingTasks = pendingTasks.filter { !pinnedPendingIds.contains($0.block.id) }
        let finishedTasks = dayTasks.filter {
            ($0.block.task?.state ?? .pending) != .pending && !lingeringTaskIds.contains($0.block.id)
        }
        let dayKey = HabitMetadata.dateKey(for: day)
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
            return !completed || lingeringHabitKeys.contains(lingerKey)
        }
        let finishedHabits = dayHabits.filter { doc in
            let completed = doc.habitMetadata?.isCompleted(on: day) ?? false
            let lingerKey = "\(doc.id)|\(dayKey)"
            return completed && !lingeringHabitKeys.contains(lingerKey)
        }
        let totalFinishedCount = finishedTasks.count + finishedHabits.count
        let showDayCompleted = showCompleted && expandedCompletedDays.contains(day)

        let monthDay = day.formatted(.dateTime.month(.abbreviated).day())
        let weekday = day.formatted(.dateTime.weekday(.wide))

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        if isToday {
                            Text(monthDay)
                                .font(.system(size: 28, weight: .bold))
                            HStack(spacing: 6) {
                                Text("Today")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(selectedAccent)
                                Text("· \(weekday)")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            HStack(spacing: 6) {
                                Text(monthDay)
                                    .font(.system(size: 19, weight: .bold))
                                if isTomorrow {
                                    Text("Tomorrow")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(.secondary)
                                } else if isYesterday {
                                    Text("Yesterday")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                Text("· \(weekday)")
                                    .font(.system(size: 17, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        IOSHaptics.shared.tap()
                        onOpenQuickAdd(day)
                    } label: {
                        RoweIcon("plus", size: 14, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                }

                Divider()
                    .opacity(0.28)
            }
            .padding(.horizontal, 18)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                flightCoordinator?.reportDaySectionFrame(frame, for: day)
            }

            if !pendingHabits.isEmpty {
                IOSGlassMorphContainer(spacing: 12) {
                    VStack(spacing: 10) {
                        ForEach(pendingHabits) { habitDoc in
                            IOSHabitCardView(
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
                                    store.activeHabitEditor = .edit(habitDoc.id)
                                },
                                onDelete: {
                                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        store.deleteHabit(id: habitDoc.id)
                                    }
                                }
                            )
                            .modifier(IOSCalendarSearchMarker(anchor: .init(item: .habit(habitDoc.id), day: day),
                                                              request: searchReveal?.request, focus: $focusedResult))
                            .transition(.roweUnblur)
                        }
                    }
                }
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: pendingHabits.map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)" })
            }

            if !pinnedPendingTasks.isEmpty {
                VStack(spacing: 6) {
                    ForEach(pinnedPendingTasks) { item in
                        let isHiddenForReveal = downsyncWaveCoordinator?.shouldHidePendingReveal(item.block.id) == true
                        let isHidden = (flightCoordinator?.shouldHideRow(item.block.id) == true) || isHiddenForReveal
                        let isDropTarget = dropTargetedTaskId == item.block.id

                        VStack(spacing: 0) {
                            if isDropTarget {
                                Capsule()
                                    .fill(selectedAccent)
                                    .frame(height: 2.5)
                                    .padding(.horizontal, 18)
                                    .padding(.bottom, 4)
                                    .transition(.opacity)
                            }

                            IOSTaskRow(
                                store: store,
                                item: item,
                                referenceDay: day,
                                hideCheckboxForFlight: flightCoordinator?.shouldHideCheckbox(item.block.id) == true,
                                holdContentForUnfurl: flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true,
                                onSelectTask: {
                                    IOSHaptics.shared.tap()
                                    onEditTask(item)
                                }
                            ) { newState in
                                handleTaskStateChange(item: item, newState: newState)
                            }
                            .equatable()
                            .modifier(IOSCalendarSearchMarker(anchor: .init(item: .task(item.block.id), day: day),
                                                              request: searchReveal?.request, focus: $focusedResult))
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, raw.hasPrefix("task:") else { return false }
                            let sourceId = String(raw.dropFirst("task:".count))
                            IOSHaptics.shared.snap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.reorderOrRescheduleTask(sourceBlockId: sourceId, targetBlockId: item.block.id, targetDay: day)
                            }
                            RoweMascotReactionBus.shared.reactTaskRescheduled()
                            dropTargetedTaskId = nil
                            return true
                        } isTargeted: { targeted in
                            if targeted && dropTargetedTaskId != item.block.id {
                                IOSHaptics.shared.tap()
                            }
                            withAnimation(.easeInOut(duration: 0.14)) {
                                dropTargetedTaskId = targeted ? item.block.id : (dropTargetedTaskId == item.block.id ? nil : dropTargetedTaskId)
                            }
                        }
                        .opacity(isHidden ? 0 : 1)
                        .scaleEffect(isHiddenForReveal ? 0.90 : 1.0)
                        .blur(radius: isHiddenForReveal ? 6 : 0)
                        .offset(y: isHiddenForReveal ? -6 : 0)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { frame in
                            flightCoordinator?.reportRowFrame(frame, for: item.block.id)
                        }
                        .transition(.roweUnblur)
                    }
                }
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: pinnedPendingTasks.map(taskVisualSignature))
            }

            if !regularPendingTasks.isEmpty {
                VStack(spacing: 2) {
                    ForEach(regularPendingTasks) { item in
                        let isDownsynced = downsyncWaveCoordinator?.highlightedTaskIds.contains(item.block.id) == true
                        let isHiddenForReveal = downsyncWaveCoordinator?.shouldHidePendingReveal(item.block.id) == true
                        let isHidden = (flightCoordinator?.shouldHideRow(item.block.id) == true) || isHiddenForReveal
                        let isDropTarget = dropTargetedTaskId == item.block.id

                        VStack(spacing: 0) {
                            if isDropTarget {
                                Capsule()
                                    .fill(selectedAccent)
                                    .frame(height: 2.5)
                                    .padding(.horizontal, 18)
                                    .padding(.bottom, 4)
                                    .transition(.opacity)
                            }

                            IOSTaskRow(
                                store: store,
                                item: item,
                                referenceDay: day,
                                hideCheckboxForFlight: flightCoordinator?.shouldHideCheckbox(item.block.id) == true,
                                holdContentForUnfurl: flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true,
                                onSelectTask: {
                                    IOSHaptics.shared.tap()
                                    onEditTask(item)
                                }
                            ) { newState in
                                handleTaskStateChange(item: item, newState: newState)
                            }
                            .equatable()
                            .modifier(IOSCalendarSearchMarker(anchor: .init(item: .task(item.block.id), day: day),
                                                              request: searchReveal?.request, focus: $focusedResult))
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(flightCoordinator?.isEditingRow(item.block.id) == true ? selectedAccent.opacity(0.10) : Color.clear)
                                    .padding(.horizontal, 8)
                            )
                            .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: flightCoordinator?.isEditingRow(item.block.id) == true)
                            .draggable("task:\(item.block.id)") {
                                HStack(spacing: 8) {
                                    if item.block.task?.isTeamsTask == true {
                                        RoweTeamsIcon(size: 14)
                                    } else if item.block.task?.source == .craft {
                                        RoweIcon("doc.text", size: 13, weight: .semibold)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        RoweIcon("checkmark.square", size: 13, weight: .semibold)
                                            .foregroundStyle(selectedAccent)
                                    }
                                    Text(item.block.content.isEmpty ? "Task" : String(item.block.content.prefix(40)))
                                        .font(.system(size: 14, weight: .medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, raw.hasPrefix("task:") else { return false }
                            let sourceId = String(raw.dropFirst("task:".count))
                            IOSHaptics.shared.snap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.reorderOrRescheduleTask(sourceBlockId: sourceId, targetBlockId: item.block.id, targetDay: day)
                            }
                            RoweMascotReactionBus.shared.reactTaskRescheduled()
                            dropTargetedTaskId = nil
                            return true
                        } isTargeted: { targeted in
                            if targeted && dropTargetedTaskId != item.block.id {
                                IOSHaptics.shared.tap()
                            }
                            withAnimation(.easeInOut(duration: 0.14)) {
                                dropTargetedTaskId = targeted ? item.block.id : (dropTargetedTaskId == item.block.id ? nil : dropTargetedTaskId)
                            }
                        }
                        .opacity(isHidden ? 0 : 1)
                        .scaleEffect(isHiddenForReveal ? 0.90 : 1.0)
                        .blur(radius: isHiddenForReveal ? 6 : 0)
                        .offset(y: isHiddenForReveal ? -6 : 0)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { frame in
                            flightCoordinator?.reportRowFrame(frame, for: item.block.id)
                        }
                        .transition(.roweUnblur)
                    }
                }
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: regularPendingTasks.map(taskVisualSignature))
            }

            if showCompleted && totalFinishedCount > 0 {
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        if expandedCompletedDays.contains(day) {
                            expandedCompletedDays.remove(day)
                        } else {
                            expandedCompletedDays.insert(day)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        RoweIcon("tray.full", size: 12)
                        Text(showDayCompleted ? "Hide Completed (\(totalFinishedCount))" : "View Completed (\(totalFinishedCount))")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))

                if showDayCompleted {
                    VStack(spacing: 8) {
                        if !finishedHabits.isEmpty {
                            IOSGlassMorphContainer(spacing: 12) {
                                VStack(spacing: 10) {
                                    ForEach(finishedHabits) { habitDoc in
                                        IOSHabitCardView(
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
                                                store.activeHabitEditor = .edit(habitDoc.id)
                                            },
                                            onDelete: {
                                                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                                    store.deleteHabit(id: habitDoc.id)
                                                }
                                            }
                                        )
                                        .modifier(IOSCalendarSearchMarker(anchor: .init(item: .habit(habitDoc.id), day: day),
                                                                          request: searchReveal?.request, focus: $focusedResult))
                                        .transition(.roweUnblur)
                                    }
                                }
                            }
                        }

                        if !finishedTasks.isEmpty {
                            VStack(spacing: 2) {
                                ForEach(finishedTasks) { item in
                                    IOSTaskRow(
                                        store: store,
                                        item: item,
                                        hideCheckboxForFlight: flightCoordinator?.shouldHideCheckbox(item.block.id) == true,
                                        holdContentForUnfurl: flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true,
                                        onSelectTask: {
                                            IOSHaptics.shared.tap()
                                            onEditTask(item)
                                        }
                                    ) { newState in
                                        handleTaskStateChange(item: item, newState: newState)
                                    }
                                    .equatable()
                                    .modifier(IOSCalendarSearchMarker(anchor: .init(item: .task(item.block.id), day: day),
                                                                      request: searchReveal?.request, focus: $focusedResult))
                                    .transition(.roweUnblur)
                                }
                            }
                        }
                    }
                    .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: finishedTasks.map(taskVisualSignature))
                    .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: finishedHabits.map(\.id))
                }
            }
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(dropTargetedDay == day ? selectedAccent.opacity(0.75) : Color.clear, lineWidth: 1.5)
                .padding(.horizontal, 10)
        )
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, raw.hasPrefix("task:") else { return false }
            let sourceId = String(raw.dropFirst("task:".count))
            IOSHaptics.shared.snap()
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                store.reorderOrRescheduleTask(sourceBlockId: sourceId, targetBlockId: nil, targetDay: day)
            }
            RoweMascotReactionBus.shared.reactTaskRescheduled()
            dropTargetedDay = nil
            return true
        } isTargeted: { targeted in
            if targeted && dropTargetedDay != day {
                IOSHaptics.shared.tap()
            }
            withAnimation(.easeInOut(duration: 0.14)) {
                dropTargetedDay = targeted ? day : (dropTargetedDay == day ? nil : dropTargetedDay)
            }
        }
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
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    _ = lingeringHabitKeys.remove(lingerKey)
                }
                habitLingerTimers.removeValue(forKey: lingerKey)
            }
        } else {
            _ = lingeringHabitKeys.remove(lingerKey)
            habitLingerTimers.removeValue(forKey: lingerKey)
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                store.toggleHabitCompletion(id: habitDoc.id, on: day)
            }
        }
    }

    private func handleHabitCompleteWithNote(habitDoc: RoweDocument, on day: Date, note: String) {
        let lingerKey = "\(habitDoc.id)|\(HabitMetadata.dateKey(for: day))"
        habitLingerTimers[lingerKey]?.cancel()
        lingeringHabitKeys.insert(lingerKey)
        store.setHabitLog(id: habitDoc.id, on: day, isCompleted: true, note: note)
        RoweMascotReactionBus.shared.reactHabitCompleted()
        habitLingerTimers[lingerKey] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                _ = lingeringHabitKeys.remove(lingerKey)
            }
            habitLingerTimers.removeValue(forKey: lingerKey)
        }
    }

    @ViewBuilder
    private var allTasksBody: some View {
        let livePending = allTasks.filter {
            ($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id)
        }
        let livePendingIds = Set(livePending.map(\.block.id))
        let todayStart = Calendar.current.startOfDay(for: Date())
        let combinedPending = livePending + exitingDeletedTasks.filter { !livePendingIds.contains($0.block.id) }
        let pinnedAllPending = combinedPending.filter { $0.block.task?.isEffectivelyPinned(on: todayStart) == true }
        let pinnedAllIds = Set(pinnedAllPending.map(\.block.id))
        let pending = pinnedAllPending + combinedPending.filter { !pinnedAllIds.contains($0.block.id) }
        let completed = allTasks.filter {
            ($0.block.task?.state ?? .pending) != .pending && !lingeringTaskIds.contains($0.block.id)
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(pending.count) remaining")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
            }
            .padding(.horizontal, 18)

            if pending.isEmpty {
                RoweIsometricEmptyStateView(
                    kind: .tasksClear,
                    title: "All caught up.",
                    subtitleHeadline: "Nothing left on your list.",
                    message: "Capture a quick task to keep your day moving.",
                    actionTitle: "Add Task",
                    isPaused: reduceMotion
                ) {
                    IOSHaptics.shared.tap()
                    onOpenQuickAdd(nil)
                }
                .padding(.top, 28)
            } else {
                ForEach(pending) { item in
                    let isDownsynced = downsyncWaveCoordinator?.highlightedTaskIds.contains(item.block.id) == true
                    let isHiddenForReveal = downsyncWaveCoordinator?.shouldHidePendingReveal(item.block.id) == true
                    let isHidden = (flightCoordinator?.shouldHideRow(item.block.id) == true) || isHiddenForReveal
                    IOSTaskRow(
                        store: store,
                        item: item,
                        hideCheckboxForFlight: flightCoordinator?.shouldHideCheckbox(item.block.id) == true,
                        holdContentForUnfurl: flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true,
                        onSelectTask: {
                            IOSHaptics.shared.tap()
                            onEditTask(item)
                        }
                    ) { newState in
                        handleTaskStateChange(item: item, newState: newState)
                    }
                    .equatable()
                    .opacity(isHidden ? 0 : 1)
                    .scaleEffect(isHiddenForReveal ? 0.90 : 1.0)
                    .blur(radius: isHiddenForReveal ? 6 : 0)
                    .offset(y: isHiddenForReveal ? -6 : 0)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        flightCoordinator?.reportRowFrame(frame, for: item.block.id)
                    }
                    .transition(.roweUnblur)
                }
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: pending.map(taskVisualSignature))
            }

            if showCompleted && !completed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Completed (\(completed.count))")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                    ForEach(completed) { item in
                        IOSTaskRow(store: store, item: item, onSelectTask: {
                            IOSHaptics.shared.tap()
                            onEditTask(item)
                        }) { newState in
                            handleTaskStateChange(item: item, newState: newState)
                        }
                        .equatable()
                        .transition(.roweUnblur)
                    }
                }
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: completed.map(taskVisualSignature))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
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
        let origin = item.block.task?.originDocumentTitle ?? ""
        return "\(item.id)|\(item.block.content)|\(state)|\(imgs)|\(rep)|\(notes)|\(rem)|\(pin)|\(autoPin)|\(dl)|\(src)|\(origin)"
    }

    private func handleTaskStateChange(item: ResolvedTaskItem, newState: TaskCompletionState) {
        let id = item.block.id
        lingerTimers[id]?.cancel()
        lingerTimers.removeValue(forKey: id)

        if newState == .pending {
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                lingeringTaskIds.remove(id)
                store.setTaskState(docId: item.documentId, blockId: id, state: newState)
            }
            RoweMascotReactionBus.shared.reactTaskUncompleted()
            return
        }

        lingeringTaskIds.insert(id)
        store.setTaskState(docId: item.documentId, blockId: id, state: newState)
        if newState == .canceled {
            RoweMascotReactionBus.shared.reactTaskCanceled()
        } else {
            let todayStart = Calendar.current.startOfDay(for: Date())
            let todayTasks = tasksBucketedByDay()[todayStart] ?? []
            let remaining = todayTasks.filter { ($0.block.task?.state ?? .pending) == .pending }.count
            RoweMascotReactionBus.shared.reactTaskCompleted(remaining: remaining, total: todayTasks.count)
        }

        lingerTimers[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            _ = withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                lingeringTaskIds.remove(id)
            }
            lingerTimers.removeValue(forKey: id)
        }
    }

    private func refreshCachedTasks() {
        var updated = cachedTasksById
        for item in allTasks {
            updated[item.block.id] = item
        }
        let liveOrExitingIds = Set(allTasks.map(\.block.id)).union(exitingDeletedTasks.map(\.block.id))
        cachedTasksById = updated.filter { liveOrExitingIds.contains($0.key) }
    }

    /// Smoothly animates remote task deletions and remote tickmarks/cancellations as the downsync wave passes.
    private func handleRemoteTaskDownsyncAnimations() {
        let currentById = Dictionary(allTasks.map { ($0.block.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. Remote tickmarks/cancellations: keep the row visible long enough for checkbox + strikethrough to animate,
        //    then smoothly collapse it out of the pending list.
        for id in store.downsyncedStateChangedTaskIds {
            guard let item = currentById[id] else { continue }
            let newState = item.block.task?.state ?? .pending
            if newState != .pending {
                lingerTimers[id]?.cancel()
                lingeringTaskIds.insert(id)
                lingerTimers[id] = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_650_000_000)
                    guard !Task.isCancelled else { return }
                    _ = withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        lingeringTaskIds.remove(id)
                    }
                    lingerTimers.removeValue(forKey: id)
                }
            }
        }

        // 2. Remote deletions: keep deleted rows alive for ~260ms until the wave clears, then smoothly blur/collapse them out.
        let deletedItems = store.downsyncedDeletedTaskIds.compactMap { cachedTasksById[$0] }
        if !deletedItems.isEmpty {
            deletedExitTask?.cancel()
            exitingDeletedTasks = deletedItems
            let deletedIds = Set(deletedItems.map(\.block.id))
            deletedExitTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 260_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.46, dampingFraction: 0.84)) {
                    exitingDeletedTasks.removeAll { deletedIds.contains($0.block.id) }
                }
                for id in deletedIds {
                    cachedTasksById.removeValue(forKey: id)
                }
            }
        }
    }
}

struct IOSTaskRow: View, Equatable {
    nonisolated static func == (lhs: IOSTaskRow, rhs: IOSTaskRow) -> Bool {
        lhs.item.id == rhs.item.id
            && lhs.item.documentId == rhs.item.documentId
            && lhs.item.isInbox == rhs.item.isInbox
            && lhs.item.block == rhs.item.block
            && Calendar.current.isDate(lhs.referenceDay, inSameDayAs: rhs.referenceDay)
            && lhs.hideCheckboxForFlight == rhs.hideCheckboxForFlight
            && lhs.holdContentForUnfurl == rhs.holdContentForUnfurl
    }

    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let item: ResolvedTaskItem
    var referenceDay: Date = Calendar.current.startOfDay(for: Date())
    var hideCheckboxForFlight: Bool = false
    var holdContentForUnfurl: Bool = false
    var onSelectTask: (() -> Void)? = nil
    var onStateChange: ((TaskCompletionState) -> Void)? = nil
    @State private var redFlash = false
    @State private var accentFlash = false
    @State private var popScale: CGFloat = 1.0
    @State private var lastTapDate: Date = .distantPast
    @State private var lastLocalToggleDate: Date = .distantPast
    @State private var isRescheduleLiftOpen: Bool = false

    private var state: TaskCompletionState {
        item.block.task?.state ?? .pending
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var isTeamsTask: Bool {
        item.block.task?.isTeamsTask ?? false
    }

    private var isCraftTask: Bool {
        item.block.task?.source == .craft
    }

    private var isEffectivelyPinned: Bool {
        item.block.task?.isEffectivelyPinned(on: referenceDay) ?? false
    }

    private var showPinnedHighlight: Bool {
        isEffectivelyPinned && state == .pending
    }

    private var rowAccent: Color {
        if isTeamsTask && showPinnedHighlight {
            return RoweTeamsBrand.accentColor(isDark: colorScheme == .dark)
        }
        return selectedAccent
    }

    private var checkboxGlowColor: Color {
        if redFlash { return Color.red.opacity(0.50) }
        if accentFlash { return rowAccent.opacity(0.50) }
        if state == .canceled { return Color.red.opacity(0.24) }
        if state == .completed { return rowAccent.opacity(0.24) }
        return .clear
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(checkboxGlowColor)
                    .frame(width: 24, height: 24)
                    .blur(radius: 4)
                    .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(
                        redFlash || state == .canceled
                            ? Color.red
                            : (state == .completed ? rowAccent : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(
                                redFlash || state == .canceled
                                    ? Color.red
                                    : (state == .completed ? Color.clear : (showPinnedHighlight ? rowAccent.opacity(0.65) : Color.primary.opacity(0.35))),
                                lineWidth: 1.4
                            )
                    )
                if state == .completed && !redFlash {
                    RoweIcon("checkmark", size: 10.5, weight: .bold)
                        .foregroundStyle((isTeamsTask ? false : store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark)) ? Color.black.opacity(0.88) : Color.white)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                } else if state == .canceled || redFlash {
                    RoweIcon("xmark", size: 10, weight: .bold)
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.16), value: redFlash)
            .animation(.easeOut(duration: 0.16), value: accentFlash)
            .scaleEffect(popScale)
            .opacity(hideCheckboxForFlight ? 0 : 1)
            .frame(width: 19, height: 19)
            // Generous tap padding above/below/left, but tight 3pt trailing margin so tapping near text never triggers completion
            .padding(.top, 9)
            .padding(.bottom, 9)
            .padding(.leading, 9)
            .padding(.trailing, 3)
            .contentShape(Rectangle())
            .padding(.top, -9)
            .padding(.bottom, -9)
            .padding(.leading, -9)
            .padding(.trailing, -3)
            .onTapGesture {
                let now = Date()
                if now.timeIntervalSince(lastTapDate) < 0.34 {
                    lastTapDate = .distantPast
                    triggerCrossOut()
                } else {
                    lastTapDate = now
                    triggerCompleteToggle()
                }
            }

            HStack(spacing: 8) {
                if isTeamsTask {
                    RoweTeamsIcon(size: 17)
                }

                VStack(alignment: .leading, spacing: 3) {
                    AnimatedStrikethroughText(
                        item.block.content.isEmpty ? "Untitled Task" : item.block.content,
                        isStruck: state != .pending,
                        strikeColor: state == .canceled ? Color.red.opacity(0.85) : .secondary,
                        font: .system(size: 16, weight: showPinnedHighlight ? .semibold : .medium),
                        lineLimit: 2,
                        reduceMotion: store.settings.reduceAnimations
                    )

                    if isCraftTask {
                        HStack(spacing: 5) {
                            Text("Craft")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                                )
                            if let originTitle = item.block.task?.originDocumentTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !originTitle.isEmpty {
                                Text(originTitle)
                                    .font(.system(size: 11.5, weight: .regular))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 6)

                if let deadlineLabel = item.block.task?.deadlineCountdownLabel(from: referenceDay) {
                    Text(deadlineLabel)
                        .font(.system(size: 11, weight: showPinnedHighlight ? .semibold : .medium))
                        .foregroundStyle(showPinnedHighlight ? rowAccent : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(showPinnedHighlight ? rowAccent.opacity(colorScheme == .dark ? 0.22 : 0.15) : Color.primary.opacity(0.08))
                        )
                        .lineLimit(1)
                        .transition(.scale(scale: 0.82).combined(with: .opacity))
                }

                if showPinnedHighlight {
                    RoweIcon("pin.fill", size: 11.5)
                        .foregroundStyle(rowAccent)
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                }

                if let imgs = item.block.task?.attachedImagesBase64, !imgs.isEmpty {
                    HStack(spacing: 3) {
                        RoweIcon("photo", size: 10.5)
                        Text("\(imgs.count)")
                            .font(.system(size: 11, weight: .medium))
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .transition(.scale(scale: 0.78).combined(with: .opacity))
                }

                if item.block.task?.repeatRule != nil {
                    RoweIcon("repeat", size: 11.5)
                        .foregroundStyle(showPinnedHighlight ? rowAccent.opacity(0.88) : Color.secondary)
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(showPinnedHighlight ? rowAccent.opacity(0.14) : Color.primary.opacity(0.08)))
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                }

                if state == .pending {
                    taskQuickRescheduleLift
                }
            }
            .opacity(holdContentForUnfurl ? 0 : 1)
            .blur(radius: holdContentForUnfurl ? 7 : 0)
            .offset(x: holdContentForUnfurl ? -10 : 0)
            .animation(
                IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations),
                value: "\(item.block.content)|\(item.block.task?.attachedImagesBase64.count ?? 0)|\(item.block.task?.repeatRule?.frequency.rawValue ?? "")|\(item.block.task?.notes.isEmpty ?? true)|\(showPinnedHighlight)"
            )
            .contentShape(Rectangle())
            .onTapGesture {
                onSelectTask?()
            }
        }
        .padding(.horizontal, showPinnedHighlight ? 14 : 18)
        .padding(.vertical, showPinnedHighlight ? 11 : 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(showPinnedHighlight ? rowAccent.opacity(colorScheme == .dark ? 0.18 : 0.12) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            showPinnedHighlight ? rowAccent.opacity(colorScheme == .dark ? 0.38 : 0.28) : Color.clear,
                            lineWidth: showPinnedHighlight ? 0.9 : 0
                        )
                )
        )
        .padding(.horizontal, showPinnedHighlight ? 10 : 0)
        .onChange(of: state) { _, newState in
            animateRemoteStateTransition(to: newState)
        }
        .contextMenu {
            Section {
                Button(isEffectivelyPinned ? "Unpin Task" : "Pin Task", systemImage: isEffectivelyPinned ? "pin.slash" : "pin") {
                    IOSHaptics.shared.tap()
                    let nextPinned = !isEffectivelyPinned
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.setTaskPinned(docId: item.documentId, blockId: item.block.id, isPinned: nextPinned)
                    }
                    RoweMascotReactionBus.shared.reactTaskPinned(isPinned: nextPinned)
                }
                if let urlStr = item.block.task?.externalURL, let url = URL(string: urlStr) {
                    Button(isTeamsTask ? "Open in Teams" : (isCraftTask ? "Open in Craft" : "Open Link"), systemImage: "arrow.up.right.square") {
                        UIApplication.shared.open(url)
                    }
                }
                Menu("Schedule Task", systemImage: "calendar") {
                    Button("Today", systemImage: "sun.max") {
                        updateTaskMeta { $0.scheduleDate = Calendar.current.startOfDay(for: Date()) }
                        RoweMascotReactionBus.shared.reactTaskRescheduled()
                    }
                    Button("Tomorrow", systemImage: "sunrise") {
                        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
                        updateTaskMeta { $0.scheduleDate = tomorrow }
                        RoweMascotReactionBus.shared.reactTaskRescheduled()
                    }
                }
                Button("Edit Task…", systemImage: "pencil") {
                    onSelectTask?()
                }
                Menu("Repeat", systemImage: "repeat") {
                    Button("Off") {
                        updateTaskMeta { $0.repeatRule = nil }
                    }
                    ForEach([RepeatFrequency.daily, .weekly, .monthly], id: \.self) { freq in
                        Button(freq.rawValue) {
                            let start = item.block.task?.scheduleDate ?? Calendar.current.startOfDay(for: Date())
                            let weekday = Calendar.current.component(.weekday, from: start)
                            updateTaskMeta {
                                $0.scheduleDate = $0.scheduleDate ?? start
                                $0.repeatRule = RepeatRule(frequency: freq, weekdayIndex: freq == .weekly ? weekday : nil, startDate: start)
                            }
                        }
                    }
                }
            }
            Section {
                Button(state == .completed ? "Mark as Incomplete" : "Mark as Completed", systemImage: "checkmark.square.fill") {
                    triggerCompleteToggle()
                }
                Button(state == .canceled ? "Uncancel Task" : "Mark as Cancelled", systemImage: "xmark.square.fill") {
                    triggerCrossOut()
                }
            }
            Section {
                Button("Copy", systemImage: "doc.on.doc") {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = item.block.content
                }
                Button("Delete Task", systemImage: "trash", role: .destructive) {
                    IOSHaptics.shared.errorBuzz()
                    store.deleteBlock(in: item.documentId, blockId: item.block.id)
                    RoweMascotReactionBus.shared.reactTaskDeleted()
                }
            }
        }
    }

    private var taskQuickRescheduleLift: some View {
        let currentSchedule = item.block.task?.scheduleDate ?? Calendar.current.startOfDay(for: Date())
        return Lift(isPresented: $isRescheduleLiftOpen) {
            VStack(alignment: .leading, spacing: isRescheduleLiftOpen ? 10 : 0) {
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        isRescheduleLiftOpen.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon("calendar", size: 15)
                            .font(.system(size: isRescheduleLiftOpen ? 13 : 11.5, weight: .semibold))
                        if isRescheduleLiftOpen {
                            Text("Reschedule")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            RoweIcon("xmark.circle.fill", size: 15)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(isRescheduleLiftOpen ? .primary : .secondary)
                    .padding(isRescheduleLiftOpen ? 10 : 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isRescheduleLiftOpen {
                    Divider().opacity(0.22)

                    HStack(spacing: 6) {
                        quickRescheduleChip("Today", icon: "sun.max") {
                            rescheduleTask(to: Calendar.current.startOfDay(for: Date()))
                        }
                        quickRescheduleChip("Tomorrow", icon: "sunrise") {
                            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                            rescheduleTask(to: tomorrow)
                        }
                        quickRescheduleChip("+1 Wk", icon: "calendar.badge.plus") {
                            let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                            rescheduleTask(to: nextWeek)
                        }
                    }
                    .padding(.horizontal, 10)

                    DatePicker(
                        "Date",
                        selection: Binding(
                            get: { currentSchedule },
                            set: { newDate in
                                rescheduleTask(to: Calendar.current.startOfDay(for: newDate))
                            }
                        ),
                        displayedComponents: [.date]
                    )
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
            .frame(width: isRescheduleLiftOpen ? 256 : nil)
            .background(
                RoundedRectangle(cornerRadius: isRescheduleLiftOpen ? 20 : 6, style: .continuous)
                    .fill(isRescheduleLiftOpen ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.primary.opacity(0.06)))
                    .overlay(
                        RoundedRectangle(cornerRadius: isRescheduleLiftOpen ? 20 : 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isRescheduleLiftOpen ? 0.12 : 0.0), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(isRescheduleLiftOpen ? 0.18 : 0.0), radius: isRescheduleLiftOpen ? 18 : 0, y: isRescheduleLiftOpen ? 8 : 0)
            )
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: isRescheduleLiftOpen)
        .liftPlacement(.source(anchor: .trailing))
        .liftDismissal(.outsideInteraction)
        .liftAvoidance(.automatic, .tabBar)
    }

    private func quickRescheduleChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func rescheduleTask(to date: Date) {
        updateTaskMeta { $0.scheduleDate = date }
        RoweMascotReactionBus.shared.reactTaskRescheduled()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            isRescheduleLiftOpen = false
        }
    }

    private func triggerPop() {
        withAnimation(.spring(response: 0.16, dampingFraction: 0.55)) {
            popScale = 1.18
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                popScale = 1.0
            }
        }
    }

    private func animateRemoteStateTransition(to newState: TaskCompletionState) {
        guard Date().timeIntervalSince(lastLocalToggleDate) > 0.25 else { return }
        triggerPop()
        if newState == .completed {
            withAnimation(.easeOut(duration: 0.10)) { accentFlash = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 360_000_000)
                withAnimation(.easeInOut(duration: 0.26)) { accentFlash = false }
            }
        } else if newState == .canceled {
            withAnimation(.easeOut(duration: 0.10)) { redFlash = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 360_000_000)
                withAnimation(.easeInOut(duration: 0.26)) { redFlash = false }
            }
        }
    }

    private func triggerCompleteToggle() {
        lastLocalToggleDate = Date()
        triggerPop()
        let next: TaskCompletionState = state == .pending ? .completed : .pending
        if next == .completed {
            IOSHaptics.shared.taskComplete()
            withAnimation(.easeOut(duration: 0.08)) { accentFlash = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 340_000_000)
                withAnimation(.easeInOut(duration: 0.24)) { accentFlash = false }
            }
        } else {
            IOSHaptics.shared.tap()
        }
        applyState(next)
    }

    private func triggerCrossOut() {
        lastLocalToggleDate = Date()
        triggerPop()
        IOSHaptics.shared.errorBuzz()
        withAnimation(.easeOut(duration: 0.08)) { redFlash = true }
        let next: TaskCompletionState = state == .canceled ? .pending : .canceled
        applyState(next)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 340_000_000)
            withAnimation(.easeInOut(duration: 0.24)) { redFlash = false }
        }
    }

    private func updateTaskMeta(_ mutate: (inout TaskMetadata) -> Void) {
        IOSHaptics.shared.tap()
        store.updateBlock(in: item.documentId, blockId: item.block.id) { block in
            var meta = block.task ?? TaskMetadata(isInbox: item.isInbox)
            mutate(&meta)
            block.task = meta
        }
    }

    private func applyState(_ next: TaskCompletionState) {
        if let onStateChange {
            onStateChange(next)
        } else {
            store.setTaskState(docId: item.documentId, blockId: item.block.id, state: next)
        }
    }
}

/// Unified compact floating Task Composer (used for BOTH creating and editing tasks):
/// 1. Schedule date: Today, Tomorrow, or Open Calendar (inline graphical calendar)
/// 2. Cycling conversational prompt ("What dya wanna do today?")
/// 3. Repeat: Daily, Weekly, Monthly + Paste/Attach Photos (matching Mac)
private struct OptionalComposerGlassModifier: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.roweIOSGlassRoundedRect(radius: 24, interactive: false)
        } else {
            content
        }
    }
}

private enum IOSQuickAddComposerMode: Equatable {
    case compose
    case photoPicker
    case deleteConfirm
}

struct IOSQuickAddTaskCard: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable var store: WorkspaceStore
    let editingItem: ResolvedTaskItem?
    var embedGlassBackground: Bool = true
    var immediateFocus: Bool = true
    var onCreatedTaskForFlight: ((ResolvedTaskItem, CGRect, CGRect) -> Void)? = nil
    var onOpenDayDocument: ((String) -> Void)? = nil
    var onSwipeDismiss: (() -> Void)? = nil
    var onClose: () -> Void

    private static let prompts: [String] = [
        "What dya wanna do today?",
        "What's next on your mind?",
        "Something quick to knock out?",
        "What are we getting done?",
        "Capture it before it slips…"
    ]
    @MainActor private static var promptCursor: Int = 0

    @State private var text: String
    @State private var scheduleDate: Date
    @State private var repeatRule: RepeatRule?
    @State private var attachedImagesBase64: [String]
    @State private var composerMode: IOSQuickAddComposerMode = .compose
    @State private var showCalendarPicker: Bool = false
    @State private var expandPhotoPicker: Bool = false
    @State private var showInlineCamera: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var previewImageIndex: Int? = nil
    @State private var didCopyPreviewImage: Bool = false
    @State private var cardFrame: CGRect = .zero
    @State private var textFieldFrame: CGRect = .zero
    @State private var dragOffsetY: CGFloat = 0
    @State private var dismissOpacity: Double = 1.0
    @State private var isDismissingBySwipe: Bool = false
    @State private var promptPlaceholder: String
    @State private var undoStack: [String] = []
    @State private var redoStack: [String] = []
    @State private var isApplyingHistory = false
    @State private var isFocused: Bool
    @Namespace private var photoExpandNS

    init(
        store: WorkspaceStore,
        initialDate: Date = Calendar.current.startOfDay(for: Date()),
        editingItem: ResolvedTaskItem? = nil,
        embedGlassBackground: Bool = true,
        immediateFocus: Bool = true,
        onCreatedTaskForFlight: ((ResolvedTaskItem, CGRect, CGRect) -> Void)? = nil,
        onOpenDayDocument: ((String) -> Void)? = nil,
        onSwipeDismiss: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.store = store
        self.editingItem = editingItem
        self.embedGlassBackground = embedGlassBackground
        self.immediateFocus = immediateFocus
        self._isFocused = State(initialValue: immediateFocus)
        self.onCreatedTaskForFlight = onCreatedTaskForFlight
        self.onOpenDayDocument = onOpenDayDocument
        self.onSwipeDismiss = onSwipeDismiss
        self.onClose = onClose
        let idx = Self.promptCursor % Self.prompts.count
        Self.promptCursor += 1
        self._promptPlaceholder = State(initialValue: Self.prompts[idx])

        if let item = editingItem {
            self._text = State(initialValue: item.block.content)
            self._scheduleDate = State(initialValue: item.block.task?.scheduleDate ?? Calendar.current.startOfDay(for: initialDate))
            self._repeatRule = State(initialValue: item.block.task?.repeatRule)
            self._attachedImagesBase64 = State(initialValue: item.block.task?.attachedImagesBase64 ?? [])
        } else {
            self._text = State(initialValue: "")
            self._scheduleDate = State(initialValue: Calendar.current.startOfDay(for: initialDate))
            self._repeatRule = State(initialValue: nil)
            self._attachedImagesBase64 = State(initialValue: [])
        }
    }

    private var isEditing: Bool { editingItem != nil }

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var isDarkMode: Bool {
        switch store.settings.appearanceMode {
        case .system: systemColorScheme == .dark
        case .light: false
        case .dark: true
        }
    }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDarkMode))
    }

    private var dateLabel: String {
        if Calendar.current.isDateInToday(scheduleDate) { return "Today" }
        if Calendar.current.isDateInTomorrow(scheduleDate) { return "Tomorrow" }
        return scheduleDate.formatted(.dateTime.month(.abbreviated).day())
    }

    private let allowedRepeats: [RepeatFrequency] = [.daily, .weekly, .monthly]

    private func switchMode(to target: IOSQuickAddComposerMode, refocusWhenCompose: Bool = false) {
        if target == .deleteConfirm {
            IOSKeyboard.dismiss()
            isFocused = false
        }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.84)) {
            showCalendarPicker = false
            if target != .photoPicker { showInlineCamera = false }
            composerMode = target
        }
        if target == .photoPicker {
            Task { await IOSPhotoLibraryPermission.ensureAuthorized() }
        } else if target == .compose && refocusWhenCompose && !isFocused {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                isFocused = true
            }
        }
    }

    var body: some View {
        ZStack {
            composeContent
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .opacity(composerMode == .compose ? 1 : 0)
                .allowsHitTesting(composerMode == .compose)
                .accessibilityHidden(composerMode != .compose)

            if composerMode == .photoPicker {
                inlinePhotoPickerContent
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }

            if composerMode == .deleteConfirm {
                deleteConfirmContent
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.84), value: composerMode)
        .modifier(OptionalComposerGlassModifier(enabled: embedGlassBackground))
        .scaleEffect(embedGlassBackground ? max(0.94, 1.0 - max(0, dragOffsetY) / 1800.0) : 1.0)
        .offset(y: embedGlassBackground ? dragOffsetY : 0)
        .opacity(embedGlassBackground ? dismissOpacity : 1.0)
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    guard !isDismissingBySwipe else { return }
                    let dy = value.translation.height
                    let dx = value.translation.width
                    guard abs(dy) > abs(dx) * 0.9 || dragOffsetY > 0 else { return }
                    dragOffsetY = dy > 0 ? dy : dy * 0.14
                }
                .onEnded { value in
                    guard !isDismissingBySwipe else { return }
                    let dy = value.translation.height
                    let predicted = value.predictedEndTranslation.height
                    if dy > 44 || predicted > 95 {
                        isDismissingBySwipe = true
                        IOSHaptics.shared.tap()
                        isFocused = false
                        IOSKeyboard.dismiss()
                        if let onSwipeDismiss {
                            onSwipeDismiss()
                        } else {
                            onClose()
                        }
                        isDismissingBySwipe = false
                    } else {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            dragOffsetY = 0
                        }
                    }
                },
            including: embedGlassBackground ? .all : .subviews
        )
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            cardFrame = frame
        }
        .fullScreenCover(isPresented: $expandPhotoPicker) {
            NavigationStack {
                PhotosPicker("", selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .navigationTitle("Photos")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { expandPhotoPicker = false }
                        }
                    }
            }
            .navigationTransition(.zoom(sourceID: "task-photo-expand", in: photoExpandNS))
        }
        .sheet(isPresented: Binding(
            get: { previewImageIndex != nil },
            set: { if !$0 { previewImageIndex = nil; didCopyPreviewImage = false } }
        )) {
            if let idx = previewImageIndex, attachedImagesBase64.indices.contains(idx) {
                imagePreviewSheet(index: idx, base64: attachedImagesBase64[idx])
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data),
                   let encoded = Self.encodeCompressedBase64(img) {
                    await MainActor.run {
                        IOSHaptics.shared.tap()
                        attachedImagesBase64.append(encoded)
                        selectedPhotoItem = nil
                        expandPhotoPicker = false
                        switchMode(to: .compose, refocusWhenCompose: true)
                    }
                }
            }
        }
        .onAppear {
            if immediateFocus && composerMode == .compose {
                isFocused = true
            }
        }
    }

    // MARK: - Mode 1: Compose

    private var composeContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Top bar: When to schedule (Today, Tomorrow, Open Calendar) + Close
            HStack {
                Menu {
                    Button("Today", systemImage: "sun.max") {
                        IOSHaptics.shared.tap()
                        scheduleDate = Calendar.current.startOfDay(for: Date())
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showCalendarPicker = false
                        }
                    }
                    Button("Tomorrow", systemImage: "sunrise") {
                        IOSHaptics.shared.tap()
                        scheduleDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showCalendarPicker = false
                        }
                    }
                    Divider()
                    Button("Open Calendar…", systemImage: "calendar") {
                        IOSHaptics.shared.tap()
                        IOSKeyboard.dismiss()
                        isFocused = false
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showCalendarPicker.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        RoweIcon("calendar", size: 14)
                            .foregroundStyle(resolvedAccent)
                        Text(dateLabel)
                            .font(.system(size: 15, weight: .medium))
                            .contentTransition(.numericText())
                        RoweIcon("chevron.down", size: 10, weight: .semibold)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }

                Spacer()

                Button {
                    IOSHaptics.shared.tap()
                    dismissCard()
                } label: {
                    RoweIcon("xmark", size: 12, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())
            }

            if showCalendarPicker {
                DatePicker(
                    "Schedule Date",
                    selection: $scheduleDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(resolvedAccent)
                .onChange(of: scheduleDate) { _, newDate in
                    IOSHaptics.shared.tap()
                    scheduleDate = Calendar.current.startOfDay(for: newDate)
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        showCalendarPicker = false
                    }
                    isFocused = true
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            // 2. Task title with cycling conversational placeholder + direct screenshot paste
            IOSPasteableTaskTextView(
                text: $text,
                placeholder: promptPlaceholder,
                isFocused: $isFocused,
                tintColor: UIColor(resolvedAccent),
                onSubmit: { saveAndClose() },
                onPasteImage: { pasted in
                    if let encoded = Self.encodeCompressedBase64(pasted) {
                        IOSHaptics.shared.tap()
                        attachedImagesBase64.append(encoded)
                    }
                }
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                textFieldFrame = frame
            }
            .onChange(of: text) { oldValue, newValue in
                guard !isApplyingHistory, oldValue != newValue else { return }
                undoStack.append(oldValue)
                if undoStack.count > 40 { undoStack.removeFirst() }
                redoStack.removeAll()
            }

            if !attachedImagesBase64.isEmpty {
                attachedPhotosStrip
            }

            composerToolbar
        }
    }

    // MARK: - Mode 2: Edge-to-Edge Inline Photo Picker (Over Keyboard)

    private var inlinePhotoPickerContent: some View {
        Group {
            if showInlineCamera {
                IOSInlineCameraView(
                    onCapture: { captured in
                        if let encoded = Self.encodeCompressedBase64(captured) {
                            attachedImagesBase64.append(encoded)
                        }
                        showInlineCamera = false
                        switchMode(to: .compose, refocusWhenCompose: true)
                    },
                    onBack: {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showInlineCamera = false
                        }
                    }
                )
            } else {
                PhotosPicker("", selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .photosPickerDisabledCapabilities(.collectionNavigation)
                    .photosPickerAccessoryVisibility(.hidden)
                    .overlay(alignment: .topLeading) {
                        taskPhotoOverlayButton(systemImage: "chevron.left") {
                            IOSHaptics.shared.tap()
                            switchMode(to: .compose, refocusWhenCompose: true)
                        }
                        .padding(10)
                    }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 8) {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                taskPhotoOverlayButton(systemImage: "camera.fill") {
                                    IOSHaptics.shared.tap()
                                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        showInlineCamera = true
                                    }
                                }
                            }
                            taskPhotoOverlayButton(systemImage: "doc.on.clipboard") {
                                pasteClipboardImage()
                                if !attachedImagesBase64.isEmpty {
                                    switchMode(to: .compose, refocusWhenCompose: true)
                                }
                            }
                            taskPhotoOverlayButton(systemImage: "arrow.up.left.and.arrow.down.right") {
                                IOSHaptics.shared.tap()
                                expandPhotoPicker = true
                            }
                            .matchedTransitionSource(id: "task-photo-expand", in: photoExpandNS)
                        }
                        .padding(10)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 256)
    }

    @ViewBuilder
    private func taskPhotoOverlayButton(systemImage: String, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            RoweIcon(systemImage, size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
        }
    }

    // MARK: - Mode 3: Morphing Isometric Delete Confirmation

    private var deleteConfirmContent: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 12) {
            RoweIsometricDeleteConfirmArt(isPaused: reduceMotion)
                .frame(height: 112)
                .padding(.top, 4)

            VStack(spacing: 4) {
                Text("Delete Task?")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary)
                Text(trimmed.isEmpty ? "This task will be permanently deleted." : "\"\(String(trimmed.prefix(54)))\" will be permanently deleted.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 6)
            }

            HStack(spacing: 10) {
                Button {
                    IOSHaptics.shared.tap()
                    switchMode(to: .compose, refocusWhenCompose: true)
                } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleStyle())

                Button(role: .destructive) {
                    guard let item = editingItem else { return }
                    IOSHaptics.shared.errorBuzz()
                    store.deleteBlock(in: item.documentId, blockId: item.block.id)
                    RoweMascotReactionBus.shared.reactTaskDeleted()
                    dismissCard()
                } label: {
                    Text("Delete")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.red))
                        .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.top, 2)
        }
    }

    private var attachedPhotosStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(attachedImagesBase64.enumerated()), id: \.offset) { idx, b64 in
                    HStack(spacing: 5) {
                        Button {
                            IOSHaptics.shared.tap()
                            didCopyPreviewImage = false
                            previewImageIndex = idx
                        } label: {
                            HStack(spacing: 5) {
                                PinCachedCGImageView(
                                    attachmentId: "task-thumb-\(idx)-\(b64.count)-\(b64.prefix(16))",
                                    base64: b64,
                                    maxPixel: 80,
                                    contentMode: .fill
                                )
                                .frame(width: 20, height: 20)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text("#image \(idx + 1)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)

                        Button {
                            IOSHaptics.shared.tap()
                            attachedImagesBase64.remove(at: idx)
                        } label: {
                            RoweIcon("xmark", size: 9, weight: .bold)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .contextMenu {
                        Button("Copy Image", systemImage: "doc.on.doc") {
                            copyImage(at: idx)
                        }
                        Button("Preview", systemImage: "eye") {
                            didCopyPreviewImage = false
                            previewImageIndex = idx
                        }
                        Divider()
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            IOSHaptics.shared.tap()
                            attachedImagesBase64.remove(at: idx)
                        }
                    }
                }
            }
        }
    }

    private var composerToolbar: some View {
        HStack(spacing: 10) {
            Menu {
                if repeatRule != nil {
                    Button("Off", role: .destructive) {
                        IOSHaptics.shared.tap()
                        repeatRule = nil
                    }
                    Divider()
                }
                ForEach(allowedRepeats, id: \.self) { freq in
                    Button {
                        IOSHaptics.shared.tap()
                        let weekday = Calendar.current.component(.weekday, from: scheduleDate)
                        repeatRule = RepeatRule(
                            frequency: freq,
                            weekdayIndex: freq == .weekly ? weekday : nil,
                            startDate: scheduleDate
                        )
                    } label: {
                        Label(freq.rawValue, systemImage: repeatRule?.frequency == freq ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    RoweIcon("repeat", size: 13.5, weight: .medium)
                    if let freq = repeatRule?.frequency {
                        Text(freq.rawValue)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                }
                .foregroundStyle(repeatRule != nil ? resolvedAccent : .secondary)
                .padding(.horizontal, repeatRule != nil ? 11 : 0)
                .frame(minWidth: 32, minHeight: 32)
                .background(
                    Capsule().fill(repeatRule != nil ? resolvedAccent.opacity(0.15) : Color.primary.opacity(0.06))
                )
            }

            Button {
                IOSHaptics.shared.tap()
                switchMode(to: .photoPicker)
            } label: {
                RoweIcon(attachedImagesBase64.isEmpty ? "photo.badge.plus" : "photo.fill", size: 14, weight: .medium)
                    .foregroundStyle(attachedImagesBase64.isEmpty ? .secondary : resolvedAccent)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle().fill(attachedImagesBase64.isEmpty ? Color.primary.opacity(0.06) : resolvedAccent.opacity(0.15))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(RowePressScaleStyle())

            if isEditing, editingItem != nil {
                Button {
                    IOSHaptics.shared.tap()
                    switchMode(to: .deleteConfirm)
                } label: {
                    RoweIcon("trash", size: 14, weight: .medium)
                        .foregroundStyle(.red)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.red.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())
            } else {
                Button {
                    guard let prev = undoStack.popLast() else { return }
                    IOSHaptics.shared.tap()
                    isApplyingHistory = true
                    redoStack.append(text)
                    text = prev
                    DispatchQueue.main.async { isApplyingHistory = false }
                } label: {
                    RoweIcon("arrow.uturn.backward", size: 13.5, weight: .medium)
                        .foregroundStyle(undoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                        .frame(width: 28, height: 28)
                }
                .disabled(undoStack.isEmpty)
                .buttonStyle(RowePressScaleStyle())

                Button {
                    guard let next = redoStack.popLast() else { return }
                    IOSHaptics.shared.tap()
                    isApplyingHistory = true
                    undoStack.append(text)
                    text = next
                    DispatchQueue.main.async { isApplyingHistory = false }
                } label: {
                    RoweIcon("arrow.uturn.forward", size: 13.5, weight: .medium)
                        .foregroundStyle(redoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                        .frame(width: 28, height: 28)
                }
                .disabled(redoStack.isEmpty)
                .buttonStyle(RowePressScaleStyle())
            }

            Spacer()

            Text(isEditing ? "Done" : "Add")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: isDarkMode) ? Color.black : .white)
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(Capsule().fill(resolvedAccent))
                .opacity((text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachedImagesBase64.isEmpty && !isEditing) ? 0.55 : 1.0)
                .contentShape(Capsule())
                .onTapGesture {
                    saveAndClose()
                }
                .onLongPressGesture(minimumDuration: 0.45) {
                    IOSHaptics.shared.snap()
                    let targetDocId: String
                    if let item = editingItem {
                        targetDocId = item.documentId
                    } else {
                        targetDocId = store.ensureTaskDayDocument(for: scheduleDate).id
                    }
                    onOpenDayDocument?(targetDocId)
                }
        }
    }

    @ViewBuilder
    private func imagePreviewSheet(index: Int, base64: String) -> some View {
        NavigationStack {
            VStack(spacing: 16) {
                PinCachedCGImageView(
                    attachmentId: "task-preview-\(index)-\(base64.count)-\(base64.prefix(16))",
                    base64: base64,
                    maxPixel: 1400,
                    contentMode: .fit
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 12) {
                    Button {
                        copyImage(at: index)
                        withAnimation(.easeInOut(duration: 0.16)) {
                            didCopyPreviewImage = true
                        }
                    } label: {
                        Label(didCopyPreviewImage ? "Copied" : "Copy Image", systemImage: didCopyPreviewImage ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(didCopyPreviewImage ? .green : .primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true)

                    Button(role: .destructive) {
                        IOSHaptics.shared.tap()
                        if attachedImagesBase64.indices.contains(index) {
                            attachedImagesBase64.remove(at: index)
                        }
                        previewImageIndex = nil
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 20)
                            .frame(height: 50)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true)
                }
            }
            .padding(20)
            .navigationTitle("#image \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { previewImageIndex = nil }
                }
            }
        }
    }

    private func copyImage(at index: Int) {
        guard attachedImagesBase64.indices.contains(index),
              let data = Data(base64Encoded: attachedImagesBase64[index]),
              let img = UIImage(data: data) else {
            IOSHaptics.shared.errorBuzz()
            return
        }
        IOSHaptics.shared.taskComplete()
        UIPasteboard.general.image = img
    }

    private func pasteClipboardImage() {
        guard let img = UIPasteboard.general.image,
              let encoded = Self.encodeCompressedBase64(img) else {
            IOSHaptics.shared.errorBuzz()
            return
        }
        IOSHaptics.shared.tap()
        attachedImagesBase64.append(encoded)
    }

    private static func encodeCompressedBase64(_ image: UIImage, maxDimension: CGFloat = 900) -> String? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let target = CGSize(width: max(1, round(orig.width * scale)), height: max(1, round(orig.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.72)?.base64EncodedString()
    }

    private func dismissCard() {
        isFocused = false
        IOSKeyboard.dismiss()
        onClose()
    }

    private func saveAndClose() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachedImagesBase64.isEmpty else { return }
        let finalTitle = trimmed.isEmpty ? "Image Task" : trimmed

        if let item = editingItem {
            store.updateBlock(in: item.documentId, blockId: item.block.id) { block in
                block.content = finalTitle
                var meta = block.task ?? TaskMetadata(isInbox: item.isInbox)
                meta.scheduleDate = scheduleDate
                meta.repeatRule = repeatRule
                meta.attachedImagesBase64 = attachedImagesBase64
                block.task = meta
            }
            IOSHaptics.shared.taskComplete()
            dismissCard()
        } else {
            let created = store.addInboxTask(
                title: finalTitle,
                scheduleDate: scheduleDate,
                repeatRule: repeatRule,
                attachedImagesBase64: attachedImagesBase64
            )
            RoweMascotReactionBus.shared.reactTaskAdded()
            if !reduceMotion && store.settings.crazyTaskComposeAnimation, let onCreatedTaskForFlight {
                IOSHaptics.shared.tap()
                isFocused = false
                onCreatedTaskForFlight(created, textFieldFrame, cardFrame)
            } else {
                IOSHaptics.shared.taskComplete()
                dismissCard()
            }
        }
    }
}

/// Bespoke animated 30° isometric monochrome trash-discard illustration for the task delete confirmation card.
/// Shows a bevelled open-lid isometric bin with a floating task slip gently hovering & dipping into the bin
/// while crisp hollow 4-point diamond motes drift upward.
private struct RoweIsometricDeleteConfirmArt: View {
    @Environment(\.colorScheme) private var colorScheme
    var isPaused: Bool = false

    private let cos30: CGFloat = 0.8660254037844386
    private let sin30: CGFloat = 0.5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: isPaused)) { timeline in
            let t = isPaused ? 0.35 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let ink = colorScheme == .dark ? Color(white: 0.94) : Color(white: 0.08)
                let fill = colorScheme == .dark ? Color(red: 0.11, green: 0.115, blue: 0.125) : Color.white
                let accentRed = Color.red.opacity(colorScheme == .dark ? 0.88 : 0.82)
                let cx = size.width * 0.5
                let cy = size.height * 0.78
                let unit: CGFloat = min(size.width, size.height) * 0.34

                func proj(_ u: CGFloat, _ v: CGFloat, _ z: CGFloat = 0) -> CGPoint {
                    CGPoint(
                        x: cx + (u - v) * cos30 * unit,
                        y: cy + (u + v) * sin30 * unit - z * unit
                    )
                }

                // 1. Subtle shadow base beneath bin
                var baseShadow = Path()
                baseShadow.move(to: proj(-0.56, -0.46, -0.02))
                baseShadow.addLine(to: proj(0.56, -0.46, -0.02))
                baseShadow.addLine(to: proj(0.56, 0.46, -0.02))
                baseShadow.addLine(to: proj(-0.56, 0.46, -0.02))
                baseShadow.closeSubpath()
                ctx.fill(baseShadow, with: .color(ink.opacity(0.08)))

                // 2. Isometric bin body (solid-ink lower-left bevel + right wall)
                let bx: CGFloat = 0.46
                let by: CGFloat = 0.38
                let bh: CGFloat = 0.72

                var leftWall = Path()
                leftWall.move(to: proj(-bx, by, 0))
                leftWall.addLine(to: proj(bx, by, 0))
                leftWall.addLine(to: proj(bx, by, bh))
                leftWall.addLine(to: proj(-bx, by, bh))
                leftWall.closeSubpath()
                ctx.fill(leftWall, with: .color(ink))

                var rightWall = Path()
                rightWall.move(to: proj(bx, by, 0))
                rightWall.addLine(to: proj(bx, -by, 0))
                rightWall.addLine(to: proj(bx, -by, bh))
                rightWall.addLine(to: proj(bx, by, bh))
                rightWall.closeSubpath()
                ctx.fill(rightWall, with: .color(fill))
                ctx.stroke(rightWall, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

                for rib in [-0.14, 0.14] as [CGFloat] {
                    var rPath = Path()
                    rPath.move(to: proj(bx, rib, 0.14))
                    rPath.addLine(to: proj(bx, rib, bh - 0.12))
                    ctx.stroke(rPath, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                }

                var cavity = Path()
                cavity.move(to: proj(-bx, -by, bh))
                cavity.addLine(to: proj(bx, -by, bh))
                cavity.addLine(to: proj(bx, by, bh))
                cavity.addLine(to: proj(-bx, by, bh))
                cavity.closeSubpath()
                ctx.fill(cavity, with: .color(ink.opacity(0.16)))
                ctx.stroke(cavity, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

                // 3. Rigidly hinged isometric lid rotating around back-left edge (-bx, ±by, bh)
                let lidLength: CGFloat = 0.56
                let lidAngle: CGFloat = 0.72 + CGFloat(sin(t * 2.4)) * 0.10
                let lidCos = cos(lidAngle)
                let lidSin = sin(lidAngle)
                let lidOuterU = -bx - lidLength * lidCos
                let lidOuterZ = bh + lidLength * lidSin
                var lid = Path()
                lid.move(to: proj(-bx, -by - 0.03, bh))
                lid.addLine(to: proj(-bx, by + 0.03, bh))
                lid.addLine(to: proj(lidOuterU, by + 0.03, lidOuterZ))
                lid.addLine(to: proj(lidOuterU, -by - 0.03, lidOuterZ))
                lid.closeSubpath()
                ctx.fill(lid, with: .color(fill))
                ctx.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

                let handleMid = lidLength * 0.55
                let handleU = -bx - handleMid * lidCos + 0.04 * lidSin
                let handleZ = bh + handleMid * lidSin + 0.04 * lidCos
                var handle = Path()
                handle.move(to: proj(handleU, -0.10, handleZ))
                handle.addLine(to: proj(handleU, 0.10, handleZ))
                ctx.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

                // 4. Floating isometric task slip hovering above the open cavity
                let slipBob = CGFloat(sin(t * 2.4 - 0.6)) * 0.09
                let slipZ: CGFloat = bh + 0.34 + slipBob
                let su: CGFloat = 0.28
                let sv: CGFloat = 0.22
                var slip = Path()
                slip.move(to: proj(-su, -sv, slipZ))
                slip.addLine(to: proj(su, -sv, slipZ))
                slip.addLine(to: proj(su, sv, slipZ))
                slip.addLine(to: proj(-su, sv, slipZ))
                slip.closeSubpath()
                ctx.fill(slip, with: .color(fill))
                ctx.stroke(slip, with: .color(accentRed), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

                var x1 = Path()
                x1.move(to: proj(-0.18, -0.06, slipZ))
                x1.addLine(to: proj(-0.04, 0.08, slipZ))
                var x2 = Path()
                x2.move(to: proj(-0.04, -0.06, slipZ))
                x2.addLine(to: proj(-0.18, 0.08, slipZ))
                ctx.stroke(x1, with: .color(accentRed), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                ctx.stroke(x2, with: .color(accentRed), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))

                var line1 = Path()
                line1.move(to: proj(0.04, -0.04, slipZ))
                line1.addLine(to: proj(0.18, -0.04, slipZ))
                var line2 = Path()
                line2.move(to: proj(0.04, 0.08, slipZ))
                line2.addLine(to: proj(0.15, 0.08, slipZ))
                ctx.stroke(line1, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                ctx.stroke(line2, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))

                var guide = Path()
                guide.move(to: proj(0, 0, slipZ - 0.05))
                guide.addLine(to: proj(0, 0, bh + 0.03))
                ctx.stroke(guide, with: .color(accentRed.opacity(0.55)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [2.5, 3]))

                // 5. Crisp hollow 4-point diamond motes gently rising
                let d1Phase = CGFloat(sin(t * 2.0 + 0.4)) * 0.07
                let d2Phase = CGFloat(cos(t * 1.8)) * 0.06
                drawHollowDiamond(ctx: ctx, center: proj(0.72, -0.35, bh + 0.36 + d1Phase), radius: unit * 0.135, color: ink)
                drawHollowDiamond(ctx: ctx, center: proj(-0.78, 0.25, bh + 0.56 + d2Phase), radius: unit * 0.10, color: accentRed)
            }
        }
    }

    private func drawHollowDiamond(ctx: GraphicsContext, center: CGPoint, radius: CGFloat, color: Color) {
        var p = Path()
        p.move(to: CGPoint(x: center.x, y: center.y - radius))
        p.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: center)
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: center)
        p.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: center)
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: center)
        p.closeSubpath()
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
    }
}

/// Multiline task title editor backed by UITextView so users can paste screenshots directly
/// via the native iOS Paste action without opening the mini photo picker or triggering extra paste prompts.
private struct IOSPasteableTaskTextView: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Binding var isFocused: Bool
    let tintColor: UIColor
    let onSubmit: () -> Void
    let onPasteImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PasteableTaskUITextView {
        let tv = PasteableTaskUITextView()
        tv.delegate = context.coordinator
        tv.onPasteImage = onPasteImage
        tv.wantsFocus = isFocused
        tv.backgroundColor = .clear
        tv.font = UIFont.systemFont(ofSize: 17, weight: .medium)
        tv.textColor = .label
        tv.tintColor = tintColor
        tv.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.isScrollEnabled = false
        tv.returnKeyType = .done
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.placeholderLabel.text = placeholder
        return tv
    }

    func updateUIView(_ uiView: PasteableTaskUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.onPasteImage = onPasteImage
        uiView.wantsFocus = isFocused
        uiView.tintColor = tintColor
        uiView.placeholderLabel.text = placeholder
        if uiView.text != text {
            uiView.text = text
        }
        uiView.placeholderLabel.isHidden = !text.isEmpty
        if isFocused && !uiView.isFirstResponder {
            uiView.requestFocusIfReady()
        } else if !isFocused && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
        uiView.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PasteableTaskUITextView, context: Context) -> CGSize? {
        let width = max(180, proposal.width ?? 280)
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let maxH: CGFloat = 104
        uiView.isScrollEnabled = fit.height > maxH
        return CGSize(width: width, height: min(max(26, fit.height), maxH))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: IOSPasteableTaskTextView
        init(parent: IOSPasteableTaskTextView) { self.parent = parent }

        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async {
                if !self.parent.isFocused { self.parent.isFocused = true }
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async {
                if self.parent.isFocused { self.parent.isFocused = false }
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == ">" && range.length == 0 && range.location >= 1 {
                let ns = (textView.text ?? "") as NSString
                if range.location <= ns.length && ns.character(at: range.location - 1) == 45 {
                    let replaceRange = NSRange(location: range.location - 1, length: 1)
                    let updated = ns.replacingCharacters(in: replaceRange, with: "→")
                    textView.text = updated
                    textView.selectedRange = NSRange(location: range.location, length: 0)
                    parent.text = updated
                    if let pv = textView as? PasteableTaskUITextView {
                        pv.placeholderLabel.isHidden = updated.isEmpty
                    }
                    textView.invalidateIntrinsicContentSize()
                    return false
                }
            }
            if text == "\n" {
                parent.onSubmit()
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text ?? ""
            if let pv = textView as? PasteableTaskUITextView {
                pv.placeholderLabel.isHidden = !(textView.text ?? "").isEmpty
            }
            textView.invalidateIntrinsicContentSize()
        }
    }

    final class PasteableTaskUITextView: UITextView {
        var onPasteImage: ((UIImage) -> Void)?
        var wantsFocus: Bool = false
        let placeholderLabel: UILabel = {
            let l = UILabel()
            l.font = UIFont.systemFont(ofSize: 17, weight: .medium)
            l.textColor = .placeholderText
            l.numberOfLines = 1
            return l
        }()

        override init(frame: CGRect, textContainer: NSTextContainer?) {
            super.init(frame: frame, textContainer: textContainer)
            addSubview(placeholderLabel)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil && wantsFocus && !isFirstResponder {
                requestFocusIfReady()
            }
        }

        func requestFocusIfReady() {
            guard window != nil, wantsFocus, !isFirstResponder else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.wantsFocus, !self.isFirstResponder else { return }
                if !self.becomeFirstResponder() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                        guard let self, self.window != nil, self.wantsFocus, !self.isFirstResponder else { return }
                        self.becomeFirstResponder()
                    }
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            placeholderLabel.frame = CGRect(x: 0, y: 2, width: bounds.width, height: 22)
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), UIPasteboard.general.hasImages {
                return true
            }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            if let img = UIPasteboard.general.image {
                onPasteImage?(img)
                return
            }
            super.paste(sender)
        }
    }
}

