import SwiftUI
import RoweCore

struct AllTasksView: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var flightCoordinator: MacTaskFlightCoordinator? = nil
    @State private var scope: TaskScopeFilter = .active
    @State private var visibleTaskLimit: Int = 150
    @State private var quickTaskText: String = ""
    @State private var editingTask: ResolvedTaskItem?
    @State private var lingeringTaskIds: Set<String> = []
    @State private var lingerTimers: [String: Task<Void, Never>] = [:]

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var filteredTasks: [ResolvedTaskItem] {
        let all = store.allTasks()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let base: [ResolvedTaskItem]
        switch scope {
        case .inbox:
            base = all.filter {
                $0.isInbox && (($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id))
            }
        case .active:
            base = all.filter {
                ($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id)
            }
        case .upcoming:
            base = all.filter {
                (($0.block.task?.state ?? .pending) == .pending || lingeringTaskIds.contains($0.block.id)) &&
                ($0.block.task?.scheduleDate.map { $0 >= today } ?? false)
            }
        case .logbook:
            return all.filter { ($0.block.task?.state ?? .pending) != .pending && !lingeringTaskIds.contains($0.block.id) }
        case .all:
            base = all
        }
        let pinned = base.filter { ($0.block.task?.state ?? .pending) == .pending && ($0.block.task?.isEffectivelyPinned(on: today) ?? false) }
        let pinnedIds = Set(pinned.map(\.block.id))
        return pinned + base.filter { !pinnedIds.contains($0.block.id) }
    }

    var body: some View {
        let todayDate = Calendar.current.startOfDay(for: Date())
        let visibleHabits: [RoweDocument] = {
            let all = store.allHabits()
            switch scope {
            case .active, .upcoming:
                return all.filter { !($0.habitMetadata?.isCompleted(on: todayDate) ?? false) }
            case .logbook:
                return all.filter { $0.habitMetadata?.isCompleted(on: todayDate) ?? false }
            case .all:
                return all
            case .inbox:
                return []
            }
        }()
        let tasks = filteredTasks
        let taskCountLabel = "\(tasks.count.formatted(.number)) \(tasks.count == 1 ? "task" : "tasks")"
        let headerSubtitle = visibleHabits.isEmpty
            ? taskCountLabel
            : "\(taskCountLabel) · \(visibleHabits.count.formatted(.number)) \(visibleHabits.count == 1 ? "habit" : "habits")"

        ZStack {
            Group {
                if tasks.isEmpty && visibleHabits.isEmpty {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Button {
                                HapticsManager.shared.tap()
                                store.activeTaskEditor = .create(defaultDate: todayDate)
                            } label: {
                                HStack(spacing: 10) {
                                    RoweIcon("plus.circle.fill", size: 16)
                                        .foregroundStyle(Color.accentColor)
                                    Text("Add Task… (⌘J)")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            GlassPillButton("Add Habit", systemImage: "repeat.circle") {
                                withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                    store.activeHabitEditor = .create
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .frame(maxWidth: 920)
                        .frame(maxWidth: .infinity)

                        Spacer()
                        RoweIsometricEmptyStateView(
                            kind: .tasksClear,
                            title: scope == .logbook ? "No completed tasks yet." : "All caught up.",
                            subtitleHeadline: scope == .logbook ? "Finished items land here." : "Nothing left on your list.",
                            message: scope == .logbook
                                ? "Check off tasks across your workspace to build your logbook."
                                : "Capture a quick task to keep your day moving.",
                            actionTitle: scope == .logbook ? "View Active Tasks" : "Add Task",
                            isPaused: macMotionReduced
                        ) {
                            HapticsManager.shared.tap()
                            if scope == .logbook {
                                withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                    scope = .active
                                }
                            } else {
                                store.activeTaskEditor = .create(defaultDate: todayDate)
                            }
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            HStack(spacing: 10) {
                                Button {
                                    HapticsManager.shared.tap()
                                    store.activeTaskEditor = .create(defaultDate: todayDate)
                                } label: {
                                    HStack(spacing: 10) {
                                        RoweIcon("plus.circle.fill", size: 16)
                                            .foregroundStyle(Color.accentColor)
                                        Text("Add Task… (⌘J)")
                                            .font(.system(size: 14))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                GlassPillButton("Add Habit", systemImage: "repeat.circle") {
                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                        store.activeHabitEditor = .create
                                    }
                                }
                            }
                            .padding(.top, 12)

                            if !visibleHabits.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Daily Habits")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4)

                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(visibleHabits) { habitDoc in
                                            MacHabitCardView(
                                                store: store,
                                                habitDoc: habitDoc,
                                                day: todayDate,
                                                isHighlighted: store.highlightedHabitId == habitDoc.id,
                                                onToggleComplete: {
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                                        store.toggleHabitCompletion(id: habitDoc.id, on: todayDate)
                                                    }
                                                },
                                                onCompleteWithNote: { note in
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                                        store.setHabitLog(id: habitDoc.id, on: todayDate, isCompleted: true, note: note)
                                                    }
                                                },
                                                onEdit: {
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                                        store.activeHabitEditor = .edit(habitDoc.id)
                                                    }
                                                },
                                                onDelete: {
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                                        store.deleteHabit(id: habitDoc.id)
                                                    }
                                                }
                                            )
                                            .transition(.roweUnblur)
                                        }
                                    }
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 1)
                                    )
                                }
                            }

                            if !tasks.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    if !visibleHabits.isEmpty {
                                        Text(scope.rawValue)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 4)
                                    }

                                    let visibleTasks = Array(tasks.prefix(visibleTaskLimit))
                                    let remainingTaskCount = max(0, tasks.count - visibleTasks.count)
                                    LazyVStack(alignment: .leading, spacing: 0) {
                                        ForEach(Array(visibleTasks.enumerated()), id: \.element.id) { index, item in
                                            let state = item.block.task?.state ?? .pending
                                            let isTeams = item.block.task?.isTeamsTask ?? false
                                            let isEffectivelyPinned = item.block.task?.isEffectivelyPinned(on: todayDate) ?? false
                                            let showPinnedHighlight = isEffectivelyPinned && state == .pending
                                            let pinAccent: Color = isTeams ? RoweTeamsBrand.accentColor(isDark: colorScheme == .dark) : selectedAccent
                                            let deadlineLabel = item.block.task?.deadlineCountdownLabel(from: todayDate)
                                            let hideCheckboxForFlight = flightCoordinator?.shouldHideCheckbox(item.block.id) == true
                                            let holdContentForUnfurl = flightCoordinator?.shouldHoldRowForUnfurl(item.block.id) == true
                                            let isLast = index == visibleTasks.count - 1

                                            HStack(spacing: 10) {
                                                TaskCheckboxControl(
                                                    state: state,
                                                    prefersDarkCheckmark: isTeams ? false : store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark),
                                                    accentOverride: showPinnedHighlight ? pinAccent : nil,
                                                    reduceMotion: store.settings.reduceAnimations
                                                ) { newState in
                                                    handleTaskStateChange(item: item, newState: newState)
                                                }
                                                .opacity(hideCheckboxForFlight ? 0 : 1)
                                                .macFlightAnchor(.checkbox(item.block.id))

                                                if isTeams {
                                                    RoweTeamsIcon(size: 15)
                                                }

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        AnimatedStrikethroughText(
                                                            item.block.content,
                                                            isStruck: state != .pending && store.settings.completedTaskStyle == .strikethrough,
                                                            font: .system(size: 14, weight: showPinnedHighlight ? .semibold : .regular),
                                                            lineLimit: 1,
                                                            reduceMotion: macMotionReduced
                                                        )
                                                        if item.block.task?.source == .craft {
                                                            Text("Craft")
                                                                .font(.system(size: 10, weight: .semibold))
                                                                .foregroundStyle(.secondary)
                                                                .padding(.horizontal, 6)
                                                                .padding(.vertical, 2)
                                                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                                        }
                                                        ForEach(Array((item.block.task?.attachedImagesBase64 ?? []).enumerated()), id: \.offset) { idx, b64 in
                                                            TaskImageChip(index: idx + 1, base64: b64)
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
                                                        }
                                                        if showPinnedHighlight {
                                                            RoweIcon("pin.fill", size: 10.5)
                                                                .foregroundStyle(pinAccent)
                                                        }
                                                    }
                                                    HStack(spacing: 8) {
                                                        if isTeams, let course = item.block.task?.courseName, !course.isEmpty {
                                                            Text(course)
                                                                .font(.system(size: 11.5))
                                                                .foregroundStyle(.secondary)
                                                                .lineLimit(1)
                                                        } else {
                                                            Text(item.isInbox ? "Inbox" : item.documentTitle)
                                                                .font(.system(size: 11.5))
                                                                .foregroundStyle(.secondary)
                                                        }
                                                        if let sched = item.block.task?.scheduleDate {
                                                            Text(sched.formatted(date: .abbreviated, time: .omitted))
                                                                .font(.system(size: 11.5))
                                                                .foregroundStyle(.secondary)
                                                        }
                                                    }
                                                }
                                                .opacity(holdContentForUnfurl ? 0 : 1)
                                                .blur(radius: holdContentForUnfurl ? 6 : 0)
                                                .offset(x: holdContentForUnfurl ? -10 : 0)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    HapticsManager.shared.tap()
                                                    store.activeTaskEditor = .edit(item)
                                                }
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, showPinnedHighlight ? 10 : 9)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(showPinnedHighlight ? pinAccent.opacity(colorScheme == .dark ? 0.17 : 0.12) : Color.clear)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                            .strokeBorder(
                                                                showPinnedHighlight ? pinAccent.opacity(colorScheme == .dark ? 0.36 : 0.26) : Color.clear,
                                                                lineWidth: showPinnedHighlight ? 0.9 : 0
                                                            )
                                                    )
                                            )
                                            .padding(.horizontal, showPinnedHighlight ? 6 : 0)
                                            .padding(.vertical, showPinnedHighlight ? 3 : 0)
                                            .onGeometryChange(for: CGRect.self) { proxy in
                                                proxy.frame(in: .named("macWindowSpace"))
                                            } action: { frame in
                                                flightCoordinator?.reportRowFrame(frame, for: item.block.id)
                                            }
                                            .overlay(alignment: .bottom) {
                                                if !isLast && !showPinnedHighlight {
                                                    Divider().opacity(0.25).padding(.horizontal, 14)
                                                }
                                            }
                                            .contextMenu {
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                                        store.setTaskPinned(docId: item.documentId, blockId: item.block.id, isPinned: !isEffectivelyPinned)
                                                    }
                                                } label: {
                                                    RoweMacIconLabel(Text(isEffectivelyPinned ? "Unpin Task" : "Pin Task"), icon: isEffectivelyPinned ? "pin.slash" : "pin")
                                                }
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    store.activeTaskEditor = .edit(item)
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
                                                    store.deleteBlock(in: item.documentId, blockId: item.block.id)
                                                } label: {
                                                    RoweMacIconLabel(Text("Delete Task"), icon: "trash")
                                                }
                                            }
                                        }
                                        if remainingTaskCount > 0 {
                                            Button {
                                                visibleTaskLimit += 150
                                            } label: {
                                                Text("Show more (\(remainingTaskCount) remaining)")
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(.secondary)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 10)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 1)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                        .frame(maxWidth: 920)
                        .frame(maxWidth: .infinity)
                    }
                    .macFlightAnchor(.tasksViewport)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                RowePageHeader(
                    title: "Tasks",
                    subtitle: headerSubtitle,
                    isSidebarVisible: store.isLeftSidebarVisible,
                    reduceMotion: macMotionReduced
                ) {
                    LiquidGlassSegmentedControl(
                        items: TaskScopeFilter.allCases,
                        selection: $scope,
                        height: 30,
                        title: \.rawValue
                    )
                    .frame(width: 340)
                }
                .roweStickyTopBarGlass()
            }
        }
        .onDisappear {
            for timer in lingerTimers.values { timer.cancel() }
            lingerTimers.removeAll()
            lingeringTaskIds.removeAll()
        }
        .onChange(of: scope) { _, _ in
            visibleTaskLimit = 150
        }
    }

    private func handleTaskStateChange(item: ResolvedTaskItem, newState: TaskCompletionState) {
        let id = item.block.id
        lingerTimers[id]?.cancel()
        lingerTimers.removeValue(forKey: id)

        if newState == .pending {
            lingeringTaskIds.remove(id)
            store.setTaskState(docId: item.documentId, blockId: id, state: newState)
            return
        }

        lingeringTaskIds.insert(id)
        store.setTaskState(docId: item.documentId, blockId: id, state: newState)

        lingerTimers[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            _ = withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                lingeringTaskIds.remove(id)
            }
            lingerTimers.removeValue(forKey: id)
        }
    }
}
