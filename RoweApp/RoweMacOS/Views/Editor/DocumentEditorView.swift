import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

struct DocumentEditorView: View {
    /// The toolbar owns this row. The document scroll view and right inspector
    /// start below it, rather than floating (and intercepting clicks) over text.
    static let chromeHeight: CGFloat = 60

    @RoweMacReducedMotion private var macMotionReduced
    @Environment(\.roweIconPack) private var iconPack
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
    @State private var voiceRecordingTarget: VoiceCaptureDestination?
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
        macMotionReduced
    }

    private var displayStyle: DocumentStyle { document.style.resolved(forDarkAppearance: appColorScheme == .dark) }

    private var paperColorScheme: ColorScheme {
        guard let isLight = displayStyle.explicitPaperIsLight else { return appColorScheme }
        return isLight ? .light : .dark
    }

    private var pageBackgroundColor: Color {
        if let hex = displayStyle.documentColorHex {
            return Color(hex: hex)
        }
        return Color(nsColor: .textBackgroundColor)
    }

    private var pageTextColor: Color {
        if let hex = displayStyle.safeTextColorHex {
            return Color(hex: hex)
        }
        return .primary
    }

    var body: some View {
        let maxPageWidth = document.style.isWidePage ? CraftTheme.widePageWidth : CraftTheme.normalPageWidth
        ZStack(alignment: .top) {
            editorCanvas(maxPageWidth: maxPageWidth)

            floatingEditorHeader
                // Docked full-height sidebar owns the traffic lights; collapsed state
                // clears the floating sidebar-reopen button.
                .padding(.leading, store.isLeftSidebarVisible && !store.isFocusMode ? 18 : 62)
                .padding(.trailing, 18)
                .frame(height: Self.chromeHeight)
                .frame(maxWidth: .infinity)
                .roweStickyTopBarGlass()
                .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: store.isLeftSidebarVisible)
                .accessibilityElement(children: .contain)
                .zIndex(10)
        }
        .onExitCommand {
            if isSlashMenuOpen { isSlashMenuOpen = false; return }
            guard !(NSApp.keyWindow?.firstResponder is NSText), store.selectedBlockIds.isEmpty,
                  !isVoiceRecorderOpen, !isSharePopoverOpen, !store.isQuickOpenPresented, !store.isStyleGalleryPresented,
                  !store.isLoginSheetPresented, store.pinPromptRequest == nil,
                  store.activeTaskEditor == nil, store.activeHabitEditor == nil,
                  store.currentDestination == .document(document.id) else { return }
            store.goBack()
        }
    }

    @Environment(\.documentSidebarInset) private var documentSidebarInset

    private func editorCanvas(maxPageWidth: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            ZStack(alignment: .topLeading) {
                Group {
                    if document.isLocked && !store.isDocumentUnlocked(document.id) {
                        lockedDocumentCover(maxPageWidth: maxPageWidth)
                            .padding(.top, Self.chromeHeight)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        let rowStyle = displayStyle
                        let blocks = visibleBlocks
                        let listNumbers = computeAllListIndices(in: blocks)
                        let segments = EditorChunk.splitIntoPageSegments(blocks)
                        let multiplePages = segments.contains { $0.leadingBreakId != nil }
                        let hasCardSurface = document.style.backdropKind != .none || document.style.customBackdropBase64 != nil || multiplePages
                        let selectedIds = store.selectedBlockIds
                        let activeId = store.activeBlockId
                        let caretReq = store.caretRequest
                        let taskStyle = store.settings.completedTaskStyle
                        let largeImages = store.settings.largeDocumentImages
                        let prefersDarkCheck = store.settings.accentColor.prefersDarkForeground(isDark: paperColorScheme == .dark)

                        let segmentEstimatedHeights: [CGFloat] = segments.enumerated().map { segIdx, seg in
                            var h: CGFloat = segIdx == 0 ? 88 : (seg.startsPage ? 88 : 0)
                            if seg.endsPage { h += seg.startsPage && segIdx == 0 ? 36 : 28 }
                            let textW = max(180, maxPageWidth - 116)
                            for b in seg.blocks {
                                h += Self.estimateSegmentBlockHeight(b, textW: textW, largeImages: largeImages) + 1.5
                            }
                            if segIdx == segments.count - 1 {
                                h += multiplePages ? 80 : 180
                            }
                            return max(90, h)
                        }
                        let forceMountSegments: Set<Int> = {
                            var s = Set<Int>()
                            for (idx, seg) in segments.enumerated() {
                                if idx == 0 && isTitleFocused { s.insert(idx); continue }
                                if seg.blocks.contains(where: { blk in
                                    blk.id == activeId ||
                                    blk.id == caretReq?.blockId ||
                                    blk.id == scrollTargetBlockId
                                }) {
                                    s.insert(idx)
                                }
                            }
                            return s
                        }()
                        let segmentSignatures: [Int] = segments.enumerated().map { segIdx, seg in
                            var h = Hasher()
                            h.combine(document.id)
                            h.combine(segIdx)
                            h.combine(segIdx == segments.count - 1)
                            h.combine(multiplePages)
                            h.combine(seg.leadingBreakId)
                            h.combine(seg.startsPage)
                            h.combine(seg.endsPage)
                            h.combine(seg.blocks.count)
                            h.combine(segIdx == 0 ? document.title : "")
                            h.combine(document.style.isWidePage)
                            h.combine(document.style.fontFamily)
                            h.combine(document.style.backdropKind)
                            h.combine(document.style.coverImageName)
                            h.combine(document.style.customBackdropBase64 != nil)
                            h.combine(rowStyle.documentColorHex)
                            h.combine(rowStyle.textColorHex)
                            h.combine(rowStyle.separatorStyle)
                            h.combine(document.style.paperPattern)
                            h.combine(paperColorScheme == .dark)
                            h.combine(largeImages)
                            h.combine(taskStyle)
                            h.combine(prefersDarkCheck)
                            h.combine(hasCardSurface)
                            // Mounted AppKit hosts reuse their roots while this signature matches.
                            h.combine(iconPack)
                            h.combine(reduceMotion)
                            for b in seg.blocks {
                                h.combine(b.id)
                                h.combine(b.updatedAt.timeIntervalSince1970)
                                h.combine(b.content.utf8.count)
                                h.combine(b.kind)
                                h.combine(b.separatorStyle)
                                h.combine(b.textStyle)
                                h.combine(b.listStyle)
                                h.combine(b.indentLevel)
                                h.combine(listNumbers[b.id] ?? 1)
                                h.combine(b.id == activeId)
                                h.combine(selectedIds.contains(b.id))
                                h.combine(caretReq?.blockId == b.id ? caretReq?.id : nil)
                            }
                            return h.finalize()
                        }
                        let styleKey = "\(document.id)-\(document.style.isWidePage ? 1 : 0)-\(largeImages ? 1 : 0)"

                        MacLazyPageScrollView(
                            documentId: document.id,
                            styleKey: styleKey,
                            sidebarInset: documentSidebarInset,
                            reducedMotion: reduceMotion,
                            maxPageWidth: maxPageWidth,
                            segmentCount: segments.count,
                            pageStarts: segments.map(\.startsPage),
                            segmentSignatures: segmentSignatures,
                            estimatedHeights: segmentEstimatedHeights,
                            forceMountIndices: forceMountSegments,
                            hasExplicitScrollTarget: scrollTargetBlockId != nil,
                            scrollTargetBlockId: $scrollTargetBlockId,
                            segmentIndexForBlockId: { targetId in
                                segments.firstIndex(where: { $0.blocks.contains(where: { $0.id == targetId }) })
                            },
                            frameStore: frameStore,
                            onScrollTargetReached: { target in
                                store.enterInlineEditing(blockId: target, utf16Offset: 0)
                            },
                            onBackgroundTap: {
                                if !store.selectedBlockIds.isEmpty { store.clearBlockSelection() }
                            },
                            segmentView: { segIdx in
                                let segment = segments[segIdx]
                                let outline = UnevenRoundedRectangle(
                                    topLeadingRadius: segment.startsPage ? 16 : 0,
                                    bottomLeadingRadius: segment.endsPage ? 16 : 0,
                                    bottomTrailingRadius: segment.endsPage ? 16 : 0,
                                    topTrailingRadius: segment.startsPage ? 16 : 0)
                                return AnyView(
                                    VStack(spacing: 14) {
                                        if let breakId = segment.leadingBreakId {
                                            HStack(spacing: 12) {
                                                Rectangle()
                                                    .fill(Color.primary.opacity(0.08))
                                                    .frame(height: 1)
                                                Button {
                                                    HapticsManager.shared.tap()
                                                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                                                        store.deleteBlock(in: document.id, blockId: breakId)
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        RoweIcon("xmark", size: 9, weight: .bold)
                                                        Text("Remove Page Break")
                                                            .font(.system(size: 10.5, weight: .medium))
                                                    }
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 4)
                                                }
                                                .buttonStyle(RowePressScaleButtonStyle())
                                                .roweGlassCapsule(interactive: true)
                                                .opacity(0.75)
                                                Rectangle()
                                                    .fill(Color.primary.opacity(0.08))
                                                    .frame(height: 1)
                                            }
                                            .frame(maxWidth: maxPageWidth)
                                            .padding(.vertical, 14)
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

                                            VStack(alignment: .leading, spacing: 1.5) {
                                                ForEach(segment.blocks) { block in
                                                    let childDoc = block.isSubdocumentBlock ? block.subdocumentId.flatMap { store.document(for: $0) } : nil
                                                    let childSubCount = childDoc.map { store.subdocumentCount(for: $0.id) } ?? 0
                                                    BlockRowView(
                                                        store: store,
                                                        documentId: document.id,
                                                        documentStyle: rowStyle,
                                                        block: block,
                                                        listNumberIndex: listNumbers[block.id] ?? 1,
                                                        isBlockSelected: selectedIds.contains(block.id),
                                                        isBlockSelectionMode: !selectedIds.isEmpty,
                                                        isActiveBlock: activeId == block.id,
                                                        targetedCaretRequest: (caretReq?.blockId == block.id) ? caretReq : nil,
                                                        completedTaskStyle: taskStyle,
                                                        largeDocumentImages: largeImages,
                                                        prefersDarkCheckmark: prefersDarkCheck,
                                                        reduceMotion: reduceMotion,
                                                        childDocument: childDoc,
                                                        childSubdocCount: childSubCount,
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
                                                    .frame(height: multiplePages ? 80 : 180)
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
                                        .padding(.top, segIdx == 0 ? 36 : (segment.startsPage ? 28 : 0))
                                        .padding(.bottom, segment.endsPage ? (segIdx == 0 ? 36 : 28) : 1.5)
                                        .frame(maxWidth: maxPageWidth, alignment: .leading)
                                        .padding(.horizontal, 28)
                                        .background {
                                            if hasCardSurface {
                                                outline
                                                    .fill(pageBackgroundColor)
                                                    .overlay(
                                                        RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageTextColor)
                                                            .clipShape(outline)
                                                    )
                                                    .overlay(
                                                        outline
                                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                                            .padding(.top, segment.startsPage ? 0 : -1)
                                                            .padding(.bottom, segment.endsPage ? 0 : -1)
                                                            .clipped()
                                                    )
                                                    .onTapGesture {
                                                        if !store.selectedBlockIds.isEmpty { store.clearBlockSelection() }
                                                    }
                                            }
                                        }
                                        .environment(\.colorScheme, paperColorScheme)
                                    }
                                    .padding(.horizontal, 28)
                                    .frame(maxWidth: .infinity)
                                    .environment(\.roweIconPack, iconPack)
                                    .environment(\.roweAppReduceMotion, reduceMotion)
                                    .environment(\.roweReduceAnimations, reduceMotion)
                                )
                            }
                        )
                        // Allocate the sticky chrome its own physical row. Content
                        // insets only changed the initial scroll origin; the clip
                        // still extended underneath the header while scrolling.
                        .padding(.top, Self.chromeHeight)
                        .onChange(of: document.id) { oldId, _ in
                            store.flushPendingTextEdit()
                            DocumentScrollPositionStore.shared.save(offset: frameStore.currentScrollY, for: oldId, immediate: true)
                        }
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
                .animation(nil, value: store.isDocumentUnlocked(document.id))

                if !document.isLocked || store.isDocumentUnlocked(document.id) {
                    VStack {
                        Spacer()
                        editorBottomFloatingBar
                    }
                }

                // Cursor-anchored, keyboard-navigable Liquid Glass Slash Menu
                if isSlashMenuOpen && store.isDocumentUnlocked(document.id) {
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
                if store.isDocumentUnlocked(document.id) { documentBackdrop
                    .clipped()
                    .allowsHitTesting(false) } else { Color(nsColor: .textBackgroundColor) }
            }
            .clipped()
            .contentShape(Rectangle())

            // Overlay right inspector so opening/closing never resizes or re-lays out large docs
            if store.isRightInspectorVisible && store.isDocumentUnlocked(document.id) {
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
                .padding(.top, Self.chromeHeight)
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
        .onChange(of: store.isDocumentUnlocked(document.id)) { _, open in
            if !open {
                isSharePopoverOpen = false
                isSlashMenuOpen = false
                store.isStyleGalleryPresented = false
            }
            decodeCustomBackdropIfNeeded()
        }
        .onChange(of: document.style.customBackdropBase64) { _, _ in
            decodeCustomBackdropIfNeeded()
        }
        .onDisappear { removeBlockSelectionKeyMonitor() }
    }

    private func decodeCustomBackdropIfNeeded() {
        guard store.isDocumentUnlocked(document.id), let b64 = document.style.customBackdropBase64, !b64.isEmpty else {
            cachedCustomBackdropImage = nil
            return
        }
        let cacheId = "mac-doc-backdrop-\(document.id)-\(RoweImageDimensionProbe.fastBase64CacheId(b64))"
        let allowsSharedCache = store.documentAllowsPreview(document.id)
        if allowsSharedCache, let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 1800) {
            cachedCustomBackdropImage = NSImage(cgImage: cached, size: NSSize(width: cached.width, height: cached.height))
            return
        }
        Task {
            let cg: CGImage?
            if allowsSharedCache {
                cg = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: b64, maxPixel: 1800)
            } else {
                cg = await PinDecodedImageCache.decodePrivateThumbnail(base64: b64, maxPixel: 1800)
            }
            await MainActor.run {
                guard store.isDocumentUnlocked(document.id), store.document(for: document.id)?.style.customBackdropBase64 == b64 else { return }
                cachedCustomBackdropImage = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            }
        }
    }

    // MARK: - Block Selection Keyboard Handler (Spec 04 & Spec 02)

    private func installBlockSelectionKeyMonitor() {
        removeBlockSelectionKeyMonitor()
        blockKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !isSlashMenuOpen, !store.isQuickOpenPresented, store.activeTaskEditor == nil,
                  store.offlineLockRequest == nil, store.isDocumentUnlocked(document.id), store.pinPromptRequest == nil, !store.isLoginSheetPresented else {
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
                   let tiffData = img.tiffRepresentation {
                    let targetDocId = document.id
                    let afterId = store.activeBlockId ?? visibleBlocks.last?.id
                    HapticsManager.shared.tap()
                    Task.detached(priority: .userInitiated) {
                        guard let b64 = Self.encodeImageDataToBase64(tiffData) else { return }
                        await MainActor.run {
                            _ = store.insertImageBlock(
                                in: targetDocId,
                                after: afterId,
                                imageBase64: b64
                            )
                        }
                    }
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
        RoweIconActionButton {
            HapticsManager.shared.tap()
            action()
        } label: { epoch in
            VStack(spacing: 3) {
                RoweKineticIcon(icon, size: 13.5, weight: .medium, trigger: epoch, authoredOnly: true)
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
                ? max(Self.chromeHeight + 8, localY)
                : max(Self.chromeHeight + 8, localY - winRect.height - menuMaxHeight - 10)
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
            .accessibilityLabel("Back to workspace")

            GlassCircleButton(systemImage: "plus", helpText: "Insert Block (/)", size: 32, iconSize: 13.5) {
                slashTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                slashCaretWindowRect = nil
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                    isSlashMenuOpen.toggle()
                }
            }

            let ancestors = store.ancestorChain(for: document.id).map(store.cardPresentation(for:))
            if ancestors.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(ancestors.enumerated()), id: \.element.id) { idx, anc in
                            if idx > 0 {
                                RoweIcon("chevron.right", size: 9, weight: .semibold)
                                    .foregroundStyle(.tertiary)
                            }
                            if idx < ancestors.count - 1 {
                                Button {
                                    HapticsManager.shared.tap()
                                    store.navigate(to: .document(anc.id))
                                } label: {
                                    Text(anc.displayTitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .frame(minHeight: 30)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(anc.displayTitle)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                            }
                        }
                    }
                }
                .frame(maxWidth: 420)
            }

            Spacer()

            lockToggleButton

            if store.documentAllowsPreview(document.id) {
            Button {
                HapticsManager.shared.tap()
                isSharePopoverOpen.toggle()
            } label: {
                HStack(spacing: 5)
                {
                    RoweIcon("lock", size: 12, weight: .medium)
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
        return RoweIconActionButton {
            HapticsManager.shared.tap()
            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                if store.isRightInspectorVisible && inspectorTab == tab {
                    store.isRightInspectorVisible = false
                } else {
                    inspectorTab = tab
                    store.isRightInspectorVisible = true
                }
            }
        } label: { epoch in
            RoweKineticIcon(icon, size: 15, trigger: epoch, authoredOnly: true)
                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .frame(width: 30, height: 26)
                .background(Capsule().fill(isActive ? Color.primary.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .accessibilityLabel(Text(isActive ? "Hide \(tab.rawValue) inspector" : "Show \(tab.rawValue) inspector"))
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
            RoweMacLockIndicator(name: iconName, size: 13.5, reduceMotion: reduceMotion)
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .frame(width: 32, height: 32)
        .roweGlass(in: Circle(), interactive: true)
        .help(helpLabel)
        .accessibilityLabel(Text(helpLabel))
    }

    private func lockedDocumentCover(maxPageWidth: CGFloat) -> some View {
        let pageWidth = maxPageWidth
        return VStack {
            Spacer(minLength: 40)
            RoweIsometricEmptyStateView(
                kind: .vaultLock,
                title: "Locked Document",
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

    @ViewBuilder
    private var documentBackdrop: some View {
        if let img = cachedCustomBackdropImage {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if let cover = document.style.coverImageName {
            CraftCoverArtwork(artworkName: cover, fullSize: true)
        } else {
            switch document.style.backdropKind {
            case .none:
                ZStack {
                    pageBackgroundColor
                    RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageTextColor)
                }
            case .solid:
                Color(hex: displayStyle.backdropColorsHex.first ?? "#F5F5F7")
            case .gradient, .sketch:
                LinearGradient(
                    colors: displayStyle.backdropColorsHex.isEmpty
                        ? [Color(hex: "#FAF6EA"), Color(hex: "#ECE6D4")]
                        : displayStyle.backdropColorsHex.map(Color.init(hex:)),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    /// O(N) single-pass numbered list counter across all indent levels with zero allocations
    /// when a document has no numbered lists.
    private func computeAllListIndices(in blocks: [Block]) -> [String: Int] {
        var result: [String: Int] = [:]
        var countersByIndent: [Int: Int] = [:]
        for block in blocks {
            if block.listStyle == .numbered {
                let indent = block.indentLevel
                if !countersByIndent.isEmpty {
                    for key in countersByIndent.keys where key > indent {
                        countersByIndent.removeValue(forKey: key)
                    }
                }
                let next = block.userDefinedListNumber ?? ((countersByIndent[indent] ?? 0) + 1)
                countersByIndent[indent] = next
                result[block.id] = next
            } else if !countersByIndent.isEmpty {
                let indent = block.indentLevel
                for key in countersByIndent.keys where key >= indent {
                    countersByIndent.removeValue(forKey: key)
                }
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
                if style == .pageRegular || style == .pageCard {
                    for id in targetIds {
                        let isEmpty = store.document(for: document.id)?.blocks.first(where: { $0.id == id })?.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
                        _ = store.convertBlockToSubdocument(docId: document.id, blockId: id, style: style, openImmediately: isEmpty)
                    }
                } else {
                    mutateTargets { $0.textStyle = style }
                }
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
                if let target = store.voiceDestination(for: document.id) {
                    voiceRecordingTarget = target; isVoiceRecorderOpen = true
                }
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

    nonisolated static func encodeImageDataToBase64(_ data: Data, maxDim: Int = 1280) -> String? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: false,
                  kCGImageSourceThumbnailMaxPixelSize: maxDim
              ] as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (outData as Data).base64EncodedString()
    }

    private func pickAndInsertImage(after targetId: String?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Insert Image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let targetDocId = document.id
        Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let b64 = Self.encodeImageDataToBase64(data) else { return }
            await MainActor.run {
                _ = store.insertImageBlock(in: targetDocId, after: targetId, imageBase64: b64)
            }
        }
    }

    private static func estimateSegmentBlockHeight(_ block: Block, textW: CGFloat, largeImages: Bool) -> CGFloat {
        switch block.kind {
        case .line:
            return 28
        case .image:
            guard let b64 = block.imageBase64, !b64.isEmpty else { return 64 }
            let maxH: CGFloat = largeImages ? 820 : 320
            let maxW: CGFloat = largeImages ? textW : min(textW, 440)
            if let sz = RoweImageDimensionProbe.probeBase64(b64) {
                let aspect = max(1, sz.width) / max(1, sz.height)
                let w = min(maxW, maxH * aspect)
                let h = min(maxH, w / max(0.2, aspect))
                return ceil(h + 36)
            }
            return 230
        case .table:
            let rows = block.tableData?.cells.count ?? 3
            return CGFloat(22 + rows * 30 + 20)
        case .code:
            var lineCount = 1
            for byte in block.content.utf8 where byte == 10 { lineCount += 1 }
            return CGFloat(max(2, lineCount) * 18 + 56)
        case .audio:
            return 88
        case .objectList:
            let rows = block.collectionData?.rows.count ?? 3
            return CGFloat(104 + rows * 38)
        default:
            if block.textStyle == .pageCard { return 112 }
            if block.textStyle == .pageRegular { return 52 }
            let charsPerLine = max(24, Int(textW / 7.8))
            let byteCount = block.content.utf8.count
            let lines = max(1, (byteCount + charsPerLine - 1) / charsPerLine)
            let lineH: CGFloat = block.textStyle == .title ? 34 : (block.textStyle == .heading ? 26 : 22)
            var h = CGFloat(lines) * lineH + 8
            var dollarCount = 0
            for byte in block.content.utf8 where byte == 36 { dollarCount += 1 }
            if dollarCount > 0 { h += 48 * CGFloat(max(1, dollarCount / 2)) }
            return h
        }
    }

    /// True O(visible) native AppKit lazy page-segment virtualizer.
    /// Mount the visible groups plus overscan and editing targets. Keep measured
    /// heights across unmounts so scrolling back doesn't require another fitting pass.
    private struct MacLazyPageScrollView: NSViewRepresentable {
        let documentId: String
        let styleKey: String
        let sidebarInset: CGFloat
        let reducedMotion: Bool
        let maxPageWidth: CGFloat
        let segmentCount: Int
        let pageStarts: [Bool]
        let segmentSignatures: [Int]
        let estimatedHeights: [CGFloat]
        let forceMountIndices: Set<Int>
        let hasExplicitScrollTarget: Bool
        @Binding var scrollTargetBlockId: String?
        let segmentIndexForBlockId: (String) -> Int?
        let frameStore: BlockFrameStore
        let onScrollTargetReached: (String) -> Void
        let onBackgroundTap: () -> Void
        let segmentView: (Int) -> AnyView

        final class FlippedDocumentContainerView: NSView {
            var onTapBackground: (() -> Void)?
            override var isFlipped: Bool { true }
            override func mouseDown(with event: NSEvent) {
                super.mouseDown(with: event)
                onTapBackground?()
            }
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(frameStore: frameStore)
        }

        func makeNSView(context: Context) -> NSScrollView {
            let sv = NSScrollView()
            sv.drawsBackground = false
            sv.hasVerticalScroller = true
            sv.hasHorizontalScroller = false
            sv.autohidesScrollers = true
            sv.automaticallyAdjustsContentInsets = false
            // The parent reserves chromeHeight above the entire native viewport.
            // Keep the existing normalized scroll-offset convention: the former
            // origin + top inset represented the document coordinate at the
            // toolbar's bottom; the new origin alone represents that coordinate.
            sv.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            sv.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            sv.contentView.postsBoundsChangedNotifications = true
            sv.contentView.postsFrameChangedNotifications = true

            let container = FlippedDocumentContainerView(frame: .zero)
            container.wantsLayer = true
            container.onTapBackground = onBackgroundTap
            sv.documentView = container

            context.coordinator.attach(scrollView: sv, container: container)
            context.coordinator.update(parent: self)
            return sv
        }

        func updateNSView(_ sv: NSScrollView, context: Context) {
            context.coordinator.update(parent: self)
        }

        @MainActor
        final class Coordinator: NSObject {
            let frameStore: BlockFrameStore
            private weak var scrollView: NSScrollView?
            private weak var container: FlippedDocumentContainerView?
            nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
            nonisolated(unsafe) private var frameObserver: NSObjectProtocol?

            private var parent: MacLazyPageScrollView?
            private var lastRestoredDocId: String?
            private var lastStyleKey: String = ""
            private var lastViewportWidth: CGFloat = 0

            private var measuredHeights: [Int: (signature: Int, height: CGFloat)] = [:]
            private var pageLayout = EditorPageLayoutIndex()
            private var layoutNeedsRebuild = true
            private var yOffsets: [CGFloat] { pageLayout.tops }
            private var totalHeight: CGFloat = 800
            private var mountedHosts: [Int: NSHostingController<AnyView>] = [:]
            private var mountedSignatures: [Int: Int] = [:]
            private var hostPool: [NSHostingController<AnyView>] = []
            private var pendingLayoutSync = false
            private var scrollSyncQueued = false
            private var pendingOffsetCorrection: CGFloat = 0

            private let topPadding: CGFloat = 8
            private let segmentSpacing: CGFloat = 20
            private let bottomPadding: CGFloat = 110
            private let overscan: CGFloat = 700

            init(frameStore: BlockFrameStore) {
                self.frameStore = frameStore
            }

            deinit {
                if let obs = boundsObserver { NotificationCenter.default.removeObserver(obs) }
                if let obs = frameObserver { NotificationCenter.default.removeObserver(obs) }
            }

            func attach(scrollView: NSScrollView, container: FlippedDocumentContainerView) {
                self.scrollView = scrollView
                self.container = container

                boundsObserver = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: scrollView.contentView,
                    queue: .main
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, let sv = scrollView else { return }
                        if !self.frameStore.isRestoringScroll {
                            let y = max(0, Double(sv.contentView.bounds.origin.y + sv.contentInsets.top))
                            self.frameStore.currentScrollY = y
                            DocumentScrollPositionStore.shared.save(offset: y, for: self.frameStore.activeDocumentId)
                        }
                        // AppKit can deliver several bounds notifications in one turn.
                        // Never mount or measure SwiftUI hierarchies inside that callback.
                        guard !self.scrollSyncQueued else { return }
                        self.scrollSyncQueued = true
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.scrollSyncQueued = false
                            self.syncVisibleSegments(refreshMountedContent: false)
                        }
                    }
                }

                frameObserver = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: scrollView.contentView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.handleViewportResizeIfNeeded()
                    }
                }
            }

            private func handleViewportResizeIfNeeded() {
                guard let sv = scrollView else { return }
                let vw = max(320, sv.contentView.bounds.width)
                guard abs(vw - lastViewportWidth) > 0.5 else { return }
                let maximum = parent?.maxPageWidth ?? CraftTheme.normalPageWidth
                let prevEffective = DocumentTransitionLayout.pageWidth(viewport: lastViewportWidth, maximum: maximum)
                let nextEffective = DocumentTransitionLayout.pageWidth(viewport: vw, maximum: maximum)
                lastViewportWidth = vw
                if abs(nextEffective - prevEffective) > 0.5 {
                    layoutNeedsRebuild = true
                    measuredHeights.removeAll(keepingCapacity: true)
                }
                guard !scrollSyncQueued else { return }
                scrollSyncQueued = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.scrollSyncQueued = false
                    self.syncVisibleSegments(refreshMountedContent: false, allowScrollCompensation: false)
                }
            }

            private func cachedHeight(for idx: Int) -> CGFloat {
                guard let parent else { return 200 }
                if idx < parent.segmentSignatures.count, let entry = measuredHeights[idx],
                   entry.signature == parent.segmentSignatures[idx] {
                    return entry.height
                }
                return idx < parent.estimatedHeights.count ? parent.estimatedHeights[idx] : 200
            }

            private func makeWrappedSegment(idx: Int, sig: Int, parent: MacLazyPageScrollView) -> AnyView {
                AnyView(
                    parent.segmentView(idx)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] newHeight in
                            self?.reportMeasuredHeight(idx: idx, sig: sig, height: newHeight)
                        }
                )
            }

            private func reportMeasuredHeight(idx: Int, sig: Int, height: CGFloat) {
                guard height.isFinite, height > 0 else { return }
                guard mountedSignatures[idx] == sig else { return }
                let clamped = max(60, ceil(height))
                if let entry = measuredHeights[idx], entry.signature == sig, abs(entry.height - clamped) <= 0.5 {
                    return
                }
                if let sv = scrollView, idx < yOffsets.count, !frameStore.isRestoringScroll {
                    let old = cachedHeight(for: idx)
                    if yOffsets[idx] + old <= sv.contentView.bounds.minY {
                        pendingOffsetCorrection += clamped - old
                    }
                }
                measuredHeights[idx] = (sig, clamped)
                layoutNeedsRebuild = true
                guard !pendingLayoutSync else { return }
                pendingLayoutSync = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.pendingLayoutSync = false
                    self.syncVisibleSegments(refreshMountedContent: false, allowScrollCompensation: true)
                }
            }

            private func clampedOriginY(_ rawY: CGFloat, in sv: NSScrollView) -> CGFloat {
                let minY = -sv.contentInsets.top
                let maxY = max(minY, totalHeight - sv.contentView.bounds.height)
                return min(maxY, max(minY, rawY))
            }

            private func recomputeOffsets(viewportW: CGFloat, viewportH: CGFloat) {
                guard let parent else { return }
                if layoutNeedsRebuild {
                    layoutNeedsRebuild = false
                    pageLayout.rebuild(count: parent.segmentCount, top: topPadding, spacing: segmentSpacing,
                                       bottom: bottomPadding, spacingBefore: { [segmentSpacing] i in
                        parent.pageStarts[i] ? segmentSpacing : 0
                    }, height: cachedHeight(for:))
                }
                let insetTop = scrollView?.contentInsets.top ?? 0
                totalHeight = max(max(0, viewportH - insetTop), pageLayout.contentHeight)
                if let container {
                    let rect = NSRect(x: 0, y: 0, width: viewportW, height: totalHeight)
                    if abs(container.frame.width - rect.width) > 0.5 || abs(container.frame.height - rect.height) > 0.5 {
                        container.frame = rect
                    }
                }
            }

            func update(parent: MacLazyPageScrollView) {
                // Parent updates can change estimates/signatures; plain scroll frames cannot.
                if let previousCount = self.parent?.segmentCount, previousCount > parent.segmentCount {
                    measuredHeights = measuredHeights.filter { $0.key < parent.segmentCount }
                }
                if self.parent?.segmentSignatures != parent.segmentSignatures ||
                    self.parent?.estimatedHeights != parent.estimatedHeights {
                    layoutNeedsRebuild = true
                }
                if let previous = self.parent, previous.documentId == parent.documentId,
                   (previous.sidebarInset == 0) != (parent.sidebarInset == 0),
                   let layer = container?.layer {
                    let key = "rowe.sidebarSlide"
                    let delta = (previous.sidebarInset - parent.sidebarInset) / 2
                    let remaining = layer.presentation()?.transform.m41 ?? 0
                    layer.removeAnimation(forKey: key)
                    if !parent.reducedMotion {
                        let slide = CASpringAnimation(perceptualDuration: 0.30, bounce: 0.20)
                        slide.keyPath = "transform.translation.x"
                        slide.fromValue = delta + remaining
                        slide.toValue = 0
                        slide.duration = slide.settlingDuration
                        layer.add(slide, forKey: key)
                    }
                }
                self.parent = parent
                container?.onTapBackground = parent.onBackgroundTap
                guard let sv = scrollView else { return }

                let styleChanged = (lastStyleKey != parent.styleKey)
                if styleChanged {
                    pendingOffsetCorrection = 0
                    layoutNeedsRebuild = true
                    lastStyleKey = parent.styleKey
                    measuredHeights.removeAll(keepingCapacity: true)
                }

                let docChanged = (lastRestoredDocId != parent.documentId)
                if docChanged {
                    for (_, host) in mountedHosts {
                        host.view.removeFromSuperview()
                        if hostPool.count < 6 { hostPool.append(host) }
                    }
                    mountedHosts.removeAll(keepingCapacity: true)
                    mountedSignatures.removeAll(keepingCapacity: true)
                    measuredHeights.removeAll(keepingCapacity: true)
                    lastRestoredDocId = parent.documentId
                    frameStore.activeDocumentId = parent.documentId
                }

                // Position the estimated viewport before creating any hosts. A
                // restored document may be hundreds of groups from the first row.
                if docChanged && !parent.hasExplicitScrollTarget {
                    let saved = DocumentScrollPositionStore.shared.offset(for: parent.documentId)
                    frameStore.isRestoringScroll = true
                    recomputeOffsets(viewportW: max(320, sv.contentView.bounds.width),
                                     viewportH: max(300, sv.contentView.bounds.height))
                    let y = clampedOriginY(CGFloat(saved) - sv.contentInsets.top, in: sv)
                    sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                syncVisibleSegments(refreshMountedContent: true, allowScrollCompensation: false)

                if docChanged {
                    if !parent.hasExplicitScrollTarget {
                        let savedY = DocumentScrollPositionStore.shared.offset(for: parent.documentId)
                        frameStore.currentScrollY = savedY
                        if savedY > 1 {
                            frameStore.isRestoringScroll = true
                            DispatchQueue.main.async { [weak self, weak sv] in
                                guard let self, let sv, self.frameStore.activeDocumentId == parent.documentId else { return }
                                let targetY = self.clampedOriginY(CGFloat(savedY) - sv.contentInsets.top, in: sv)
                                sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                                sv.reflectScrolledClipView(sv.contentView)
                                self.frameStore.isRestoringScroll = false
                                self.syncVisibleSegments(refreshMountedContent: false)
                            }
                        } else {
                            frameStore.isRestoringScroll = false
                        }
                    } else {
                        frameStore.isRestoringScroll = false
                    }
                }

                if let target = parent.scrollTargetBlockId {
                    if let segIdx = parent.segmentIndexForBlockId(target), segIdx < yOffsets.count {
                        let targetY = clampedOriginY(yOffsets[segIdx] - sv.contentInsets.top - 20, in: sv)
                        sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                        sv.reflectScrolledClipView(sv.contentView)
                        syncVisibleSegments(refreshMountedContent: false)
                    }
                    parent.onScrollTargetReached(target)
                    DispatchQueue.main.async { [weak self] in
                        self?.parent?.scrollTargetBlockId = nil
                    }
                }
            }

            private func syncVisibleSegments(refreshMountedContent: Bool, allowScrollCompensation: Bool = true) {
                guard let sv = scrollView, let container, let parent else { return }
                let viewportW = max(320, sv.contentView.bounds.width > 0 ? sv.contentView.bounds.width : 1120)
                let viewportH = max(300, sv.contentView.bounds.height > 0 ? sv.contentView.bounds.height : 780)
                let hostWidth = DocumentTransitionLayout.pageWidth(viewport: viewportW, maximum: parent.maxPageWidth)
                let hostX = (viewportW - hostWidth) / 2
                if lastViewportWidth == 0 { lastViewportWidth = viewportW }

                recomputeOffsets(viewportW: viewportW, viewportH: viewportH)

                let visibleRect = sv.contentView.bounds
                let needed = pageLayout.mountedIndices(
                    viewport: visibleRect.minY...visibleRect.maxY, overscan: overscan,
                    existing: Set(mountedHosts.keys), forced: parent.forceMountIndices)

                // Unmount offscreen segments into pool (their exact height stays locked in measuredHeights by signature!)
                for (idx, host) in mountedHosts where !needed.contains(idx) {
                    host.view.removeFromSuperview()
                    if hostPool.count < 6 { hostPool.append(host) }
                    mountedHosts.removeValue(forKey: idx)
                    mountedSignatures.removeValue(forKey: idx)
                }

                // Mount or update ONLY changed visible segments
                var aboveViewportDelta = pendingOffsetCorrection
                pendingOffsetCorrection = 0
                var anyHeightChanged = false

                for idx in needed.sorted() {
                    let oldH = cachedHeight(for: idx)
                    let segSig = idx < parent.segmentSignatures.count ? parent.segmentSignatures[idx] : 0
                    let host: NSHostingController<AnyView>
                    var needsMeasure = false

                    if let existing = mountedHosts[idx] {
                        host = existing
                        if refreshMountedContent && mountedSignatures[idx] != segSig {
                            host.rootView = makeWrappedSegment(idx: idx, sig: segSig, parent: parent)
                            mountedSignatures[idx] = segSig
                            needsMeasure = true
                        }
                    } else {
                        let recycled = hostPool.popLast()
                        let created = recycled ?? NSHostingController(rootView: AnyView(EmptyView()))
                        created.sizingOptions = []
                        created.rootView = makeWrappedSegment(idx: idx, sig: segSig, parent: parent)
                        created.view.translatesAutoresizingMaskIntoConstraints = true
                        created.view.frame = NSRect(x: hostX, y: yOffsets[idx], width: hostWidth, height: oldH)
                        container.addSubview(created.view)
                        mountedHosts[idx] = created
                        mountedSignatures[idx] = segSig
                        host = created
                        needsMeasure = (measuredHeights[idx]?.signature != segSig)
                    }

                    // Scroll mounts use the estimate until the normal geometry pass
                    // reports their fixed vertical size. Retain synchronous sizing for
                    // editing, explicit jumps and initial presentation.
                    if refreshMountedContent && needsMeasure {
                        let measuredSz = host.sizeThatFits(in: CGSize(width: hostWidth, height: CGFloat.greatestFiniteMagnitude))
                        let measuredH = max(60, ceil(measuredSz.height))
                        if abs(measuredH - oldH) > 0.5 {
                            measuredHeights[idx] = (segSig, measuredH)
                            anyHeightChanged = true
                            if allowScrollCompensation && yOffsets[idx] + oldH <= visibleRect.minY {
                                aboveViewportDelta += (measuredH - oldH)
                            }
                        } else if measuredHeights[idx]?.signature != segSig {
                            measuredHeights[idx] = (segSig, measuredH)
                        }
                    }
                }

                if anyHeightChanged {
                    layoutNeedsRebuild = true
                    recomputeOffsets(viewportW: viewportW, viewportH: viewportH)
                }

                for (idx, host) in mountedHosts {
                    guard idx < yOffsets.count else { continue }
                    let h = cachedHeight(for: idx)
                    let targetFrame = NSRect(x: hostX, y: yOffsets[idx], width: hostWidth, height: h)
                    if abs(host.view.frame.origin.x - targetFrame.origin.x) > 0.5 ||
                       abs(host.view.frame.origin.y - targetFrame.origin.y) > 0.5 ||
                       abs(host.view.frame.width - targetFrame.width) > 0.5 ||
                       abs(host.view.frame.height - targetFrame.height) > 0.5 {
                        host.view.frame = targetFrame
                    }
                }

                if abs(aboveViewportDelta) > 0.5 {
                    let compensatedY = clampedOriginY(visibleRect.minY + aboveViewportDelta, in: sv)
                    frameStore.isRestoringScroll = true
                    sv.contentView.scroll(to: NSPoint(x: 0, y: compensatedY))
                    sv.reflectScrolledClipView(sv.contentView)
                    frameStore.isRestoringScroll = false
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
                        RoweIcon("checkmark.circle.fill", size: 15)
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
            } else if isVoiceRecorderOpen, let target = voiceRecordingTarget, store.voiceDestination(for: document.id) == target {
                RoweCompactVoiceRecorderView(
                    store: store, target: target,
                    reduceMotion: reduceMotion,
                    onSave: { clip, bound in
                        guard bound.documentID == document.id, store.insertCapturedVoice(bound,
                            after: voiceTargetBlockId ?? store.activeBlockId ?? visibleBlocks.last?.id,
                            base64: clip.base64, duration: clip.durationSeconds, samples: clip.waveformSamples) != nil else { return false }
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            isVoiceRecorderOpen = false
                        }
                        return true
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
                        RoweIcon("arrow.right.circle.fill", size: 15.5, weight: .medium)
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .accessibilityLabel(Text("Open Command Menu (/)"))
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Open Command Menu (/)")

                    Divider().frame(height: 16).opacity(0.28).padding(.horizontal, 2)

                    Button {
                        HapticsManager.shared.tap()
                        pickAndInsertImage(after: store.activeBlockId ?? visibleBlocks.last?.id)
                    } label: {
                        RoweIcon("photo", size: 15, weight: .medium)
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .accessibilityLabel(Text("Insert Image"))
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Insert Image")

                    Button {
                        HapticsManager.shared.tap()
                        voiceTargetBlockId = store.activeBlockId ?? visibleBlocks.last?.id
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            if let target = store.voiceDestination(for: document.id) {
                                voiceRecordingTarget = target; isVoiceRecorderOpen = true
                            }
                        }
                    } label: {
                        RoweIcon("waveform", size: 15, weight: .medium)
                            .frame(width: 36, height: 32)
                            .contentShape(Capsule())
                    }
                    .accessibilityLabel(Text("Record Voice Note"))
                    .buttonStyle(RowePressScaleButtonStyle())
                    .help("Record Voice Note")

                    Divider().frame(height: 16).opacity(0.28).padding(.horizontal, 2)

                    Button {
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.isRightInspectorVisible.toggle()
                        }
                    } label: {
                        RoweMoreArtwork(store: store, label: "Toggle inspector", size: 32)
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
