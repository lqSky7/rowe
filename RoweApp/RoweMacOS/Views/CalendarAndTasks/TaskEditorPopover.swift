import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

/// Native AppKit multi-line text input for TaskEditorPopover supporting:
/// - Enter = submit / create task
/// - Shift + Enter = insert newline
/// - Cmd + V with image on pasteboard = attach image as `#image N` chip
/// - Full native macOS Undo/Redo (`allowsUndo = true`)
private struct TaskEditorTextView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onSubmit: () -> Void
    var onPasteImage: (NSImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> TaskInputNSTextView {
        let tv = TaskInputNSTextView()
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        tv.textColor = NSColor.labelColor
        tv.insertionPointColor = NSColor.labelColor
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 2
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.string = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
        return tv
    }

    func updateNSView(_ tv: TaskInputNSTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            let len = (text as NSString).length
            tv.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
            tv.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TaskInputNSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 520
        if abs(nsView.frame.width - width) > 0.5 {
            nsView.frame.size.width = width
        }
        let h = nsView.intrinsicContentSize.height
        return CGSize(width: width, height: h)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TaskEditorTextView
        init(parent: TaskEditorTextView) { self.parent = parent }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            if replacementString == ">" && affectedCharRange.length == 0 && affectedCharRange.location >= 1 {
                let ns = textView.string as NSString
                if affectedCharRange.location <= ns.length && ns.character(at: affectedCharRange.location - 1) == 45 {
                    let replaceRange = NSRange(location: affectedCharRange.location - 1, length: 1)
                    let updated = ns.replacingCharacters(in: replaceRange, with: "→")
                    textView.string = updated
                    textView.setSelectedRange(NSRange(location: affectedCharRange.location, length: 0))
                    parent.text = updated
                    textView.invalidateIntrinsicContentSize()
                    return false
                }
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? TaskInputNSTextView else { return }
            parent.text = tv.string
            tv.invalidateIntrinsicContentSize()
        }
    }
}

private final class TaskInputNSTextView: NSTextView {
    weak var coordinator: TaskEditorTextView.Coordinator?

    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 26)
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let h = min(140, max(26, ceil(used.height + textContainerInset.height * 2 + 4)))
        return NSSize(width: NSView.noIntrinsicMetric, height: h)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 36 || event.keyCode == 76 {
            if mods == .shift {
                insertNewlineIgnoringFieldEditor(nil)
                invalidateIntrinsicContentSize()
                return
            } else if mods.isEmpty || mods == .command {
                coordinator?.parent.onSubmit()
                return
            }
        }
        super.keyDown(with: event)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL]
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) {
            if pasteboardContainsImage(NSPasteboard.general) {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if window?.firstResponder === self,
           mods == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v",
           pasteboardContainsImage(NSPasteboard.general) {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if let img = extractImageFromPasteboard(NSPasteboard.general) {
            coordinator?.parent.onPasteImage(img)
            return
        }
        super.paste(sender)
    }

    private func pasteboardContainsImage(_ pb: NSPasteboard) -> Bool {
        if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil {
            return true
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL],
           !urls.isEmpty {
            return true
        }
        return pb.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private func extractImageFromPasteboard(_ pb: NSPasteboard) -> NSImage? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL],
           let firstURL = urls.first,
           let img = NSImage(contentsOf: firstURL) {
            return img
        }
        if let pngData = pb.data(forType: .png), let img = NSImage(data: pngData) {
            return img
        }
        if let tiffData = pb.data(forType: .tiff), let img = NSImage(data: tiffData) {
            return img
        }
        if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let img = images.first {
            return img
        }
        return nil
    }
}

struct TaskEditorPopover: View {
    @RoweMacReducedMotion private var reducedMotion
    @State private var creationSubmitted = false
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let request: TaskEditorRequest
    var onCommitTaskForFlight: ((ResolvedTaskItem, CGRect, CGRect) -> Void)? = nil
    var onClose: () -> Void

    @State private var text: String
    @State private var taskState: TaskCompletionState
    @State private var scheduleDate: Date?
    @State private var deadlineDate: Date?
    @State private var reminderDate: Date?
    @State private var repeatRule: RepeatRule?
    @State private var attachedImages: [String]
    @State private var isPinned: Bool
    @State private var didManuallyTogglePin: Bool = false
    @State private var showSchedulePicker = false
    @State private var showDeadlinePicker = false
    @State private var popoverFrame: CGRect = .zero
    @State private var textFieldFrame: CGRect = .zero

    private var existingItem: ResolvedTaskItem? {
        if case .edit(let item) = request { return item }
        return nil
    }

