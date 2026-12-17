import SwiftUI
import UIKit
import RoweCore

private enum IOSHabitExpansionMode: Equatable {
    case collapsed
    case expanded
    case quickNote
}

/// Zen Habit Card for iOS Tasks timeline:
/// - Background switches cleanly between `.ultraThinMaterial` and native Liquid Glass via Settings > Appearance.
/// - Zero chips, zero hold-hint labels, generous padding, and unclipped multiline content.
/// - Tap the circular control to mark done instantly; press-and-hold to morph open an inline quick-note composer.
/// - Tap the card body to smoothly morph open connected Edit / Delete controls.
struct IOSHabitCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let habitDoc: RoweDocument
    let day: Date
    var isHighlighted: Bool = false
    var onToggleComplete: () -> Void
    var onCompleteWithNote: (String) -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var expansion: IOSHabitExpansionMode = .collapsed
    @State private var noteDraft: String = ""
    @State private var isHoldingRing: Bool = false
    @State private var holdProgress: CGFloat = 0
    @State private var popScale: CGFloat = 1.0
    @State private var accentFlash: Bool = false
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
            : .spring(response: 0.36, dampingFraction: 0.84, blendDuration: 0.1)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 13) {
                ZStack {
                    RoweRadialTickBurst(trigger: habitBurstTrigger, color: selectedAccent, size: 42, reduceMotion: reduceMotion)
                    completionOrb
                }
                .padding(.top, 1)
                .onChange(of: isCompleted) { old, new in
                    if !old && new { habitBurstTrigger += 1 }
                }

                VStack(alignment: .leading, spacing: 6) {
                    AnimatedStrikethroughText(
                        meta.displayTitle,
                        isStruck: isCompleted && store.settings.completedTaskStyle == .strikethrough,
                        strikeColor: .secondary,
                        font: .system(size: 16.5, weight: .semibold),
                        lineLimit: nil,
                        reduceMotion: reduceMotion
                    )
                    .fixedSize(horizontal: false, vertical: true)

                    if !resolvedContent.isEmpty {
                        Text(resolvedContent)
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(isCompleted ? Color.secondary.opacity(0.72) : Color.primary.opacity(0.78))
                            .lineSpacing(3.5)
                            .multilineTextAlignment(.leading)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !loggedNote.isEmpty && expansion != .quickNote {
                        Text(loggedNote)
                            .font(.system(size: 13.5, weight: .regular).italic())
                            .foregroundStyle(.secondary)
                            .lineSpacing(2.5)
                            .multilineTextAlignment(.leading)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    IOSHaptics.shared.tap()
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
            .padding(.horizontal, 16)
            .padding(.vertical, 15)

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
        .modifier(IOSHabitSurfaceModifier(
            shape: shape,
            useLiquidGlass: useLiquidGlass,
            isCompleted: isCompleted,
            isHighlighted: isHighlighted,
            accent: selectedAccent
        ))
        .scaleEffect(isHoldingRing ? 0.982 : 1.0)
        .animation(morphAnimation, value: expansion)
        .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isHoldingRing)
        .padding(.horizontal, 16)
        .contextMenu {
            Button("Edit Habit", systemImage: "pencil") {
                onEdit()
            }
            Button(isCompleted ? "Mark as Incomplete" : "Mark as Completed", systemImage: "checkmark.circle") {
                triggerTapComplete()
            }
            Divider()
            Button("Delete Habit", systemImage: "trash", role: .destructive) {
                IOSHaptics.shared.errorBuzz()
                onDelete()
            }
        }
    }

    private var completionOrb: some View {
        ZStack {
            Circle()
                .fill(accentFlash ? selectedAccent.opacity(0.45) : (isCompleted ? selectedAccent.opacity(0.20) : Color.clear))
                .frame(width: 28, height: 28)
                .blur(radius: 4)
                .allowsHitTesting(false)

            // Subtle clockwise progress ring while holding
            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(selectedAccent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 26, height: 26)
                .opacity(holdProgress > 0.02 ? 1 : 0)
                .allowsHitTesting(false)

            Circle()
                .fill(isCompleted ? selectedAccent : Color.clear)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isCompleted ? Color.clear : Color.primary.opacity(0.32),
                            lineWidth: 1.5
                        )
                )
                .frame(width: 21, height: 21)

            if isCompleted {
                RoweIcon("checkmark", size: 10.5, weight: .bold)
                    .foregroundStyle(checkmarkForeground)
                    .transition(.scale(scale: 0.45).combined(with: .opacity))
            }
        }
        .scaleEffect(popScale)
        .frame(width: 22, height: 22)
        // Generous >= 44x44pt hit target without inflating visual layout
        .padding(11)
        .contentShape(Rectangle())
        .padding(-11)
        .onTapGesture {
            triggerTapComplete()
        }
        .onLongPressGesture(minimumDuration: 0.38, maximumDistance: 16, pressing: { pressing in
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
            IOSHaptics.shared.snap()
            noteDraft = loggedNote
            withAnimation(morphAnimation) {
                expansion = .quickNote
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 140_000_000)
                isNoteFieldFocused = true
            }
        })
    }

    private var quickNoteDrawer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
                .opacity(0.22)

            TextField("Note…", text: $noteDraft, axis: .vertical)
                .font(.system(size: 14.5))
                .lineLimit(1...6)
                .focused($isNoteFieldFocused)
                .submitLabel(.done)
                .onSubmit {
                    saveQuickNoteAndComplete()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                )

            HStack(spacing: 10) {
                Button {
                    IOSHaptics.shared.tap()
                    isNoteFieldFocused = false
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                } label: {
                    Text("Cancel")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    saveQuickNoteAndComplete()
                } label: {
                    Text("Done")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(checkmarkForeground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(selectedAccent))
                }
                .buttonStyle(RowePressScaleStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private var expandedActionDrawer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
                .opacity(0.22)

            HStack(spacing: 12) {
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                    onEdit()
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(RowePressScaleStyle())

                Spacer()

                Button(role: .destructive) {
                    IOSHaptics.shared.errorBuzz()
                    withAnimation(morphAnimation) {
                        expansion = .collapsed
                    }
                    onDelete()
                } label: {
                    RoweIcon("trash", size: 13.5, weight: .medium)
                        .foregroundStyle(.red.opacity(0.85))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private func triggerTapComplete() {
        let willComplete = !isCompleted
        withAnimation(.spring(response: 0.16, dampingFraction: 0.56)) {
            popScale = 1.16
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.74)) {
                popScale = 1.0
            }
        }
        if willComplete {
            IOSHaptics.shared.taskComplete()
            withAnimation(.easeOut(duration: 0.08)) { accentFlash = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 340_000_000)
                withAnimation(.easeInOut(duration: 0.24)) { accentFlash = false }
            }
        } else {
            IOSHaptics.shared.tap()
        }
        onToggleComplete()
    }

    private func saveQuickNoteAndComplete() {
        let trimmed = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isNoteFieldFocused = false
        IOSHaptics.shared.taskComplete()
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

private struct IOSHabitSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: S
    let useLiquidGlass: Bool
    let isCompleted: Bool
    let isHighlighted: Bool
    let accent: Color

    func body(content: Content) -> some View {
        if useLiquidGlass {
            content
                .roweIOSGlass(
                    in: shape,
                    interactive: true,
                    tint: isCompleted ? accent.opacity(0.14) : nil
                )
                .overlay(
                    shape.strokeBorder(
                        isHighlighted ? accent.opacity(0.75) : Color.clear,
                        lineWidth: isHighlighted ? 1.5 : 0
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
                                ? accent.opacity(colorScheme == .dark ? 0.30 : 0.28)
                                : Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08)),
                        lineWidth: isHighlighted ? 1.5 : 0.8
                    )
                )
        }
    }
}

