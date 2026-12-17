import AppKit
import SwiftUI
import RoweCore

private enum MacHabitExpansionMode: Equatable {
    case collapsed
    case expanded
    case quickNote
}

/// Zen Habit Card for macOS Calendar/Tasks timeline:
/// - Switches cleanly between `.ultraThinMaterial` and native Liquid Glass via Settings > Appearance.
/// - Zero chips, zero hold-hint text, generous space, and unclipped multiline content.
/// - Click the circular control to mark done instantly; click-and-hold (0.38s) to smoothly morph open an inline quick-note field.
/// - Click the card body to smoothly morph open connected Edit / Delete controls.
struct MacHabitCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let habitDoc: RoweDocument
    let day: Date
    var isHighlighted: Bool = false
    var onToggleComplete: () -> Void
    var onCompleteWithNote: (String) -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var expansion: MacHabitExpansionMode = .collapsed
    @State private var noteDraft: String = ""
    @State private var isHoldingRing: Bool = false
    @State private var holdProgress: CGFloat = 0
    @State private var popScale: CGFloat = 1.0
    @State private var accentFlash: Bool = false
    @State private var isHovered: Bool = false
    @State private var habitBurstTrigger: Int = 0
    @FocusState private var isNoteFieldFocused: Bool

    private var meta: HabitMetadata {
        habitDoc.habitMetadata ?? HabitMetadata(title: habitDoc.displayTitle)
    }

    private var isCompleted: Bool {
        meta.isCompleted(on: day)
    }

    private var resolvedContent: String {
        meta.resolvedContent(for: day)
    }

    private var loggedNote: String {
        meta.note(on: day)
    }

    private var reduceMotion: Bool {
        store.settings.reduceAnimations
    }

    private var useLiquidGlass: Bool {
        store.settings.useLiquidGlassHabitCards
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var checkmarkForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark)
            ? Color.black.opacity(0.88)
            : .white
    }

    private var morphAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.34, dampingFraction: 0.84, blendDuration: 0.08)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoweRadialTickBurst(trigger: habitBurstTrigger, color: selectedAccent, size: 42, reduceMotion: reduceMotion)
                    completionOrb
                }
                .padding(.top, 1)
                .onChange(of: isCompleted) { old, new in
                    if !old && new { habitBurstTrigger += 1 }
                }

                VStack(alignment: .leading, spacing: 5) {
                    AnimatedStrikethroughText(
                        meta.displayTitle,
                        isStruck: isCompleted && store.settings.completedTaskStyle == .strikethrough,
                        font: .system(size: 14, weight: .semibold),
                        lineLimit: nil,
                        reduceMotion: reduceMotion
                    )
                    .fixedSize(horizontal: false, vertical: true)

                    if !resolvedContent.isEmpty {
                        Text(resolvedContent)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(isCompleted ? Color.secondary.opacity(0.72) : Color.primary.opacity(0.78))
                            .lineSpacing(3)
                            .multilineTextAlignment(.leading)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !loggedNote.isEmpty && expansion != .quickNote {
                        Text(loggedNote)
                            .font(.system(size: 12.5, weight: .regular).italic())
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                            .multilineTextAlignment(.leading)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    HapticsManager.shared.tap()
                    withAnimation(morphAnimation) {
                        if expansion == .collapsed {
                            expansion = .expanded
                        } else {
                            isNoteFieldFocused = false
                            expansion = .collapsed
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if expansion == .quickNote {
                quickNoteDrawer
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.98, anchor: .top)),
                        removal: .opacity
                    ))
            } else if expansion == .expanded {
                expandedActionDrawer
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.98, anchor: .top)),
                        removal: .opacity
                    ))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(shape)
        .modifier(MacHabitSurfaceModifier(
            shape: shape,
            useLiquidGlass: useLiquidGlass,
            isCompleted: isCompleted,
            isHighlighted: isHighlighted,
            isHovered: isHovered,
            accent: selectedAccent
        ))
        .scaleEffect(isHoldingRing ? 0.985 : 1.0)
        .animation(morphAnimation, value: expansion)
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isHoldingRing)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("Edit Habit…") { onEdit() }
            Button(isCompleted ? "Mark as Incomplete" : "Mark as Completed") {
                triggerTapComplete()
            }
            Divider()
            Button("Delete Habit", role: .destructive) {
                HapticsManager.shared.taskCrossOutBuzz()
                onDelete()
            }
        }
    }

    private var completionOrb: some View {
        ZStack {
            Circle()
                .fill(accentFlash ? selectedAccent.opacity(0.42) : (isCompleted ? selectedAccent.opacity(0.18) : Color.clear))
                .frame(width: 24, height: 24)
                .blur(radius: 3.5)
                .allowsHitTesting(false)

            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(selectedAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 22, height: 22)
                .opacity(holdProgress > 0.02 ? 1 : 0)
                .allowsHitTesting(false)

            Circle()
                .fill(isCompleted ? selectedAccent : Color.clear)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isCompleted ? Color.clear : Color.primary.opacity(0.32),
                            lineWidth: 1.4
                        )
                )
                .frame(width: 17, height: 17)

            if isCompleted {
                RoweIcon("checkmark", size: 9.5, weight: .bold)
                    .foregroundStyle(checkmarkForeground)
                    .transition(.scale(scale: 0.45).combined(with: .opacity))
            }
        }
        .scaleEffect(popScale)
        .frame(width: 18, height: 18)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .padding(.horizontal, -8)
        .padding(.vertical, -6)
        .onTapGesture {
            triggerTapComplete()
        }
        .onLongPressGesture(minimumDuration: 0.38, maximumDistance: 14, pressing: { pressing in
            if pressing {
                isHoldingRing = true
                withAnimation(.easeOut(duration: 0.36)) {
                    holdProgress = 1.0
                }
            } else {
                isHoldingRing = false
                withAnimation(.easeOut(duration: 0.14)) {
                    holdProgress = 0
                }
            }
        }, perform: {
            isHoldingRing = false
            holdProgress = 0
            HapticsManager.shared.boundarySnap()
            noteDraft = loggedNote
            withAnimation(morphAnimation) {
                expansion = .quickNote
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                isNoteFieldFocused = true
            }
        })
    }

    private var quickNoteDrawer: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
                .opacity(0.22)

            TextField("Note…", text: $noteDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...6)
                .focused($isNoteFieldFocused)
                .onSubmit {
                    saveQuickNoteAndComplete()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                )

            HStack(spacing: 8) {
                Button {
                    HapticsManager.shared.tap()
                    isNoteFieldFocused = false
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                } label: {
                    Text("Cancel")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 52, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    saveQuickNoteAndComplete()
                } label: {
                    Text("Done")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(checkmarkForeground)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 30)
                        .background(Capsule().fill(selectedAccent))
                }
                .buttonStyle(RowePressScaleButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var expandedActionDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .opacity(0.22)

            HStack(spacing: 10) {
                Button {
                    HapticsManager.shared.tap()
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                    onEdit()
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())

                Spacer()

                Button(role: .destructive) {
                    HapticsManager.shared.taskCrossOutBuzz()
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                    onDelete()
                } label: {
                    RoweIcon("trash", size: 12.5, weight: .medium)
                        .foregroundStyle(.red.opacity(0.85))
                        .frame(width: 34, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func triggerTapComplete() {
        let willComplete = !isCompleted
        withAnimation(.spring(response: 0.16, dampingFraction: 0.56)) {
            popScale = 1.15
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.74)) {
                popScale = 1.0
            }
        }
        if willComplete {
            HapticsManager.shared.taskComplete()
            withAnimation(.easeOut(duration: 0.08)) { accentFlash = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 340_000_000)
                withAnimation(.easeInOut(duration: 0.24)) { accentFlash = false }
            }
        } else {
            HapticsManager.shared.tap()
        }
        onToggleComplete()
    }

    private func saveQuickNoteAndComplete() {
        let trimmed = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isNoteFieldFocused = false
        HapticsManager.shared.taskComplete()
        withAnimation(.easeOut(duration: 0.08)) { accentFlash = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 340_000_000)
            withAnimation(.easeInOut(duration: 0.24)) { accentFlash = false }
        }
        withAnimation(morphAnimation) {
            expansion = .collapsed
        }
        onCompleteWithNote(trimmed)
    }
}

