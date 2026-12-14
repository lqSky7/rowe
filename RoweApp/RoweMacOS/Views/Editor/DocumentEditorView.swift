import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

struct DocumentEditorView: View {
    @Environment(\.colorScheme) private var appColorScheme
    @Bindable var store: WorkspaceStore
    let document: RoweDocument
    @Binding var inspectorTab: InspectorTab
    @Binding var documentSidebarTab: DocumentSidebarTab
    @Binding var scrollTargetBlockId: String?

    /// Non-observable frame & scroll cache so scrolling at 120Hz triggers zero @State mutations.
    private final class BlockFrameStore {
        var frames: [String: CGRect] = [:]
        var currentScrollY: Double = 0
        var isRestoringScroll: Bool = false
        var activeDocumentId: String = ""
    }

    @State private var isSlashMenuOpen = false
    @State private var slashTargetBlockId: String?
    @State private var slashCaretWindowRect: CGRect?
    @State private var frameStore = BlockFrameStore()
    @State private var isSharePopoverOpen = false
    @State private var isVoiceRecorderOpen = false
    @State private var voiceTargetBlockId: String? = nil
    @State private var blockKeyMonitor: Any?
    @State private var blockMarqueeStart: CGPoint? = nil
    @State private var blockMarqueeCurrent: CGPoint? = nil
    @State private var cachedCustomBackdropImage: NSImage? = nil
    @FocusState private var isTitleFocused: Bool

