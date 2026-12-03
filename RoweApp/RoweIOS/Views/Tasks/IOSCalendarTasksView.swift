import PhotosUI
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
    var flightCoordinator: IOSTaskFlightCoordinator? = nil
    var downsyncWaveCoordinator: IOSDownsyncWaveCoordinator? = nil
    var onOpenSettings: () -> Void
    var onOpenQuickAdd: (Date?) -> Void
    var onEditTask: (ResolvedTaskItem) -> Void

    @State private var showCompleted: Bool = false
    @State private var showPreviousDays: Bool = false
    @State private var expandedCompletedDays: Set<Date> = []
    @State private var lingeringTaskIds: Set<String> = []
    @State private var lingerTimers: [String: Task<Void, Never>] = [:]
    @State private var cachedTasksById: [String: ResolvedTaskItem] = [:]
    @State private var exitingDeletedTasks: [ResolvedTaskItem] = []
    @State private var deletedExitTask: Task<Void, Never>? = nil
    @State private var dropTargetedTaskId: String? = nil
    @State private var dropTargetedDay: Date? = nil

    private var reduceMotion: Bool {
        store.settings.reduceAnimations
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
        return (startOffset...6).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if mode == .calendar {
                        VStack(alignment: .leading, spacing: 34) {
                            ForEach(visibleDays, id: \.self) { day in
                                daySection(for: day)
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

            // Clean progressive edge fade on bottom above floating tab bar
            VStack {
                Spacer()
                IOSProgressiveBlurEdge(edge: .bottom, height: 88)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .navigationTitle(mode == .calendar ? "" : "Tasks")
        .navigationBarTitleDisplayMode(mode == .calendar ? .inline : .large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    IOSHaptics.shared.tap()
                    onOpenSettings()
                } label: {
                    IOSSpaceAvatar(
                        space: store.space,
                        size: 32,
                        cornerRadius: 9,
                        syncPulseId: store.syncPulseId,
                        syncPulseDirection: store.syncPulseDirection
                    )
                }
                .matchedTransitionSource(id: "settings-avatar", in: zoomNamespace)
            }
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
                } label: {
                    Image(systemName: "ellipsis")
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
        }
    }

    private func daySection(for day: Date) -> some View {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let isToday = cal.isDateInToday(day)
        let isTomorrow = cal.isDateInTomorrow(day)
        let isYesterday = cal.isDateInYesterday(day)

        let dayTasks = allTasks.filter { item in
            let isPending = (item.block.task?.state ?? .pending) == .pending
            if let sched = item.block.task?.scheduleDate {
                let schedDay = cal.startOfDay(for: sched)
                if isToday {
                    return cal.isDate(schedDay, inSameDayAs: day) || (isPending && schedDay < startOfToday)
                }
                if schedDay < startOfToday && isPending {
                    return false
                }
                return cal.isDate(schedDay, inSameDayAs: day)
            }
            return isToday
        }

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
        let finishedTasks = dayTasks.filter {
            ($0.block.task?.state ?? .pending) != .pending && !lingeringTaskIds.contains($0.block.id)
        }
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
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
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

            if !pendingTasks.isEmpty {
                VStack(spacing: 2) {
                    ForEach(pendingTasks) { item in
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
                                hideCheckboxForFlight: flightCoordinator?.shouldHideCheckbox(item.block.id) == true,
                                holdContentForUnfurl: flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true,
                                onSelectTask: {
                                    IOSHaptics.shared.tap()
                                    onEditTask(item)
                                }
                            ) { newState in
                                handleTaskStateChange(item: item, newState: newState)
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(flightCoordinator?.isEditingRow(item.block.id) == true ? selectedAccent.opacity(0.10) : Color.clear)
                                    .padding(.horizontal, 8)
                            )
                            .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: flightCoordinator?.isEditingRow(item.block.id) == true)
                            .draggable("task:\(item.block.id)") {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.square")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(selectedAccent)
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
                .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: pendingTasks.map(taskVisualSignature))
            }

            if showCompleted && !finishedTasks.isEmpty {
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
                        Image(systemName: "tray.full")
                            .font(.system(size: 12))
                        Text(showDayCompleted ? "Hide Completed (\(finishedTasks.count))" : "View Completed (\(finishedTasks.count))")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))

                if showDayCompleted {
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
                            .transition(.roweUnblur)
                        }
                    }
                    .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: finishedTasks.map(taskVisualSignature))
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

    @ViewBuilder
    private var allTasksBody: some View {
        let livePending = allTasks.filter {
            ($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id)
        }
        let livePendingIds = Set(livePending.map(\.block.id))
        let pending = livePending + exitingDeletedTasks.filter { !livePendingIds.contains($0.block.id) }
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
        return "\(item.id)|\(item.block.content)|\(state)|\(imgs)|\(rep)|\(notes)|\(rem)"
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
            return
        }

        lingeringTaskIds.insert(id)
        store.setTaskState(docId: item.documentId, blockId: id, state: newState)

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