private struct MacHabitSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: S
    let useLiquidGlass: Bool
    let isCompleted: Bool
    let isHighlighted: Bool
    let isHovered: Bool
    let accent: Color

    func body(content: Content) -> some View {
        if useLiquidGlass {
            content
                .background {
                    if isCompleted {
                        shape.fill(accent.opacity(colorScheme == .dark ? 0.11 : 0.09))
                    }
                }
                .roweGlass(in: shape, interactive: true)
                .overlay(
                    shape.strokeBorder(
                        isHighlighted
                            ? accent.opacity(0.75)
                            : (isHovered ? Color.primary.opacity(0.14) : Color.clear),
                        lineWidth: isHighlighted ? 1.5 : 0.8
                    )
                )
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if isCompleted {
                            shape.fill(accent.opacity(colorScheme == .dark ? 0.11 : 0.09))
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        isHighlighted
                            ? accent.opacity(0.75)
                            : (isCompleted
                                ? accent.opacity(colorScheme == .dark ? 0.30 : 0.26)
                                : Color.primary.opacity(isHovered ? 0.18 : (colorScheme == .dark ? 0.12 : 0.08))),
                        lineWidth: isHighlighted ? 1.5 : 0.8
                    )
                )
        }
    }
}

// MARK: - macOS Habit Editor Popover (Daily / Weekdays / N-Day Cycle)