    private var blockMarqueeRect: CGRect? {
        guard let s = blockMarqueeStart, let c = blockMarqueeCurrent else { return nil }
        let w = abs(c.x - s.x), h = abs(c.y - s.y)
        guard w > 6 || h > 6 else { return nil }
        return CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: w, height: h)
    }

    private var visibleBlocks: [Block] {
        store.visibleBlocks(in: document.id)
    }

    private var reduceMotion: Bool {
        store.settings.reduceAnimations
    }

    private var paperColorScheme: ColorScheme {
        guard let isLight = document.style.explicitPaperIsLight else { return appColorScheme }
        return isLight ? .light : .dark
    }

    private var pageBackgroundColor: Color {
        if let hex = document.style.documentColorHex {
            return Color(hex: hex)
        }
        return Color(nsColor: .textBackgroundColor)
    }

    private var pageTextColor: Color {
        if let hex = document.style.safeTextColorHex {
            return Color(hex: hex)
        }
        return .primary
    }

    var body: some View {
        let maxPageWidth = document.style.isWidePage ? CraftTheme.widePageWidth : CraftTheme.normalPageWidth
        ZStack(alignment: .trailing) {
            ZStack(alignment: .topLeading) {
                Group {
                    if document.isLocked && !store.isDocumentUnlocked(document.id) {
                        lockedDocumentCover(maxPageWidth: maxPageWidth)
                            .padding(.top, 56)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        let blocks = visibleBlocks
                        let listNumbers = computeAllListIndices(in: blocks)
                        MacVirtualizedDocumentCanvas(
                            store: store,
                            document: document,
                            blocks: blocks,
                            listNumbers: listNumbers,
                            maxPageWidth: maxPageWidth,
                            paperColorScheme: paperColorScheme,
                            pageBackgroundColor: pageBackgroundColor,
                            pageTextColor: pageTextColor,
                            activeBlockId: store.activeBlockId,
                            selectedBlockIds: store.selectedBlockIds,
                            targetedCaretRequest: store.caretRequest,
                            evaluatedTables: store.evaluatedTables,
                            completedTaskStyle: store.settings.completedTaskStyle,
                            largeDocumentImages: store.settings.largeDocumentImages,
                            prefersDarkCheckmark: store.settings.accentColor.prefersDarkForeground(isDark: paperColorScheme == .dark),
                            reduceMotion: reduceMotion,
                            scrollTargetBlockId: $scrollTargetBlockId,
                            onOpenSlashMenu: { blockId, caretWindowRect in
                                slashTargetBlockId = blockId
                                slashCaretWindowRect = caretWindowRect
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                    isSlashMenuOpen = true
                                }
                            }
                        )
                        .onDisappear {
                            store.flushPendingTextEdit()
                            DocumentScrollPositionStore.shared.save(offset: frameStore.currentScrollY, for: document.id, immediate: true)
                        }
                        .onChange(of: store.caretRequest?.id) { _, _ in
                            if let req = store.caretRequest, req.blockId == nil {
                                isTitleFocused = true
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    }
                }
                .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.isDocumentUnlocked(document.id))

                floatingEditorHeader
                    .padding(.leading, store.isLeftSidebarVisible ? 18 : 60)
                    .padding(.trailing, store.isRightInspectorVisible ? 286 : 18)
                    .padding(.top, 14)
                    .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.isLeftSidebarVisible)
                    .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.isRightInspectorVisible)

                if !document.isLocked || store.isDocumentUnlocked(document.id) {
                    VStack {
                        Spacer()
                        editorBottomFloatingBar
                    }
                }

                // Cursor-anchored, keyboard-navigable Liquid Glass Slash Menu
                if isSlashMenuOpen {
                    GeometryReader { editorGeo in
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .frame(width: editorGeo.size.width, height: editorGeo.size.height)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                                        isSlashMenuOpen = false
                                    }
                                }

                            let pos = slashMenuOrigin(in: editorGeo)
                            SlashMenuView(isPresented: $isSlashMenuOpen) { action in
                                applySlashAction(action)
                            }
                            .offset(x: pos.x, y: pos.y)
                            .transition(.rowePopoverUnblur)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                documentBackdrop
                    .clipped()
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Overlay right inspector so opening/closing never resizes or re-lays out large docs
            if store.isRightInspectorVisible {
                HStack(spacing: 0) {
                    Divider().opacity(0.35)
                    RightInspectorView(
                        store: store,
                        document: document,
                        selectedTab: $inspectorTab,
                        onInsertAction: { action in
                            slashTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                            applySlashAction(action)
                        },
                        onFindInPage: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                store.isLeftSidebarVisible = true
                                documentSidebarTab = .find
                            }
                        }
                    )
                }
                .shadow(color: .black.opacity(appColorScheme == .dark ? 0.42 : 0.14), radius: 22, x: -4, y: 0)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .zIndex(5)
            }
        }
        .sheet(isPresented: $store.isStyleGalleryPresented) {
            StyleGalleryModal(
                selectedThemeId: document.style.themeId,
                onSelect: { preset in
                    store.updateDocumentStyle(docId: document.id) { $0 = preset.style }
                    store.isStyleGalleryPresented = false
                },
                onClose: {
                    store.isStyleGalleryPresented = false
                }
            )
        }
        .onAppear {
            decodeCustomBackdropIfNeeded()
            installBlockSelectionKeyMonitor()
        }
        .onChange(of: document.style.customBackdropBase64) { _, _ in
            decodeCustomBackdropIfNeeded()
        }
        .onDisappear { removeBlockSelectionKeyMonitor() }
    }

    private func decodeCustomBackdropIfNeeded() {
        guard let b64 = document.style.customBackdropBase64, !b64.isEmpty else {
            cachedCustomBackdropImage = nil
            return
        }
        let cacheId = "mac-doc-backdrop-\(document.id)-\(b64.count)-\(b64.prefix(16))"
        if let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 1800) {
            cachedCustomBackdropImage = NSImage(cgImage: cached, size: NSSize(width: cached.width, height: cached.height))
            return
        }
        Task {
            let cg = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: b64, maxPixel: 1800)
            await MainActor.run {
                guard document.style.customBackdropBase64 == b64 else { return }
                cachedCustomBackdropImage = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            }
        }
    }

    // MARK: - Block Selection Keyboard Handler (Spec 04 & Spec 02)

    private func installBlockSelectionKeyMonitor() {
        removeBlockSelectionKeyMonitor()
        blockKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !isSlashMenuOpen, !store.isQuickOpenPresented, store.activeTaskEditor == nil,
                  store.pinPromptRequest == nil, !store.isLoginSheetPresented else {
                return event
            }
            if isTitleFocused && event.keyCode == 125 && event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                if let first = visibleBlocks.first {
                    isTitleFocused = false
                    if first.isEditableTextBlock {
                        store.enterInlineEditing(blockId: first.id, utf16Offset: 0)
                    } else {
                        store.selectSingleBlock(first.id)
                    }
                    return nil
                }
            }

            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let isEditingText = NSApp.keyWindow?.firstResponder is NSText

            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "a", !isEditingText {
                HapticsManager.shared.tap()
                store.selectAllBlocks(in: document.id)
                return nil
            }

            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v", !isEditingText {
                if let img = RoweNSTextView.extractImageFromPasteboard(NSPasteboard.general),
                   let b64 = Self.encodeImageToBase64(img) {
                    HapticsManager.shared.tap()
                    _ = store.insertImageBlock(
                        in: document.id,
                        after: store.activeBlockId ?? visibleBlocks.last?.id,
                        imageBase64: b64
                    )
                    return nil
                }
            }

            guard !store.selectedBlockIds.isEmpty, !isEditingText else {
                return event
            }

            let activeId = store.activeBlockId ?? store.selectedBlockIds.first

            if mods == [.command, .option] {
                if event.keyCode == 126 {
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: -1)
                    }
                    return nil
                } else if event.keyCode == 125 {
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: 1)
                    }
                    return nil
                }
            }

            if mods == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
                switch ch {
                case "a":
                    HapticsManager.shared.tap()
                    store.selectAllBlocks(in: document.id)
                    return nil
                case "d":
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.duplicateBlocks(in: document.id, blockIds: store.selectedBlockIds)
                    }
                    return nil
                case "c":
                    copySelectedBlocksToPasteboard()
                    HapticsManager.shared.tap()
                    return nil
                case "x":
                    copySelectedBlocksToPasteboard()
                    HapticsManager.shared.destructive()
                    withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.deleteBlocks(in: document.id, blockIds: store.selectedBlockIds)
                    }
                    return nil
                default:
                    return event
                }
            }

            switch event.keyCode {
            case 126: // Up Arrow
                if let activeId {
                    HapticsManager.shared.tap()
                    store.focusAdjacentBlock(in: document.id, from: activeId, direction: -1, desiredX: 0, extendSelection: mods == .shift)
                }
                return nil
            case 125: // Down Arrow
                if let activeId {
                    HapticsManager.shared.tap()
                    store.focusAdjacentBlock(in: document.id, from: activeId, direction: 1, desiredX: 0, extendSelection: mods == .shift)
                }
                return nil
            case 36, 76: // Return -> enter inline editing on active text block
                if let activeId, let blk = visibleBlocks.first(where: { $0.id == activeId }), blk.isEditableTextBlock {
                    store.enterInlineEditing(blockId: activeId, utf16Offset: blk.content.utf16.count)
                    return nil
                }
                return event
            case 51, 117: // Backspace / Forward Delete -> delete all selected blocks
                HapticsManager.shared.destructive()
                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                    store.deleteBlocks(in: document.id, blockIds: store.selectedBlockIds)
                }
                return nil
            case 48: // Tab / Shift+Tab -> indent/outdent all selected blocks
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                    store.indentBlocks(in: document.id, blockIds: store.selectedBlockIds, delta: mods == .shift ? -1 : 1)
                }
                return nil
            case 53: // Escape -> clear blockSelection
                HapticsManager.shared.tap()
                store.clearBlockSelection()
                return nil
            default:
                return event
            }
        }
    }

    private func removeBlockSelectionKeyMonitor() {
        if let m = blockKeyMonitor {
            NSEvent.removeMonitor(m)
            blockKeyMonitor = nil
        }
    }

    private func blockBarAction(_ label: String, icon: String, isDestructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            HapticsManager.shared.tap()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isDestructive ? Color.red : Color.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowePressScaleButtonStyle())
    }

    private func copySelectedBlocksToPasteboard() {
        let text = visibleBlocks
            .filter { store.selectedBlockIds.contains($0.id) }
            .map(\.content)
            .joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Anchors the slash menu directly under the active caret (using AppKit window rect when available).
    private func slashMenuOrigin(in editorGeo: GeometryProxy) -> CGPoint {
        let canvasSize = editorGeo.size
        let menuWidth: CGFloat = 280
        let menuMaxHeight: CGFloat = 290
        let padding: CGFloat = 16

        if let winRect = slashCaretWindowRect, let win = NSApp.keyWindow, let contentView = win.contentView {
            // Convert AppKit bottom-left window rect into top-left window coordinates
            let flippedY = contentView.bounds.height - winRect.maxY
            let globalFrame = editorGeo.frame(in: .global)
            let localX = winRect.minX - globalFrame.minX
            let localY = flippedY - globalFrame.minY + winRect.height + 6

            let clampedX = min(max(padding, localX), max(padding, canvasSize.width - menuWidth - padding))
            let clampedY: CGFloat = (localY + menuMaxHeight <= canvasSize.height - padding)
                ? max(56, localY)
                : max(56, localY - winRect.height - menuMaxHeight - 10)
            return CGPoint(x: clampedX, y: clampedY)
        }

        return CGPoint(
            x: max(padding, (canvasSize.width - menuWidth) / 2),
            y: max(72, (canvasSize.height - menuMaxHeight) / 3)
        )
    }

    private var floatingEditorHeader: some View {
        HStack(spacing: 10) {
            GlassCircleButton(systemImage: "chevron.left", helpText: "Go Back (⌘←)", size: 32, iconSize: 13.5) {
                store.goBack()
            }
            .opacity(store.canGoBack ? 1.0 : 0.45)

            GlassCircleButton(systemImage: "plus", helpText: "Insert Block (/)", size: 32, iconSize: 13.5) {
                slashTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                slashCaretWindowRect = nil
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    isSlashMenuOpen.toggle()
                }
            }

            Spacer()

            lockToggleButton

            Button {
                HapticsManager.shared.tap()
                isSharePopoverOpen.toggle()
            } label: {
                HStack(spacing: 5)
                {
                    Image(systemName: "lock")
                        .font(.system(size: 12, weight: .medium))
                    Text("Share")
                        .font(.system(size: 13, weight: .medium))
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .contentShape(Capsule())
            }
            .buttonStyle(RowePressScaleButtonStyle())
            .roweGlassCapsule(interactive: true)
            .popover(isPresented: $isSharePopoverOpen, arrowEdge: .bottom) {
                SharePopoverView(store: store, document: document)
            }

            HStack(spacing: 3) {
                inspectorToggleButton(icon: "textformat", tab: .format)
                inspectorToggleButton(icon: "paintbrush", tab: .style)
                inspectorToggleButton(icon: "info.circle", tab: .info)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .roweGlassCapsule(interactive: true)
        }
    }

    private func inspectorToggleButton(icon: String, tab: InspectorTab) -> some View {
        let isActive = store.isRightInspectorVisible && inspectorTab == tab
        return Button {
            HapticsManager.shared.tap()
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                if store.isRightInspectorVisible && inspectorTab == tab {
                    store.isRightInspectorVisible = false
                } else {
                    inspectorTab = tab
                    store.isRightInspectorVisible = true
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .frame(width: 30, height: 26)
                .background(Capsule().fill(isActive ? Color.primary.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(RowePressScaleButtonStyle())
    }

    private var lockToggleButton: some View {
        let isLocked = document.isLocked
        let isUnlockedInRam = store.isDocumentUnlocked(document.id)
        let iconName: String = isLocked ? (isUnlockedInRam ? "lock.open.fill" : "lock.fill") : "lock.open"
        let helpLabel: String = isLocked
            ? (isUnlockedInRam ? "Re-lock Note" : "Unlock Note with PIN")
            : "Lock Note with PIN"
        let tint: Color = isLocked ? (isUnlockedInRam ? .green : .orange) : .primary

        return Button {
            HapticsManager.shared.tap()
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                store.requestToggleLock(for: document.id)
            }
        } label: {
            Image(systemName: iconName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .frame(width: 32, height: 32)
        .roweGlass(in: Circle(), interactive: true)
        .help(helpLabel)
    }

    private func lockedDocumentCover(maxPageWidth: CGFloat) -> some View {
        let pageWidth = maxPageWidth
        return VStack {
            Spacer(minLength: 40)
            RoweIsometricEmptyStateView(
                kind: .vaultLock,
                title: document.displayTitle,
                subtitleHeadline: "Locked with zero-knowledge PIN.",
                message: "End-to-end encrypted on your device. Enter your PIN to unlock.",
                actionTitle: "Enter PIN to Unlock",
                isPaused: reduceMotion
            ) {
                store.pinPromptRequest = .unlockDocument(docId: document.id)
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 48)
            .frame(width: pageWidth)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(pageBackgroundColor)
                    .shadow(color: .black.opacity(0.10), radius: 18, y: 6)
            )
            Spacer(minLength: 80)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct PageSegment {
        let leadingBreakId: String?
        let blocks: [Block]
    }

    private func splitIntoPageSegments(_ blocks: [Block]) -> [PageSegment] {
        var segments: [PageSegment] = []
        var currentBreakId: String? = nil
        var currentBlocks: [Block] = []
        for block in blocks {
            if block.kind == .line && block.separatorStyle == .pageBreak {
                segments.append(PageSegment(leadingBreakId: currentBreakId, blocks: currentBlocks))
                currentBreakId = block.id
                currentBlocks = []
            } else {
                currentBlocks.append(block)
            }
        }
        segments.append(PageSegment(leadingBreakId: currentBreakId, blocks: currentBlocks))
        return segments
    }

    @ViewBuilder
    private var documentBackdrop: some View {
        if let img = cachedCustomBackdropImage {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if let cover = document.style.coverImageName {
            CraftCoverArtwork(artworkName: cover)
        } else {
            switch document.style.backdropKind {
            case .none:
                ZStack {
                    pageBackgroundColor
                    RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageTextColor)
                }
            case .solid:
                Color(hex: document.style.backdropColorsHex.first ?? "#F5F5F7")
            case .gradient, .sketch:
                LinearGradient(
                    colors: document.style.backdropColorsHex.isEmpty
                        ? [Color(hex: "#FAF6EA"), Color(hex: "#ECE6D4")]
                        : document.style.backdropColorsHex.map(Color.init(hex:)),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    /// O(N) single-pass numbered list counter across all indent levels.
    private func computeAllListIndices(in blocks: [Block]) -> [String: Int] {
        var result: [String: Int] = [:]
        result.reserveCapacity(blocks.count)
        var countersByIndent: [Int: Int] = [:]
        for block in blocks {
            if block.listStyle == .numbered {
                let indent = block.indentLevel
                countersByIndent = countersByIndent.filter { $0.key <= indent }
                let next = block.userDefinedListNumber ?? ((countersByIndent[indent] ?? 0) + 1)
                countersByIndent[indent] = next
                result[block.id] = next
            } else {
                countersByIndent = countersByIndent.filter { $0.key < block.indentLevel }
            }
        }
        return result
    }

    private func applySlashAction(_ action: SlashAction) {
        let targetId = slashTargetBlockId ?? store.activeBlockId ?? visibleBlocks.last?.id
        let targetIds: Set<String> = store.selectedBlockIds.isEmpty
            ? (targetId.map { [$0] } ?? [])
            : store.selectedBlockIds

        if let targetId {
            store.updateBlock(in: document.id, blockId: targetId) { blk in
                if blk.content == "/" {
                    blk.content = ""
                } else if blk.content.hasSuffix(" /") {
                    blk.content = String(blk.content.dropLast(2))
                } else if blk.content.hasSuffix("/") {
                    blk.content = String(blk.content.dropLast(1))
                }
            }
        }

        func mutateTargets(_ fn: (inout Block) -> Void) {
            guard !targetIds.isEmpty else { return }
            store.mutateBlocks(in: document.id) { blocks in
                for i in blocks.indices where targetIds.contains(blocks[i].id) {
                    fn(&blocks[i])
                }
            }
        }

        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
            switch action {
            case .setList(let style):
                mutateTargets { blk in
                    blk.listStyle = style
                    if style == .todo && blk.task == nil { blk.task = TaskMetadata() }
                }
            case .setTextStyle(let style):
                mutateTargets { $0.textStyle = style }
            case .setDecoration(let dec):
                mutateTargets { $0.decoration = dec }
            case .setColor(let color):
                store.applyColorToSelectionOrBlocks(in: document.id, color: color)
            case .indent(let delta):
                store.indentBlocks(in: document.id, blockIds: targetIds, delta: delta)
            case .setAlignment(let align):
                mutateTargets { $0.alignment = align }
            case .setFont(let family):
                mutateTargets { $0.fontOverride = family }
            case .insertDate(let text):
                guard let targetId else { return }
                store.updateBlock(in: document.id, blockId: targetId) { $0.content += ($0.content.isEmpty ? "" : " ") + text }
            case .setReminder(let offset):
                mutateTargets { blk in
                    blk.listStyle = .todo
                    var meta = blk.task ?? TaskMetadata()
                    meta.reminderDate = Date().addingTimeInterval(offset)
                    meta.scheduleDate = meta.scheduleDate ?? Calendar.current.startOfDay(for: Date())
                    blk.task = meta
                }
            case .insertTable(let rows, let cols):
                let tableBlock = Block(documentId: document.id, kind: .table, content: "", tableData: TableData(rows: rows, columns: cols))
                _ = store.insertStructuredBlock(in: document.id, after: targetId, block: tableBlock, focusTrailingBody: false)
            case .insertCodeBlock:
                let codeBlock = Block(documentId: document.id, kind: .code, content: "", codeLanguage: "auto")
                _ = store.insertStructuredBlock(in: document.id, after: targetId, block: codeBlock, focusTrailingBody: false)
            case .insertImage:
                pickAndInsertImage(after: targetId)
            case .insertVoice:
                voiceTargetBlockId = targetId
                isVoiceRecorderOpen = true
            case .insertSeparator(let style):
                store.insertOrUpdateSeparator(in: document.id, after: targetId, style: style)
            case .insertCollection(let mode):
                let nameCol = CollectionColumn(title: "Title", type: .text, width: 170)
                let statusCol = CollectionColumn(title: "Status", type: .singleSelect, width: 120)
                let col = CollectionData(
                    title: "New Collection",
                    viewMode: mode,
                    columns: [nameCol, statusCol],
                    rows: [CollectionRow(values: [nameCol.id: "First Item", statusCol.id: "Active"])]
                )
                let block = Block(documentId: document.id, kind: .objectList, content: col.title, collectionData: col)
                _ = store.insertStructuredBlock(in: document.id, after: targetId, block: block, focusTrailingBody: false)
            case .insertURL:
                let urlBlock = Block(documentId: document.id, kind: .url, content: "", urlString: "")
                _ = store.insertStructuredBlock(in: document.id, after: targetId, block: urlBlock, focusTrailingBody: false)
            case .openStyleGallery:
                store.isStyleGalleryPresented = true
            case .clearFormat:
                mutateTargets { blk in
                    blk.textStyle = .body
                    blk.listStyle = .none
                    blk.decoration = .none
                    blk.color = .primary
                    blk.fontOverride = nil
                    blk.isBold = false
                    blk.isItalic = false
                    blk.isStrikethrough = false
                    blk.isInlineCode = false
                    blk.runs = []
                }
            case .duplicateBlock:
                store.duplicateBlocks(in: document.id, blockIds: targetIds)
            case .deleteBlock:
                HapticsManager.shared.destructive()
                store.deleteBlocks(in: document.id, blockIds: targetIds)
            }
        }
    }

    static func encodeImageToBase64(_ nsImg: NSImage) -> String? {
        let maxDim: CGFloat = 1280
        let orig = nsImg.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDim / max(orig.width, orig.height))
        let targetW = max(1, Int(round(orig.width * scale)))
        let targetH = max(1, Int(round(orig.height * scale)))

        // Render into an explicit 1x pixel bitmap so Retina displays never produce 2x oversized JPEGs.
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        bitmap.size = NSSize(width: targetW, height: targetH)
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: bitmap) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            nsImg.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH), from: .zero, operation: .copy, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.75]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }

    private func pickAndInsertImage(after targetId: String?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Insert Image"
        guard panel.runModal() == .OK, let url = panel.url,
              let nsImg = NSImage(contentsOf: url),
              let b64 = Self.encodeImageToBase64(nsImg) else { return }
        _ = store.insertImageBlock(in: document.id, after: targetId, imageBase64: b64)
    }

    private struct MacScrollControllerBridge: NSViewRepresentable {
        let documentId: String
        let hasExplicitScrollTarget: Bool
        let frameStore: BlockFrameStore

        func makeCoordinator() -> Coordinator {
            Coordinator(frameStore: frameStore)
        }

        func makeNSView(context: Context) -> NSView {
            let v = NSView(frame: .zero)
            v.isHidden = true
            return v
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            context.coordinator.attachIfNeeded(to: nsView, documentId: documentId, hasExplicitScrollTarget: hasExplicitScrollTarget)
        }

        @MainActor
        final class Coordinator: NSObject {
            let frameStore: BlockFrameStore
            private weak var scrollView: NSScrollView?
            nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
            private var lastRestoredDocId: String?

            init(frameStore: BlockFrameStore) {
                self.frameStore = frameStore
            }

            deinit {
                if let obs = boundsObserver {
                    NotificationCenter.default.removeObserver(obs)
                }
            }

            func attachIfNeeded(to view: NSView, documentId: String, hasExplicitScrollTarget: Bool) {
                if scrollView == nil {
                    var cur: NSView? = view.superview
                    while let v = cur {
                        if let sv = v as? NSScrollView {
                            scrollView = sv
                            sv.contentView.postsBoundsChangedNotifications = true
                            boundsObserver = NotificationCenter.default.addObserver(
                                forName: NSView.boundsDidChangeNotification,
                                object: sv.contentView,
                                queue: .main
                            ) { [weak self, weak sv] _ in
                                Task { @MainActor in
                                    guard let self, let sv, !self.frameStore.isRestoringScroll else { return }
                                    let y = max(0, Double(sv.contentView.bounds.origin.y + sv.contentInsets.top))
                                    self.frameStore.currentScrollY = y
                                    DocumentScrollPositionStore.shared.save(offset: y, for: self.frameStore.activeDocumentId)
                                }
                            }
                            break
                        }
                        cur = v.superview
                    }
                }

                guard lastRestoredDocId != documentId else { return }
                lastRestoredDocId = documentId
                frameStore.activeDocumentId = documentId

                guard !hasExplicitScrollTarget, let sv = scrollView else {
                    frameStore.isRestoringScroll = false
                    return
                }
                let savedY = DocumentScrollPositionStore.shared.offset(for: documentId)
                frameStore.currentScrollY = savedY
                guard savedY > 1 else {
                    frameStore.isRestoringScroll = false
                    return
                }
                frameStore.isRestoringScroll = true
                DispatchQueue.main.async { [weak self, weak sv] in
                    guard let self, let sv, self.frameStore.activeDocumentId == documentId else { return }
                    let targetY = CGFloat(savedY) - sv.contentInsets.top
                    sv.contentView.scroll(to: NSPoint(x: 0, y: max(0, targetY)))
                    sv.reflectScrolledClipView(sv.contentView)
                    self.frameStore.isRestoringScroll = false
                }
            }
        }
    }

    @ViewBuilder
    private var editorBottomFloatingBar: some View {
        HStack {
            Spacer()
            if !store.selectedBlockIds.isEmpty {
                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color(hex: store.settings.accentColor.hex))
                        Text("\(store.selectedBlockIds.count) Selected")
                            .font(.system(size: 13.5, weight: .semibold))
                    }

                    Divider().frame(height: 24).opacity(0.3)

                    blockBarAction("Up", icon: "arrow.up") {
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: -1)
                        }
                    }
                    blockBarAction("Down", icon: "arrow.down") {
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: 1)
                        }
                    }
                    blockBarAction("Outdent", icon: "decrease.indent") {
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.indentBlocks(in: document.id, blockIds: store.selectedBlockIds, delta: -1)
                        }
                    }
                    blockBarAction("Indent", icon: "increase.indent") {
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.indentBlocks(in: document.id, blockIds: store.selectedBlockIds, delta: 1)
                        }
                    }

                    Divider().frame(height: 24).opacity(0.3)

                    blockBarAction("Copy", icon: "doc.on.doc") {
                        copySelectedBlocksToPasteboard()
                    }
                    blockBarAction("Duplicate", icon: "plus.square.on.square") {
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.duplicateBlocks(in: document.id, blockIds: store.selectedBlockIds)
                        }
                    }
                    blockBarAction("Delete", icon: "trash", isDestructive: true) {
                        HapticsManager.shared.destructive()
                        withAnimation(CraftTheme.microSpring(reduceMotion: reduceMotion)) {
                            store.deleteBlocks(in: document.id, blockIds: store.selectedBlockIds)
                        }
                    }

                    Divider().frame(height: 24).opacity(0.3)

                    GlassCircleButton(systemImage: "xmark", helpText: "Clear Selection (Esc)", size: 28, iconSize: 11) {
                        store.clearBlockSelection()
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .roweGlassCapsule(interactive: true)
                .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
                .transition(.roweUnblur)
            } else if isVoiceRecorderOpen {
                RoweCompactVoiceRecorderView(
                    onSave: { clip in
                        HapticsManager.shared.tap()
                        _ = store.insertVoiceBlock(
                            in: document.id,
                            after: voiceTargetBlockId ?? store.activeBlockId ?? visibleBlocks.last?.id,
                            audioBase64: clip.base64,
                            durationSeconds: clip.durationSeconds,
                            waveformSamples: clip.waveformSamples
                        )
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            isVoiceRecorderOpen = false
                        }
                    },
                    onCancel: {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            isVoiceRecorderOpen = false
                        }
                    }
                )
                .transition(.roweUnblur)
            } else {
                HStack(spacing: 4) {
                    Button {
                        HapticsManager.shared.tap()
                        slashTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                        slashCaretWindowRect = nil
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            isSlashMenuOpen.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 15.5, weight: .medium))
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Open Command Menu (/)")

                    Divider().frame(height: 16).opacity(0.28).padding(.horizontal, 2)

                    Button {
                        HapticsManager.shared.tap()
                        pickAndInsertImage(after: store.activeBlockId ?? visibleBlocks.last?.id)
                    } label: {
                        Image(systemName: "photo")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Insert Image")

                    Button {
                        HapticsManager.shared.tap()
                        voiceTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            isVoiceRecorderOpen = true
                        }
                    } label: {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Record Voice Note")

                    Divider().frame(height: 16).opacity(0.28).padding(.horizontal, 2)

                    Button {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.isRightInspectorVisible.toggle()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Toggle Inspector")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .roweGlassCapsule(interactive: true)
            }
            Spacer()
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.selectedBlockIds.isEmpty)
    }
}