    init(
        store: WorkspaceStore,
        request: TaskEditorRequest,
        onCommitTaskForFlight: ((ResolvedTaskItem, CGRect, CGRect) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.store = store
        self.request = request
        self.onCommitTaskForFlight = onCommitTaskForFlight
        self.onClose = onClose
        switch request {
        case .create(let defaultDate):
            _text = State(initialValue: "")
            _taskState = State(initialValue: .pending)
            _scheduleDate = State(initialValue: defaultDate)
            _deadlineDate = State(initialValue: nil)
            _reminderDate = State(initialValue: nil)
            _repeatRule = State(initialValue: nil)
            _attachedImages = State(initialValue: [])
            _isPinned = State(initialValue: false)
        case .edit(let item):
            _text = State(initialValue: item.block.content)
            _taskState = State(initialValue: item.block.task?.state ?? .pending)
            _scheduleDate = State(initialValue: item.block.task?.scheduleDate)
            _deadlineDate = State(initialValue: item.block.task?.deadlineDate)
            _reminderDate = State(initialValue: item.block.task?.reminderDate)
            _repeatRule = State(initialValue: item.block.task?.repeatRule)
            _attachedImages = State(initialValue: item.block.task?.attachedImagesBase64 ?? [])
            _isPinned = State(initialValue: item.block.task?.isEffectivelyPinned() ?? false)
        }
    }

    private var isTeamsTask: Bool {
        existingItem?.block.task?.isTeamsTask ?? false
    }

    private var pinAccentColor: Color {
        if isTeamsTask {
            return RoweTeamsBrand.accentColor(isDark: colorScheme == .dark)
        }
        return Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    if isTeamsTask {
                        RoweTeamsIcon(size: 14)
                        Text(existingItem?.block.task?.courseName?.isEmpty == false ? existingItem!.block.task!.courseName! : "Microsoft Teams")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark))
                            .lineLimit(1)
                    } else {
                        RoweIcon("doc.text", size: 12.5)
                            .foregroundStyle(.secondary)
                        Text(existingItem.map { $0.isInbox ? "Inbox" : $0.documentTitle } ?? "Inbox")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let urlStr = existingItem?.block.task?.externalURL, let url = URL(string: urlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 4) {
                            Text("Open in Teams")
                                .font(.system(size: 11.5, weight: .medium))
                            RoweIcon("arrow.up.right", size: 9.5, weight: .semibold)
                        }
                        .foregroundStyle(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(RoweTeamsBrand.accentColor(isDark: colorScheme == .dark).opacity(0.14)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    HapticsManager.shared.tap()
                    commitAndClose()
                } label: {
                    RoweIcon("xmark", size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text("Close"))
                .buttonStyle(.plain)
                .help("Close (Esc)")
                .keyboardShortcut(.escape, modifiers: [])
            }

            HStack(alignment: .top, spacing: 12) {
                TaskCheckboxControl(
                    state: taskState,
                    prefersDarkCheckmark: store.settings.accentColor.prefersDarkForeground(isDark: colorScheme == .dark),
                    reduceMotion: store.settings.reduceAnimations
                ) { newState in
                    taskState = newState
                    if existingItem != nil { persistExistingChanges() }
                }
                .padding(.top, 3)

                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("What needs to be done?")
                            .font(.system(size: 16))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                            .padding(.leading, 3)
                            .allowsHitTesting(false)
                    }
                    TaskEditorTextView(
                        text: $text,
                        placeholder: "What needs to be done?",
                        onSubmit: {
                            HapticsManager.shared.tap()
                            commitAndClose()
                        },
                        onPasteImage: { image in
                            attachImage(image)
                        }
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("macWindowSpace"))
                } action: { frame in
                    textFieldFrame = frame
                }
                .task(id: text) {
                    guard let item = existingItem, text != item.block.content else { return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    persistExistingChanges()
                }
            }
            .padding(.vertical, 2)

            // Attached image chips (#image 1, #image 2) with hover preview
            if !attachedImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(attachedImages.enumerated()), id: \.offset) { idx, b64 in
                            TaskImageChip(index: idx + 1, base64: b64, interactive: false) {
                                withAnimation(CraftTheme.microSpring(reduceMotion: reducedMotion)) {
                                    attachedImages.remove(at: idx)
                                    if existingItem != nil { persistExistingChanges() }
                                }
                            }
                            .transition(.roweUnblur)
                        }
                    }
                    .padding(.leading, 32)
                }
            }

            HStack(spacing: 12) {
                Button {
                    HapticsManager.shared.tap()
                    showSchedulePicker.toggle()
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon(repeatRule != nil ? "repeat" : "calendar", size: 12)
                        Text(scheduleLabel)
                            .font(.system(size: 13, weight: .medium))
                        if repeatRule != nil {
                            Text("Repeating")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showSchedulePicker, arrowEdge: .bottom) {
                    TaskDateRepeatPicker(
                        selectedDate: $scheduleDate,
                        repeatRule: $repeatRule,
                        reminderDate: $reminderDate
                    ) {
                        showSchedulePicker = false
                    }
                    .onChange(of: scheduleDate) { _, _ in if existingItem != nil { persistExistingChanges() } }
                    .onChange(of: repeatRule) { _, _ in if existingItem != nil { persistExistingChanges() } }
                    .onChange(of: reminderDate) { _, _ in if existingItem != nil { persistExistingChanges() } }
                }

                Button {
                    HapticsManager.shared.tap()
                    showDeadlinePicker.toggle()
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon("flag", size: 12)
                        Text(deadlineDate.map(shortDateLabel) ?? "Deadline")
                            .font(.system(size: 13))
                    }
                    .foregroundStyle(deadlineDate == nil ? .secondary : .primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDeadlinePicker, arrowEdge: .bottom) {
                    TaskDateRepeatPicker(
                        selectedDate: $deadlineDate,
                        repeatRule: .constant(nil),
                        reminderDate: .constant(nil)
                    ) {
                        showDeadlinePicker = false
                    }
                    .onChange(of: deadlineDate) { _, _ in if existingItem != nil { persistExistingChanges() } }
                }

                Button {
                    HapticsManager.shared.tap()
                    pickImageFromDisk()
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon("photo.badge.plus", size: 12.5)
                        Text("Image")
                            .font(.system(size: 13))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Attach Image (or paste ⌘V)")

                Button {
                    HapticsManager.shared.tap()
                    didManuallyTogglePin = true
                    withAnimation(CraftTheme.microSpring(reduceMotion: reducedMotion)) {
                        isPinned.toggle()
                    }
                    if existingItem != nil { persistExistingChanges() }
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon(isPinned ? "pin.fill" : "pin", size: 12)
                        Text(isPinned ? "Pinned" : "Pin")
                            .font(.system(size: 13, weight: isPinned ? .semibold : .regular))
                    }
                    .foregroundStyle(isPinned ? pinAccentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(isPinned ? pinAccentColor.opacity(colorScheme == .dark ? 0.20 : 0.14) : Color.clear)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(isPinned ? "Unpin task from top of list" : "Pin task to top of list (below Habits)")

                Spacer()

                let isDark = colorScheme == .dark
                let btnInk: Color = store.settings.accentColor.prefersDarkForeground(isDark: isDark) ? Color.black : Color.white
                HStack(spacing: 6) {
                    Text(existingItem != nil ? "Done" : "Add Task")
                        .font(.system(size: 13, weight: .semibold))
                    if existingItem == nil {
                        Text("↵")
                            .font(.system(size: 11, weight: .bold))
                            .opacity(0.8)
                    }
                }
                .foregroundStyle(btnInk)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))))
                .contentShape(Capsule())
                .help("Click to save · Hold to open day document")
                .onTapGesture {
                    HapticsManager.shared.tap()
                    commitAndClose()
                }
                .onLongPressGesture(minimumDuration: 0.45) {
                    HapticsManager.shared.boundarySnap()
                    openHiddenDayDocument()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoweNativeGlassBackdrop(cornerRadius: 20))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("macWindowSpace"))
        } action: { frame in
            popoverFrame = frame
        }
    }

    private func attachImage(_ image: NSImage) {
        guard let b64 = TaskImageEncoder.encodeToBase64(image) else { return }
        HapticsManager.shared.tap()
        withAnimation(CraftTheme.microSpring(reduceMotion: reducedMotion)) {
            attachedImages.append(b64)
            if existingItem != nil { persistExistingChanges() }
        }
    }

    private func pickImageFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let img = NSImage(contentsOf: url) {
                attachImage(img)
            }
        }
    }

    private var scheduleLabel: String {
        guard let date = scheduleDate else { return "Schedule" }
        return shortDateLabel(date)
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

    private func persistExistingChanges() {
        guard let item = existingItem else { return }
        let prevState = store.document(for: item.documentId)?
            .blocks.first(where: { $0.id == item.block.id })?
            .task?.state ?? .pending
        store.updateBlock(in: item.documentId, blockId: item.block.id, coalesceUndo: true) { block in
            block.content = text
            block.listStyle = .todo
            var meta = block.task ?? TaskMetadata(isInbox: item.isInbox)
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

    private func openHiddenDayDocument() {
        let targetDocId: String
        if let item = existingItem {
            persistExistingChanges()
            store.flushPendingSyncImmediately()
            targetDocId = item.documentId
        } else {
            let targetDay = scheduleDate ?? Calendar.current.startOfDay(for: Date())
            targetDocId = store.ensureTaskDayDocument(for: targetDay).id
        }
        onClose()
        store.navigate(to: .document(targetDocId))
    }

    private func commitAndClose() {
        if existingItem != nil {
            persistExistingChanges()
            store.flushPendingSyncImmediately()
            onClose()
            return
        } else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty || !attachedImages.isEmpty {
                guard !creationSubmitted else { return }
                creationSubmitted = true
                let created = store.addInboxTask(
                    title: trimmed.isEmpty ? "Image Task" : trimmed,
                    scheduleDate: scheduleDate,
                    deadlineDate: deadlineDate,
                    repeatRule: repeatRule,
                    attachedImagesBase64: attachedImages,
                    isPinned: isPinned
                )
                RoweMascotReactionBus.shared.reactTaskAdded()
                if reminderDate != nil || taskState != .pending {
                    store.updateBlock(in: created.documentId, blockId: created.block.id) { blk in
                        blk.task?.reminderDate = reminderDate
                        blk.task?.applyStateTransition(to: taskState)
                    }
                }
                if !reducedMotion && store.settings.crazyTaskComposeAnimation, let onCommitTaskForFlight {
                    onCommitTaskForFlight(created, textFieldFrame, popoverFrame)
                    return
                }
            }
        }
        onClose()
    }
}
