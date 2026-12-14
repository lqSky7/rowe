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
                        ScrollViewReader { proxy in
                            ScrollView {
                                    let blocks = visibleBlocks
                                    let listNumbers = computeAllListIndices(in: blocks)
                                    let segments = splitIntoPageSegments(blocks)
                                    let hasCardSurface = document.style.backdropKind != .none || document.style.customBackdropBase64 != nil || segments.count > 1
                                    let selectedIds = store.selectedBlockIds
                                    let activeId = store.activeBlockId
                                    let caretReq = store.caretRequest
                                     let taskStyle = store.settings.completedTaskStyle
                                    let largeImages = store.settings.largeDocumentImages
                                    let prefersDarkCheck = store.settings.accentColor.prefersDarkForeground(isDark: paperColorScheme == .dark)

                                    ZStack(alignment: .topLeading) {
                                        VStack(spacing: 20) {
                                            ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                                                if let breakId = segment.leadingBreakId {
                                                    HStack {
                                                        Spacer()
                                                        Button {
                                                            HapticsManager.shared.tap()
                                                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                                                store.deleteBlock(in: document.id, blockId: breakId)
                                                            }
                                                        } label: {
                                                            HStack(spacing: 4) {
                                                                Image(systemName: "xmark")
                                                                    .font(.system(size: 9, weight: .bold))
                                                                Text("Remove Page Break")
                                                                    .font(.system(size: 10.5, weight: .medium))
                                                            }
                                                            .foregroundStyle(.secondary)
                                                            .padding(.horizontal, 10)
                                                            .padding(.vertical, 3.5)
                                                        }
                                                        .buttonStyle(RowePressScaleButtonStyle())
                                                        .roweGlassCapsule(interactive: true)
                                                        .opacity(0.65)
                                                        Spacer()
                                                    }
                                                    .padding(.vertical, -8)
                                                }

                                                VStack(alignment: .leading, spacing: 6) {
                                                    if segIdx == 0 {
                                                        TextField(
                                                            "Page Title",
                                                            text: Binding(
                                                                get: { document.title },
                                                                set: { store.updateDocumentTitle(docId: document.id, title: $0) }
                                                            ),
                                                            axis: .vertical
                                                        )
                                                        .textFieldStyle(.plain)
                                                        .focused($isTitleFocused)
                                                        .font(CraftTheme.font(for: .title, family: document.style.fontFamily, isBold: true))
                                                        .foregroundStyle(pageTextColor)
                                                        .padding(.leading, 27)
                                                        .padding(.bottom, 10)
                                                        .onSubmit {
                                                            if let first = blocks.first {
                                                                store.enterInlineEditing(blockId: first.id, utf16Offset: 0)
                                                            }
                                                        }
                                                        .onChange(of: isTitleFocused) { _, focused in
                                                            if focused && !store.selectedBlockIds.isEmpty {
                                                                store.clearBlockSelection()
                                                            }
                                                        }
                                                    }

                                                    LazyVStack(alignment: .leading, spacing: 1.5) {
                                                        ForEach(segment.blocks) { block in
                                                            BlockRowView(
                                                                store: store,
                                                                documentId: document.id,
                                                                documentStyle: document.style,
                                                                block: block,
                                                                listNumberIndex: listNumbers[block.id] ?? 1,
                                                                isBlockSelected: selectedIds.contains(block.id),
                                                                isBlockSelectionMode: !selectedIds.isEmpty,
                                                                isActiveBlock: activeId == block.id,
                                                                targetedCaretRequest: (caretReq?.blockId == block.id) ? caretReq : nil,
                                                                evaluatedTableCells: block.kind == .table ? store.evaluatedTables[block.id] : nil,
                                                                completedTaskStyle: taskStyle,
                                                                largeDocumentImages: largeImages,
                                                                prefersDarkCheckmark: prefersDarkCheck,
                                                                reduceMotion: reduceMotion,
                                                                onOpenSlashMenu: { blockId, caretWindowRect in
                                                                    slashTargetBlockId = blockId
                                                                    slashCaretWindowRect = caretWindowRect
                                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                                                        isSlashMenuOpen = true
                                                                    }
                                                                }
                                                            )
                                                            .equatable()
                                                            .id(block.id)
                                                        }
                                                    }

                                                    if segIdx == segments.count - 1 {
                                                        Color.clear
                                                            .frame(height: segments.count > 1 ? 80 : 180)
                                                            .contentShape(Rectangle())
                                                            .onTapGesture {
                                                                if !store.selectedBlockIds.isEmpty {
                                                                    store.clearBlockSelection()
                                                                    return
                                                                }
                                                                if let last = blocks.last, last.content.isEmpty && last.isEditableTextBlock {
                                                                    store.enterInlineEditing(blockId: last.id, utf16Offset: 0)
                                                                } else {
                                                                    _ = store.insertBlock(in: document.id, after: blocks.last?.id)
                                                                }
                                                            }
                                                    }
                                                }
                                                .padding(.horizontal, 44)
                                                .padding(.vertical, segIdx == 0 ? 36 : 28)
                                                .frame(maxWidth: maxPageWidth, alignment: .leading)
                                                .padding(.horizontal, 28)
                                                .background {
                                                    if hasCardSurface {
                                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                            .fill(pageBackgroundColor)
                                                            .overlay(
                                                                RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageTextColor)
                                                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                                            )
                                                            .overlay(
                                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                                            )
                                                            .onTapGesture {
                                                                if !store.selectedBlockIds.isEmpty { store.clearBlockSelection() }
                                                            }
                                                    }
                                                }
                                                .environment(\.colorScheme, paperColorScheme)
                                            }
                                        }
                                        .padding(.horizontal, 28)
                                        .padding(.top, 60)
                                        .padding(.bottom, 110)
                                        .frame(maxWidth: .infinity)
                                        .background(
                                            Color.clear
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    if !store.selectedBlockIds.isEmpty { store.clearBlockSelection() }
                                                }
                                        )

                                        if let marquee = blockMarqueeRect {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(Color(hex: store.settings.accentColor.hex).opacity(0.14))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(Color(hex: store.settings.accentColor.hex).opacity(0.65), lineWidth: 1.1)
                                                )
                                                .frame(width: marquee.width, height: marquee.height)
                                                .offset(x: marquee.minX, y: marquee.minY)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .coordinateSpace(name: "editorScrollContent")
                                    .simultaneousGesture(
                                        DragGesture(minimumDistance: 14, coordinateSpace: .named("editorScrollContent"))
                                            .onChanged { value in
                                                let startBlock = frameStore.frames.first(where: { $0.value.contains(value.startLocation) })?.key
                                                let currentBlock = frameStore.frames.first(where: { $0.value.contains(value.location) })?.key
                                                let crossedBlocks = (startBlock == nil) || (currentBlock != nil && currentBlock != startBlock)
                                                if blockMarqueeStart == nil && crossedBlocks {
                                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                                    blockMarqueeStart = value.startLocation
                                                }
                                                if blockMarqueeStart != nil {
                                                    blockMarqueeCurrent = value.location
                                                    if let marquee = blockMarqueeRect {
                                                        let hitIds = Set(frameStore.frames.compactMap { id, rect in
                                                            rect.intersects(marquee) ? id : nil
                                                        })
                                                        if !hitIds.isEmpty && store.selectedBlockIds != hitIds {
                                                            store.selectedBlockIds = hitIds
                                                            store.activeBlockId = blocks.first(where: { hitIds.contains($0.id) })?.id
                                                            store.editorSelectionMode = .blockSelection
                                                        }
                                                    }
                                                }
                                            }
                                            .onEnded { _ in
                                                blockMarqueeStart = nil
                                                blockMarqueeCurrent = nil
                                            }
                                    )
                                }
                                .background(
                                    MacScrollControllerBridge(
                                        documentId: document.id,
                                        hasExplicitScrollTarget: scrollTargetBlockId != nil,
                                        frameStore: frameStore
                                    )
                                )
                                .onChange(of: document.id) { oldId, _ in
                                    store.flushPendingTextEdit()
                                    DocumentScrollPositionStore.shared.save(offset: frameStore.currentScrollY, for: oldId, immediate: true)
                                }
                                .onDisappear {
                                    store.flushPendingTextEdit()
                                    DocumentScrollPositionStore.shared.save(offset: frameStore.currentScrollY, for: document.id, immediate: true)
                                }
                                .onChange(of: scrollTargetBlockId) { _, target in
                                    guard let target else { return }
                                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        proxy.scrollTo(target, anchor: .center)
                                    }
                                    store.enterInlineEditing(blockId: target, utf16Offset: 0)
                                    scrollTargetBlockId = nil
                                }
                                .onChange(of: store.caretRequest?.id) { _, _ in
                                    if let req = store.caretRequest, req.blockId == nil {
                                        isTitleFocused = true
                                    }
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