/// Native AppKit virtualized document viewport for macOS.
/// Eliminates SwiftUI `LazyVStack` layout thrash by precomputing O(1)/O(log N) prefix-sum block Y-offsets,
/// recycling native `NSView` renderers for inactive blocks, and mounting SwiftUI `BlockRowView` only for
/// interactive/active blocks.

struct MacVirtualizedDocumentCanvas: NSViewRepresentable {
    let store: WorkspaceStore
    let document: RoweDocument
    let blocks: [Block]
    let listNumbers: [String: Int]
    let maxPageWidth: CGFloat
    let paperColorScheme: ColorScheme
    let pageBackgroundColor: Color
    let pageTextColor: Color
    let activeBlockId: String?
    let selectedBlockIds: Set<String>
    let targetedCaretRequest: BlockCaretRequest?
    let evaluatedTables: [String: [[EvaluatedTableCell]]]
    let completedTaskStyle: CompletedTaskStyle
    let largeDocumentImages: Bool
    let prefersDarkCheckmark: Bool
    let reduceMotion: Bool
    @Binding var scrollTargetBlockId: String?
    var onOpenSlashMenu: (_ blockId: String, _ caretWindowRect: CGRect?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.contentView.postsBoundsChangedNotifications = true

        let docView = MacVirtualizedContentView()
        sv.documentView = docView
        context.coordinator.attach(scrollView: sv, contentView: docView)
        context.coordinator.update(parent: self)
        return sv
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.update(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: MacVirtualizedDocumentCanvas
        private weak var scrollView: NSScrollView?
        private weak var contentView: MacVirtualizedContentView?
        nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
        private var lastRestoredDocId: String = ""
        private var isRestoringScroll = false

        // Layout model
        private var yOffsets: [CGFloat] = []
        private var heights: [CGFloat] = []
        private var totalHeight: CGFloat = 800
        private var lastLayoutSignature: Int = 0

        // Active recycled subviews keyed by block.id
        private var mountedViews: [String: NSView] = [:]
        private var titleField: NSTextField?

        // Pools for native NSView recycling
        private var textPool: [RoweStaticTextNSView] = []
        private var imagePool: [MacNativeImageNSView] = []
        private var tablePool: [RowePassThroughHorizontalNSScrollView] = []
        private var codePool: [MacNativeCodeNSView] = []
        private var linePool: [MacNativeSeparatorNSView] = []
        private var cardPool: [MacNativeCardNSView] = []

        init(parent: MacVirtualizedDocumentCanvas) {
            self.parent = parent
        }

        deinit {
            if let obs = boundsObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        func attach(scrollView: NSScrollView, contentView: MacVirtualizedContentView) {
            self.scrollView = scrollView
            self.contentView = contentView
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.layoutVisibleRows()
                    if !self.isRestoringScroll, let sv = self.scrollView {
                        let y = max(0, Double(sv.contentView.bounds.origin.y + sv.contentInsets.top))
                        DocumentScrollPositionStore.shared.save(offset: y, for: self.parent.document.id)
                    }
                }
            }
        }

        func update(parent: MacVirtualizedDocumentCanvas) {
            self.parent = parent
            guard let sv = scrollView, let cv = contentView else { return }

            let viewportW = max(320, sv.contentView.bounds.width > 0 ? sv.contentView.bounds.width : 1120)
            let pageW = min(parent.maxPageWidth, viewportW - 56)
            let textW = max(120, pageW - 88 - 28)

            var hasher = Hasher()
            hasher.combine(parent.document.id)
            hasher.combine(parent.blocks.count)
            hasher.combine(Int(round(viewportW)))
            hasher.combine(parent.largeDocumentImages)
            hasher.combine(parent.activeBlockId)
            hasher.combine(parent.selectedBlockIds.count)
            hasher.combine(parent.targetedCaretRequest?.id)
            for b in parent.blocks {
                hasher.combine(b.id)
                hasher.combine(b.updatedAt.timeIntervalSince1970)
                hasher.combine(b.content.count)
            }
            let sig = hasher.finalize()

            if sig != lastLayoutSignature {
                lastLayoutSignature = sig
                recomputeLayout(viewportW: viewportW, pageW: pageW, textW: textW)
                cv.frame = NSRect(x: 0, y: 0, width: viewportW, height: totalHeight)
            }

            if lastRestoredDocId != parent.document.id {
                lastRestoredDocId = parent.document.id
                let savedY = DocumentScrollPositionStore.shared.offset(for: parent.document.id)
                if savedY > 1 {
                    isRestoringScroll = true
                    DispatchQueue.main.async { [weak self, weak sv] in
                        guard let self, let sv else { return }
                        sv.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(savedY)))
                        sv.reflectScrolledClipView(sv.contentView)
                        self.isRestoringScroll = false
                        self.layoutVisibleRows()
                    }
                }
            }