struct MacHabitEditorPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let request: HabitEditorRequest
    let onDismiss: () -> Void

    @State private var title: String = ""
    @State private var rotationMode: HabitRotationMode = .daily
    @State private var dailyContent: String = ""
    @State private var weekdayEntries: [String: String] = [:]
    @State private var selectedWeekday: Int = Calendar.current.component(.weekday, from: Date())
    @State private var cycleEntries: [String] = ["", ""]
    @State private var cycleAnchorDate: Date = Calendar.current.startOfDay(for: Date())
    @FocusState private var isTitleFocused: Bool

    private var editingHabitId: String? {
        if case .edit(let id) = request { return id }
        return nil
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark)
            ? Color.black.opacity(0.88)
            : .white
    }

    private let weekdayShortLabels: [(Int, String)] = [
        (1, "Sun"), (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(editingHabitId == nil ? "New Habit" : "Edit Habit")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    onDismiss()
                } label: {
                    RoweIcon("xmark", size: 11.5, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            TextField("Habit title (e.g. PM Skincare)", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .focused($isTitleFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

            LiquidGlassSegmentedControl(
                items: HabitRotationMode.allCases,
                selection: $rotationMode,
                height: 30,
                title: \.rawValue
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch rotationMode {
                    case .daily:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Daily Items")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            TextField("Items or steps…", text: $dailyContent, axis: .vertical)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13.5))
                                .lineLimit(3...10)
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                        }

                    case .weekdays:
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                ForEach(weekdayShortLabels, id: \.0) { dayNum, label in
                                    let isSelected = selectedWeekday == dayNum
                                    let hasContent = !(weekdayEntries[String(dayNum)]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                                    Button {
                                        HapticsManager.shared.tap()
                                        selectedWeekday = dayNum
                                    } label: {
                                        VStack(spacing: 3) {
                                            Text(label)
                                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(isSelected ? onAccentForeground : .primary)
                                            Circle()
                                                .fill(hasContent ? (isSelected ? onAccentForeground.opacity(0.85) : selectedAccent) : Color.clear)
                                                .frame(width: 4, height: 4)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(isSelected ? selectedAccent : Color.primary.opacity(0.06))
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            TextField(
                                "\(Calendar.current.weekdaySymbols[max(0, min(6, selectedWeekday - 1))]) items…",
                                text: Binding(
                                    get: { weekdayEntries[String(selectedWeekday)] ?? "" },
                                    set: { weekdayEntries[String(selectedWeekday)] = $0 }
                                ),
                                axis: .vertical
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .lineLimit(3...10)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                        }

                    case .cycle:
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Day 1 Start Date")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                DatePicker("", selection: $cycleAnchorDate, displayedComponents: [.date])
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                            }

                            ForEach(cycleEntries.indices, id: \.self) { idx in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text("Day \(idx + 1)")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if cycleEntries.count > 1 {
                                            Button {
                                                HapticsManager.shared.tap()
                                                cycleEntries.remove(at: idx)
                                            } label: {
                                                RoweIcon("minus.circle", size: 13)
                                                    .foregroundStyle(.secondary)
                                                    .frame(width: 26, height: 24)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    TextField("Items for Day \(idx + 1)…", text: $cycleEntries[idx], axis: .vertical)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13))
                                        .lineLimit(2...8)
                                        .padding(9)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(Color.primary.opacity(0.06))
                                        )
                                }
                            }

                            Button {
                                HapticsManager.shared.tap()
                                cycleEntries.append("")
                            } label: {
                                Label("Add Day \(cycleEntries.count + 1)", systemImage: "plus.circle")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 30)
                                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(RowePressScaleButtonStyle())
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            Divider().opacity(0.25)

            HStack(spacing: 10) {
                if let id = editingHabitId {
                    Button(role: .destructive) {
                        HapticsManager.shared.taskCrossOutBuzz()
                        store.deleteHabit(id: id)
                        onDismiss()
                    } label: {
                        Text("Delete")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.red.opacity(0.9))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    HapticsManager.shared.tap()
                    onDismiss()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    saveHabit()
                    onDismiss()
                } label: {
                    Text("Save")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(onAccentForeground)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 30)
                        .background(Capsule().fill(selectedAccent))
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(
            RoweNativeGlassBackdrop(cornerRadius: 20, isClear: false)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.24), radius: 28, y: 12)
        .onAppear {
            loadInitialValues()
            if editingHabitId == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isTitleFocused = true
                }
            }
        }
    }

    private func loadInitialValues() {
        guard let id = editingHabitId,
              let doc = store.habitDocument(for: id),
              let meta = doc.habitMetadata else {
            return
        }
        title = meta.title
        rotationMode = meta.rotationMode
        dailyContent = meta.dailyContent
        weekdayEntries = meta.weekdayEntries
        cycleEntries = meta.cycleEntries.isEmpty ? ["", ""] : meta.cycleEntries
        if let parsed = HabitMetadata.parseDateKey(meta.cycleAnchorDateKey) {
            cycleAnchorDate = parsed
        }
    }

    private func saveHabit() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let cleanedWeekdays = weekdayEntries.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let cleanedCycle = cycleEntries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let anchorKey = HabitMetadata.dateKey(for: cycleAnchorDate)

        if let id = editingHabitId {
            store.updateHabit(id: id) { meta in
                meta.title = cleanTitle
                meta.rotationMode = rotationMode
                meta.dailyContent = dailyContent
                meta.weekdayEntries = cleanedWeekdays
                meta.cycleEntries = cleanedCycle
                meta.cycleAnchorDateKey = anchorKey
            }
        } else {
            store.createHabit(
                title: cleanTitle,
                rotationMode: rotationMode,
                dailyContent: dailyContent,
                weekdayEntries: cleanedWeekdays,
                cycleEntries: cleanedCycle,
                cycleAnchorDateKey: anchorKey
            )
        }
        HapticsManager.shared.tap()
    }
}