struct IOSTaskRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let item: ResolvedTaskItem
    var hideCheckboxForFlight: Bool = false
    var holdContentForUnfurl: Bool = false
    var onSelectTask: (() -> Void)? = nil
    var onStateChange: ((TaskCompletionState) -> Void)? = nil
    @State private var redFlash = false
    @State private var accentFlash = false
    @State private var popScale: CGFloat = 1.0
    @State private var lastTapDate: Date = .distantPast
    @State private var lastLocalToggleDate: Date = .distantPast

    private var state: TaskCompletionState {
        item.block.task?.state ?? .pending
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var checkboxGlowColor: Color {
        if redFlash { return Color.red.opacity(0.50) }
        if accentFlash { return selectedAccent.opacity(0.50) }
        if state == .canceled { return Color.red.opacity(0.24) }
        if state == .completed { return selectedAccent.opacity(0.24) }
        return .clear
    }

    var body: some View {
        HStack(spacing: 12) {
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
                            : (state == .completed ? selectedAccent : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(
                                redFlash || state == .canceled
                                    ? Color.red
                                    : (state == .completed ? Color.clear : Color.primary.opacity(0.35)),
                                lineWidth: 1.4
                            )
                    )
                if state == .completed && !redFlash {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark) ? Color.black.opacity(0.88) : Color.white)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                } else if state == .canceled || redFlash {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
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
                AnimatedStrikethroughText(
                    item.block.content.isEmpty ? "Untitled Task" : item.block.content,
                    isStruck: state != .pending,
                    strikeColor: state == .canceled ? Color.red.opacity(0.85) : .secondary,
                    font: .system(size: 16, weight: .medium),
                    lineLimit: 2,
                    reduceMotion: store.settings.reduceAnimations
                )

                Spacer(minLength: 6)

                if let imgs = item.block.task?.attachedImagesBase64, !imgs.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "photo")
                            .font(.system(size: 10.5))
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
                    Image(systemName: "repeat")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                }

                if item.isInbox {
                    Text("Inbox")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                }
            }
            .opacity(holdContentForUnfurl ? 0 : 1)
            .blur(radius: holdContentForUnfurl ? 7 : 0)
            .offset(x: holdContentForUnfurl ? -10 : 0)
            .animation(
                IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations),
                value: "\(item.block.content)|\(item.block.task?.attachedImagesBase64.count ?? 0)|\(item.block.task?.repeatRule?.frequency.rawValue ?? "")|\(item.block.task?.notes.isEmpty ?? true)"
            )
            .contentShape(Rectangle())
            .onTapGesture {
                onSelectTask?()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .onChange(of: state) { _, newState in
            animateRemoteStateTransition(to: newState)
        }
        .contextMenu {
            Section {
                Menu("Schedule Task", systemImage: "calendar") {
                    Button("Today", systemImage: "sun.max") {
                        updateTaskMeta { $0.scheduleDate = Calendar.current.startOfDay(for: Date()) }
                    }
                    Button("Tomorrow", systemImage: "sunrise") {
                        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
                        updateTaskMeta { $0.scheduleDate = tomorrow }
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
                }
            }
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
    @State private var showCalendarPicker: Bool = false
    @State private var showPhotosPicker: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var previewImageIndex: Int? = nil
    @State private var didCopyPreviewImage: Bool = false
    @State private var cardFrame: CGRect = .zero
    @State private var textFieldFrame: CGRect = .zero
    @State private var dragOffsetY: CGFloat = 0
    @State private var dismissOpacity: Double = 1.0
    @State private var isDismissingBySwipe: Bool = false
    @State private var showDeleteConfirmation: Bool = false
    @State private var promptPlaceholder: String
    @State private var undoStack: [String] = []
    @State private var redoStack: [String] = []
    @State private var isApplyingHistory = false
    @FocusState private var isFocused: Bool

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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Top bar: When to schedule (Today, Tomorrow, Open Calendar) + Close
            HStack {
                Menu {
                    Button("Today", systemImage: "sun.max") {
                        IOSHaptics.shared.tap()
                        scheduleDate = Calendar.current.startOfDay(for: Date())
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            showCalendarPicker = false
                        }
                    }
                    Button("Tomorrow", systemImage: "sunrise") {
                        IOSHaptics.shared.tap()
                        scheduleDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            showCalendarPicker = false
                        }
                    }
                    Divider()
                    Button("Open Calendar…", systemImage: "calendar") {
                        IOSHaptics.shared.tap()
                        IOSKeyboard.dismiss()
                        isFocused = false
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            showCalendarPicker.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 14))
                            .foregroundStyle(resolvedAccent)
                        Text(dateLabel)
                            .font(.system(size: 15, weight: .medium))
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }

                Spacer()

                Button {
                    IOSHaptics.shared.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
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
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        showCalendarPicker = false
                    }
                    isFocused = true
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            // 2. Task title with cycling conversational placeholder
            TextField(promptPlaceholder, text: $text, axis: .vertical)
                .focused($isFocused)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1...4)
                .submitLabel(.done)
                .onSubmit { saveAndClose() }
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
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 16)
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
                        IOSKeyboard.dismiss()
                        withAnimation(.easeIn(duration: 0.18)) {
                            dragOffsetY = 280
                            dismissOpacity = 0.0
                        }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 185_000_000)
                            if let onSwipeDismiss {
                                onSwipeDismiss()
                            } else {
                                onClose()
                            }
                        }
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
        .photosPicker(isPresented: $showPhotosPicker, selection: $selectedPhotoItem, matching: .images)
        .confirmationDialog(
            "Delete Task?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Task", role: .destructive) {
                guard let item = editingItem else { return }
                IOSHaptics.shared.errorBuzz()
                store.deleteBlock(in: item.documentId, blockId: item.block.id)
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                Text("\"\(String(trimmed.prefix(60)))\" will be permanently deleted.")
            } else {
                Text("This task will be permanently deleted.")
            }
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
                    }
                }
            }
        }
        .onAppear {
            isFocused = true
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
                                if let data = Data(base64Encoded: b64), let uiImg = UIImage(data: data) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 20, height: 20)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                } else {
                                    Image(systemName: "photo")
                                        .font(.system(size: 11))
                                }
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
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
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
                    Image(systemName: "repeat")
                        .font(.system(size: 13.5, weight: .medium))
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

            Menu {
                Button("Paste Photo from Clipboard", systemImage: "doc.on.clipboard") {
                    pasteClipboardImage()
                }
                Button("Choose from Photos…", systemImage: "photo.on.rectangle") {
                    IOSHaptics.shared.tap()
                    showPhotosPicker = true
                }
            } label: {
                Image(systemName: attachedImagesBase64.isEmpty ? "photo.badge.plus" : "photo.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(attachedImagesBase64.isEmpty ? .secondary : resolvedAccent)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle().fill(attachedImagesBase64.isEmpty ? Color.primary.opacity(0.06) : resolvedAccent.opacity(0.15))
                    )
            }

            if isEditing, editingItem != nil {
                Button(role: .destructive) {
                    IOSHaptics.shared.tap()
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.red.opacity(0.10)))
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
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13.5, weight: .medium))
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
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 13.5, weight: .medium))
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
                if let data = Data(base64Encoded: base64), let uiImg = UIImage(data: data) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    RoweIsometricEmptyStateView(
                        kind: .imageUnavailable,
                        title: "Image unavailable.",
                        subtitleHeadline: "Could not decode attachment.",
                        isPaused: store.settings.reduceAnimations
                    )
                }

                HStack(spacing: 12) {
                    Button {
                        copyImage(at: index)
                        withAnimation(.easeInOut(duration: 0.16)) {
                            didCopyPreviewImage = true
                        }
                    } label: {
                        Label(didCopyPreviewImage ? "Copied" : "Copy Image", systemImage: didCopyPreviewImage ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(resolvedAccent))
                            .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: isDarkMode) ? Color.black : .white)
                    }
                    .buttonStyle(RowePressScaleStyle())

                    Button(role: .destructive) {
                        IOSHaptics.shared.tap()
                        if attachedImagesBase64.indices.contains(index) {
                            attachedImagesBase64.remove(at: index)
                        }
                        previewImageIndex = nil
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red.opacity(0.14)))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(RowePressScaleStyle())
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
        let target = CGSize(width: round(orig.width * scale), height: round(orig.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.78)?.base64EncodedString()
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
            onClose()
        } else {
            let created = store.addInboxTask(
                title: finalTitle,
                scheduleDate: scheduleDate,
                repeatRule: repeatRule,
                attachedImagesBase64: attachedImagesBase64
            )
            if !store.settings.reduceAnimations && store.settings.crazyTaskComposeAnimation, let onCreatedTaskForFlight {
                IOSHaptics.shared.tap()
                onCreatedTaskForFlight(created, textFieldFrame, cardFrame)
            } else {
                IOSHaptics.shared.taskComplete()
                onClose()
            }
        }
    }
}