            if let targetId = parent.scrollTargetBlockId,
               let idx = parent.blocks.firstIndex(where: { $0.id == targetId }) {
                let targetY = max(0, yOffsets[idx] - 120)
                sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                sv.reflectScrolledClipView(sv.contentView)
                parent.store.enterInlineEditing(blockId: targetId, utf16Offset: 0)
                DispatchQueue.main.async {
                    parent.scrollTargetBlockId = nil
                }
            }

            layoutVisibleRows()
        }

        private func recomputeLayout(viewportW: CGFloat, pageW: CGFloat, textW: CGFloat) {
            let blocks = parent.blocks
            yOffsets.removeAll(keepingCapacity: true)
            heights.removeAll(keepingCapacity: true)
            yOffsets.reserveCapacity(blocks.count)
            heights.reserveCapacity(blocks.count)

            var y: CGFloat = 110 // top padding + title space
            for b in blocks {
                yOffsets.append(y)
                let h = estimateBlockHeight(b, textW: textW)
                heights.append(h)
                y += h + 2
            }
            totalHeight = max(800, y + 140)
        }

        private func estimateBlockHeight(_ block: Block, textW: CGFloat) -> CGFloat {
            switch block.kind {
            case .line:
                return 26
            case .image:
                guard let b64 = block.imageBase64, !b64.isEmpty else { return 64 }
                let maxH: CGFloat = parent.largeDocumentImages ? 820 : 320
                let maxW: CGFloat = parent.largeDocumentImages ? textW : min(textW, 440)
                if let sz = RoweImageDimensionProbe.probeBase64(b64) {
                    let aspect = max(1, sz.width) / max(1, sz.height)
                    let w = min(maxW, maxH * aspect)
                    let h = min(maxH, w / max(0.2, aspect))
                    return ceil(h + 30)
                }
                return 230
            case .table:
                let rows = block.tableData?.cells.count ?? 3
                return CGFloat(22 + rows * 30 + 16)
            case .code:
                let lines = max(2, block.content.split(separator: "\n", omittingEmptySubsequences: false).count)
                return CGFloat(lines * 18 + 52)
            case .audio:
                return 86
            case .objectList:
                let rows = block.collectionData?.rows.count ?? 3
                return CGFloat(100 + rows * 38)
            default:
                let charsPerLine = max(20, Int(textW / 8.2))
                let lines = max(1, (block.content.count + charsPerLine - 1) / charsPerLine)
                let lineH: CGFloat = block.textStyle == .title ? 30 : (block.textStyle == .heading ? 24 : 21)
                var h = CGFloat(lines) * lineH + 6
                if block.content.contains("$") { h += 52 }
                return h
            }
        }

        private func layoutVisibleRows() {
            guard let sv = scrollView, let cv = contentView else { return }
            let visibleRect = sv.contentView.bounds
            let minY = visibleRect.minY - 160
            let maxY = visibleRect.maxY + 160

            let viewportW = max(320, visibleRect.width > 0 ? visibleRect.width : 1120)
            let pageW = min(parent.maxPageWidth, viewportW - 56)
            let originX = max(16, (viewportW - pageW) * 0.5 + 44)
            let rowW = max(120, pageW - 88)

            // Binary search for first visible block
            let count = parent.blocks.count
            var lo = 0, hi = count
            while lo < hi {
                let mid = (lo + hi) / 2
                if yOffsets[mid] + heights[mid] < minY {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            let firstIdx = max(0, lo)
            var lastIdx = firstIdx
            while lastIdx < count && yOffsets[lastIdx] <= maxY {
                lastIdx += 1
            }

            // Native NSTextField title at top (zero NSHostingView)
            if minY < 120 {
                if titleField == nil {
                    let tf = NSTextField(string: parent.document.title)
                    tf.isBordered = false
                    tf.drawsBackground = false
                    tf.focusRingType = .none
                    tf.font = CraftTheme.nsFont(for: .title, family: parent.document.style.fontFamily, isBold: true)
                    tf.textColor = NSColor(parent.pageTextColor)
                    cv.addSubview(tf)
                    titleField = tf
                }
                if titleField?.stringValue != parent.document.title && titleField?.currentEditor() == nil {
                    titleField?.stringValue = parent.document.title
                }
                titleField?.frame = NSRect(x: originX + 27, y: 56, width: rowW - 27, height: 42)
                titleField?.isHidden = false
            } else {
                titleField?.isHidden = true
            }

            var neededIds = Set<String>()
            for idx in firstIdx..<lastIdx {
                neededIds.insert(parent.blocks[idx].id)
            }

            // Recycle offscreen views
            for (id, view) in mountedViews where !neededIds.contains(id) {
                view.removeFromSuperview()
                recycle(view)
                mountedViews.removeValue(forKey: id)
            }

            // Mount or update visible views
            for idx in firstIdx..<lastIdx {
                let block = parent.blocks[idx]
                let frame = NSRect(
                    x: originX + CGFloat(block.indentLevel) * 24,
                    y: yOffsets[idx],
                    width: max(80, rowW - CGFloat(block.indentLevel) * 24),
                    height: heights[idx]
                )
                let isInteractive = (parent.activeBlockId == block.id) ||
                    (parent.targetedCaretRequest?.blockId == block.id)

                if let existing = mountedViews[block.id] {
                    if isInteractive && !(existing is NSHostingView<AnyView>) {
                        existing.removeFromSuperview()
                        recycle(existing)
                        mountedViews.removeValue(forKey: block.id)
                    } else {
                        existing.frame = frame
                        continue
                    }
                }

                let view: NSView
                if isInteractive {
                    let row = BlockRowView(
                        store: parent.store,
                        documentId: parent.document.id,
                        documentStyle: parent.document.style,
                        block: block,
                        listNumberIndex: parent.listNumbers[block.id] ?? 1,
                        isBlockSelected: parent.selectedBlockIds.contains(block.id),
                        isBlockSelectionMode: !parent.selectedBlockIds.isEmpty,
                        isActiveBlock: parent.activeBlockId == block.id,
                        targetedCaretRequest: (parent.targetedCaretRequest?.blockId == block.id) ? parent.targetedCaretRequest : nil,
                        evaluatedTableCells: block.kind == .table ? parent.evaluatedTables[block.id] : nil,
                        completedTaskStyle: parent.completedTaskStyle,
                        largeDocumentImages: parent.largeDocumentImages,
                        prefersDarkCheckmark: parent.prefersDarkCheckmark,
                        reduceMotion: parent.reduceMotion,
                        onOpenSlashMenu: parent.onOpenSlashMenu
                    )
                    view = NSHostingView(rootView: AnyView(row))
                } else {
                    view = makeOrDequeueNativeView(for: block, width: frame.width)
                }
                view.frame = frame
                cv.addSubview(view)
                mountedViews[block.id] = view
            }
        }

        private func recycle(_ view: NSView) {
            if let tv = view as? RoweStaticTextNSView {
                textPool.append(tv)
            } else if let iv = view as? MacNativeImageNSView {
                imagePool.append(iv)
            } else if let sv = view as? RowePassThroughHorizontalNSScrollView {
                tablePool.append(sv)
            } else if let cv = view as? MacNativeCodeNSView {
                codePool.append(cv)
            } else if let lv = view as? MacNativeSeparatorNSView {
                linePool.append(lv)
            } else if let cardv = view as? MacNativeCardNSView {
                cardPool.append(cardv)
            }
        }

        private func makeOrDequeueNativeView(for block: Block, width: CGFloat) -> NSView {
            let inkNS = NSColor(parent.pageTextColor)
            switch block.kind {
            case .line:
                let v = linePool.popLast() ?? MacNativeSeparatorNSView()
                v.configure(inkColor: inkNS)
                return v
            case .image:
                let v = imagePool.popLast() ?? MacNativeImageNSView()
                v.configure(block: block, largeImages: parent.largeDocumentImages, inkColor: inkNS)
                return v
            case .table:
                let sv = tablePool.popLast() ?? {
                    let s = RowePassThroughHorizontalNSScrollView()
                    s.drawsBackground = false
                    s.hasHorizontalScroller = true
                    s.hasVerticalScroller = false
                    s.autohidesScrollers = true
                    s.usesPredominantAxisScrolling = true
                    s.documentView = RoweStaticTableNSView()
                    return s
                }()
                if let td = block.tableData, let tv = sv.documentView as? RoweStaticTableNSView {
                    let colCount = td.cells.first?.count ?? 1
                    let colW: CGFloat = colCount <= 2 ? 220 : (colCount == 3 ? 180 : 148)
                    let widths = Array(repeating: colW, count: colCount)
                    let docId = parent.document.id
                    let blockId = block.id
                    let store = parent.store
                    tv.onTapCell = { _, _ in
                        store.activeBlockId = blockId
                        _ = docId
                    }
                    tv.update(table: td, evaluated: parent.evaluatedTables[block.id], colWidths: widths, inkColor: inkNS)
                }
                return sv
            case .code:
                let v = codePool.popLast() ?? MacNativeCodeNSView()
                let docId = parent.document.id
                let blockId = block.id
                let store = parent.store
                v.onTap = {
                    store.activeBlockId = blockId
                    _ = docId
                }
                v.configure(code: block.content, inkColor: inkNS)
                return v
            case .objectList, .audio:
                let v = cardPool.popLast() ?? MacNativeCardNSView()
                let blockId = block.id
                let store = parent.store
                v.onTap = { store.activeBlockId = blockId }
                let title = block.kind == .audio ? (block.content.isEmpty ? "Voice Note" : block.content) : (block.collectionData?.title ?? "Collection")
                let subtitle = block.kind == .audio ? "Audio Recording" : "\(block.collectionData?.rows.count ?? 0) items"
                v.configure(title: title, subtitle: subtitle, inkColor: inkNS)
                return v
            default:
                let v = textPool.popLast() ?? RoweStaticTextNSView()
                let docId = parent.document.id
                let blockId = block.id
                let store = parent.store
                v.onTapCharacterIndex = { offset in
                    store.enterInlineEditing(blockId: blockId, utf16Offset: offset)
                    _ = docId
                }
                v.updateContent(
                    block: block,
                    fontFamily: block.fontOverride ?? parent.document.style.fontFamily,
                    textColor: inkNS,
                    isStruckCompletedTask: block.listStyle == .todo && (block.task?.state ?? .pending) != .pending && parent.completedTaskStyle == .strikethrough
                )
                return v
            }
        }
    }
}

