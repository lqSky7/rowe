import PhotosUI
import SwiftUI
import UIKit
import RoweCore

/// Full-featured iOS task editor matching macOS `TaskEditorPopover` + `TaskDateRepeatPicker`:
/// Title, Notes, Schedule Date (graphical calendar + Clear Date), Reminder time, Repeat frequency,
/// Deadline Date (graphical calendar + Clear Date), and multi-image photo attachments.
struct IOSTaskEditorSheet: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let item: ResolvedTaskItem
    var onClose: () -> Void

    @State private var text: String
    @State private var notes: String
    @State private var taskState: TaskCompletionState
    @State private var scheduleDate: Date?
    @State private var deadlineDate: Date?
    @State private var reminderDate: Date?
    @State private var repeatRule: RepeatRule?
    @State private var attachedImages: [String]
    @State private var isPinned: Bool
    @State private var didManuallyTogglePin: Bool = false
    @State private var expandedPicker: ActivePicker? = nil
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var previewImageBase64: String? = nil

    private enum ActivePicker {
        case schedule
        case deadline
    }

    private var pickerSettle: Animation? {
        systemReduceMotion || store.settings.reduceAnimations ? nil : .spring(.rowePanel(duration: 0.40))
    }

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var isTeamsTask: Bool {
        item.block.task?.isTeamsTask ?? false
    }

    private var pinAccent: Color {
        isTeamsTask ? RoweTeamsBrand.accentColor(isDark: colorScheme == .dark) : selectedAccent
    }

    init(store: WorkspaceStore, item: ResolvedTaskItem, onClose: @escaping () -> Void) {
        self.store = store
        self.item = item
        self.onClose = onClose
        _text = State(initialValue: item.block.content)
        _notes = State(initialValue: item.block.task?.notes ?? "")
        _taskState = State(initialValue: item.block.task?.state ?? .pending)
        _scheduleDate = State(initialValue: item.block.task?.scheduleDate)
        _deadlineDate = State(initialValue: item.block.task?.deadlineDate)
        _reminderDate = State(initialValue: item.block.task?.reminderDate)
        _repeatRule = State(initialValue: item.block.task?.repeatRule)
        _attachedImages = State(initialValue: item.block.task?.attachedImagesBase64 ?? [])
        _isPinned = State(initialValue: item.block.task?.isEffectivelyPinned() ?? false)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    HStack(spacing: 6) {
                        if isTeamsTask {
                            RoweTeamsIcon(size: 16)
                            Text(item.block.task?.courseName?.isEmpty == false ? item.block.task!.courseName! : "Microsoft Teams")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark))
                                .lineLimit(1)
                        } else {
                            RoweIcon("doc.text", size: 13)
                                .foregroundStyle(.secondary)
                            Text(item.isInbox ? "Inbox" : item.documentTitle)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let urlStr = item.block.task?.externalURL, let url = URL(string: urlStr) {
                        Button {
                            IOSHaptics.shared.tap()
                            UIApplication.shared.open(url)
                        } label: {
                            HStack(spacing: 4) {
                                Text("Teams")
                                    .font(.system(size: 12.5, weight: .semibold))
                                RoweIcon("arrow.up.right", size: 10, weight: .semibold)
                            }
                            .foregroundStyle(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark).opacity(0.15)))
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                    Button {
                        IOSHaptics.shared.tap()
                        persistAndClose()
                    } label: {
                        RoweIcon("xmark", size: 12, weight: .bold)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.primary.opacity(0.10)))
                    }
                    .accessibilityLabel("Save and close task")
                    .buttonStyle(RowePressScaleStyle())
                }

                // Task checkbox + Title
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        IOSHaptics.shared.tap()
                        taskState = (taskState == .pending) ? .completed : .pending
                        persistChanges()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(taskState == .canceled ? Color.red : (taskState == .completed ? selectedAccent : Color.clear))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            taskState == .canceled ? Color.red : (taskState == .completed ? Color.clear : Color.primary.opacity(0.35)),
                                            lineWidth: 1.5
                                        )
                                )
                            if taskState == .completed {
                                RoweIcon("checkmark", size: 11, weight: .bold)
                                    .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark) ? Color.black.opacity(0.88) : Color.white)
                            } else if taskState == .canceled {
                                RoweIcon("xmark", size: 11, weight: .bold)
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(taskState == .pending ? "Mark task complete" : "Mark task pending")
                    .buttonStyle(.plain)
                    .padding(.top, 3)

                    TextField("What needs to be done?", text: $text, axis: .vertical)
                        .font(.system(size: 18, weight: .medium))
                        .lineLimit(1...5)
                        .onChange(of: text) { _, newVal in
                            if newVal.contains("->") {
                                text = newVal.replacingOccurrences(of: "->", with: "→")
                            }
                        }
                }

                // Notes
                TextField("Add notes…", text: $notes, axis: .vertical)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1...5)
                    .padding(.leading, 34)
                    .onChange(of: notes) { _, newVal in
                        if newVal.contains("->") {
                            notes = newVal.replacingOccurrences(of: "->", with: "→")
                        }
                    }
                    .task(id: "\(text)\u{1F}\(notes)") {
                        guard text != item.block.content || notes != (item.block.task?.notes ?? "") else { return }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        persistChanges()
                    }
                    .onDisappear {
                        if text != item.block.content || notes != (item.block.task?.notes ?? "") {
                            persistChanges()
                        }
                    }

                // Attached images strip
                if !attachedImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(attachedImages.enumerated()), id: \.offset) { idx, b64 in
                                ZStack(alignment: .topTrailing) {
                                    PinCachedCGImageView(
                                        attachmentId: "task-editor-thumb-\(idx)-\(RoweImageDimensionProbe.fastBase64CacheId(b64))",
                                        base64: b64,
                                        maxPixel: 240,
                                        contentMode: .fill
                                    )
                                    .frame(width: 76, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .onTapGesture { previewImageBase64 = b64 }

                                    Button {
                                        IOSHaptics.shared.tap()
                                        withAnimation(IOSTheme.microSpring(reduceMotion: store.settings.reduceAnimations)) {
                                            attachedImages.remove(at: idx)
                                            persistChanges()
                                        }
                                    } label: {
                                        RoweIcon("xmark.circle.fill", size: 18)
                                            .foregroundStyle(.white, .black.opacity(0.65))
                                    }
                                    .accessibilityLabel("Remove attachment")
                                    .offset(x: 4, y: -4)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Action pills row with Liquid Morphing Expandable Glass Menu for Schedule & Deadline
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        RoweIconActionButton {
                            IOSHaptics.shared.tap()
                            withAnimation(pickerSettle) {
                                expandedPicker = (expandedPicker == .schedule) ? nil : .schedule
                            }
                        } label: { activation in
                            HStack(spacing: 6) {
                                RoweKineticIcon(repeatRule != nil ? "repeat" : "calendar", size: 13, trigger: activation, authoredOnly: true)
                                Text(scheduleDate.map(shortDateLabel) ?? "Schedule")
                                    .font(.system(size: 14, weight: .medium))
                            }
                            .foregroundStyle(expandedPicker == .schedule || scheduleDate != nil ? .primary : .secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .roweIOSGlassCapsule(interactive: false)
                        }
                        .buttonStyle(RowePressScaleStyle())

                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(pickerSettle) {
                                expandedPicker = (expandedPicker == .deadline) ? nil : .deadline
                            }
                        } label: {
                            HStack(spacing: 6) {
                                RoweIcon("flag", size: 13)
                                    .foregroundStyle(deadlineDate != nil ? .orange : .secondary)
                                Text(deadlineDate.map(shortDateLabel) ?? "Deadline")
                                    .font(.system(size: 14, weight: .medium))
                            }
                            .foregroundStyle(expandedPicker == .deadline || deadlineDate != nil ? .primary : .secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .roweIOSGlassCapsule(interactive: false)
                        }
                        .buttonStyle(RowePressScaleStyle())

                        PhotosPicker(selection: $photoPickerItems, maxSelectionCount: 5, matching: .images) {
                            RoweIcon("photo.badge.plus", size: 15, weight: .medium)
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                        }
                        .roweIOSGlass(in: Circle(), interactive: false)

                        RoweIconActionButton {
                            IOSHaptics.shared.tap()
                            didManuallyTogglePin = true
                            withAnimation(IOSTheme.microSpring(reduceMotion: store.settings.reduceAnimations)) {
                                isPinned.toggle()
                            }
                            persistChanges()
                        } label: { activation in
                            RoweKineticIcon(isPinned ? "pin.fill" : "pin", size: 14, weight: .semibold, trigger: activation, authoredOnly: true)
                                .foregroundStyle(isPinned ? pinAccent : .secondary)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(isPinned ? pinAccent.opacity(colorScheme == .dark ? 0.22 : 0.14) : Color.clear))
                        }
                        .accessibilityLabel(isPinned ? "Unpin task" : "Pin task")
                        .roweIOSGlass(in: Circle(), interactive: false)
                        .buttonStyle(RowePressScaleStyle())

                        Spacer()
                    }

                    // Inline Schedule / Deadline Panel
                    if let activePicker = expandedPicker {
                        Group {
                            if activePicker == .schedule {
                                schedulePickerPanel
                            } else {
                                deadlinePickerPanel
                            }
                        }
                        .transition(.opacity)
                    }
                }

                Divider().opacity(0.25)

                // Footer actions
                HStack {
                    Button(role: .destructive) {
                        IOSHaptics.shared.errorBuzz()
                        store.deleteBlock(in: item.documentId, blockId: item.block.id)
                        onClose()
                    } label: {
                        IOSPackLabel(title: Text("Delete Task"), symbol: "trash")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        IOSHaptics.shared.tap()
                        persistAndClose()
                    } label: {
                        Text("Done")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark) ? Color.black : .white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(selectedAccent))
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: photoPickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task {
                for pickerItem in newItems {
                    if let data = try? await pickerItem.loadTransferable(type: Data.self),
                       let uiImg = UIImage(data: data),
                       let encoded = IOSImageEncoding.compressToBase64(uiImg, maxDimension: 900, quality: 0.72) {
                        await MainActor.run {
                            attachedImages.append(encoded)
                            persistChanges()
                        }
                    }
                }
                await MainActor.run { photoPickerItems.removeAll() }
            }
        }
        .sheet(isPresented: Binding(
            get: { previewImageBase64 != nil },
            set: { if !$0 { previewImageBase64 = nil } }
        )) {
            if let b64 = previewImageBase64 {
                NavigationStack {
                    PinCachedCGImageView(
                        attachmentId: "task-editor-preview-\(b64.count)-\(b64.prefix(16))",
                        base64: b64,
                        maxPixel: 1600,
                        contentMode: .fit
                    )
                    .padding()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { previewImageBase64 = nil }
                        }
                    }
                }
            }
        }
    }

    private var schedulePickerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker(
                "Schedule Date",
                selection: Binding(
                    get: { scheduleDate ?? Calendar.current.startOfDay(for: Date()) },
                    set: {
                        scheduleDate = Calendar.current.startOfDay(for: $0)
                        persistChanges()
                    }
                ),
                displayedComponents: [.date]
            )
            .datePickerStyle(.graphical)
            .tint(selectedAccent)

            Button {
                IOSHaptics.shared.tap()
                scheduleDate = nil
                repeatRule = nil
                persistChanges()
            } label: {
                Text("Clear Date")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)

            Divider().opacity(0.25)

            // Remind Me
            HStack {
                RoweIcon("alarm", size: 14)
                    .foregroundStyle(.secondary)
                if let rem = reminderDate {
                    DatePicker(
                        "Remind Me",
                        selection: Binding(
                            get: { rem },
                            set: {
                                reminderDate = $0
                                persistChanges()
                            }
                        ),
                        displayedComponents: [.hourAndMinute]
                    )
                    .labelsHidden()
                    Spacer()
                    Button {
                        reminderDate = nil
                        persistChanges()
                    } label: {
                        RoweIcon("xmark.circle.fill", size: 15)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Remove reminder")
                    .buttonStyle(.plain)
                } else {
                    Text("Remind Me…")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        IOSHaptics.shared.tap()
                        let base = scheduleDate ?? Date()
                        reminderDate = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: base) ?? base
                        persistChanges()
                    } label: {
                        RoweIcon("plus", size: 14, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                    .accessibilityLabel("Add reminder")
                    .buttonStyle(.plain)
                }
            }

            // Repeat Rule (Native iOS Menu)
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    RoweIcon("repeat", size: 14)
                        .foregroundStyle(.secondary)
                    Text("Repeat")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        IOSHaptics.shared.tap()
                        repeatRule = nil
                        persistChanges()
                    } label: {
                        IOSPackLabel(title: Text("None"), symbol: repeatRule == nil ? "checkmark" : "")
                    }
                    ForEach(RepeatFrequency.allCases, id: \.self) { freq in
                        Button {
                            IOSHaptics.shared.tap()
                            let start = scheduleDate ?? Calendar.current.startOfDay(for: Date())
                            let weekday = Calendar.current.component(.weekday, from: start)
                            repeatRule = RepeatRule(
                                frequency: freq,
                                weekdayIndex: freq == .weekly ? weekday : nil,
                                startDate: start
                            )
                            if scheduleDate == nil { scheduleDate = start }
                            persistChanges()
                        } label: {
                            IOSPackLabel(title: Text(freq.rawValue), symbol: repeatRule?.frequency == freq ? "checkmark" : "")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(repeatRule?.displayLabel ?? "None")
                            .font(.system(size: 13.5, weight: .medium))
                            .lineLimit(1)
                        RoweIcon("chevron.up.chevron.down", size: 9.5, weight: .semibold)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var deadlinePickerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker(
                "Deadline Date",
                selection: Binding(
                    get: { deadlineDate ?? Calendar.current.startOfDay(for: Date()) },
                    set: {
                        deadlineDate = Calendar.current.startOfDay(for: $0)
                        persistChanges()
                    }
                ),
                displayedComponents: [.date]
            )
            .datePickerStyle(.graphical)
            .tint(selectedAccent)

            Button {
                IOSHaptics.shared.tap()
                deadlineDate = nil
                persistChanges()
            } label: {
                Text("Clear Deadline")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    private func shortDateLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        return Self.shortDateFormatter.string(from: date)
    }

    private func persistChanges() {
        let prevState = store.document(for: item.documentId)?
            .blocks.first(where: { $0.id == item.block.id })?
            .task?.state ?? .pending
        store.updateBlock(in: item.documentId, blockId: item.block.id, coalesceUndo: true) { block in
            block.content = text
            block.listStyle = .todo
            var meta = block.task ?? TaskMetadata(isInbox: item.isInbox)
            meta.notes = notes
            meta.scheduleDate = scheduleDate
            meta.deadlineDate = deadlineDate
            meta.reminderDate = reminderDate
            meta.repeatRule = repeatRule
            meta.attachedImagesBase64 = attachedImages
            if didManuallyTogglePin {
                meta.isPinned = isPinned
                if !isPinned {
                    meta.autoPinWithinDays = nil
                }
            }
            meta.applyStateTransition(to: taskState)
            block.task = meta
        }
        if prevState != .completed && taskState == .completed {
            store.spawnNextRecurringOccurrenceIfNeeded(docId: item.documentId, blockId: item.block.id)
        }
    }

    private func persistAndClose() {
        persistChanges()
        onClose()
    }
}