// MARK: - iOS Habit Editor Sheet (Daily / Weekdays / N-Day Cycle)

struct IOSHabitEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let editingHabitId: String?

    @State private var title: String = ""
    @State private var rotationMode: HabitRotationMode = .daily
    @State private var dailyContent: String = ""
    @State private var weekdayEntries: [String: String] = [:]
    @State private var selectedWeekday: Int = Calendar.current.component(.weekday, from: Date())
    @State private var cycleEntries: [String] = ["", ""]
    @State private var cycleAnchorDate: Date = Calendar.current.startOfDay(for: Date())

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var isEditing: Bool { editingHabitId != nil }

    private let weekdayShortLabels: [(Int, String)] = [
        (1, "Sun"), (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Habit") {
                    TextField("Title (e.g. PM Skincare)", text: $title)
                        .font(.system(size: 16, weight: .medium))

                    Picker("Rotation", selection: $rotationMode) {
                        ForEach(HabitRotationMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                switch rotationMode {
                case .daily:
                    Section("Daily Items") {
                        TextField("Items or routine steps…", text: $dailyContent, axis: .vertical)
                            .lineLimit(3...12)
                    }

                case .weekdays:
                    Section("Day of Week") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(weekdayShortLabels, id: \.0) { dayNum, label in
                                    let isSelected = selectedWeekday == dayNum
                                    let hasContent = !(weekdayEntries[String(dayNum)]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                                    Button {
                                        IOSHaptics.shared.tap()
                                        selectedWeekday = dayNum
                                    } label: {
                                        VStack(spacing: 4) {
                                            Text(label)
                                                .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(isSelected ? (store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark) ? Color.black.opacity(0.9) : Color.white) : .primary)
                                            Circle()
                                                .fill(hasContent ? (isSelected ? Color.white.opacity(0.85) : selectedAccent) : Color.clear)
                                                .frame(width: 4.5, height: 4.5)
                                        }
                                        .frame(width: 46, height: 42)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(isSelected ? selectedAccent : Color.primary.opacity(0.07))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }

                        TextField(
                            "\(Calendar.current.weekdaySymbols[max(0, min(6, selectedWeekday - 1))]) items…",
                            text: Binding(
                                get: { weekdayEntries[String(selectedWeekday)] ?? "" },
                                set: { weekdayEntries[String(selectedWeekday)] = $0 }
                            ),
                            axis: .vertical
                        )
                        .lineLimit(3...12)
                    }

                case .cycle:
                    Section("Cycle Schedule") {
                        DatePicker("Day 1 Start Date", selection: $cycleAnchorDate, displayedComponents: [.date])
                    }

                    Section("Cycle Days") {
                        ForEach(cycleEntries.indices, id: \.self) { idx in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Day \(idx + 1)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if cycleEntries.count > 1 {
                                        Button(role: .destructive) {
                                            IOSHaptics.shared.tap()
                                            cycleEntries.remove(at: idx)
                                        } label: {
                                            RoweIcon("minus.circle", size: 14)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                TextField("Items for Day \(idx + 1)…", text: $cycleEntries[idx], axis: .vertical)
                                    .lineLimit(2...10)
                            }
                            .padding(.vertical, 4)
                        }

                        Button {
                            IOSHaptics.shared.tap()
                            cycleEntries.append("")
                        } label: {
                            Label("Add Day \(cycleEntries.count + 1)", systemImage: "plus.circle")
                        }
                    }
                }

                if isEditing {
                    Section {
                        Button("Delete Habit", role: .destructive) {
                            if let id = editingHabitId {
                                IOSHaptics.shared.errorBuzz()
                                store.deleteHabit(id: id)
                            }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "Edit Habit" : "New Habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveHabit()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                loadInitialValues()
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
        IOSHaptics.shared.tap()
    }
}