final class MacVirtualizedContentView: NSView {
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }
}

private final class MacNativeCardNSView: NSView {
    private var title: String = ""
    private var subtitle: String = ""
    private var inkColor: NSColor = .labelColor
    var onTap: (() -> Void)?
    override var isFlipped: Bool { true }

    func configure(title: String, subtitle: String, inkColor: NSColor) {
        self.title = title
        self.subtitle = subtitle
        self.inkColor = inkColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.04).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 12, yRadius: 12).fill()
        let tAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: inkColor]
        (title as NSString).draw(at: NSPoint(x: 14, y: 12), withAttributes: tAttrs)
        let sAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: inkColor.withAlphaComponent(0.6)]
        (subtitle as NSString).draw(at: NSPoint(x: 14, y: 36), withAttributes: sAttrs)
    }

    override func mouseUp(with event: NSEvent) {
        onTap?()
    }
}

private final class MacNativeSeparatorNSView: NSView {
    private var inkColor: NSColor = .labelColor
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }
    func configure(inkColor: NSColor) {
        guard self.inkColor != inkColor else { return }
        self.inkColor = inkColor
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        inkColor.withAlphaComponent(0.24).setFill()
        NSRect(x: 0, y: bounds.midY - 0.75, width: bounds.width, height: 1.5).fill()
    }
}

private final class MacNativeCodeNSView: NSView {
    private var code: String = ""
    private var inkColor: NSColor = .labelColor
    var onTap: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(code: String, inkColor: NSColor) {
        guard self.code != code || self.inkColor != inkColor else { return }
        self.code = code
        self.inkColor = inkColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: inkColor
        ]
        (code as NSString).draw(with: bounds.insetBy(dx: 14, dy: 14), options: [.usesLineFragmentOrigin], attributes: attrs)
    }

    override func mouseUp(with event: NSEvent) {
        onTap?()
    }
}

private final class MacNativeImageNSView: NSView {
    private var currentCacheId: String = ""
    private var decodeTask: Task<Void, Never>?
    private let imgLayer = CALayer()
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(imgLayer)
        imgLayer.cornerRadius = 12
        imgLayer.masksToBounds = true
        imgLayer.contentsGravity = .resizeAspectFill
        imgLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imgLayer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(1, bounds.height - 24))
        CATransaction.commit()
    }

    func configure(block: Block, largeImages: Bool, inkColor: NSColor) {
        _ = inkColor
        guard let b64 = block.imageBase64, !b64.isEmpty else {
            imgLayer.contents = nil
            currentCacheId = ""
            return
        }
        let maxPixel = largeImages ? 1800 : 960
        let cid = "mac-doc-img-\(block.id)-\(maxPixel)-\(b64.count)-\(b64.prefix(16))"
        if cid == currentCacheId && imgLayer.contents != nil { return }
        currentCacheId = cid
        if let hit = PinDecodedImageCache.shared.cachedCGImage(id: cid, maxPixel: maxPixel) {
            imgLayer.contents = hit
            return
        }
        imgLayer.contents = nil
        decodeTask?.cancel()
        decodeTask = Task { @MainActor [weak self] in
            let decoded = await PinDecodedImageCache.shared.decodeIfNeeded(id: cid, base64: b64, maxPixel: maxPixel)
            guard !Task.isCancelled, let self, self.currentCacheId == cid else { return }
            self.imgLayer.contents = decoded
        }
    }
}
