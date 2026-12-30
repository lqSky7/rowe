import PhotosUI
import SwiftUI
import UIKit
import RoweCore

private struct IOSTableCellCoord: Hashable {
    let row: Int
    let col: Int
}

private struct IOSDocumentImagePresentation: Identifiable {
    let id: String
    let base64: String
    let thumbnailPixels: Int
}

struct IOSDocumentEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appColorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var store: WorkspaceStore
    let document: RoweDocument
    var ownsNativeZoom = false
    var onOpenDocument: ((String) -> Void)? = nil

    private final class IOSScrollStateBox {
        var mountedChunks = Set<Int>()
        var pendingJump: (index: Int, target: String, reading: Bool)?
        var currentScrollY: Double = 0
        var isRestoringScroll: Bool = false
        var activeDocumentId: String = ""
    }

    @Namespace private var editorSheetNS
    @Namespace private var docBottomBarNS
    @State private var scrollState = IOSScrollStateBox()
    @State private var isBlockSelectionMode = false
    @State private var showStyleSheet = false
    @State private var styleSheetHeight: CGFloat = 436
    @State private var styleSheetDetent: PresentationDetent = .height(436)
    @State private var showInsertSheet = false
    @State private var showInsertMenu = false
    @State private var showTOCSheet = false
    @State private var tocSelectionAfterDismissal: String?
    @State private var readingJumpID: String?
    @AccessibilityFocusState private var accessibilityHeadingID: String?
    @State private var showColorSheet = false
    @State private var showFindBar = false
    @State private var findQuery: String = ""
    @State private var currentMatchIndex: Int = 0
    @State private var isKeyboardVisible = false
    @State private var isSlashMenuOpen = false
    @State private var slashTargetBlockId: String? = nil
    @State private var slashQuery: String = ""
    @State private var focusedBlockId: String?
    @State private var retiringFocusedBlockId: String? = nil
    @State private var pendingScrollBlockId: String? = nil
    @State private var cachedCustomBackdropImage: UIImage? = nil
    @State private var showPhotoPopover = false
    @State private var showKeyboardPhotoPicker = false
    @State private var keyboardSelectedPhotoItem: PhotosPickerItem? = nil
    @State private var expandKeyboardPhotoPicker = false
    @State private var showDocInlineCamera = false
    @State private var showVoiceRecorder = false
    @State private var voiceRecordingTarget: VoiceCaptureDestination?
    @State private var previewImage: IOSDocumentImagePresentation?
    @Namespace private var imageSharedNS
    @FocusState private var isTitleFocused: Bool
    @FocusState private var isFindFieldFocused: Bool

    private var visibleBlocks: [Block] {
        store.visibleBlocks(in: document.id)
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool {
        systemReduceMotion || store.settings.reduceAnimations
    }

    private var insertMenuMorphSpring: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.36, dampingFraction: 0.78)
    }

    private var displayStyle: DocumentStyle { document.style.resolved(forDarkAppearance: appColorScheme == .dark) }

    private var paperColorScheme: ColorScheme {
        guard let isLight = displayStyle.explicitPaperIsLight else { return appColorScheme }
        return isLight ? .light : .dark
    }

    private var chromeColorScheme: ColorScheme {
        if cachedCustomBackdropImage != nil {
            return .dark
        }
        if let cover = document.style.coverImageName {
            // The observatory print is night-blue even on light writing paper.
            if cover == "RowePlateObservatory" { return .dark }
            if cover.hasPrefix("RowePlate") { return appColorScheme }
            return cover == "obsidian_silk" ? .dark : .light
        }
        if (document.style.backdropKind == .solid || document.style.backdropKind == .gradient),
           let firstHex = displayStyle.backdropColorsHex.first {
            return DocumentStyle.isHexLight(firstHex) ? .light : .dark
        }
        return paperColorScheme
    }

    private var hasCardSurface: Bool {
        document.style.backdropKind != .none
            || document.style.coverImageName != nil
            || cachedCustomBackdropImage != nil
    }

    private var pageSurfaceColor: Color {
        if let hex = displayStyle.documentColorHex { return Color(hex: hex) }
        return Color(uiColor: .systemBackground)
    }

    private var pageInkColor: Color {
        if let hex = displayStyle.safeTextColorHex { return Color(hex: hex) }
        return .primary
    }

    private var activeBlock: Block? {
        let blocks = visibleBlocks
        let id = store.selectedBlockIds.first ?? store.activeBlockId ?? blocks.first?.id
        return blocks.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            if !document.isLocked || store.isDocumentUnlocked(document.id) {
                documentBackdrop.ignoresSafeArea()
            } else { Color(uiColor: .systemBackground).ignoresSafeArea() }
            if document.isLocked && !store.isDocumentUnlocked(document.id) {
                lockedCoverView
            } else {
                editorScrollBody.transition(document.isLocked ? .identity : .opacity)
            }
        }
        // Document dismissal is explicit via the top Back button only;
        // prevent accidental swipe or pinch gestures from closing an open document.
        .animation(nil, value: store.isDocumentUnlocked(document.id))
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: showFindBar)
        .navigationTitle(isBlockSelectionMode ? "\(store.selectedBlockIds.count) selected" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isBlockSelectionMode)
        .toolbarColorScheme(chromeColorScheme, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .background(IOSTabBarDismissRevealBridge())
        .toolbar {
            editorToolbarContent
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showFindBar && store.isDocumentUnlocked(document.id) {
                editorFindBar
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay {
            if showInsertMenu && store.isDocumentUnlocked(document.id) {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        IOSHaptics.shared.tap()
                        withAnimation(insertMenuMorphSpring) {
                            showInsertMenu = false
                        }
                    }
            }
        }
        .overlay(alignment: .bottom) {
            if store.isDocumentUnlocked(document.id) {
                editorBottomChrome
            }
        }
        .sheet(isPresented: $showStyleSheet) {
            IOSStyleGallerySheet(
                store: store,
                document: document,
                preferredHeight: $styleSheetHeight,
                selectedDetent: $styleSheetDetent
            )
            .roweNavigationZoom(sourceID: "editor-style", in: editorSheetNS, appReduceMotion: store.settings.reduceAnimations)
            .presentationDetents(IOSStyleGallerySheet.allDetents, selection: $styleSheetDetent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showInsertSheet) {
            insertContentSheet
                .roweNavigationZoom(sourceID: "editor-insert", in: editorSheetNS, appReduceMotion: store.settings.reduceAnimations)
                .presentationDetents([.height(472), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showTOCSheet, onDismiss: {
            readingJumpID = tocSelectionAfterDismissal
            tocSelectionAfterDismissal = nil
        }) {
            tocSheet
                .roweNavigationZoom(sourceID: "editor-toc", in: editorSheetNS, appReduceMotion: store.settings.reduceAnimations)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showColorSheet) {
            colorPickerSheet
                .presentationDetents([.height(240)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .fullScreenCover(isPresented: $expandKeyboardPhotoPicker) {
            NavigationStack {
                PhotosPicker("", selection: $keyboardSelectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .navigationTitle("Photos")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { expandKeyboardPhotoPicker = false }
                        }
                    }
            }
        }
        .onChange(of: keyboardSelectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            handlePickedPhotoItem(newItem)
            keyboardSelectedPhotoItem = nil
            expandKeyboardPhotoPicker = false
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                showKeyboardPhotoPicker = false
            }
        }
        .onChange(of: showKeyboardPhotoPicker) { _, visible in
            if !visible { showDocInlineCamera = false }
            if visible && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: isKeyboardVisible) { _, visible in
            if visible && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: showVoiceRecorder) { _, visible in
            if visible && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: isSlashMenuOpen) { _, open in
            if open && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: isBlockSelectionMode) { _, active in
            if active && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: showStyleSheet) { _, open in
            if open && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: showTOCSheet) { _, open in
            if open && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: showInsertSheet) { _, open in
            if open && showInsertMenu { showInsertMenu = false }
        }
        .onChange(of: showPhotoPopover) { _, open in
            if open && showInsertMenu { showInsertMenu = false }
        }
        .fullScreenCover(item: $previewImage) { route in
            IOSDocumentPhotoViewer(route: route) { previewImage = nil }
                .modifier(IOSConnectedPresentationZoom(
                    sourceID: "doc-img-\(route.id)", namespace: imageSharedNS, reduceMotion: reduceMotion
                ))
        }
        .onAppear {
            decodeCustomBackdropIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive || phase == .background {
                DocumentScrollPositionStore.shared.save(offset: scrollState.currentScrollY, for: document.id, immediate: true)
            }
        }
        .onChange(of: store.isDocumentUnlocked(document.id)) { _, open in
            if !open {
                previewImage = nil
                showPhotoPopover = false
                showStyleSheet = false
                showTOCSheet = false
                showInsertSheet = false
                showFindBar = false
                isBlockSelectionMode = false
            }
            decodeCustomBackdropIfNeeded()
        }
        .onChange(of: document.style.customBackdropBase64) { _, _ in
            decodeCustomBackdropIfNeeded()
        }
        .onChange(of: findQuery) { _, query in
            currentMatchIndex = 0
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                store.inDocumentMatches = []
            } else {
                store.performInDocumentFind(docId: document.id, query: query, options: SearchOptions())
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                let visible = isKeyboardFrameExpanded(frame)
                if isKeyboardVisible != visible { isKeyboardVisible = visible }
            } else if !isKeyboardVisible {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isKeyboardVisible { isKeyboardVisible = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let visible = isKeyboardFrameExpanded(frame)
            if isKeyboardVisible != visible { isKeyboardVisible = visible }
        }
        .onDisappear {
            store.flushPendingTextEdit()
            isKeyboardVisible = false
        }
    }

    private func isKeyboardFrameExpanded(_ frame: CGRect) -> Bool {
        let activeScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let containerBounds = activeScene?.windows.first(where: \.isKeyWindow)?.bounds
            ?? activeScene?.screen.bounds
            ?? CGRect(x: 0, y: 0, width: 400, height: 900)
        let overlap = frame.intersection(containerBounds)
        return !overlap.isNull && overlap.height > 80
    }

    private func focusBlock(_ blockId: String, utf16Offset: Int? = nil) {
        if let prev = focusedBlockId, prev != blockId {
            retiringFocusedBlockId = prev
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                if retiringFocusedBlockId == prev {
                    retiringFocusedBlockId = nil
                }
            }
        }
        focusedBlockId = blockId
        store.enterInlineEditing(blockId: blockId, utf16Offset: utf16Offset)
    }

    @ToolbarContentBuilder
    private var editorToolbarContent: some ToolbarContent {
        if isBlockSelectionMode {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") {
                    exitBlockSelection()
                }
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .tint(.primary)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(store.selectedBlockIds.count == visibleBlocks.count ? "None" : "All") {
                    IOSHaptics.shared.tap()
                    let allIds = Set(visibleBlocks.map(\.id))
                    if store.selectedBlockIds == allIds {
                        store.selectedBlockIds.removeAll()
                    } else {
                        store.selectAllBlocks(in: document.id)
                    }
                }
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .tint(.primary)
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        showFindBar.toggle()
                        if showFindBar {
                            isFindFieldFocused = true
                        } else {
                            findQuery = ""
                            store.inDocumentMatches = []
                            isFindFieldFocused = false
                        }
                    }
                } label: {
                    RoweIcon("magnifyingglass", size: 15)
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel(showFindBar ? "Close document search" : "Find in document")
                .tint(.primary)

                if store.documentAllowsPreview(document.id) {
                Menu {
                    Button(roweTitle: Text("Export as PDF"), symbol: "doc.richtext") {
                        exportAndSharePDF()
                    }
                    Button(roweTitle: Text("Export as Markdown"), symbol: "doc.text") {
                        exportAndShareMarkdown()
                    }
                } label: {
                    RoweIcon("square.and.arrow.up", size: 15)
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("Export document")
                .tint(.primary)

                }
                editorMoreMenu
            }
        }
    }

    private var editorMoreMenu: some View {
        Menu {
            Button(roweTitle: Text("Select Blocks"), symbol: "checkmark.circle") {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                focusedBlockId = nil
                retiringFocusedBlockId = nil
                isBlockSelectionMode = true
                if let first = visibleBlocks.first { store.selectSingleBlock(first.id) }
            }
            Divider()
            if store.documentAllowsPreview(document.id) {
            Button(roweTitle: Text("Export as PDF"), symbol: "doc.richtext") {
                exportAndSharePDF()
            }
            Button(roweTitle: Text("Export as Markdown"), symbol: "doc.text") {
                exportAndShareMarkdown()
            }
            }
            Divider()
            Button(roweTitle: Text(document.isStarred ? "Unstar" : "Star Document"), symbol: document.isStarred ? "star.slash" : "star") {
                IOSHaptics.shared.tap()
                store.toggleStarDocument(docId: document.id)
            }
            let isLocked = document.isLocked
            let isUnlocked = store.isDocumentUnlocked(document.id)
            Button(
                roweTitle: Text(isLocked ? (isUnlocked ? "Lock Document" : "Unlock Document") : "Lock Document"), symbol: isLocked ? (isUnlocked ? "lock.fill" : "lock.open") : "lock"
            ) {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    store.requestToggleLock(for: document.id)
                }
            }
            RoweOfflineLockMenuItem(store: store, id: document.id)
            if store.offlineLockStatus(for: document.id) == nil && document.isLocked && store.isDocumentUnlocked(document.id) {
                Button(roweTitle: Text("Remove Lock Permanently"), symbol: "lock.slash") {
                    IOSHaptics.shared.tap()
                    store.removeLockPermanently(docId: document.id)
                }
            }
            Divider()
            if store.offlineLockStatus(for: document.id) == nil {
            Button(roweTitle: Text("Move to Trash"), symbol: "trash", role: .destructive) {
                IOSHaptics.shared.destructive()
                store.moveDocumentToTrash(docId: document.id)
                dismiss()
            }
            }
        } label: {
            RoweMoreArtwork(store: store, label: "Document options")
                .foregroundStyle(.primary)
        }
        .tint(.primary)
    }

    private func navigateToDocument(_ docId: String) {
        IOSHaptics.shared.tap()
        IOSKeyboard.dismiss()
        store.navigate(to: .document(docId))
        onOpenDocument?(docId)
    }

    private func insertSubdocument(style: BlockTextStyle) {
        let anchorId = focusedBlockId ?? store.activeBlockId ?? visibleBlocks.last?.id
        if let child = store.createSubdocument(
            in: document.id,
            afterBlockId: anchorId,
            style: style,
            title: "",
            openImmediately: true
        ) {
            onOpenDocument?(child.id)
        }
    }

    private func convertSlashTargetToSubdocument(style: BlockTextStyle) {
        stripTrailingSlash()
        guard let id = slashTargetBlockId ?? store.activeBlockId else { return }
        let isEmpty = store.document(for: document.id)?.blocks.first(where: { $0.id == id })?.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        if let child = store.convertBlockToSubdocument(
            docId: document.id,
            blockId: id,
            style: style,
            openImmediately: isEmpty
        ), isEmpty {
            onOpenDocument?(child.id)
        }
    }

    private func convertTargetBlocksToSubdocument(style: BlockTextStyle) {
        let targets: [String] = store.selectedBlockIds.isEmpty
            ? ((store.activeBlockId ?? visibleBlocks.first?.id).map { [$0] } ?? [])
            : visibleBlocks.filter { store.selectedBlockIds.contains($0.id) }.map(\.id)
        guard !targets.isEmpty else { return }
        let shouldOpen = targets.count == 1 && (store.document(for: document.id)?.blocks.first(where: { $0.id == targets[0] })?.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if shouldOpen {
            isBlockSelectionMode = false
            store.clearBlockSelection()
        }
        for id in targets {
            let openThis = shouldOpen && id == targets[0]
            if let child = store.convertBlockToSubdocument(
                docId: document.id,
                blockId: id,
                style: style,
                openImmediately: openThis
            ), openThis {
                onOpenDocument?(child.id)
            }
        }
    }

    private func quickInsertBlock(
        kind: BlockKind = .text,
        textStyle: BlockTextStyle = .body,
        listStyle: BlockListStyle = .none,
        decoration: BlockDecoration = .none
    ) {
        let targetId = focusedBlockId ?? visibleBlocks.last?.id
        if kind == .code {
            let codeBlk = Block(documentId: document.id, kind: .code, content: "", codeLanguage: "swift")
            let inserted = store.insertStructuredBlock(in: document.id, after: targetId, block: codeBlk, focusTrailingBody: false)
            pendingScrollBlockId = inserted.id
        } else {
            let newBlock = Block(
                documentId: document.id,
                content: "",
                textStyle: textStyle,
                listStyle: listStyle,
                decoration: decoration,
                task: listStyle == .todo ? TaskMetadata() : nil
            )
            let inserted = store.insertBlock(in: document.id, after: targetId, block: newBlock)
            focusBlock(inserted.id, utf16Offset: 0)
        }
    }

    private func decodeCustomBackdropIfNeeded() {
        guard store.isDocumentUnlocked(document.id), let b64 = document.style.customBackdropBase64, !b64.isEmpty else {
            cachedCustomBackdropImage = nil
            return
        }
        let cacheId = "doc-backdrop-\(document.id)-\(RoweImageDimensionProbe.fastBase64CacheId(b64))"
        let allowsSharedCache = store.documentAllowsPreview(document.id)
        if allowsSharedCache, let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 1600) {
            cachedCustomBackdropImage = UIImage(cgImage: cached)
            return
        }
        Task {
            let cg: CGImage?
            if allowsSharedCache {
                cg = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: b64, maxPixel: 1600)
            } else {
                cg = await PinDecodedImageCache.decodePrivateThumbnail(base64: b64, maxPixel: 1600)
            }
            await MainActor.run {
                guard store.isDocumentUnlocked(document.id), store.document(for: document.id)?.style.customBackdropBase64 == b64 else { return }
                cachedCustomBackdropImage = cg.map { UIImage(cgImage: $0) }
            }
        }
    }

    private func sanitizedExportFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: invalid).joined(separator: "-")
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    private func presentActivitySheet(items: [Any]) {
        let av = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            av.popoverPresentationController?.sourceView = top.view
            av.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: 80, width: 1, height: 1)
            top.present(av, animated: true)
        }
    }

    private func exportAndSharePDF() {
        guard store.documentAllowsPreview(document.id) else { return }
        IOSHaptics.shared.tap()
        IOSKeyboard.dismiss()
        let doc = document
        let filename = "\(sanitizedExportFilename(doc.displayTitle)).pdf"
        Task { @MainActor in
            let html = await store.exportDocumentHTML(doc)
            guard store.document(for: doc.id) != nil, store.documentAllowsPreview(doc.id) else { return }
            let formatter = UIMarkupTextPrintFormatter(markupText: html)
            let renderer = UIPrintPageRenderer()
            renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
            let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
            let printableRect = pageRect.insetBy(dx: 44, dy: 44)
            renderer.setValue(NSValue(cgRect: pageRect), forKey: "paperRect")
            renderer.setValue(NSValue(cgRect: printableRect), forKey: "printableRect")
            let pdfData = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { ctx in
                let count = max(1, renderer.numberOfPages)
                for i in 0..<count {
                    ctx.beginPage()
                    renderer.drawPage(at: i, in: ctx.pdfContextBounds)
                }
            }
            guard store.document(for: doc.id) != nil, store.documentAllowsPreview(doc.id) else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try? pdfData.write(to: url, options: .atomic)
            presentActivitySheet(items: [url])
        }
    }

    private func exportAndShareMarkdown() {
        guard store.documentAllowsPreview(document.id) else { return }
        IOSHaptics.shared.tap()
        IOSKeyboard.dismiss()
        let doc = document
        let filename = "\(sanitizedExportFilename(doc.displayTitle)).md"
        Task { @MainActor in
            let md = await store.exportDocumentMarkdown(doc)
            guard store.document(for: doc.id) != nil, store.documentAllowsPreview(doc.id) else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try? md.write(to: url, atomically: true, encoding: .utf8)
            presentActivitySheet(items: [url])
        }
    }

    // MARK: - In-Document Find Bar

    private var editorFindBar: some View {
        let matches = store.inDocumentMatches
        return HStack(spacing: 8) {
            RoweIcon("magnifyingglass", size: 14, weight: .medium)
                .foregroundStyle(.secondary)
            TextField("Find in document…", text: $findQuery)
                .focused($isFindFieldFocused)
                .font(.system(size: 15))
                .submitLabel(.search)
                .onSubmit { jumpToMatch(delta: 1) }
            if !findQuery.isEmpty {
                Text(matches.isEmpty ? "0" : "\(min(currentMatchIndex + 1, matches.count))/\(matches.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button {
                IOSHaptics.shared.tap()
                jumpToMatch(delta: -1)
            } label: {
                RoweIcon("chevron.up", size: 13, weight: .semibold)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Previous match")
            .disabled(matches.isEmpty)
            Button {
                IOSHaptics.shared.tap()
                jumpToMatch(delta: 1)
            } label: {
                RoweIcon("chevron.down", size: 13, weight: .semibold)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Next match")
            .disabled(matches.isEmpty)
            Button {
                IOSHaptics.shared.tap()
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    showFindBar = false
                    findQuery = ""
                    store.inDocumentMatches = []
                    isFindFieldFocused = false
                }
            } label: {
                RoweIcon("xmark", size: 12, weight: .bold)
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .accessibilityLabel("Close document search")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(pageSurfaceColor.opacity(0.86), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .roweIOSGlassRoundedRect(radius: 16, interactive: false)
    }

    private func jumpToMatch(delta: Int) {
        let matches = store.inDocumentMatches
        guard !matches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + delta + matches.count) % matches.count
        let target = matches[currentMatchIndex]
        pendingScrollBlockId = target.blockId
    }

    // MARK: - Scrollable Paper Canvas

    private var editorScrollBody: some View {
        let blocks = visibleBlocks
        let listNumbers = computeAllListIndices(in: blocks)
        let segments = EditorChunk.splitIntoPageSegments(blocks)
        let isSingleBlockDoc = blocks.count == 1
        let rowStyle = displayStyle
        let hasCardSurface = document.style.backdropKind != .none || document.style.coverImageName != nil || cachedCustomBackdropImage != nil || segments.contains { $0.leadingBreakId != nil }
        let selectedIds = store.selectedBlockIds
        let caretReq = store.caretRequest

        return ScrollViewReader { proxy in
            ScrollView {
                // One lazy level. Each child is a stable, bounded group of ordinary
                // rows, including its optional real page-break control.
                LazyVStack(spacing: 0) {
                    ForEach(segments.indices, id: \.self) { segIdx in
                        let segment = segments[segIdx]
                        let outline = UnevenRoundedRectangle(
                            topLeadingRadius: segment.startsPage ? 20 : 0,
                            bottomLeadingRadius: segment.endsPage ? 20 : 0,
                            bottomTrailingRadius: segment.endsPage ? 20 : 0,
                            topTrailingRadius: segment.startsPage ? 20 : 0)
                        VStack(spacing: 0) {
                            if let breakId = segment.leadingBreakId {
                                Button {
                                    IOSHaptics.shared.tap()
                                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        store.deleteBlock(in: document.id, blockId: breakId)
                                    }
                                } label: {
                                    IOSPackLabel(title: Text("Page Break · Tap to Remove"), symbol: "xmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .roweIOSGlassCapsule(interactive: true)
                                }
                                .buttonStyle(RowePressScaleStyle())
                                .padding(.vertical, 18)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                if segIdx == 0 {
                                    breadcrumbBar

                                    TextField(
                                        "Page Title",
                                        text: Binding(
                                            get: { document.title },
                                            set: { newVal in
                                                if newVal.contains("\n") {
                                                    let cleaned = newVal.replacingOccurrences(of: "\n", with: "")
                                                    store.updateDocumentTitle(docId: document.id, title: cleaned)
                                                    isTitleFocused = false
                                                    if let first = blocks.first {
                                                        focusBlock(first.id, utf16Offset: 0)
                                                    } else {
                                                        let b = store.insertBlock(in: document.id, after: nil)
                                                        focusBlock(b.id, utf16Offset: 0)
                                                    }
                                                } else {
                                                    store.updateDocumentTitle(docId: document.id, title: newVal)
                                                }
                                            }
                                        ),
                                        axis: .vertical
                                    )
                                    .focused($isTitleFocused)
                                    .submitLabel(.next)
                                    .font(IOSTheme.font(for: .title, family: document.style.fontFamily, isBold: true))
                                    .foregroundStyle(pageInkColor)
                                    .padding(.bottom, 6)
                                }

                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(segment.blocks) { block in
                                        let childDoc = block.isSubdocumentBlock ? block.subdocumentId.flatMap { store.document(for: $0) } : nil
                                        let childSubCount = childDoc.map { store.subdocumentCount(for: $0.id) } ?? 0
                                        IOSBlockRowView(
                                            store: store,
                                            documentId: document.id,
                                            documentStyle: rowStyle,
                                            block: block,
                                            childDocument: childDoc,
                                            childSubdocCount: childSubCount,
                                            listNumberIndex: listNumbers[block.id] ?? 1,
                                            isSingleBlockDoc: isSingleBlockDoc,
                                            isSelected: selectedIds.contains(block.id),
                                            isFocused: focusedBlockId == block.id,
                                            isRetiringFocused: retiringFocusedBlockId == block.id,
                                            isBlockSelectionMode: isBlockSelectionMode,
                                            targetedCaretRequest: (caretReq?.blockId == block.id) ? caretReq : nil,
                                            pageInkColor: pageInkColor,
                                            accentColorChoice: store.settings.accentColor,
                                            isDarkAppearance: appColorScheme == .dark,
                                            reduceMotion: reduceMotion,
                                            largeDocumentImages: store.settings.largeDocumentImages,
                                            onToggleSelection: { toggleSelection(for: block.id) },
                                            onEnterBlockSelection: {
                                                IOSHaptics.shared.snap()
                                                IOSKeyboard.dismiss()
                                                focusedBlockId = nil
                                                retiringFocusedBlockId = nil
                                                isBlockSelectionMode = true
                                                store.selectSingleBlock(block.id)
                                            },
                                            onExitBlockSelection: { exitBlockSelection() },
                                            onTapToEdit: { utf16Offset in
                                                focusBlock(block.id, utf16Offset: utf16Offset)
                                            },
                                            onFocusChanged: { gained in
                                                if gained {
                                                    if focusedBlockId != block.id {
                                                        focusedBlockId = block.id
                                                    }
                                                    if retiringFocusedBlockId != nil && retiringFocusedBlockId != block.id {
                                                        retiringFocusedBlockId = nil
                                                    }
                                                } else if focusedBlockId == block.id {
                                                    focusedBlockId = nil
                                                }
                                            },
                                            onSyncFocusedToStoreActive: {
                                                if let active = store.activeBlockId {
                                                    focusBlock(active, utf16Offset: store.caretRequest?.utf16Offset)
                                                } else {
                                                    focusedBlockId = nil
                                                }
                                            },
                                            onSlashCheck: { text in
                                                updateSlashTrigger(for: text, blockId: block.id)
                                            },
                                            onPreviewImage: { b64 in
                                                previewImage = IOSDocumentImagePresentation(
                                                    id: block.id, base64: b64,
                                                    thumbnailPixels: store.settings.largeDocumentImages ? 1600 : 960
                                                )
                                            },
                                            onOpenSubdocument: { childId in
                                                navigateToDocument(childId)
                                            },
                                            imageSharedNamespace: imageSharedNS
                                        )
                                        .equatable()
                                        .id(block.id)
                                        .accessibilityFocused($accessibilityHeadingID, equals: block.id)
                                    }
                                }

                                if segIdx == segments.count - 1 {
                                    Color.clear
                                        .frame(height: 160)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if isSlashMenuOpen {
                                                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                                    isSlashMenuOpen = false
                                                    slashQuery = ""
                                                }
                                            } else if isBlockSelectionMode {
                                                exitBlockSelection()
                                            } else if focusedBlockId != nil || isTitleFocused {
                                                focusedBlockId = nil
                                                retiringFocusedBlockId = nil
                                                isTitleFocused = false
                                                IOSKeyboard.dismiss()
                                            } else if let last = blocks.last, last.isEditableTextBlock && last.content.isEmpty {
                                                focusBlock(last.id, utf16Offset: 0)
                                            } else {
                                                let b = store.insertBlock(in: document.id, after: blocks.last?.id)
                                                focusBlock(b.id, utf16Offset: 0)
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, hasCardSurface ? 20 : 18)
                            .padding(.top, segment.startsPage ? (hasCardSurface ? 22 : 10) : 0)
                            .padding(.bottom, segment.endsPage ? (hasCardSurface ? 22 : 10) : 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                if hasCardSurface {
                                    outline
                                        .fill(pageSurfaceColor)
                                        .overlay(
                                            RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageInkColor)
                                                .clipShape(outline)
                                        )
                                        .overlay(
                                            outline
                                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                                .padding(.top, segment.startsPage ? 0 : -1)
                                                .padding(.bottom, segment.endsPage ? 0 : -1)
                                                .clipped()
                                        )
                                }
                            }
                            .environment(\.colorScheme, paperColorScheme)
                        }
                        .id(segIdx)
                        .onAppear {
                            scrollState.mountedChunks.insert(segIdx)
                            if let jump = scrollState.pendingJump, jump.index == segIdx {
                                scrollState.pendingJump = nil
                                refineJump(to: jump.target, proxy: proxy, reading: jump.reading)
                            }
                        }
                        .onDisappear { scrollState.mountedChunks.remove(segIdx) }
                    }
                }
                .padding(.horizontal, hasCardSurface ? 12 : 0)
                .padding(.top, 8)
                .padding(.bottom, 160)
                .containerRelativeFrame(.horizontal)
                .background(
                    IOSScrollControllerBridge(
                        documentId: document.id,
                        hasExplicitScrollTarget: pendingScrollBlockId != nil,
                        scrollState: scrollState
                    )
                )
            }
            .onChange(of: document.id) { oldId, _ in
                scrollState.pendingJump = nil
                scrollState.mountedChunks.removeAll()
                store.flushPendingTextEdit()
                focusedBlockId = nil
                retiringFocusedBlockId = nil
                DocumentScrollPositionStore.shared.save(offset: scrollState.currentScrollY, for: oldId, immediate: true)
            }
            .onDisappear {
                store.flushPendingTextEdit()
                DocumentScrollPositionStore.shared.save(offset: scrollState.currentScrollY, for: document.id, immediate: true)
            }
            .scrollDismissesKeyboard(.interactively)
            .iosEditorNoScrollEdgeEffect()
            .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: reduceMotion)
            .onChange(of: readingJumpID) { _, target in
                guard let target else { return }
                readingJumpID = nil
                guard visibleBlocks.contains(where: { $0.id == target }) else { return }
                scrollToBlock(target, in: segments, proxy: proxy, reading: true)
            }
            .onChange(of: pendingScrollBlockId) { _, target in
                guard let target else { return }
                scrollToBlock(target, in: segments, proxy: proxy, reading: false)
                if let blk = visibleBlocks.first(where: { $0.id == target }), blk.isEditableTextBlock {
                    focusBlock(target, utf16Offset: blk.content.utf16.count)
                } else {
                    store.activeBlockId = target
                }
                pendingScrollBlockId = nil
            }
        }
    }

    private func scrollToBlock(_ target: String, in chunks: [EditorChunk],
                               proxy: ScrollViewProxy, reading: Bool) {
        guard let index = chunks.firstIndex(where: { $0.blocks.contains { $0.id == target } }) else { return }
        if scrollState.mountedChunks.contains(index) {
            scrollState.pendingJump = nil
            refineJump(to: target, proxy: proxy, reading: reading)
        } else {
            // The block anchor only exists once this lazy child appears.
            scrollState.pendingJump = (index, target, reading)
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private func refineJump(to target: String, proxy: ScrollViewProxy, reading: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            proxy.scrollTo(target, anchor: reading ? .top : .center)
        } completion: {
            if reading && UIAccessibility.isVoiceOverRunning { accessibilityHeadingID = target }
        }
    }

    private struct IOSScrollControllerBridge: UIViewRepresentable {
        let documentId: String
        let hasExplicitScrollTarget: Bool
        let scrollState: IOSScrollStateBox

        func makeCoordinator() -> Coordinator {
            Coordinator(scrollState: scrollState)
        }

        final class BridgeUIView: UIView {
            var onWindowAttach: (() -> Void)?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil {
                    onWindowAttach?()
                }
            }
        }

        func makeUIView(context: Context) -> BridgeUIView {
            let v = BridgeUIView(frame: .zero)
            v.isHidden = true
            v.isUserInteractionEnabled = false
            let coord = context.coordinator
            v.onWindowAttach = { [weak v, weak coord] in
                guard let v, let coord else { return }
                coord.attachIfNeeded(to: v, documentId: coord.pendingDocId, hasExplicitScrollTarget: coord.pendingHasExplicitTarget)
            }
            return v
        }

        func updateUIView(_ uiView: BridgeUIView, context: Context) {
            context.coordinator.pendingDocId = documentId
            context.coordinator.pendingHasExplicitTarget = hasExplicitScrollTarget
            context.coordinator.attachIfNeeded(to: uiView, documentId: documentId, hasExplicitScrollTarget: hasExplicitScrollTarget)
        }

        @MainActor
        final class Coordinator: NSObject {
            let scrollState: IOSScrollStateBox
            private weak var scrollView: UIScrollView?
            private var offsetObserver: NSKeyValueObservation?
            private var lastRestoredDocId: String?
            var pendingDocId: String = ""
            var pendingHasExplicitTarget: Bool = false

            init(scrollState: IOSScrollStateBox) {
                self.scrollState = scrollState
            }

            private func recordScrollPosition() {
                guard let sv = scrollView, !scrollState.activeDocumentId.isEmpty,
                      !scrollState.isRestoringScroll else { return }
                let y = max(0, Double(sv.contentOffset.y + sv.adjustedContentInset.top))
                scrollState.currentScrollY = y
                DocumentScrollPositionStore.shared.save(offset: y, for: scrollState.activeDocumentId)
            }

            func attachIfNeeded(to view: UIView, documentId: String, hasExplicitScrollTarget: Bool) {
                if scrollView == nil {
                    var cur: UIView? = view.superview
                    while let v = cur {
                        if let sv = v as? UIScrollView {
                            scrollView = sv
                            offsetObserver = sv.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                                // UIKit normally changes scroll geometry on the main thread.
                                // Record it inline there rather than scheduling another task per frame.
                                if Thread.isMainThread {
                                    MainActor.assumeIsolated { self?.recordScrollPosition() }
                                } else {
                                    Task { @MainActor [weak self] in self?.recordScrollPosition() }
                                }
                            }
                            break
                        }
                        cur = v.superview
                    }
                }

                guard let sv = scrollView else { return }
                guard lastRestoredDocId != documentId else { return }
                lastRestoredDocId = documentId
                scrollState.activeDocumentId = documentId

                guard !hasExplicitScrollTarget else {
                    scrollState.isRestoringScroll = false
                    return
                }
                let savedY = DocumentScrollPositionStore.shared.offset(for: documentId)
                scrollState.currentScrollY = savedY
                guard savedY > 1 else {
                    scrollState.isRestoringScroll = false
                    return
                }
                scrollState.isRestoringScroll = true
                DispatchQueue.main.async { [weak self, weak sv] in
                    guard let self, let sv, self.scrollState.activeDocumentId == documentId else { return }
                    let targetY = max(0, CGFloat(savedY) - sv.adjustedContentInset.top)
                    sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: false)
                    self.scrollState.isRestoringScroll = false
                }
            }
        }
    }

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

    // MARK: - Slash Command Menu (/)

    private struct IOSSlashCommandItem: Identifiable {
        let id: String
        let title: String
        let icon: String
        let keywords: String
        let run: () -> Void
    }

    private var slashCommandItems: [IOSSlashCommandItem] {
        let all: [IOSSlashCommandItem] = [
            IOSSlashCommandItem(id: "heading", title: "Heading", icon: "textformat.size.larger", keywords: "h1 h2 h3 heading") {
                applySlashBlockEdit { $0.textStyle = .heading }
            },
            IOSSlashCommandItem(id: "subtitle", title: "Subtitle", icon: "textformat.size", keywords: "subtitle h2") {
                applySlashBlockEdit { $0.textStyle = .subtitle }
            },
            IOSSlashCommandItem(id: "title", title: "Title", icon: "textformat", keywords: "title h1") {
                applySlashBlockEdit { $0.textStyle = .title }
            },
            IOSSlashCommandItem(id: "body", title: "Body Text", icon: "text.alignleft", keywords: "body paragraph text") {
                applySlashBlockEdit { $0.textStyle = .body; $0.listStyle = .none; $0.decoration = .none }
            },
            IOSSlashCommandItem(id: "todo", title: "Task Checkbox", icon: "checkmark.square", keywords: "task todo checkbox") {
                applySlashBlockEdit { blk in
                    blk.listStyle = .todo
                    if blk.task == nil { blk.task = TaskMetadata() }
                }
            },
            IOSSlashCommandItem(id: "bullet", title: "Bullet List", icon: "list.bullet", keywords: "bullet list") {
                applySlashBlockEdit { $0.listStyle = .bullet }
            },
            IOSSlashCommandItem(id: "numbered", title: "Numbered List", icon: "list.number", keywords: "number numbered list") {
                applySlashBlockEdit { $0.listStyle = .numbered }
            },
            IOSSlashCommandItem(id: "toggle", title: "Toggle List", icon: "chevron.right.square", keywords: "toggle collapse") {
                applySlashBlockEdit { $0.listStyle = .toggle }
            },
            IOSSlashCommandItem(id: "focus", title: "Focus Callout", icon: "text.quote", keywords: "focus quote callout") {
                applySlashBlockEdit { $0.decoration = .focus }
            },
            IOSSlashCommandItem(id: "card", title: "Block Card", icon: "rectangle.inset.filled", keywords: "block card box") {
                applySlashBlockEdit { $0.decoration = .block }
            },
            IOSSlashCommandItem(id: "page", title: "Page", icon: "doc.plaintext", keywords: "page subpage nested child doc") {
                convertSlashTargetToSubdocument(style: .pageRegular)
            },
            IOSSlashCommandItem(id: "pagecard", title: "Card", icon: "rectangle.on.rectangle", keywords: "card nested subpage box") {
                convertSlashTargetToSubdocument(style: .pageCard)
            },
            IOSSlashCommandItem(id: "table", title: "Table", icon: "tablecells", keywords: "table grid spreadsheet formula") {
                stripTrailingSlash()
                let target = slashTargetBlockId ?? store.activeBlockId
                let tableBlk = Block(documentId: document.id, kind: .table, content: "", tableData: TableData(rows: 3, columns: 3))
                _ = store.insertStructuredBlock(in: document.id, after: target, block: tableBlk, focusTrailingBody: false)
            },
            IOSSlashCommandItem(id: "collection", title: "Collection", icon: "tablecells.badge.ellipsis", keywords: "collection database kanban gallery") {
                stripTrailingSlash()
                insertDefaultCollection(after: slashTargetBlockId ?? store.activeBlockId)
            },
            IOSSlashCommandItem(id: "image", title: "Photo", icon: "photo", keywords: "image photo picture media") {
                stripTrailingSlash()
                if isKeyboardVisible {
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        showKeyboardPhotoPicker = true
                    }
                } else {
                    showPhotoPopover = true
                }
            },
            IOSSlashCommandItem(id: "voice", title: "Voice Recording", icon: "waveform", keywords: "voice audio record mic memo") {
                stripTrailingSlash()
                IOSKeyboard.dismiss()
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    if let target = store.voiceDestination(for: document.id) {
                        voiceRecordingTarget = target; showVoiceRecorder = true
                    }
                }
            },
            IOSSlashCommandItem(id: "code", title: "Code Block", icon: "chevron.left.forwardslash.chevron.right", keywords: "code snippet") {
                stripTrailingSlash()
                let target = slashTargetBlockId ?? store.activeBlockId
                let codeBlk = Block(documentId: document.id, kind: .code, content: "", codeLanguage: "auto")
                _ = store.insertStructuredBlock(in: document.id, after: target, block: codeBlk, focusTrailingBody: false)
            },
            IOSSlashCommandItem(id: "sep", title: "Separator", icon: "minus", keywords: "line divider separator hr") {
                stripTrailingSlash()
                store.insertOrUpdateSeparator(in: document.id, after: slashTargetBlockId ?? store.activeBlockId, style: document.style.separatorStyle)
            },
            IOSSlashCommandItem(id: "pagebreak", title: "Page Break", icon: "rectangle.split.1x2", keywords: "page break") {
                stripTrailingSlash()
                store.insertOrUpdateSeparator(in: document.id, after: slashTargetBlockId ?? store.activeBlockId, style: .pageBreak)
            },
            IOSSlashCommandItem(id: "style", title: "Document Style", icon: "paintbrush", keywords: "style theme paper backdrop") {
                stripTrailingSlash()
                IOSKeyboard.dismiss()
                styleSheetHeight = 396
                showStyleSheet = true
            },
            IOSSlashCommandItem(id: "dup", title: "Duplicate Block", icon: "plus.square.on.square", keywords: "duplicate copy") {
                stripTrailingSlash()
                if let id = slashTargetBlockId ?? store.activeBlockId { store.duplicateBlock(in: document.id, blockId: id) }
            },
            IOSSlashCommandItem(id: "del", title: "Delete Block", icon: "trash", keywords: "delete remove") {
                if let id = slashTargetBlockId ?? store.activeBlockId { store.deleteBlock(in: document.id, blockId: id) }
            }
        ]
        let q = slashQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.lowercased().contains(q) || $0.keywords.contains(q) }
    }

    private func insertDefaultCollection(after targetBlockId: String?) {
        let nameCol = CollectionColumn(title: "Title", type: .text, width: 160)
        let statusCol = CollectionColumn(title: "Status", type: .singleSelect, width: 115)
        let col = CollectionData(
            title: "New Collection",
            viewMode: .table,
            columns: [nameCol, statusCol],
            rows: [CollectionRow(values: [nameCol.id: "First Item", statusCol.id: "Active"])]
        )
        let block = Block(documentId: document.id, kind: .objectList, content: col.title, collectionData: col)
        _ = store.insertStructuredBlock(in: document.id, after: targetBlockId, block: block, focusTrailingBody: false)
    }

    private var iosSlashCommandMenu: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RoweIcon("command", size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
                Text(slashQuery.isEmpty ? "Commands" : "/\(slashQuery)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        isSlashMenuOpen = false
                    }
                } label: {
                    RoweIcon("xmark", size: 11, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.10)))
                }
                .accessibilityLabel("Close slash commands")
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 4)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(slashCommandItems) { cmd in
                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                cmd.run()
                                isSlashMenuOpen = false
                                slashQuery = ""
                            }
                        } label: {
                            HStack(spacing: 10) {
                                RoweIcon(cmd.icon, size: 14, weight: .medium)
                                    .foregroundStyle(cmd.id == "del" ? .red : .primary)
                                    .frame(width: 24)
                                Text(cmd.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(cmd.id == "del" ? .red : .primary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                }
            }
            .frame(maxHeight: 210)
        }
        .padding(12)
        .background(pageSurfaceColor.opacity(0.84), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .roweIOSGlassRoundedRect(radius: 22, interactive: false)
        .iosDragToDismiss {
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                isSlashMenuOpen = false
            }
        }
    }

    private func updateSlashTrigger(for text: String, blockId: String) {
        if let after = EditorSlashTrigger.query(in: text) {
            slashTargetBlockId = blockId
            slashQuery = after
            if !isSlashMenuOpen {
                IOSHaptics.shared.tap()
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    isSlashMenuOpen = true
                }
            }
            return
        }
        if isSlashMenuOpen {
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                isSlashMenuOpen = false
                slashQuery = ""
            }
        }
    }

    private func stripTrailingSlash() {
        guard let id = slashTargetBlockId ?? store.activeBlockId else { return }
        store.updateBlock(in: document.id, blockId: id) { blk in
            let suffix = "/" + slashQuery
            if blk.content == suffix {
                blk.content = ""
            } else if blk.content.hasSuffix(" " + suffix) {
                blk.content = String(blk.content.dropLast(suffix.count + 1))
            } else if blk.content.hasSuffix(suffix) {
                blk.content = String(blk.content.dropLast(suffix.count))
            }
        }
    }

    private func applySlashBlockEdit(_ mutate: @escaping (inout Block) -> Void) {
        stripTrailingSlash()
        guard let id = slashTargetBlockId ?? store.activeBlockId else { return }
        store.updateBlock(in: document.id, blockId: id, mutate)
    }

    // MARK: - Unified Mutually-Exclusive Bottom Chrome

    @ViewBuilder
    private var editorBottomChrome: some View {
        ZStack(alignment: .bottom) {
            if showVoiceRecorder, let target = voiceRecordingTarget, store.voiceDestination(for: document.id) == target {
                RoweCompactVoiceRecorderView(
                    store: store, target: target,
                    reduceMotion: reduceMotion,
                    onSave: { clip, bound in
                        guard bound.documentID == document.id, let b = store.insertCapturedVoice(bound,
                            after: store.activeBlockId ?? visibleBlocks.last?.id,
                            base64: clip.base64, duration: clip.durationSeconds, samples: clip.waveformSamples) else { return false }
                        IOSHaptics.shared.tap()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showVoiceRecorder = false
                        }
                        pendingScrollBlockId = b.id
                        return true
                    },
                    onCancel: {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showVoiceRecorder = false
                        }
                    }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .transition(.roweConvergeUnblur)
            } else if isSlashMenuOpen {
                iosSlashCommandMenu
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.roweConvergeUnblur)
            } else if showKeyboardPhotoPicker {
                docInlinePhotoPickerCard
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.roweConvergeUnblur)
            } else if isBlockSelectionMode {
                blockSelectionFormatSheet
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                morphingBottomBar
                    .padding(.horizontal, isKeyboardVisible ? 12 : 16)
                    .padding(.bottom, isKeyboardVisible ? 8 : 10)
            }
        }
        .animation(IOSTheme.microSpring(reduceMotion: reduceMotion), value: isKeyboardVisible)
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: isSlashMenuOpen)
        .animation(reduceMotion ? .none : .easeOut(duration: 0.16), value: isBlockSelectionMode)
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: showVoiceRecorder)
        .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: showKeyboardPhotoPicker)
    }

    /// Clean, mutually-exclusive bottom toolbar:
    /// - When keyboard is expanded: ONLY the scrollable formatting pill + keyboard dismiss circle are mounted.
    /// - When keyboard is hidden: ONLY the 3-icon resting pill + photo/mic/insert circular buttons are mounted.
    /// Strictly conditional rendering prevents iOS 26 Liquid Glass from ghost-rendering hidden opacity(0) circles.
    @ViewBuilder
    private var morphingBottomBar: some View {
        let barHeight: CGFloat = 46

        if isKeyboardVisible {
            HStack(spacing: 10) {
                keyboardFormattingScrollContent
                    .frame(height: barHeight)
                    .frame(maxWidth: .infinity)
                    .roweIOSGlassCapsule(interactive: true)

                Button {
                    IOSHaptics.shared.tap()
                    focusedBlockId = nil
                    retiringFocusedBlockId = nil
                    isTitleFocused = false
                    isKeyboardVisible = false
                    IOSKeyboard.dismiss()
                } label: {
                    RoweIcon("keyboard.chevron.compact.down", size: 16, weight: .semibold)
                        .foregroundStyle(.primary)
                        .frame(width: barHeight, height: barHeight)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Dismiss keyboard")
                .buttonStyle(RowePressScaleStyle())
                .roweIOSGlass(in: Circle(), interactive: true)
            }
            .frame(height: barHeight)
            .transition(.opacity)
        } else {
            IOSGlassMorphContainer(spacing: 12) {
                HStack(alignment: .bottom, spacing: 10) {
                    if showInsertMenu {
                        docInsertActionGridCard
                            .roweIOSGlassMorphID("docBarMorph", in: docBottomBarNS)
                            .roweIOSGlassTransitionMatchedGeometry()
                    } else {
                        restingDocActionPillContent
                            .frame(height: barHeight)
                            .roweIOSGlassCapsule(interactive: true)
                            .roweIOSGlassMorphID("docBarMorph", in: docBottomBarNS)
                            .roweIOSGlassTransitionMatchedGeometry()

                        Spacer(minLength: 0)

                        IOSCompactImagePicker(
                            clipShape: Circle(),
                            isPresented: $showPhotoPopover,
                            label: {
                                Button {
                                    IOSHaptics.shared.tap()
                                    showPhotoPopover.toggle()
                                } label: {
                                    RoweIcon("photo", size: 16.5, weight: .medium)
                                        .foregroundStyle(.primary)
                                        .frame(width: barHeight, height: barHeight)
                                        .contentShape(Circle())
                                }
                                .accessibilityLabel("Choose photo")
                                .buttonStyle(.plain)
                            },
                            onSelection: { item in
                                handlePickedPhotoItem(item)
                            },
                            onCaptureImage: { image in
                                handleCapturedPhotoImage(image)
                            }
                        )
                        .roweIOSGlassTransitionMaterialize()

                        Button {
                            IOSHaptics.shared.tap()
                            IOSKeyboard.dismiss()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                if let target = store.voiceDestination(for: document.id) {
                                    voiceRecordingTarget = target; showVoiceRecorder = true
                                }
                            }
                        } label: {
                            RoweIcon("mic.fill", size: 16, weight: .medium)
                                .foregroundStyle(.primary)
                                .frame(width: barHeight, height: barHeight)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("Record voice note")
                        .buttonStyle(.plain)
                        .roweIOSGlass(in: Circle(), interactive: true)
                        .roweIOSGlassTransitionMaterialize()
                    }

                    docInsertToggleButton(barHeight: barHeight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .bottom)
            .animation(insertMenuMorphSpring, value: showInsertMenu)
            .transition(.opacity)
        }
    }

    private func docInsertToggleButton(barHeight: CGFloat) -> some View {
        let isDark = appColorScheme == .dark
        let accentFill = Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
        let closedInk: Color = store.settings.accentColor.prefersDarkForeground(isDark: isDark) ? .black : .white

        return RoweIconActionButton {
            IOSHaptics.shared.tap()
            IOSKeyboard.dismiss()
            withAnimation(insertMenuMorphSpring) {
                showInsertMenu.toggle()
            }
        } label: { activation in
            RoweKineticIcon("plus", size: 19, weight: .semibold, trigger: activation, authoredOnly: true)
                .foregroundStyle(showInsertMenu ? Color.primary : closedInk)
                .rotationEffect(.degrees(showInsertMenu ? 45 : 0))
                .frame(width: barHeight, height: barHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .roweIOSGlass(in: Circle(), interactive: true, tint: showInsertMenu ? nil : accentFill)
        .roweIOSGlassMorphID("docToggleMorph", in: docBottomBarNS)
        .matchedTransitionSource(id: "editor-insert", in: editorSheetNS)
        .accessibilityLabel(showInsertMenu ? "Close insert menu" : "Insert block")
    }

    private var docInsertActionGridCard: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        return LazyVGrid(columns: cols, spacing: 12) {
            docInsertGridTile("Heading", icon: "textformat.size.larger") {
                quickInsertBlock(textStyle: .heading)
            }
            docInsertGridTile("To-Do", icon: "checkmark.square") {
                quickInsertBlock(listStyle: .todo)
            }
            docInsertGridTile("Bullet", icon: "list.bullet") {
                quickInsertBlock(listStyle: .bullet)
            }
            docInsertGridTile("Numbered", icon: "list.number") {
                quickInsertBlock(listStyle: .numbered)
            }
            docInsertGridTile("Toggle", icon: "chevron.right.square") {
                quickInsertBlock(listStyle: .toggle)
            }
            docInsertGridTile("Quote", icon: "text.quote") {
                quickInsertBlock(decoration: .focus)
            }
            docInsertGridTile("Code", icon: "chevron.left.forwardslash.chevron.right") {
                quickInsertBlock(kind: .code)
            }
            docInsertGridTile("Box", icon: "rectangle.portrait.on.rectangle.portrait") {
                quickInsertBlock(decoration: .block)
            }
            docInsertGridTile("Page", icon: "doc.plaintext") {
                insertSubdocument(style: .pageRegular)
            }
            docInsertGridTile("Card", icon: "rectangle.on.rectangle") {
                insertSubdocument(style: .pageCard)
            }
            docInsertGridTile("Table", icon: "tablecells") {
                let tableBlk = Block(
                    documentId: document.id,
                    kind: .table,
                    content: "",
                    tableData: TableData(rows: 3, columns: 3)
                )
                let b = store.insertStructuredBlock(
                    in: document.id,
                    after: focusedBlockId ?? visibleBlocks.last?.id,
                    block: tableBlk,
                    focusTrailingBody: false
                )
                pendingScrollBlockId = b.id
            }
            docInsertGridTile("Divider", icon: "minus") {
                store.insertOrUpdateSeparator(
                    in: document.id,
                    after: focusedBlockId ?? visibleBlocks.last?.id,
                    style: document.style.separatorStyle
                )
            }
            docInsertGridTile("All Blocks", icon: "square.grid.2x2", opensSheet: true) {
                showInsertSheet = true
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .roweIOSGlassRoundedRect(radius: 28, interactive: false)
    }

    private func docInsertGridTile(
        _ title: String,
        icon: String,
        opensSheet: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            IOSHaptics.shared.tap()
            withAnimation(insertMenuMorphSpring) {
                showInsertMenu = false
            }
            if opensSheet {
                action()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    action()
                }
            }
        } label: {
            VStack(spacing: 6) {
                RoweIcon(icon, size: 19, weight: .medium)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .roweIOSGlass(
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous),
                        interactive: true
                    )

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var keyboardFormattingScrollContent: some View {
        let blockFormatDisabled = isTitleFocused
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                Button {
                    IOSHaptics.shared.tap()
                    IOSKeyboard.dismiss()
                    showInsertSheet = true
                } label: {
                    RoweIcon("plus.circle.fill", size: 17, weight: .semibold)
                }
                .accessibilityLabel("Insert block")

                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        showKeyboardPhotoPicker = true
                    }
                } label: {
                    RoweIcon("photo", size: 15, weight: .medium)
                }
                .accessibilityLabel("Choose photo")

                Button {
                    IOSHaptics.shared.tap()
                    IOSKeyboard.dismiss()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                        if let target = store.voiceDestination(for: document.id) {
                            voiceRecordingTarget = target; showVoiceRecorder = true
                        }
                    }
                } label: {
                    RoweIcon("waveform", size: 15, weight: .medium)
                }
                .accessibilityLabel("Record voice note")

                Button {
                    IOSHaptics.shared.tap()
                    store.toggleStyleFlagOnSelectionOrBlocks(in: document.id, flag: "bold")
                } label: {
                    Text("B").font(.system(size: 15, weight: .bold))
                }
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    store.toggleStyleFlagOnSelectionOrBlocks(in: document.id, flag: "italic")
                } label: {
                    Text("I").font(.system(size: 15, weight: .medium)).italic()
                }
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    store.toggleStyleFlagOnSelectionOrBlocks(in: document.id, flag: "strike")
                } label: {
                    Text("S").font(.system(size: 15, weight: .medium)).strikethrough()
                }
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    store.toggleStyleFlagOnSelectionOrBlocks(in: document.id, flag: "code")
                } label: {
                    RoweIcon("chevron.left.forwardslash.chevron.right", size: 14, weight: .medium)
                }
                .accessibilityLabel("Toggle inline code")
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    updateTargetBlocks {
                        $0.listStyle = ($0.listStyle == .todo) ? .none : .todo
                        if $0.listStyle == .todo && $0.task == nil { $0.task = TaskMetadata() }
                    }
                } label: {
                    RoweIcon("checkmark.square", size: 15, weight: .medium)
                }
                .accessibilityLabel("Toggle checklist")
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    updateTargetBlocks { $0.indentLevel = max(0, $0.indentLevel - 1) }
                } label: {
                    RoweIcon("decrease.indent", size: 15, weight: .medium)
                }
                .accessibilityLabel("Decrease indent")
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    updateTargetBlocks { $0.indentLevel = min(8, $0.indentLevel + 1) }
                } label: {
                    RoweIcon("increase.indent", size: 15, weight: .medium)
                }
                .accessibilityLabel("Increase indent")
                .disabled(blockFormatDisabled)
                .opacity(blockFormatDisabled ? 0.35 : 1.0)

                Button {
                    IOSHaptics.shared.tap()
                    store.undo(in: document.id)
                } label: {
                    RoweIcon("arrow.uturn.backward", size: 15, weight: .medium)
                }
                .accessibilityLabel("Undo")

                Button {
                    IOSHaptics.shared.tap()
                    store.redo(in: document.id)
                } label: {
                    RoweIcon("arrow.uturn.forward", size: 15, weight: .medium)
                }
                .accessibilityLabel("Redo")
            }
            .foregroundStyle(.primary)
            .scrollTargetLayout()
            .padding(.horizontal, 15)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private var restingDocActionPillContent: some View {
        HStack(spacing: 4) {
            Button {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                styleSheetHeight = 436
                styleSheetDetent = .height(436)
                showStyleSheet = true
            } label: {
                RoweIcon("paintbrush", size: 17, weight: .medium)
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Document style")
            .buttonStyle(.plain)
            .matchedTransitionSource(id: "editor-style", in: editorSheetNS)

            RoweIconActionButton {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                isBlockSelectionMode = true
                if let id = store.activeBlockId ?? visibleBlocks.first?.id {
                    store.selectSingleBlock(id)
                }
            } label: { activation in
                RoweKineticIcon("textformat", size: 17, weight: .medium, trigger: activation, authoredOnly: true)
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Select blocks")
            .buttonStyle(.plain)

            Button {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                showTOCSheet = true
            } label: {
                RoweIcon("list.bullet.indent", size: 17, weight: .medium)
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Table of contents")
            .buttonStyle(.plain)
            .matchedTransitionSource(id: "editor-toc", in: editorSheetNS)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
    }

    private var docInlinePhotoPickerCard: some View {
        Group {
            if showDocInlineCamera {
                IOSInlineCameraView(
                    onCapture: { captured in
                        handleCapturedPhotoImage(captured)
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showDocInlineCamera = false
                            showKeyboardPhotoPicker = false
                        }
                    },
                    onBack: {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            showDocInlineCamera = false
                        }
                    }
                )
            } else {
                PhotosPicker("", selection: $keyboardSelectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .photosPickerDisabledCapabilities(.collectionNavigation)
                    .photosPickerAccessoryVisibility(.hidden)
                    .overlay(alignment: .topLeading) {
                        docPhotoOverlayButton(.close) {
                            IOSHaptics.shared.tap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                showKeyboardPhotoPicker = false
                            }
                        }
                        .padding(10)
                    }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 8) {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                docPhotoOverlayButton(.camera) {
                                    IOSHaptics.shared.tap()
                                    withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                                        showDocInlineCamera = true
                                    }
                                }
                            }
                            docPhotoOverlayButton(.expandPhotos) {
                                IOSHaptics.shared.tap()
                                expandKeyboardPhotoPicker = true
                            }
                        }
                        .padding(10)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 256)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .roweIOSGlassRoundedRect(radius: 24, interactive: false)
        .iosDragToDismiss {
            withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                showDocInlineCamera = false
                showKeyboardPhotoPicker = false
            }
        }
        .onAppear {
            Task { await IOSPhotoLibraryPermission.ensureAuthorized() }
        }
    }

    @ViewBuilder
    private func docPhotoOverlayButton(_ item: IOSMediaIconAction, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            RoweIcon(item.symbol, size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel(Text(item.title))
        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
        }
    }

    private func handlePickedPhotoItem(_ item: PhotosPickerItem) {
        let targetId = store.activeBlockId ?? visibleBlocks.last?.id
        let docId = document.id
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let b64 = await Task.detached(priority: .userInitiated) {
                IOSImageEncoding.compressDataToBase64(data)
            }.value
            guard let b64 else { return }
            IOSHaptics.shared.tap()
            let inserted = store.insertImageBlock(in: docId, after: targetId, imageBase64: b64)
            pendingScrollBlockId = inserted.id
        }
    }

    private func handleCapturedPhotoImage(_ image: UIImage) {
        let targetId = store.activeBlockId ?? visibleBlocks.last?.id
        let docId = document.id
        Task {
            let b64 = await Task.detached(priority: .userInitiated) {
                IOSImageEncoding.compressToBase64(image)
            }.value
            guard let b64 else { return }
            IOSHaptics.shared.tap()
            let inserted = store.insertImageBlock(in: docId, after: targetId, imageBase64: b64)
            pendingScrollBlockId = inserted.id
        }
    }

    private var insertContentSheet: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 0) {
            HStack {
                Text("Insert Block")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    showInsertSheet = false
                } label: {
                    RoweIcon("xmark", size: 12, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Close insert menu")
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // Text & Lists (6 balanced items = 2x3 grid)
                    VStack(alignment: .leading, spacing: 8) {
                        insertSectionLabel("TEXT & LISTS")
                        LazyVGrid(columns: cols, spacing: 10) {
                            insertTile("Heading", icon: "textformat.size.larger") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", textStyle: .heading))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Task", icon: "checkmark.square") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", listStyle: .todo, task: TaskMetadata()))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Reminder", icon: "alarm") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", listStyle: .todo, task: TaskMetadata(scheduleDate: Date())))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Bullet", icon: "list.bullet") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", listStyle: .bullet))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Numbered", icon: "list.number") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", listStyle: .numbered))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Toggle", icon: "chevron.right.square") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", listStyle: .toggle))
                                pendingScrollBlockId = b.id
                            }
                        }
                    }

                    // Nested Documents (Pages & Cards)
                    VStack(alignment: .leading, spacing: 8) {
                        insertSectionLabel("NESTED PAGES")
                        HStack(spacing: 10) {
                            insertHeroTile("Page", subtitle: "Linked subpage row", icon: "doc.plaintext") {
                                insertSubdocument(style: .pageRegular)
                            }
                            insertHeroTile("Card", subtitle: "Rich preview card", icon: "rectangle.on.rectangle") {
                                insertSubdocument(style: .pageCard)
                            }
                        }
                    }

                    // Blocks & Structure (6 balanced items = 2x3 grid)
                    VStack(alignment: .leading, spacing: 8) {
                        insertSectionLabel("BLOCKS & STRUCTURE")
                        LazyVGrid(columns: cols, spacing: 10) {
                            insertTile("Callout", icon: "text.quote") {
                                let b = store.insertBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, content: "", decoration: .focus))
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Table", icon: "tablecells") {
                                let tableBlk = Block(documentId: document.id, kind: .table, content: "", tableData: TableData(rows: 3, columns: 3))
                                let b = store.insertStructuredBlock(in: document.id, after: store.activeBlockId, block: tableBlk, focusTrailingBody: false)
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Collection", icon: "tablecells.badge.ellipsis") {
                                insertDefaultCollection(after: store.activeBlockId)
                                if let id = store.activeBlockId { pendingScrollBlockId = id }
                            }
                            insertTile("Code", icon: "chevron.left.forwardslash.chevron.right") {
                                let b = store.insertStructuredBlock(in: document.id, after: store.activeBlockId, block: Block(documentId: document.id, kind: .code, content: "", codeLanguage: "swift"), focusTrailingBody: false)
                                pendingScrollBlockId = b.id
                            }
                            insertTile("Divider", icon: "minus") {
                                store.insertOrUpdateSeparator(in: document.id, after: store.activeBlockId, style: document.style.separatorStyle)
                            }
                            insertTile("Page Break", icon: "rectangle.split.1x2") {
                                store.insertOrUpdateSeparator(in: document.id, after: store.activeBlockId, style: .pageBreak)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 22)
            }
        }
        .tint(.primary)
    }

    private func insertSectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.leading, 2)
    }

    private func insertHeroTile(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            showInsertSheet = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                action()
            }
        } label: {
            HStack(spacing: 11) {
                RoweIcon(icon, size: 17, weight: .medium)
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.065))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func insertTile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            showInsertSheet = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                action()
            }
        } label: {
            VStack(spacing: 7) {
                RoweIcon(icon, size: 16.5, weight: .medium)
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(RowePressScaleStyle())
    }

    /// Floating Liquid Glass Block Format Card with pull-down grabber bar & drag-to-dismiss.
    private var blockSelectionFormatSheet: some View {
        let currentActive = activeBlock
        return VStack(spacing: 10) {
            Capsule()
                .fill(Color.primary.opacity(0.26))
                .frame(width: 38, height: 4.5)
                .padding(.top, -4)
                .padding(.bottom, 2)

            HStack(spacing: 8) {
                formatStyleBtn("Heading", active: currentActive?.textStyle == .heading) {
                    updateTargetBlocks { $0.textStyle = .heading }
                }
                formatStyleBtn("Body", active: currentActive?.textStyle == .body) {
                    updateTargetBlocks { $0.textStyle = .body }
                }
                formatStyleBtn("Page", icon: "doc.plaintext", active: currentActive?.textStyle == .pageRegular) {
                    convertTargetBlocksToSubdocument(style: .pageRegular)
                }
                Menu {
                    Button("Title") { updateTargetBlocks { $0.textStyle = .title } }
                    Button("Subtitle") { updateTargetBlocks { $0.textStyle = .subtitle } }
                    Button("Strong") { updateTargetBlocks { $0.textStyle = .strong } }
                    Button("Caption") { updateTargetBlocks { $0.textStyle = .caption } }
                    Button("Card") { convertTargetBlocksToSubdocument(style: .pageCard) }
                } label: {
                    Text("More…")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
            }

            HStack(spacing: 8) {
                formatIconTile("checkmark.square", title: "Toggle checklist", active: currentActive?.listStyle == .todo) {
                    updateTargetBlocks {
                        $0.listStyle = ($0.listStyle == .todo) ? .none : .todo
                        if $0.listStyle == .todo && $0.task == nil { $0.task = TaskMetadata() }
                    }
                }
                formatIconTile("arrowtriangle.right.fill", title: "Toggle collapsible list", active: currentActive?.listStyle == .toggle) {
                    updateTargetBlocks { $0.listStyle = ($0.listStyle == .toggle) ? .none : .toggle }
                }
                formatIconTile("list.bullet", title: "Toggle bulleted list", active: currentActive?.listStyle == .bullet) {
                    updateTargetBlocks { $0.listStyle = ($0.listStyle == .bullet) ? .none : .bullet }
                }
                formatIconTile("list.number", title: "Toggle numbered list", active: currentActive?.listStyle == .numbered) {
                    updateTargetBlocks { $0.listStyle = ($0.listStyle == .numbered) ? .none : .numbered }
                }
                formatIconTile("decrease.indent", title: "Decrease indent", active: false) {
                    updateTargetBlocks { $0.indentLevel = max(0, $0.indentLevel - 1) }
                }
                formatIconTile("increase.indent", title: "Increase indent", active: false) {
                    updateTargetBlocks { $0.indentLevel = min(8, $0.indentLevel + 1) }
                }
            }

            HStack(spacing: 8) {
                RoweIconActionButton {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: -1)
                    }
                } label: { activation in
                    RoweKineticIcon("arrow.up", size: 15, weight: .semibold, trigger: activation, authoredOnly: true)
                        .frame(width: 42, height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Move selected blocks up")
                .buttonStyle(RowePressScaleStyle())

                RoweIconActionButton {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.microSpring(reduceMotion: reduceMotion)) {
                        store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: 1)
                    }
                } label: { activation in
                    RoweKineticIcon("arrow.down", size: 15, weight: .semibold, trigger: activation, authoredOnly: true)
                        .frame(width: 42, height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Move selected blocks down")
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    updateTargetBlocks { $0.decoration = ($0.decoration == .focus) ? .none : .focus }
                } label: {
                    HStack(spacing: 5) {
                        Capsule().fill(Color.primary).frame(width: 2.5, height: 16)
                        Text("Focus").font(.system(size: 14, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(activeBlock?.decoration == .focus ? 0.18 : 0.08))
                    )
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    updateTargetBlocks { $0.decoration = ($0.decoration == .block) ? .none : .block }
                } label: {
                    Text("Card")
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.primary.opacity(activeBlock?.decoration == .block ? 0.18 : 0.08))
                        )
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    showColorSheet = true
                } label: {
                    Circle()
                        .fill(Color(hex: (activeBlock?.color ?? .primary).hex))
                        .frame(width: 26, height: 26)
                        .padding(4)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center),
                                    lineWidth: 3
                                )
                        )
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(RowePressScaleStyle())

                Menu {
                    Button(roweTitle: Text("Copy Text"), symbol: "doc.on.doc") {
                        let text = visibleBlocks.filter { store.selectedBlockIds.contains($0.id) }.map(\.content).joined(separator: "\n")
                        UIPasteboard.general.string = text
                    }
                    Button(roweTitle: Text("Duplicate"), symbol: "plus.square.on.square") {
                        store.duplicateBlocks(in: document.id, blockIds: store.selectedBlockIds)
                    }
                    Divider()
                    Button(roweTitle: Text("Delete Selected"), symbol: "trash", role: .destructive) {
                        IOSHaptics.shared.destructive()
                        store.deleteBlocks(in: document.id, blockIds: store.selectedBlockIds)
                        exitBlockSelection()
                    }
                } label: {
                    RoweMoreArtwork(store: store, label: "Selected block actions")
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
            }
            .foregroundStyle(.primary)
        }
        .padding(14)
        .roweIOSGlassRoundedRect(radius: 26, interactive: false)
        .iosDragToDismiss { exitBlockSelection() }
    }

    private func formatStyleBtn(_ title: String, icon: String? = nil, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                if let icon { RoweIcon(icon, size: 13) }
                Text(title).font(.system(size: 14.5, weight: active ? .bold : .medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.16) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(active ? Color.accentColor : Color.clear, lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func formatIconTile(_ icon: String, title: LocalizedStringKey, active: Bool, action: @escaping () -> Void) -> some View {
        RoweIconActionButton {
            IOSHaptics.shared.tap()
            action()
        } label: { activation in
            RoweKineticIcon(icon, size: 15, weight: .medium, trigger: activation, authoredOnly: true)
                .foregroundStyle(active ? Color.accentColor : .primary)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08))
                )
        }
        .accessibilityLabel(Text(title))
        .buttonStyle(RowePressScaleStyle())
    }

    // MARK: - Zero-Knowledge Locked Note Cover

    private var lockedCoverView: some View {
        VStack(spacing: 18) {
            Spacer()
            RoweIsometricEmptyStateView(
                kind: .vaultLock,
                title: "Locked Document",
                subtitleHeadline: "Locked with zero-knowledge PIN.",
                message: "Encrypted on your device with AES-256-GCM. Enter your PIN to unlock.",
                actionTitle: "Enter PIN to Unlock",
                isPaused: reduceMotion
            ) {
                store.pinPromptRequest = .unlockDocument(docId: document.id)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Supporting Sheets

    private var tocSheet: some View {
        let headings = document.blocks.filter { $0.deletedAt == nil && $0.isHeadingForTOC }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Table of Contents")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)
                if !headings.isEmpty {
                    Text("\(headings.count)")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    showTOCSheet = false
                } label: {
                    RoweIcon("xmark", size: 12, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Close table of contents")
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            if headings.isEmpty {
                Spacer(minLength: 8)
                RoweIsometricEmptyStateView(
                    kind: .outlineEmpty,
                    title: "No headings yet.",
                    subtitleHeadline: "Add a title or heading.",
                    message: "Titles, headings, and subpages automatically build your outline.",
                    isPaused: reduceMotion
                )
                Spacer(minLength: 16)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(Array(headings.enumerated()), id: \.element.id) { idx, h in
                            tocRow(for: h)
                            if idx < headings.count - 1 {
                                Divider()
                                    .opacity(0.5)
                                    .padding(.leading, 14)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                            )
                    )
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
            }
        }
        .tint(.primary)
    }

    private func tocLevel(for style: BlockTextStyle) -> Int {
        switch style {
        case .title, .pageRegular, .pageCard: return 0
        case .subtitle: return 1
        default: return 2
        }
    }

    @ViewBuilder
    private func tocLevelIndicator(level: Int) -> some View {
        if level == 0 {
            Circle()
                .fill(Color.primary.opacity(0.75))
                .frame(width: 5.5, height: 5.5)
        } else if level == 1 {
            Circle()
                .strokeBorder(Color.primary.opacity(0.45), lineWidth: 1.2)
                .frame(width: 5.5, height: 5.5)
        } else {
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.primary.opacity(0.32))
                .frame(width: 6, height: 1.5)
        }
    }

    private func tocRow(for h: Block) -> some View {
        let level = tocLevel(for: h.textStyle)
        let fontSize: CGFloat = level == 0 ? 15 : (level == 1 ? 14 : 13.5)
        let fontWeight: Font.Weight = level == 0 ? .semibold : (level == 1 ? .medium : .regular)
        let textColor: Color = level == 0 ? .primary : (level == 1 ? .primary.opacity(0.86) : .secondary)

        return Button {
            IOSHaptics.shared.tap()
            // Reading navigation must not become a caret request.
            tocSelectionAfterDismissal = h.id
            focusedBlockId = nil
            retiringFocusedBlockId = nil
            isTitleFocused = false
            store.caretRequest = nil
            showTOCSheet = false
        } label: {
            HStack(spacing: 10) {
                if level > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5, height: 18)
                        .padding(.leading, CGFloat(level - 1) * 14 + 4)
                }
                tocLevelIndicator(level: level)
                Text(h.content.isEmpty ? "Untitled Section" : h.content)
                    .font(.system(size: fontSize, weight: fontWeight))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                RoweIcon("chevron.right", size: 10, weight: .semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var colorPickerSheet: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Block Color")
                    .font(.headline)
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    showColorSheet = false
                } label: {
                    RoweIcon("xmark", size: 12, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Close color picker")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                ForEach(BlockColor.allCases, id: \.self) { color in
                    Button {
                        IOSHaptics.shared.tap()
                        store.applyColorToSelectionOrBlocks(in: document.id, color: color)
                        showColorSheet = false
                    } label: {
                        Circle()
                            .fill(color == .primary ? Color.primary : Color(hex: color.hex))
                            .frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, 20)
            Spacer()
        }
    }

    // MARK: - Helpers

    private func toggleSelection(for blockId: String) {
        IOSHaptics.shared.toggle()
        store.toggleBlockSelection(blockId)
        if store.selectedBlockIds.isEmpty {
            isBlockSelectionMode = false
        }
    }

    private func exitBlockSelection() {
        IOSHaptics.shared.tap()
        isBlockSelectionMode = false
        store.clearBlockSelection()
    }

    private func updateTargetBlocks(_ mutate: (inout Block) -> Void) {
        let targets: Set<String> = store.selectedBlockIds.isEmpty
            ? ((store.activeBlockId ?? visibleBlocks.first?.id).map { [$0] } ?? [])
            : store.selectedBlockIds
        guard !targets.isEmpty else { return }
        store.mutateBlocks(in: document.id) { blocks in
            for i in blocks.indices where targets.contains(blocks[i].id) {
                mutate(&blocks[i])
            }
        }
    }

    @ViewBuilder
    private var breadcrumbBar: some View {
        let ancestors = store.ancestorChain(for: document.id)
        if ancestors.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(ancestors.enumerated()), id: \.element.id) { idx, anc in
                        if idx > 0 {
                            RoweIcon("chevron.right", size: 9.5, weight: .semibold)
                                .foregroundStyle(pageInkColor.opacity(0.35))
                        }
                        if idx < ancestors.count - 1 {
                            Button {
                                navigateToDocument(anc.id)
                            } label: {
                                Text(anc.displayTitle)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(pageInkColor.opacity(0.72))
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule()
                                            .fill(pageInkColor.opacity(appColorScheme == .dark ? 0.12 : 0.07))
                                    )
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(RowePressScaleStyle())
                        } else {
                            Text(anc.displayTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(pageInkColor)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 6)
                        }
                    }
                }
            }
            .padding(.bottom, 2)
        }
    }

    @ViewBuilder
    private var documentBackdrop: some View {
        if let img = cachedCustomBackdropImage {
            GeometryReader { geo in
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        } else if let cover = document.style.coverImageName {
            IOSCoverArtwork(artworkName: cover, fullSize: true)
        } else if document.style.backdropKind == .solid, let first = displayStyle.backdropColorsHex.first {
            Color(hex: first)
        } else if displayStyle.backdropColorsHex.count >= 2 {
            LinearGradient(
                colors: displayStyle.backdropColorsHex.map(Color.init(hex:)),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            ZStack {
                pageSurfaceColor
                RowePaperPatternOverlay(pattern: document.style.paperPattern, inkColor: pageInkColor)
            }
        }
    }
}

// MARK: - Isolated iOS Block Row (Prevents Cross-Block Re-evaluation on Every Keystroke)

private struct IOSBlockRowView: View, Equatable {
    let store: WorkspaceStore
    let documentId: String
    let documentStyle: DocumentStyle
    let block: Block
    let childDocument: RoweDocument?
    let childSubdocCount: Int
    let listNumberIndex: Int
    let isSingleBlockDoc: Bool
    let isSelected: Bool
    let isFocused: Bool
    let isRetiringFocused: Bool
    let isBlockSelectionMode: Bool
    let targetedCaretRequest: BlockCaretRequest?
    let pageInkColor: Color
    let accentColorChoice: AccentColorChoice
    let isDarkAppearance: Bool
    let reduceMotion: Bool
    let largeDocumentImages: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.documentId == rhs.documentId &&
        lhs.documentStyle == rhs.documentStyle &&
        lhs.block == rhs.block &&
        lhs.childDocument?.id == rhs.childDocument?.id &&
        lhs.childDocument?.title == rhs.childDocument?.title &&
        lhs.childDocument?.updatedAt == rhs.childDocument?.updatedAt &&
        lhs.childSubdocCount == rhs.childSubdocCount &&
        lhs.listNumberIndex == rhs.listNumberIndex &&
        lhs.isSingleBlockDoc == rhs.isSingleBlockDoc &&
        lhs.isSelected == rhs.isSelected &&
        lhs.isFocused == rhs.isFocused &&
        lhs.isRetiringFocused == rhs.isRetiringFocused &&
        lhs.isBlockSelectionMode == rhs.isBlockSelectionMode &&
        lhs.targetedCaretRequest?.id == rhs.targetedCaretRequest?.id &&
        lhs.accentColorChoice == rhs.accentColorChoice &&
        lhs.isDarkAppearance == rhs.isDarkAppearance &&
        lhs.reduceMotion == rhs.reduceMotion &&
        lhs.largeDocumentImages == rhs.largeDocumentImages
    }

    var onToggleSelection: () -> Void
    var onEnterBlockSelection: () -> Void
    var onExitBlockSelection: () -> Void
    var onTapToEdit: (Int) -> Void
    var onFocusChanged: (Bool) -> Void
    var onSyncFocusedToStoreActive: () -> Void
    var onSlashCheck: (String) -> Void
    var onPreviewImage: (String) -> Void
    var onOpenSubdocument: (String) -> Void
    var imageSharedNamespace: Namespace.ID

    @State private var activeTableCell: IOSTableCellCoord?
    @State private var renamingColId: String?
    @State private var renameColDraft: String = ""
    @FocusState private var focusedTableField: IOSTableCellCoord?
    @FocusState private var isCodeFocused: Bool
    @FocusState private var isCollectionFocused: Bool

    private static func encodePastedImageBase64(_ image: UIImage, maxDimension: CGFloat = 1280) -> String? {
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
        return resized.jpegData(compressionQuality: 0.75)?.base64EncodedString()
    }


    private var ink: Color {
        block.color == .primary ? pageInkColor : Color(hex: block.color.hex)
    }

    var body: some View {
        Group {
            switch block.kind {
            case .line:
                iosSeparatorView
            case .code:
                iosCodeBlockView
            case .image:
                iosImageBlockView
            case .audio:
                iosAudioBlockView
            case .table:
                iosTableBlockView
            case .objectList:
                iosCollectionBlockView
            default:
                if block.isSubdocumentBlock {
                    iosSubdocumentBlockView
                } else {
                    iosTextBlockView
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, CGFloat(block.indentLevel) * 18)
        .padding(.horizontal, 8)
        .padding(.top, 1.5 + iosBlockTopSpacing)
        .padding(.bottom, 1.5 + iosBlockBottomSpacing)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(Rectangle())
        .overlay {
            if isBlockSelectionMode {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onToggleSelection()
                    }
            }
        }
        .overlay(alignment: .trailing) {
            if isBlockSelectionMode {
                Button {
                    onToggleSelection()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(uiColor: .systemBackground).opacity(0.92))
                            .frame(width: 26, height: 26)
                        Circle()
                            .strokeBorder(isSelected ? Color.accentColor : pageInkColor.opacity(0.32), lineWidth: 1.8)
                            .frame(width: 24, height: 24)
                        if isSelected {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 24, height: 24)
                            RoweIcon("checkmark", size: 11, weight: .bold)
                                .foregroundStyle(.white)
                        }
                    }
                }
                .accessibilityLabel(isSelected ? "Deselect block" : "Select block")
                .buttonStyle(RowePressScaleStyle())
                .padding(.trailing, 8)
            }
        }
        .onChange(of: isCodeFocused) { _, focused in
            if focused { store.activeBlockId = block.id }
            onFocusChanged(focused)
        }
        .onChange(of: isCollectionFocused) { _, focused in
            if focused { store.activeBlockId = block.id }
            onFocusChanged(focused)
        }
    }

    // MARK: - Nested Subdocument (Page Row & Rich Card)

    private var iosSubdocumentBlockView: some View {
        let resolvedChild = childDocument ?? block.subdocumentId.flatMap { store.document(for: $0) }
        let isCard = block.textStyle == .pageCard
        let rawTitle = (resolvedChild?.title ?? block.content).trimmingCharacters(in: .whitespacesAndNewlines)
        let titleText = rawTitle.isEmpty ? (isCard ? "Untitled Card" : "Untitled Page") : rawTitle
        let accent = Color(hex: accentColorChoice.resolvedHex(isDark: isDarkAppearance))
        let previewText: String? = {
            guard let child = resolvedChild else { return nil }
            let snippet = child.previewSnippet
            if !snippet.isEmpty && snippet != "Empty Document" {
                return snippet
            }
            return nil
        }()
        let blockCount = resolvedChild?.blocks.filter { $0.deletedAt == nil && !$0.isEmptyPlainBody }.count ?? 0

        let openAction: () -> Void = {
            if isBlockSelectionMode {
                onToggleSelection()
                return
            }
            IOSHaptics.shared.tap()
            IOSKeyboard.dismiss()
            if let childId = resolvedChild?.id {
                onOpenSubdocument(childId)
            } else if let created = store.convertBlockToSubdocument(
                docId: documentId,
                blockId: block.id,
                style: block.textStyle,
                openImmediately: true
            ) {
                onOpenSubdocument(created.id)
            }
        }

        return Button(action: openAction) {
            if isCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) {
                        RoweIcon("rectangle.on.rectangle", size: 15, weight: .semibold)
                            .foregroundStyle(accent)
                        Text(titleText)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(pageInkColor)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if childSubdocCount > 0 {
                            HStack(spacing: 3) {
                                RoweIcon("doc.on.doc", size: 10.5, weight: .medium)
                                Text("\(childSubdocCount)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(pageInkColor.opacity(0.60))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(pageInkColor.opacity(isDarkAppearance ? 0.12 : 0.07)))
                        }
                        RoweIcon("chevron.right", size: 12, weight: .semibold)
                            .foregroundStyle(pageInkColor.opacity(0.38))
                    }

                    if let previewText {
                        Text(previewText)
                            .font(.system(size: 13.5))
                            .foregroundStyle(pageInkColor.opacity(0.66))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else {
                        Text(blockCount == 0 ? "Empty page" : "\(blockCount) \(blockCount == 1 ? "block" : "blocks")")
                            .font(.system(size: 13))
                            .foregroundStyle(pageInkColor.opacity(0.42))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(pageInkColor.opacity(isDarkAppearance ? 0.09 : 0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(pageInkColor.opacity(0.11), lineWidth: 0.75)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                HStack(spacing: 10) {
                    RoweIcon("doc.plaintext", size: 15, weight: .medium)
                        .foregroundStyle(pageInkColor.opacity(0.62))
                    Text(titleText)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(pageInkColor)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if childSubdocCount > 0 {
                        HStack(spacing: 3) {
                            RoweIcon("doc.on.doc", size: 10, weight: .medium)
                            Text("\(childSubdocCount)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(pageInkColor.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(pageInkColor.opacity(isDarkAppearance ? 0.12 : 0.07)))
                    }
                    RoweIcon("chevron.right", size: 12, weight: .semibold)
                        .foregroundStyle(pageInkColor.opacity(0.38))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(pageInkColor.opacity(isDarkAppearance ? 0.08 : 0.045))
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .buttonStyle(RowePressScaleStyle())
        .padding(.vertical, isCard ? 4 : 2)
        .contextMenu {
            Button(roweTitle: Text("Open \(isCard ? "Card" : "Page")"), symbol: isCard ? "rectangle.on.rectangle" : "doc.plaintext") {
                openAction()
            }
            Button(roweTitle: Text(isCard ? "Convert to Page" : "Convert to Card"), symbol: isCard ? "doc.plaintext" : "rectangle.on.rectangle") {
                let nextStyle: BlockTextStyle = isCard ? .pageRegular : .pageCard
                _ = store.convertBlockToSubdocument(docId: documentId, blockId: block.id, style: nextStyle, openImmediately: false)
            }
            Divider()
            Button(roweTitle: Text("Delete"), symbol: "trash", role: .destructive) {
                IOSHaptics.shared.destructive()
                store.deleteBlock(in: documentId, blockId: block.id)
            }
        }
    }

    // MARK: - Text / List / Todo Block

    private var iosBlockTopSpacing: CGFloat {
        guard block.kind == .text else { return 0 }
        switch block.textStyle {
        case .title: return 8
        case .subtitle: return 6
        case .heading: return 6
        default: return 0
        }
    }

    private var iosBlockBottomSpacing: CGFloat {
        guard block.kind == .text else { return 0 }
        switch block.textStyle {
        case .title: return 4
        case .subtitle: return 3
        case .heading: return 3
        default: return 0
        }
    }

    private var iosTextBlockView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                if block.listStyle == .todo {
                    let done = (block.task?.state ?? .pending) != .pending
                    Button {
                        IOSHaptics.shared.taskComplete()
                        store.setTaskState(docId: documentId, blockId: block.id, state: done ? .pending : .completed)
                    } label: {
                        let todoAccent = Color(hex: accentColorChoice.resolvedHex(isDark: isDarkAppearance))
                        RoweIcon(done ? "checkmark.square.fill" : "square", size: 18)
                            .foregroundStyle(done ? todoAccent : pageInkColor.opacity(0.45))
                            .padding(.top, 2)
                    }
                    .accessibilityLabel(done ? "Mark task incomplete" : "Mark task complete")
                    .buttonStyle(.plain)
                } else if block.listStyle == .bullet {
                    Circle()
                        .fill(pageInkColor.opacity(0.65))
                        .frame(width: 6, height: 6)
                        .padding(.top, 9)
                } else if block.listStyle == .toggle {
                    Button {
                        IOSHaptics.shared.toggle()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                            store.updateBlock(in: documentId, blockId: block.id) { $0.isToggleExpanded.toggle() }
                        }
                    } label: {
                        RoweIcon("arrowtriangle.right.fill", size: 10)
                            .foregroundStyle(pageInkColor.opacity(0.55))
                            .rotationEffect(.degrees(block.isToggleExpanded ? 90 : 0))
                            .padding(.top, 6)
                    }
                    .accessibilityLabel(block.isToggleExpanded ? "Collapse list" : "Expand list")
                    .buttonStyle(.plain)
                } else if block.listStyle == .numbered {
                    Text("\(listNumberIndex).")
                        .font(IOSTheme.font(for: block.textStyle, family: block.fontOverride ?? documentStyle.fontFamily, isBold: block.isBold))
                        .foregroundStyle(pageInkColor.opacity(0.65))
                        .monospacedDigit()
                        .padding(.top, 3)
                }

                let resolvedUIFont = IOSTheme.uiFont(
                    for: block.textStyle,
                    family: block.fontOverride ?? documentStyle.fontFamily,
                    isBold: block.isBold,
                    isItalic: block.isItalic,
                    isCode: block.isInlineCode
                )
                let resolvedStrike = block.isStrikethrough || (block.listStyle == .todo && (block.task?.state ?? .pending) != .pending)
                let shouldMountTextView = !isBlockSelectionMode && (isFocused || isRetiringFocused || targetedCaretRequest != nil)

                ZStack(alignment: .topLeading) {
                    if block.content.isEmpty && ((isSingleBlockDoc && block.listStyle == .none) || block.textStyle != .body) {
                        Text(block.textStyle == .body ? "Start writing…" : block.textStyle.displayName)
                            .font(IOSTheme.font(for: block.textStyle, family: block.fontOverride ?? documentStyle.fontFamily, isBold: block.isBold))
                            .foregroundStyle(ink.opacity(0.24))
                            .padding(.top, 3)
                            .allowsHitTesting(false)
                    }
                    if shouldMountTextView {
                        IOSBlockTextView(
                            block: block,
                            fontFamily: block.fontOverride ?? documentStyle.fontFamily,
                            font: resolvedUIFont,
                            inkColor: UIColor(ink),
                            isStrikethrough: resolvedStrike,
                            isFocused: isFocused,
                            isDisabled: isBlockSelectionMode,
                            caretRequest: targetedCaretRequest,
                            onContentChange: { val in
                                if store.activeBlockId != block.id {
                                    store.activeBlockId = block.id
                                }
                                store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { $0.content = val }
                                onSlashCheck(val)
                            },
                            onFocusGained: {
                                if isBlockSelectionMode {
                                    onToggleSelection()
                                } else {
                                    if store.activeBlockId != block.id {
                                        store.activeBlockId = block.id
                                    }
                                    onFocusChanged(true)
                                }
                            },
                            onFocusLost: {
                                onFocusChanged(false)
                            },
                            onReturnSplit: { utf16Offset in
                                IOSHaptics.shared.tap()
                                store.splitBlock(in: documentId, blockId: block.id, atUTF16Offset: utf16Offset)
                                onSyncFocusedToStoreActive()
                            },
                            onBackspaceAtStart: {
                                IOSHaptics.shared.tap()
                                store.backspaceAtStart(in: documentId, blockId: block.id)
                                onSyncFocusedToStoreActive()
                            },
                            onPasteContent: { utf16Offset, selectionLength, pastedText, pastedHTML in
                                IOSHaptics.shared.tap()
                                store.pasteContent(
                                    in: documentId,
                                    blockId: block.id,
                                    atUTF16Offset: utf16Offset,
                                    selectionLength: selectionLength,
                                    text: pastedText,
                                    html: pastedHTML
                                )
                                onSyncFocusedToStoreActive()
                            },
                            onPasteImage: { pastedImg in
                                if let encoded = Self.encodePastedImageBase64(pastedImg) {
                                    IOSHaptics.shared.tap()
                                    _ = store.insertImageBlock(in: documentId, after: block.id, imageBase64: encoded)
                                }
                            },
                            onSelectionChange: { location, length in
                                if store.activeBlockId != block.id {
                                    store.activeBlockId = block.id
                                }
                                store.activeCaretUTF16Offset = location
                                store.activeSelectionLength = length
                                if store.editorSelectionMode != .inlineSelection {
                                    store.editorSelectionMode = .inlineSelection
                                }
                            },
                            onRegisterPendingFlush: { handler in
                                store.pendingTextFlushHandler = handler
                            }
                        )
                    } else if let rows = RoweMathReading.readingRows(in: block, canRender: RoweMathView.canRender) {
                        if rows.count == 1 {
                            mathReadingRow(rows[0], font: resolvedUIFont, strike: resolvedStrike)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(rows) { row in mathReadingRow(row, font: resolvedUIFont, strike: resolvedStrike) }
                            }
                        }
                    } else {
                        staticProse(block, sourceStart: 0, font: resolvedUIFont, strike: resolvedStrike)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, block.decoration == .focus ? 12 : (block.decoration == .block ? 12 : 0))
            .padding(.vertical, block.decoration == .block || block.textStyle == .pageCard ? 10 : 1)
            .padding(.trailing, block.decoration == .block || block.textStyle == .pageCard ? 10 : 0)
            .background {
                if block.decoration == .block || block.textStyle == .pageCard {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(pageInkColor.opacity(0.06))
                }
            }
            .overlay(alignment: .leading) {
                if block.decoration == .focus {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3.5)
                }
            }
        }
    }

    // MARK: - Separator & Code

    @ViewBuilder
    private var iosSeparatorView: some View {
        let effective: SeparatorStyle = (block.separatorStyle == .regular && (documentStyle.separatorStyle == .washi || documentStyle.separatorStyle == .doodle))
            ? documentStyle.separatorStyle : block.separatorStyle
        Group {
            switch effective {
            case .light: Rectangle().fill(pageInkColor.opacity(0.18)).frame(height: 1)
            case .regular: Rectangle().fill(pageInkColor.opacity(0.32)).frame(height: 1.5)
            case .strong: Rectangle().fill(pageInkColor.opacity(0.55)).frame(height: 2.5)
            case .dotted:
                HStack(spacing: 8) {
                    Spacer()
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(pageInkColor.opacity(0.45)).frame(width: 4, height: 4) }
                    Spacer()
                }
            case .doodle: IOSDoodleSeparatorView(color: pageInkColor)
            case .washi: IOSWashiSeparatorView(patternId: documentStyle.washiPatternId ?? "peachy_peach", height: 22)
            default: Rectangle().fill(pageInkColor.opacity(0.28)).frame(height: 1.5)
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var iosImageBlockView: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let b64 = block.imageBase64, !b64.isEmpty {
                IOSCachedDocumentImageView(
                    blockId: block.id,
                    imageNamespace: imageSharedNamespace,
                    base64: b64,
                    largeDocumentImages: largeDocumentImages,
                    pageInkColor: pageInkColor,
                    onPreview: { onPreviewImage(b64) },
                    onDelete: { store.deleteBlock(in: documentId, blockId: block.id) }
                )
            } else {
                HStack(spacing: 8) {
                    RoweIcon("photo", size: 15)
                        .foregroundStyle(pageInkColor.opacity(0.45))
                    Text("Image unavailable")
                        .font(.system(size: 13))
                        .foregroundStyle(pageInkColor.opacity(0.55))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(pageInkColor.opacity(0.05)))
            }
            TextField("Add caption…", text: Binding(
                get: { block.content },
                set: { val in store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { $0.content = val } }
            ))
            .font(.system(size: 12.5))
            .foregroundStyle(pageInkColor.opacity(0.60))
        }
        .padding(.vertical, 4)
    }

    private var iosAudioBlockView: some View {
        RoweVoiceBlockCard(
            blockId: block.id,
            title: block.content,
            audioBase64: block.audioBase64,
            durationSeconds: block.audioDurationSeconds ?? 0,
            waveformSamples: block.audioWaveformSamples ?? [],
            inkColor: pageInkColor,
            onDelete: {
                IOSHaptics.shared.destructive()
                store.deleteBlock(in: documentId, blockId: block.id)
            }
        )
        .padding(.vertical, 4)
    }

    private var iosCodeBlockView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(block.codeLanguage.isEmpty ? "code" : block.codeLanguage)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(pageInkColor.opacity(0.55))
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = block.content
                } label: {
                    IOSPackLabel(title: Text("Copy"), symbol: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(pageInkColor.opacity(0.65))
                }
                .buttonStyle(.plain)
            }
            TextEditor(text: Binding(
                get: { block.content },
                set: { val in store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { $0.content = val } }
            ))
            .focused($isCodeFocused)
            .font(.system(size: 13.5, design: .monospaced))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 56)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(pageInkColor.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(pageInkColor.opacity(0.10), lineWidth: 1)
                )
        )
    }

    // MARK: - Intuitive iOS Table Block (Formula Evaluation + Edge '+' Strips + Contextual Arrow Controls)

    private func columnLetter(_ col: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if col < letters.count { return String(letters[col]) }
        return "C\(col + 1)"
    }

    private func focusCell(_ coord: IOSTableCellCoord?, in table: TableData) {
        guard let coord else {
            activeTableCell = nil
            focusedTableField = nil
            IOSKeyboard.dismiss()
            return
        }
        let r = max(0, min(coord.row, table.cells.count - 1))
        let maxCol = (table.cells.first?.count ?? 1) - 1
        let c = max(0, min(coord.col, maxCol))
        let clamped = IOSTableCellCoord(row: r, col: c)
        store.activeBlockId = block.id
        onFocusChanged(true)
        activeTableCell = clamped
        DispatchQueue.main.async {
            focusedTableField = clamped
        }
    }

    private static let iosTableWidthCache: NSCache<NSString, NSArray> = {
        let c = NSCache<NSString, NSArray>()
        c.countLimit = 256
        return c
    }()

    private func computedIOSTableColumnWidths(table: TableData, evaluated: [[EvaluatedTableCell]]?) -> [CGFloat] {
        let colCount = table.cells.first?.count ?? 1
        var hasher = Hasher()
        hasher.combine(table.hasHeaderRow)
        hasher.combine(table.hasHeaderColumn)
        hasher.combine(table.cells.count)
        hasher.combine(colCount)
        for r in 0..<table.cells.count {
            for c in 0..<min(colCount, table.cells[r].count) {
                hasher.combine(table.cells[r][c].rawContent)
            }
        }
        let key = "\(block.id)-\(hasher.finalize())" as NSString
        if let cached = Self.iosTableWidthCache.object(forKey: key) as? [CGFloat], cached.count == colCount {
            return cached
        }
        let baseMin: CGFloat = colCount <= 2 ? 156 : 124
        let maxColWidth: CGFloat = 320
        let regularFont = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        let headerFont = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        var widths = Array(repeating: baseMin, count: colCount)

        for rowIdx in 0..<table.cells.count {
            let row = table.cells[rowIdx]
            for colIdx in 0..<min(colCount, row.count) {
                let isHeader = (rowIdx == 0 && table.hasHeaderRow) || (colIdx == 0 && table.hasHeaderColumn)
                let font = isHeader ? headerFont : regularFont
                let raw = row[colIdx].rawContent
                let evalText = (evaluated != nil && rowIdx < evaluated!.count && colIdx < evaluated![rowIdx].count)
                    ? evaluated![rowIdx][colIdx].displayText
                    : raw
                let rawW = (raw as NSString).size(withAttributes: [.font: font]).width
                let evalW = (evalText as NSString).size(withAttributes: [.font: font]).width
                let needed = ceil(max(rawW, evalW)) + 32
                widths[colIdx] = min(maxColWidth, max(widths[colIdx], needed))
            }
        }
        Self.iosTableWidthCache.setObject(widths as NSArray, forKey: key)
        return widths
    }

    @ViewBuilder
    private var iosTableBlockView: some View {
        if let table = block.tableData {
            RoweEvaluatedTable(table: table) { evaluated in
                renderedTable(evaluated: evaluated)
            }
        }
    }

    @ViewBuilder
    private func renderedTable(evaluated: [[EvaluatedTableCell]]?) -> some View {
        if let table = block.tableData {
            let rowCount = table.cells.count
            let colCount = table.cells.first?.count ?? 1
            let colWidths = computedIOSTableColumnWidths(table: table, evaluated: evaluated)
            let totalGridWidth = colWidths.reduce(0, +) + 28
            let activeCoord = activeTableCell

            VStack(alignment: .leading, spacing: 8) {
                if let coord = activeCoord {
                    iosTableControlBar(table: table, coord: coord, rowCount: rowCount, colCount: colCount)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    if activeCoord == nil {
                        // Lightweight static grid while scrolling/reading — avoids mounting 300+ cell
                        // contextMenus, reorder buttons, and focus bindings until the user taps a cell.
                        VStack(spacing: 0) {
                            ForEach(0..<rowCount, id: \.self) { rowIdx in
                                HStack(spacing: 0) {
                                    ForEach(0..<table.cells[rowIdx].count, id: \.self) { colIdx in
                                        let cell = table.cells[rowIdx][colIdx]
                                        let isHeader = (rowIdx == 0 && table.hasHeaderRow) || (colIdx == 0 && table.hasHeaderColumn)
                                        let evalDisplay = (evaluated != nil && rowIdx < evaluated!.count && colIdx < evaluated![rowIdx].count)
                                            ? evaluated![rowIdx][colIdx].displayText
                                            : cell.rawContent
                                        Text(evalDisplay.isEmpty ? " " : evalDisplay)
                                            .lineLimit(nil)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .font(.system(size: 13.5, weight: isHeader ? .semibold : .regular))
                                            .foregroundStyle(evalDisplay.hasPrefix("#") ? Color.red : pageInkColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 9)
                                            .frame(width: colWidths[colIdx], alignment: .leading)
                                            .background(isHeader ? pageInkColor.opacity(0.06) : Color.clear)
                                            .overlay(Rectangle().stroke(pageInkColor.opacity(0.12), lineWidth: 0.5))
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                IOSHaptics.shared.tap()
                                                focusCell(IOSTableCellCoord(row: rowIdx, col: colIdx), in: table)
                                            }
                                    }
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(pageInkColor.opacity(0.16), lineWidth: 0.75))
                    } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 5) {
                            VStack(spacing: 0) {
                                // Column header bar with <- / -> column reorder arrows
                                HStack(spacing: 0) {
                                    Text("")
                                        .frame(width: 28, height: 24)
                                    ForEach(0..<colCount, id: \.self) { colIdx in
                                        let isColActive = activeCoord?.col == colIdx
                                        HStack(spacing: 4) {
                                            if isColActive && colCount > 1 {
                                                Button {
                                                    guard colIdx > 0 else { return }
                                                    IOSHaptics.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveColumn(from: colIdx, to: colIdx - 1)
                                                    }
                                                    activeTableCell = IOSTableCellCoord(row: activeCoord?.row ?? 0, col: colIdx - 1)
                                                } label: {
                                                    RoweIcon("arrow.left", size: 10, weight: .bold)
                                                }
                                                .accessibilityLabel("Move column left")
                                                .disabled(colIdx == 0)
                                                .opacity(colIdx == 0 ? 0.25 : 0.9)
                                            }
                                            Spacer(minLength: 0)
                                            Text(columnLetter(colIdx))
                                                .font(.system(size: 10.5, weight: isColActive ? .bold : .medium, design: .rounded))
                                                .foregroundStyle(isColActive ? Color.accentColor : pageInkColor.opacity(0.45))
                                            Spacer(minLength: 0)
                                            if isColActive && colCount > 1 {
                                                Button {
                                                    guard colIdx + 1 < colCount else { return }
                                                    IOSHaptics.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveColumn(from: colIdx, to: colIdx + 1)
                                                    }
                                                    activeTableCell = IOSTableCellCoord(row: activeCoord?.row ?? 0, col: colIdx + 1)
                                                } label: {
                                                    RoweIcon("arrow.right", size: 10, weight: .bold)
                                                }
                                                .accessibilityLabel("Move column right")
                                                .disabled(colIdx >= colCount - 1)
                                                .opacity(colIdx >= colCount - 1 ? 0.25 : 0.9)
                                            }
                                        }
                                        .padding(.horizontal, 6)
                                        .frame(width: colWidths[colIdx], height: 24)
                                        .background(isColActive ? Color.accentColor.opacity(0.12) : pageInkColor.opacity(0.03))
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            focusCell(IOSTableCellCoord(row: activeCoord?.row ?? 0, col: colIdx), in: table)
                                        }
                                    }
                                }
                                .overlay(alignment: .bottom) { Divider().opacity(0.25) }

                                ForEach(0..<rowCount, id: \.self) { rowIdx in
                                    let isRowActive = activeCoord?.row == rowIdx
                                    HStack(spacing: 0) {
                                        // Row gutter with row number & ↑ / ↓ arrows
                                        VStack(spacing: 1) {
                                            if isRowActive && rowCount > 1 && rowIdx > 0 {
                                                Button {
                                                    IOSHaptics.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveRow(from: rowIdx, to: rowIdx - 1)
                                                    }
                                                    activeTableCell = IOSTableCellCoord(row: rowIdx - 1, col: activeCoord?.col ?? 0)
                                                } label: {
                                                    RoweIcon("chevron.up", size: 8.5, weight: .bold)
                                                }
                                                .accessibilityLabel("Move row up")
                                            }
                                            Text("\(rowIdx + 1)")
                                                .font(.system(size: 10, weight: isRowActive ? .bold : .medium, design: .monospaced))
                                                .foregroundStyle(isRowActive ? Color.accentColor : pageInkColor.opacity(0.45))
                                            if isRowActive && rowCount > 1 && rowIdx + 1 < rowCount {
                                                Button {
                                                    IOSHaptics.shared.tap()
                                                    store.updateBlock(in: documentId, blockId: block.id) {
                                                        $0.tableData?.moveRow(from: rowIdx, to: rowIdx + 1)
                                                    }
                                                    activeTableCell = IOSTableCellCoord(row: rowIdx + 1, col: activeCoord?.col ?? 0)
                                                } label: {
                                                    RoweIcon("chevron.down", size: 8.5, weight: .bold)
                                                }
                                                .accessibilityLabel("Move row down")
                                            }
                                        }
                                        .frame(width: 28)
                                        .frame(maxHeight: .infinity)
                                        .background(isRowActive ? Color.accentColor.opacity(0.12) : pageInkColor.opacity(0.03))
                                        .overlay(Rectangle().stroke(pageInkColor.opacity(0.10), lineWidth: 0.5))

                                        ForEach(0..<table.cells[rowIdx].count, id: \.self) { colIdx in
                                            let coord = IOSTableCellCoord(row: rowIdx, col: colIdx)
                                            let cell = table.cells[rowIdx][colIdx]
                                            let isHeader = (rowIdx == 0 && table.hasHeaderRow) || (colIdx == 0 && table.hasHeaderColumn)
                                            let isEditing = activeCoord == coord
                                            let evalDisplay = (evaluated != nil && rowIdx < evaluated!.count && colIdx < evaluated![rowIdx].count)
                                                ? evaluated![rowIdx][colIdx].displayText
                                                : cell.rawContent

                                            Group {
                                                if isEditing {
                                                    TextField("", text: Binding(
                                                        get: { cell.rawContent },
                                                        set: { newVal in
                                                            store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                                                if rowIdx < (blk.tableData?.cells.count ?? 0),
                                                                   colIdx < (blk.tableData?.cells[rowIdx].count ?? 0) {
                                                                    blk.tableData?.cells[rowIdx][colIdx].rawContent = newVal
                                                                }
                                                            }
                                                        }
                                                    ))
                                                    .focused($focusedTableField, equals: coord)
                                                    .submitLabel(.next)
                                                    .onSubmit {
                                                        if rowIdx + 1 < rowCount {
                                                            focusCell(IOSTableCellCoord(row: rowIdx + 1, col: colIdx), in: table)
                                                        } else {
                                                            store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendRow() }
                                                            let next = IOSTableCellCoord(row: rowCount, col: colIdx)
                                                            activeTableCell = next
                                                            DispatchQueue.main.async { focusedTableField = next }
                                                        }
                                                    }
                                                } else {
                                                    Text(evalDisplay.isEmpty ? " " : evalDisplay)
                                                        .lineLimit(nil)
                                                        .fixedSize(horizontal: false, vertical: true)
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                        .contentShape(Rectangle())
                                                        .onTapGesture {
                                                            IOSHaptics.shared.tap()
                                                            focusCell(coord, in: table)
                                                        }
                                                }
                                            }
                                            .font(.system(size: 13.5, weight: isHeader ? .semibold : .regular))
                                            .foregroundStyle(evalDisplay.hasPrefix("#") ? Color.red : pageInkColor)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 9)
                                            .frame(width: colWidths[colIdx], alignment: .leading)
                                            .background(isEditing ? Color.accentColor.opacity(0.10) : (isHeader ? pageInkColor.opacity(0.06) : Color.clear))
                                            .overlay(
                                                Rectangle()
                                                    .stroke(isEditing ? Color.accentColor : pageInkColor.opacity(0.12), lineWidth: isEditing ? 1.5 : 0.5)
                                            )
                                            .contextMenu {
                                                Section("Row \(rowIdx + 1)") {
                                                    Button(roweTitle: Text("Insert Row Above"), symbol: "arrow.up.to.line") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: rowIdx) }
                                                    }
                                                    Button(roweTitle: Text("Insert Row Below"), symbol: "arrow.down.to.line") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: rowIdx + 1) }
                                                    }
                                                    Button(roweTitle: Text("Move Row Up"), symbol: "arrow.up") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: rowIdx, to: rowIdx - 1) }
                                                    }
                                                    .disabled(rowIdx == 0)
                                                    Button(roweTitle: Text("Move Row Down"), symbol: "arrow.down") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: rowIdx, to: rowIdx + 1) }
                                                    }
                                                    .disabled(rowIdx >= rowCount - 1)
                                                    Button(roweTitle: Text("Delete Row"), symbol: "trash", role: .destructive) {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteRow(at: rowIdx) }
                                                    }
                                                    .disabled(rowCount <= 1)
                                                }
                                                Section("Column \(columnLetter(colIdx))") {
                                                    Button(roweTitle: Text("Insert Column Left"), symbol: "arrow.left.to.line") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: colIdx) }
                                                    }
                                                    Button(roweTitle: Text("Insert Column Right"), symbol: "arrow.right.to.line") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: colIdx + 1) }
                                                    }
                                                    Button(roweTitle: Text("Move Column Left"), symbol: "arrow.left") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: colIdx, to: colIdx - 1) }
                                                    }
                                                    .disabled(colIdx == 0)
                                                    Button(roweTitle: Text("Move Column Right"), symbol: "arrow.right") {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: colIdx, to: colIdx + 1) }
                                                    }
                                                    .disabled(colIdx >= colCount - 1)
                                                    Button(roweTitle: Text("Delete Column"), symbol: "trash", role: .destructive) {
                                                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteColumn(at: colIdx) }
                                                    }
                                                    .disabled(colCount <= 1)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(pageInkColor.opacity(0.16), lineWidth: 0.75))

                            // Right-edge '+' strip to add a column
                            Button {
                                IOSHaptics.shared.tap()
                                store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendColumn() }
                                let next = IOSTableCellCoord(row: activeCoord?.row ?? 0, col: colCount)
                                activeTableCell = next
                                DispatchQueue.main.async { focusedTableField = next }
                            } label: {
                                VStack {
                                    Spacer(minLength: 4)
                                    RoweIcon("plus", size: 12, weight: .bold)
                                        .foregroundStyle(pageInkColor.opacity(0.6))
                                    Spacer(minLength: 4)
                                }
                                .frame(width: 28)
                                .frame(maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pageInkColor.opacity(0.06)))
                            }
                            .accessibilityLabel("Add column")
                            .buttonStyle(.plain)
                        }

                        // Bottom-edge '+ Row' bar
                        Button {
                            IOSHaptics.shared.tap()
                            store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.appendRow() }
                            let next = IOSTableCellCoord(row: rowCount, col: activeCoord?.col ?? 0)
                            activeTableCell = next
                            DispatchQueue.main.async { focusedTableField = next }
                        } label: {
                            HStack(spacing: 4) {
                                Spacer()
                                RoweIcon("plus", size: 11, weight: .bold)
                                Text("Row").font(.system(size: 12, weight: .semibold))
                                Spacer()
                            }
                            .foregroundStyle(pageInkColor.opacity(0.65))
                            .frame(width: totalGridWidth, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pageInkColor.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 5)
                    }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func iosTableControlBar(table: TableData, coord: IOSTableCellCoord, rowCount: Int, colCount: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Cell navigation arrows
                HStack(spacing: 4) {
                    Text("\(columnLetter(coord.col))\(coord.row + 1)")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                    iosTableBtn("arrow.left", title: "Focus previous cell", disabled: coord.col == 0) {
                        focusCell(IOSTableCellCoord(row: coord.row, col: coord.col - 1), in: table)
                    }
                    iosTableBtn("arrow.up", title: "Focus cell above", disabled: coord.row == 0) {
                        focusCell(IOSTableCellCoord(row: coord.row - 1, col: coord.col), in: table)
                    }
                    iosTableBtn("arrow.down", title: "Focus cell below", disabled: coord.row >= rowCount - 1) {
                        focusCell(IOSTableCellCoord(row: coord.row + 1, col: coord.col), in: table)
                    }
                    iosTableBtn("arrow.right", title: "Focus next cell", disabled: coord.col >= colCount - 1) {
                        focusCell(IOSTableCellCoord(row: coord.row, col: coord.col + 1), in: table)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(pageInkColor.opacity(0.06)))

                // Row reorder/insert/delete
                HStack(spacing: 4) {
                    Text("Row").font(.system(size: 11, weight: .semibold)).foregroundStyle(pageInkColor.opacity(0.55)).padding(.leading, 4)
                    iosTableBtn("arrow.up", title: "Move row up", disabled: coord.row == 0) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: coord.row, to: coord.row - 1) }
                        activeTableCell = IOSTableCellCoord(row: coord.row - 1, col: coord.col)
                    }
                    iosTableBtn("arrow.down", title: "Move row down", disabled: coord.row >= rowCount - 1) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveRow(from: coord.row, to: coord.row + 1) }
                        activeTableCell = IOSTableCellCoord(row: coord.row + 1, col: coord.col)
                    }
                    iosTableBtn("plus", title: "Insert row below", disabled: false) {
                        let at = coord.row + 1
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertRow(at: at) }
                        activeTableCell = IOSTableCellCoord(row: at, col: coord.col)
                    }
                    iosTableBtn("trash", title: "Delete row", destructive: true, disabled: rowCount <= 1) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteRow(at: coord.row) }
                        activeTableCell = IOSTableCellCoord(row: max(0, min(coord.row, rowCount - 2)), col: coord.col)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(pageInkColor.opacity(0.06)))

                // Col reorder/insert/delete
                HStack(spacing: 4) {
                    Text("Col").font(.system(size: 11, weight: .semibold)).foregroundStyle(pageInkColor.opacity(0.55)).padding(.leading, 4)
                    iosTableBtn("arrow.left", title: "Move column left", disabled: coord.col == 0) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: coord.col, to: coord.col - 1) }
                        activeTableCell = IOSTableCellCoord(row: coord.row, col: coord.col - 1)
                    }
                    iosTableBtn("arrow.right", title: "Move column right", disabled: coord.col >= colCount - 1) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.moveColumn(from: coord.col, to: coord.col + 1) }
                        activeTableCell = IOSTableCellCoord(row: coord.row, col: coord.col + 1)
                    }
                    iosTableBtn("plus", title: "Insert column to the right", disabled: false) {
                        let at = coord.col + 1
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.insertColumn(at: at) }
                        activeTableCell = IOSTableCellCoord(row: coord.row, col: at)
                    }
                    iosTableBtn("trash", title: "Delete column", destructive: true, disabled: colCount <= 1) {
                        store.updateBlock(in: documentId, blockId: block.id) { $0.tableData?.deleteColumn(at: coord.col) }
                        activeTableCell = IOSTableCellCoord(row: coord.row, col: max(0, min(coord.col, colCount - 2)))
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(pageInkColor.opacity(0.06)))

                Button("Done") {
                    focusCell(nil, in: table)
                    onFocusChanged(false)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(pageInkColor.opacity(0.06)))
            }
        }
    }

    private func iosTableBtn(_ icon: String, title: LocalizedStringKey, destructive: Bool = false, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            RoweIcon(icon, size: 12, weight: .semibold)
                .foregroundStyle(disabled ? pageInkColor.opacity(0.25) : (destructive ? .red : pageInkColor))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .disabled(disabled)
    }

    // MARK: - iOS Collection Block (Table / Gallery / Kanban)

    @ViewBuilder
    private var iosCollectionBlockView: some View {
        if let collection = block.collectionData {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Collection Title", text: Binding(
                        get: { collection.title },
                        set: { newTitle in
                            store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) {
                                $0.collectionData?.title = newTitle
                                $0.content = newTitle
                            }
                        }
                    ))
                    .focused($isCollectionFocused)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(pageInkColor)

                    Spacer()

                    Button {
                        IOSHaptics.shared.tap()
                        store.updateBlock(in: documentId, blockId: block.id) { blk in
                            let nextColNum = (blk.collectionData?.columns.count ?? 0) + 1
                            blk.collectionData?.appendColumn(title: "Field \(nextColNum)")
                        }
                    } label: {
                        RoweIcon("rectangle.split.3x1", size: 13, weight: .semibold)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(pageInkColor.opacity(0.08)))
                    }
                    .accessibilityLabel("Add collection field")
                    .buttonStyle(.plain)

                    Button {
                        IOSHaptics.shared.tap()
                        store.updateBlock(in: documentId, blockId: block.id) { blk in
                            guard var col = blk.collectionData else { return }
                            var vals: [String: String] = [:]
                            if let firstCol = col.columns.first { vals[firstCol.id] = "New Item" }
                            col.rows.append(CollectionRow(values: vals))
                            blk.collectionData = col
                        }
                    } label: {
                        RoweIcon("plus", size: 14, weight: .bold)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(pageInkColor.opacity(0.08)))
                    }
                    .accessibilityLabel("Add collection item")
                    .buttonStyle(.plain)
                }

                Picker("View", selection: Binding(
                    get: { collection.viewMode },
                    set: { mode in
                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.viewMode = mode }
                    }
                )) {
                    ForEach(CollectionViewMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                switch collection.viewMode {
                case .table:
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                Text("#").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 28)
                                ForEach(Array(collection.columns.enumerated()), id: \.element.id) { colIdx, col in
                                    HStack(spacing: 4) {
                                        Text(col.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(pageInkColor.opacity(0.7))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(width: 130, height: 30)
                                    .contextMenu {
                                        Button(roweTitle: Text("Rename Column…"), symbol: "pencil") {
                                            renameColDraft = col.title
                                            renamingColId = col.id
                                        }
                                        Button(roweTitle: Text("Move Left"), symbol: "arrow.left") {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: -1) }
                                        }
                                        .disabled(colIdx == 0)
                                        Button(roweTitle: Text("Move Right"), symbol: "arrow.right") {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveColumn(id: col.id, delta: 1) }
                                        }
                                        .disabled(colIdx >= collection.columns.count - 1)
                                        Button(roweTitle: Text("Delete Column"), symbol: "trash", role: .destructive) {
                                            store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteColumn(id: col.id) }
                                        }
                                        .disabled(collection.columns.count <= 1)
                                    }
                                }
                            }
                            .background(pageInkColor.opacity(0.05))
                            .overlay(alignment: .bottom) { Divider().opacity(0.3) }

                            ForEach(Array(collection.rows.enumerated()), id: \.element.id) { idx, row in
                                HStack(spacing: 0) {
                                    Text("\(idx + 1)").font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 28)
                                    ForEach(collection.columns) { col in
                                        let val = row.values[col.id] ?? ""
                                        TextField("", text: Binding(
                                            get: { val },
                                            set: { updated in
                                                store.updateBlock(in: documentId, blockId: block.id, coalesceUndo: true) { blk in
                                                    if let rIdx = blk.collectionData?.rows.firstIndex(where: { $0.id == row.id }) {
                                                        blk.collectionData?.rows[rIdx].values[col.id] = updated
                                                    }
                                                }
                                            }
                                        ))
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(pageInkColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 8)
                                        .frame(width: 130, alignment: .leading)
                                    }
                                }
                                .overlay(alignment: .bottom) { Divider().opacity(0.2) }
                                .contextMenu {
                                    Button(roweTitle: Text("Move Row Up"), symbol: "arrow.up") {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveRow(id: row.id, delta: -1) }
                                    }
                                    .disabled(idx == 0)
                                    Button(roweTitle: Text("Move Row Down"), symbol: "arrow.down") {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.moveRow(id: row.id, delta: 1) }
                                    }
                                    .disabled(idx >= collection.rows.count - 1)
                                    Button(roweTitle: Text("Delete Row"), symbol: "trash", role: .destructive) {
                                        store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteRow(id: row.id) }
                                    }
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(pageInkColor.opacity(0.14), lineWidth: 0.75))
                    }
                case .gallery:
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(collection.rows) { row in
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(collection.columns.prefix(3)) { col in
                                    let val = row.values[col.id] ?? ""
                                    if col.id == collection.columns.first?.id {
                                        Text(val.isEmpty ? "Untitled" : val)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(pageInkColor)
                                    } else if !val.isEmpty {
                                        Text(val)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(pageInkColor.opacity(0.75))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(pageInkColor.opacity(0.06)))
                            .contextMenu {
                                Button(roweTitle: Text("Delete Item"), symbol: "trash", role: .destructive) {
                                    store.updateBlock(in: documentId, blockId: block.id) { $0.collectionData?.deleteRow(id: row.id) }
                                }
                            }
                        }
                    }
                case .kanban:
                    let groupCol = collection.columns.first(where: { $0.type == .singleSelect }) ?? collection.columns.first
                    let groups = Array(Set(collection.rows.compactMap { row in groupCol.flatMap { row.values[$0.id] } })).sorted()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(groups, id: \.self) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(group.isEmpty ? "Unassigned" : group)
                                        .font(.system(size: 12, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(pageInkColor.opacity(0.10)))
                                    ForEach(collection.rows.filter { ($0.values[groupCol?.id ?? ""] ?? "") == group }) { row in
                                        Text(row.values[collection.columns.first?.id ?? ""] ?? "Item")
                                            .font(.system(size: 13, weight: .medium))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(9)
                                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pageInkColor.opacity(0.06)))
                                    }
                                }
                                .padding(10)
                                .frame(width: 185, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(pageInkColor.opacity(0.04)))
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(pageInkColor.opacity(0.04)))
            .alert("Rename Column", isPresented: Binding(
                get: { renamingColId != nil },
                set: { if !$0 { renamingColId = nil } }
            )) {
                TextField("Column name", text: $renameColDraft)
                Button("Save") {
                    if let cId = renamingColId {
                        let trimmed = renameColDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.updateBlock(in: documentId, blockId: block.id) { blk in
                                if let idx = blk.collectionData?.columns.firstIndex(where: { $0.id == cId }) {
                                    blk.collectionData?.columns[idx].title = trimmed
                                }
                            }
                        }
                    }
                    renamingColId = nil
                }
                Button("Cancel", role: .cancel) { renamingColId = nil }
            }
        }
    }

    @ViewBuilder
    private func mathReadingRow(_ row: RoweMathReading.ReadingRow, font: UIFont, strike: Bool) -> some View {
        switch row {
        case .text(let range, let inline):
            let prose = range.location == 0 && range.length == block.content.utf16.count ?
                block : RoweMathReading.prose(range, in: block)
            if !inline.isEmpty || !prose.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                staticProse(prose, sourceStart: range.location, font: font, strike: strike, inlineMath: inline)
            }
        case .display(_, let latex, let offset):
            equationCard(latex: latex, editOffset: offset)
        }
    }

    private func staticProse(_ visibleBlock: Block, sourceStart: Int, font: UIFont, strike: Bool,
                             inlineMath: [RoweMathReading.InlineEquation] = []) -> some View {
        RoweIOSStaticTextView(
            block: visibleBlock,
            fontFamily: block.fontOverride ?? documentStyle.fontFamily,
            font: font,
            inkColor: UIColor(ink),
            isStrikethrough: strike,
            inlineMath: inlineMath,
            dark: isDarkAppearance,
            onTapCharacterIndex: { offset in activateText(at: sourceStart + offset) }
        )
    }

    private func activateText(at offset: Int) {
        if isBlockSelectionMode { onToggleSelection() } else { onTapToEdit(offset) }
    }

    private func equationCard(latex: String, editOffset: Int) -> some View {
        let formula = RoweMathView(latex: latex, fontSize: 15.5, inkColor: pageInkColor)
            .equatable()
            .padding(.vertical, 2)
        return ViewThatFits(in: .horizontal) {
            formula
            ScrollView(.horizontal, showsIndicators: false) {
                formula
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(pageInkColor.opacity(0.06))
        )
        .contentShape(Rectangle())
        .onTapGesture { activateText(at: editOffset) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Equation: \(latex)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activateText(at: editOffset) }
    }
}

// MARK: - Shared TextKit-1 Attribution & Metrics (0.0px shift between static and editable blocks)

private enum IOSBlockTextStyleHelper {
    static let verticalInset: CGFloat = 3

    static func lineHeightMultiple(for style: BlockTextStyle) -> CGFloat {
        style == .body ? 1.2 : 1.18
    }

    static func containsLongUnbrokenToken(_ s: String) -> Bool {
        if s.contains("://") || s.contains("www.") { return true }
        var run = 0
        for scalar in s.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                run = 0
            } else {
                run += 1
                if run >= 18 { return true }
            }
        }
        return false
    }

    static func paragraphStyle(for text: String, textStyle: BlockTextStyle) -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = lineHeightMultiple(for: textStyle)
        paragraph.lineBreakStrategy = []
        paragraph.lineBreakMode = containsLongUnbrokenToken(text) ? .byCharWrapping : .byWordWrapping
        return paragraph
    }

    static func baseAttributes(
        block: Block,
        font: UIFont,
        inkColor: UIColor,
        isStrikethrough: Bool
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = paragraphStyle(for: block.content, textStyle: block.textStyle)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inkColor,
            .paragraphStyle: paragraph
        ]
        if isStrikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if block.isInlineCode {
            attrs[.backgroundColor] = UIColor.label.withAlphaComponent(0.08)
        }
        return attrs
    }

    static func buildAttributedString(
        block: Block,
        fontFamily: FontFamily,
        font: UIFont,
        inkColor: UIColor,
        isStrikethrough: Bool
    ) -> NSAttributedString {
        let baseAttrs = baseAttributes(block: block, font: font, inkColor: inkColor, isStrikethrough: isStrikethrough)
        let result = NSMutableAttributedString(string: block.content, attributes: baseAttrs)
        let utf16Len = result.length
        guard utf16Len > 0, !block.runs.isEmpty else { return result }

        for run in block.runs {
            let loc = max(0, min(run.location, utf16Len))
            let len = max(0, min(run.length, utf16Len - loc))
            guard len > 0 else { continue }
            let range = NSRange(location: loc, length: len)

            if run.isBold || run.isItalic || run.isCode {
                let runFont = IOSTheme.uiFont(
                    for: block.textStyle,
                    family: fontFamily,
                    isBold: block.isBold || run.isBold,
                    isItalic: block.isItalic || run.isItalic,
                    isCode: block.isInlineCode || run.isCode
                )
                result.addAttribute(.font, value: runFont, range: range)
            }
            if run.isStrikethrough {
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if run.isCode {
                result.addAttribute(.backgroundColor, value: UIColor.label.withAlphaComponent(0.09), range: range)
            }
            if let hlHex = run.highlightColor {
                result.addAttribute(.backgroundColor, value: UIColor(Color(hex: hlHex)).withAlphaComponent(0.32), range: range)
            }
            if let colorHex = run.textColorHex {
                result.addAttribute(.foregroundColor, value: UIColor(Color(hex: colorHex)), range: range)
            }
            if let urlStr = run.linkURL, let url = URL(string: urlStr) {
                result.addAttribute(.link, value: url, range: range)
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }
        return result
    }

    static func measuredHeight(usedHeight: CGFloat, font: UIFont, textStyle: BlockTextStyle) -> CGFloat {
        let singleLine = font.lineHeight * lineHeightMultiple(for: textStyle)
        return max(26, ceil(max(singleLine, usedHeight) + verticalInset * 2))
    }
}

// MARK: - Lightweight TextKit-1 Static Block Renderer (Inactive iOS Blocks — Zero UITextView Overhead)

private struct RoweIOSStaticTextView: UIViewRepresentable {
    let block: Block
    let fontFamily: FontFamily
    let font: UIFont
    let inkColor: UIColor
    let isStrikethrough: Bool
    var inlineMath: [RoweMathReading.InlineEquation] = []
    var dark: Bool = false
    var onTapCharacterIndex: (Int) -> Void

    func makeUIView(context: Context) -> RoweIOSStaticTextUIView {
        let v = RoweIOSStaticTextUIView()
        v.onTapCharacterIndex = onTapCharacterIndex
        v.update(block: block, fontFamily: fontFamily, font: font, inkColor: inkColor, isStrikethrough: isStrikethrough, inlineMath: inlineMath, dark: dark)
        return v
    }

    func updateUIView(_ uiView: RoweIOSStaticTextUIView, context: Context) {
        uiView.onTapCharacterIndex = onTapCharacterIndex
        uiView.update(block: block, fontFamily: fontFamily, font: font, inkColor: inkColor, isStrikethrough: isStrikethrough, inlineMath: inlineMath, dark: dark)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RoweIOSStaticTextUIView, context: Context) -> CGSize? {
        let proposed = proposal.width
        let targetWidth: CGFloat
        if let w = proposed, w.isFinite, w > 0 {
            targetWidth = w
        } else if uiView.bounds.width.isFinite, uiView.bounds.width > 0 {
            targetWidth = uiView.bounds.width
        } else {
            return nil
        }
        return uiView.measuredSize(forWidth: targetWidth)
    }
}

final class RoweIOSStaticTextUIView: UIView {
    private static let attributedStringCache: NSCache<NSNumber, NSAttributedString> = {
        let c = NSCache<NSNumber, NSAttributedString>()
        c.countLimit = 1024
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()
    private static let heightCache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 2048
        return c
    }()

    private let textStorage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer(size: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
    private var lastSignature: Int = 0
    private var currentFont: UIFont = UIFont.systemFont(ofSize: 15.5)
    private var currentTextStyle: BlockTextStyle = .body
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat?
    private var inlineMap: RoweMathReading.OffsetMap?

    var onTapCharacterIndex: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        textContainer.widthTracksTextView = false
        textContainer.lineBreakMode = .byWordWrapping
        textContainer.maximumNumberOfLines = 0
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(block: Block, fontFamily: FontFamily, font: UIFont, inkColor: UIColor, isStrikethrough: Bool,
                inlineMath: [RoweMathReading.InlineEquation] = [], dark: Bool = false) {
        var hasher = Hasher()
        hasher.combine(block.content)
        hasher.combine(block.runs)
        hasher.combine(block.textStyle)
        hasher.combine(block.isInlineCode)
        hasher.combine(font.fontName)
        hasher.combine(font.pointSize)
        hasher.combine(inkColor)
        hasher.combine(isStrikethrough)
        if !inlineMath.isEmpty {
            hasher.combine(inlineMath)
            hasher.combine(dark)
        }
        let sig = hasher.finalize()
        guard sig != lastSignature else { return }
        lastSignature = sig
        currentFont = font
        currentTextStyle = block.textStyle

        let attrKey = NSNumber(value: sig)
        let attributed: NSAttributedString
        if let cached = Self.attributedStringCache.object(forKey: attrKey) {
            attributed = cached
        } else {
            let built = IOSBlockTextStyleHelper.buildAttributedString(
                block: block,
                fontFamily: fontFamily,
                font: font,
                inkColor: inkColor,
                isStrikethrough: isStrikethrough
            )
            attributed = RoweInlineMathText.project(built, inline: inlineMath, dark: dark)
            Self.attributedStringCache.setObject(attributed, forKey: attrKey, cost: inlineMath.isEmpty ? 0 : RoweInlineMathText.cacheCost(attributed))
        }
        let previousInline = inlineMap != nil
        let map = inlineMath.isEmpty ? nil : RoweInlineMathText.map(in: attributed, sourceLength: block.content.utf16.count)
        inlineMap = map?.entries.isEmpty == false ? map : nil
        if let inlineMap {
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = RoweInlineMathText.accessibilityLabel(source: block.content, map: inlineMap)
            accessibilityHint = "Edit text and equations"
        } else if previousInline {
            isAccessibilityElement = false
            accessibilityLabel = nil
            accessibilityHint = nil
        }
        let prevHeight = cachedHeight
        textStorage.setAttributedString(attributed)
        cachedHeight = nil
        if bounds.width > 0 {
            let nextH = measuredSize(forWidth: bounds.width).height
            if prevHeight == nil || abs(nextH - (prevHeight ?? 0)) >= 0.5 {
                invalidateIntrinsicContentSize()
            }
        } else {
            invalidateIntrinsicContentSize()
        }
        setNeedsDisplay()
    }

    func measuredSize(forWidth width: CGFloat) -> CGSize {
        if let h = cachedHeight, abs(width - cachedWidth) < 0.5 {
            return CGSize(width: width, height: h)
        }
        let targetWidth = max(20, width)
        let widthBucket = Int((targetWidth * 2.0).rounded())
        let heightKey = "\(lastSignature)-\(widthBucket)" as NSString
        if let hit = Self.heightCache.object(forKey: heightKey) {
            let h = CGFloat(hit.doubleValue)
            cachedWidth = width
            cachedHeight = h
            return CGSize(width: width, height: h)
        }
        if !textContainer.size.width.isFinite || abs(textContainer.size.width - targetWidth) > 0.5 {
            textContainer.size = CGSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
            if textStorage.length > 0 {
                layoutManager.invalidateLayout(
                    forCharacterRange: NSRange(location: 0, length: textStorage.length),
                    actualCharacterRange: nil
                )
            }
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let h = IOSBlockTextStyleHelper.measuredHeight(usedHeight: used.height, font: currentFont, textStyle: currentTextStyle)
        Self.heightCache.setObject(NSNumber(value: Double(h)), forKey: heightKey)
        cachedWidth = width
        cachedHeight = h
        return CGSize(width: width, height: h)
    }

    override var intrinsicContentSize: CGSize {
        let w = bounds.width > 0 ? bounds.width : cachedWidth
        guard w.isFinite, w > 0 else {
            return super.intrinsicContentSize
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: measuredSize(forWidth: w).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, cachedWidth > 0, abs(bounds.width - cachedWidth) >= 0.5 {
            cachedHeight = nil
            cachedWidth = -1
            invalidateIntrinsicContentSize()
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard textStorage.length > 0 else { return }
        let targetWidth = max(20, bounds.width)
        if abs(textContainer.size.width - targetWidth) > 0.5 {
            textContainer.size = CGSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        guard glyphRange.length > 0 else { return }
        let origin = CGPoint(x: 0, y: IOSBlockTextStyleHelper.verticalInset)
        layoutManager.drawBackground(forGlyphRange: glyphRange, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
    }

    private func prepareInlineLayout() {
        let targetWidth = max(20, bounds.width > 0 ? bounds.width :
            (cachedWidth > 0 ? cachedWidth : textContainer.size.width))
        if abs(textContainer.size.width - targetWidth) > 0.5 {
            textContainer.size = CGSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
    }

    func sourceOffset(at point: CGPoint) -> Int {
        prepareInlineLayout()
        return RoweInlineMathText.sourceOffset(at: CGPoint(x: max(0, point.x), y: max(0, point.y - IOSBlockTextStyleHelper.verticalInset)),
                                               storage: textStorage, manager: layoutManager, container: textContainer,
                                               map: inlineMap)
    }

    func inlineMathLayoutSnapshot() -> RoweInlineMathLayoutSnapshot {
        prepareInlineLayout()
        return RoweInlineMathText.snapshot(storage: textStorage, manager: layoutManager, container: textContainer,
                                           origin: CGPoint(x: 0, y: IOSBlockTextStyleHelper.verticalInset), map: inlineMap)
    }

    override func accessibilityActivate() -> Bool {
        guard let offset = inlineMap?.entries.first?.equation.editOffset, let callback = onTapCharacterIndex else {
            return super.accessibilityActivate()
        }
        callback(offset)
        return true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        onTapCharacterIndex?(sourceOffset(at: recognizer.location(in: self)))
    }
}

// MARK: - UIKit Block TextView (TextKit-1 Exact Parity + Conditional Height Invalidation + Debounced Typing)

private struct IOSBlockTextView: UIViewRepresentable {
    let block: Block
    let fontFamily: FontFamily
    let font: UIFont
    let inkColor: UIColor
    let isStrikethrough: Bool
    let isFocused: Bool
    let isDisabled: Bool
    let caretRequest: BlockCaretRequest?

    var onContentChange: (String) -> Void
    var onFocusGained: () -> Void
    var onFocusLost: () -> Void
    var onReturnSplit: (_ utf16Offset: Int) -> Void
    var onBackspaceAtStart: () -> Void
    var onPasteContent: (_ utf16Offset: Int, _ selectionLength: Int, _ text: String, _ html: String?) -> Void
    var onPasteImage: (UIImage) -> Void = { _ in }
    var onSelectionChange: (_ location: Int, _ length: Int) -> Void
    var onRegisterPendingFlush: ((() -> Void)?) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> RoweIOSUITextView {
        let tv = RoweIOSUITextView()
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.currentFont = font
        tv.currentTextStyle = block.textStyle
        tv.backgroundColor = .clear
        tv.isScrollEnabled = false
        tv.textContainer.widthTracksTextView = false
        tv.textContainer.lineBreakMode = .byWordWrapping
        tv.textContainer.maximumNumberOfLines = 0
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainerInset = UIEdgeInsets(top: IOSBlockTextStyleHelper.verticalInset, left: 0, bottom: IOSBlockTextStyleHelper.verticalInset, right: 0)
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .vertical)
        context.coordinator.syncFromModel(tv, force: true)

        if let req = caretRequest, req.blockId == block.id {
            context.coordinator.lastHandledRequestId = req.id
            tv.pendingFocusOnAttach = !isDisabled
            tv.pendingCaretOffset = req.utf16Offset
        } else if isFocused && !isDisabled {
            tv.pendingFocusOnAttach = true
        }
        return tv
    }

    func updateUIView(_ uiView: RoweIOSUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.currentFont = font
        uiView.currentTextStyle = block.textStyle
        if uiView.isEditable == isDisabled {
            uiView.isEditable = !isDisabled
        }
        context.coordinator.syncFromModel(uiView, force: false)

        if let req = caretRequest, req.blockId == block.id, context.coordinator.lastHandledRequestId != req.id {
            context.coordinator.lastHandledRequestId = req.id
            if !isDisabled {
                uiView.requestDeferredFocus(caretOffset: req.utf16Offset)
            }
        } else if isFocused && !uiView.isFirstResponder && !isDisabled {
            uiView.requestDeferredFocus(caretOffset: uiView.focusCoordinator.pendingCaretOffset)
        } else if isDisabled && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    static func dismantleUIView(_ uiView: RoweIOSUITextView, coordinator: Coordinator) {
        coordinator.flushPendingCommitIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RoweIOSUITextView, context: Context) -> CGSize? {
        let proposed = proposal.width
        let targetWidth: CGFloat
        if let w = proposed, w.isFinite, w > 0 {
            targetWidth = w
        } else if uiView.bounds.width.isFinite, uiView.bounds.width > 0 {
            targetWidth = uiView.bounds.width
        } else {
            return nil
        }
        return uiView.measuredSize(forWidth: targetWidth)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: IOSBlockTextView
        var isApplyingModelSync = false
        var lastHandledRequestId: UUID?
        var lastStyleSignature: Int = 0
        private var pendingCommitWork: DispatchWorkItem?
        private var pendingEdit: (blockId: String, content: String)?
        private var lastWasEmpty: Bool = false
        private var hadLiveSlash = false

        init(parent: IOSBlockTextView) {
            self.parent = parent
        }

        func flushPendingCommitIfNeeded() {
            pendingCommitWork?.cancel()
            pendingCommitWork = nil
            guard let edit = pendingEdit else { return }
            pendingEdit = nil
            parent.onRegisterPendingFlush(nil)
            if edit.blockId == parent.block.id {
                parent.onContentChange(edit.content)
            }
        }

        private func scheduleDebouncedCommit(_ content: String) {
            pendingEdit = (parent.block.id, content)
            parent.onRegisterPendingFlush { [weak self] in
                self?.flushPendingCommitIfNeeded()
            }
            pendingCommitWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingCommitIfNeeded()
            }
            pendingCommitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }

        func syncFromModel(_ tv: RoweIOSUITextView, force: Bool) {
            if !force && tv.markedTextRange != nil { return }
            if !force, let pending = pendingEdit, pending.blockId == parent.block.id {
                return
            }

            var hasher = Hasher()
            hasher.combine(parent.font.fontName)
            hasher.combine(parent.font.pointSize)
            hasher.combine(parent.inkColor)
            hasher.combine(parent.isStrikethrough)
            hasher.combine(parent.block.isInlineCode)
            hasher.combine(parent.block.runs)
            let styleSig = hasher.finalize()
            let textMatches = (tv.text ?? "") == parent.block.content
            let styleMatches = (styleSig == lastStyleSignature)

            if !force && textMatches && styleMatches { return }
            lastStyleSignature = styleSig
            lastWasEmpty = parent.block.content.isEmpty
            hadLiveSlash = EditorSlashTrigger.query(in: parent.block.content) != nil

            isApplyingModelSync = true
            defer { isApplyingModelSync = false }

            let baseAttrs = IOSBlockTextStyleHelper.baseAttributes(
                block: parent.block,
                font: parent.font,
                inkColor: parent.inkColor,
                isStrikethrough: parent.isStrikethrough
            )
            tv.typingAttributes = baseAttrs

            let attributed = IOSBlockTextStyleHelper.buildAttributedString(
                block: parent.block,
                fontFamily: parent.fontFamily,
                font: parent.font,
                inkColor: parent.inkColor,
                isStrikethrough: parent.isStrikethrough
            )

            if textMatches && !force {
                tv.textStorage.beginEditing()
                tv.textStorage.setAttributedString(attributed)
                tv.textStorage.endEditing()
                tv.invalidateHeightIfNeeded()
                return
            }

            let saved = tv.selectedRange
            tv.attributedText = attributed
            let len = (parent.block.content as NSString).length
            let loc = min(saved.location, len)
            let selLen = min(saved.length, max(0, len - loc))
            tv.selectedRange = NSRange(location: loc, length: selLen)
            tv.invalidateHeightIfNeeded()
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onFocusGained()
            let sel = textView.selectedRange
            parent.onSelectionChange(sel.location, sel.length)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            flushPendingCommitIfNeeded()
            parent.onFocusLost()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingModelSync, textView.isFirstResponder else { return }
            let sel = textView.selectedRange
            parent.onSelectionChange(sel.location, sel.length)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == ">" && range.length == 0 && range.location >= 1 {
                let ns = (textView.text ?? "") as NSString
                if range.location <= ns.length && ns.character(at: range.location - 1) == 45 {
                    let replaceRange = NSRange(location: range.location - 1, length: 1)
                    let updated = ns.replacingCharacters(in: replaceRange, with: "→")
                    textView.text = updated
                    textView.selectedRange = NSRange(location: range.location, length: 0)
                    (textView as? RoweIOSUITextView)?.invalidateHeightIfNeeded()
                    pendingCommitWork?.cancel()
                    pendingCommitWork = nil
                    pendingEdit = nil
                    parent.onRegisterPendingFlush(nil)
                    parent.onContentChange(updated)
                    return false
                }
            }
            if text.count > 1 && MarkdownBlockParser.containsMarkdownSyntax(text) {
                flushPendingCommitIfNeeded()
                parent.onPasteContent(range.location, range.length, text, nil)
                return false
            }
            if text == "\n" {
                flushPendingCommitIfNeeded()
                parent.onReturnSplit(range.location)
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingModelSync else { return }
            if let tv = textView as? RoweIOSUITextView {
                tv.applyWrappingStyleForCurrentText()
                tv.resetHorizontalScroll()
            }
            let heightChanged = (textView as? RoweIOSUITextView)?.invalidateHeightIfNeeded() ?? false
            let text = textView.text ?? ""
            let nowEmpty = text.isEmpty
            let emptyToggled = (nowEmpty != lastWasEmpty)
            lastWasEmpty = nowEmpty

            // Commit immediately when height wraps to a new line, empty toggles, slash menu could trigger, or LaTeX '$' is present;
            // coalesce same-line plain-text keystrokes so large docs stay butter-smooth without full re-diffs.
            // A live command (or the edit that closes it) needs immediate feedback.
            // A slash earlier in ordinary prose/URLs does not.
            let liveSlash = EditorSlashTrigger.query(in: text) != nil
            let slashNeedsUpdate = liveSlash || hadLiveSlash
            hadLiveSlash = liveSlash
            if heightChanged || emptyToggled || slashNeedsUpdate {
                pendingCommitWork?.cancel()
                pendingCommitWork = nil
                pendingEdit = nil
                parent.onRegisterPendingFlush(nil)
                parent.onContentChange(text)
            } else {
                scheduleDebouncedCommit(text)
            }
        }
    }
}

private final class RoweIOSUITextView: UITextView {
    weak var coordinator: IOSBlockTextView.Coordinator?
    var currentFont: UIFont = UIFont.systemFont(ofSize: 15.5)
    var currentTextStyle: BlockTextStyle = .body
    var focusCoordinator = IOSEditorFocusScrollCoordinator()
    var pendingFocusOnAttach: Bool {
        get { focusCoordinator.pendingFocusOnAttach }
        set {
            if newValue {
                focusCoordinator.requestFocus(caretOffset: focusCoordinator.pendingCaretOffset)
            } else {
                focusCoordinator.clearPendingFocus()
            }
        }
    }
    var pendingCaretOffset: Int? {
        get { focusCoordinator.pendingCaretOffset }
        set { if focusCoordinator.pendingFocusOnAttach { focusCoordinator.requestFocus(caretOffset: newValue) } }
    }

    func requestDeferredFocus(caretOffset: Int?) {
        focusCoordinator.requestFocus(caretOffset: caretOffset)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.focusCoordinator.pendingFocusOnAttach else { return }
            self.focusPreservingScroll(caretOffset: self.focusCoordinator.pendingCaretOffset)
        }
    }
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat?

    convenience init() {
        // Explicit TextKit-1 stack so layout & glyph metrics are 100% identical to RoweIOSStaticTextUIView.
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        tc.widthTracksTextView = false
        tc.lineBreakMode = .byWordWrapping
        tc.maximumNumberOfLines = 0
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        self.init(frame: .zero, textContainer: tc)
    }

    private var lastAppliedCharWrap: Bool?

    func resetHorizontalScroll() {
        if abs(contentOffset.x) > 0.5 {
            contentOffset = CGPoint(x: 0, y: contentOffset.y)
        }
    }

    func applyWrappingStyleForCurrentText() {
        let current = text ?? ""
        // paragraphStyle already determines the wrap mode; do not rescan the block.
        let p = IOSBlockTextStyleHelper.paragraphStyle(for: current, textStyle: currentTextStyle)
        let needsCharWrap = p.lineBreakMode == .byCharWrapping
        if (typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.isEqual(p) != true {
            typingAttributes[.paragraphStyle] = p
        }
        guard lastAppliedCharWrap != needsCharWrap else { return }
        if textStorage.length > 0 {
            let fullRange = NSRange(location: 0, length: textStorage.length)
            textStorage.beginEditing()
            textStorage.addAttribute(.paragraphStyle, value: p, range: fullRange)
            textStorage.endEditing()
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        }
        lastAppliedCharWrap = needsCharWrap
    }

    private func updateContainerWidthIfNeeded(forWidth width: CGFloat) {
        let targetWidth = max(20, width - textContainerInset.left - textContainerInset.right)
        if !textContainer.size.width.isFinite || abs(textContainer.size.width - targetWidth) > 0.5 {
            textContainer.size = CGSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
            if textStorage.length > 0 {
                layoutManager.invalidateLayout(
                    forCharacterRange: NSRange(location: 0, length: textStorage.length),
                    actualCharacterRange: nil
                )
            }
        }
    }

    override var bounds: CGRect {
        didSet {
            if bounds.width.isFinite, bounds.width > 0 {
                updateContainerWidthIfNeeded(forWidth: bounds.width)
            }
            resetHorizontalScroll()
        }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let w = (size.width.isFinite && size.width > 0) ? size.width : (bounds.width > 0 ? bounds.width : (cachedWidth > 0 ? cachedWidth : 300))
        return measuredSize(forWidth: w)
    }

    override var intrinsicContentSize: CGSize {
        let w = bounds.width > 0 ? bounds.width : cachedWidth
        guard w.isFinite, w > 0 else {
            return super.intrinsicContentSize
        }
        let measured = measuredSize(forWidth: w)
        return CGSize(width: UIView.noIntrinsicMetric, height: measured.height)
    }

    private func enclosingScrollView() -> UIScrollView? {
        var current = superview
        while let v = current {
            if let sv = v as? UIScrollView, sv !== self {
                return sv
            }
            current = v.superview
        }
        return nil
    }

    func focusPreservingScroll(caretOffset: Int?) {
        guard isEditable else { return }
        guard focusCoordinator.canAcquireFocus(hasWindow: window != nil, isEditable: isEditable, boundsSize: bounds.size) else {
            focusCoordinator.requestFocus(caretOffset: caretOffset)
            return
        }
        if let caretOffset {
            focusCoordinator.requestFocus(caretOffset: caretOffset)
        }
        let len = (text as NSString).length
        let clamped = focusCoordinator.consumePendingCaretOffset(textLength: len)
        let scrollView = enclosingScrollView()
        let savedOffset = scrollView?.contentOffset
        if !isFirstResponder {
            becomeFirstResponder()
        }
        selectedRange = NSRange(location: clamped, length: 0)
        if let scrollView, let savedOffset {
            if abs(scrollView.contentOffset.y - savedOffset.y) > 2 {
                scrollView.setContentOffset(savedOffset, animated: false)
            }
            DispatchQueue.main.async { [weak scrollView] in
                guard let scrollView else { return }
                if abs(scrollView.contentOffset.y - savedOffset.y) > 40 {
                    scrollView.setContentOffset(savedOffset, animated: false)
                }
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard focusCoordinator.pendingFocusOnAttach,
              focusCoordinator.canAcquireFocus(hasWindow: window != nil, isEditable: isEditable, boundsSize: bounds.size) else {
            return
        }
        let target = focusCoordinator.pendingCaretOffset
        focusCoordinator.clearPendingFocus()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.focusPreservingScroll(caretOffset: target)
        }
    }

    func markHeightDirty() {
        cachedHeight = nil
        invalidateIntrinsicContentSize()
    }

    @discardableResult
    func invalidateHeightIfNeeded() -> Bool {
        let prev = cachedHeight
        let w = bounds.width > 0 ? bounds.width : cachedWidth
        cachedHeight = nil
        if w.isFinite, w > 0 {
            let next = measuredSize(forWidth: w).height
            if let prev, abs(next - prev) < 0.5 {
                return false
            }
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        return true
    }

    func measuredSize(forWidth width: CGFloat) -> CGSize {
        let safeWidth = (width.isFinite && width > 0) ? width : 300
        if let h = cachedHeight, abs(safeWidth - cachedWidth) < 0.5 {
            return CGSize(width: safeWidth, height: h)
        }
        updateContainerWidthIfNeeded(forWidth: safeWidth)
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let h = IOSBlockTextStyleHelper.measuredHeight(usedHeight: used.height, font: currentFont, textStyle: currentTextStyle)
        cachedWidth = safeWidth
        cachedHeight = h
        return CGSize(width: safeWidth, height: h)
    }

    override func layoutSubviews() {
        if bounds.width.isFinite, bounds.width > 0 {
            updateContainerWidthIfNeeded(forWidth: bounds.width)
        }
        super.layoutSubviews()
        resetHorizontalScroll()
        if bounds.width.isFinite, bounds.width > 0 {
            if cachedWidth > 0, abs(bounds.width - cachedWidth) >= 0.5 {
                cachedHeight = nil
                cachedWidth = -1
                invalidateIntrinsicContentSize()
            }
        }
        if focusCoordinator.pendingFocusOnAttach,
           focusCoordinator.canAcquireFocus(hasWindow: window != nil, isEditable: isEditable, boundsSize: bounds.size) {
            let target = focusCoordinator.pendingCaretOffset
            focusCoordinator.clearPendingFocus()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.focusPreservingScroll(caretOffset: target)
            }
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let pb = UIPasteboard.general
        if let img = pb.image, let coord = coordinator {
            coord.parent.onPasteImage(img)
            return
        }
        let htmlString: String? = {
            if let data = pb.data(forPasteboardType: "public.html"),
               let s = String(data: data, encoding: .utf8), !s.isEmpty {
                return s
            }
            if let s = pb.value(forPasteboardType: "public.html") as? String, !s.isEmpty {
                return s
            }
            return nil
        }()
        let plainString = pb.string

        let rtfMarkdown: String? = {
            guard htmlString == nil,
                  let rtfData = pb.data(forPasteboardType: "public.rtf"),
                  let attr = try? NSAttributedString(
                      data: rtfData,
                      options: [.documentType: NSAttributedString.DocumentType.rtf],
                      documentAttributes: nil
                  ) else {
                return nil
            }
            return Self.attributedStringToMarkdown(attr)
        }()

        let shouldRouteRich =
            (htmlString != nil) ||
            (rtfMarkdown != nil) ||
            (plainString != nil && MarkdownBlockParser.containsMarkdownSyntax(plainString!))

        if shouldRouteRich, let coord = coordinator {
            let sel = selectedRange
            coord.parent.onPasteContent(
                sel.location,
                sel.length,
                rtfMarkdown ?? plainString ?? "",
                htmlString
            )
            return
        }
        if let plain = plainString, !plain.isEmpty {
            // Insert plain text inheriting Rowe's paragraph/wrapping attributes so pasted URLs wrap immediately
            insertText(plain)
            applyWrappingStyleForCurrentText()
            resetHorizontalScroll()
            invalidateHeightIfNeeded()
            setNeedsLayout()
            layoutIfNeeded()
            return
        }
        super.paste(sender)
        applyWrappingStyleForCurrentText()
        resetHorizontalScroll()
        invalidateHeightIfNeeded()
    }

    private static func attributedStringToMarkdown(_ attr: NSAttributedString) -> String? {
        guard attr.length > 0 else { return nil }
        var out = ""
        let full = NSRange(location: 0, length: attr.length)
        var hasFormatting = false

        attr.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let piece = (attr.string as NSString).substring(with: range)
            guard !piece.isEmpty else { return }
            if piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(piece)
                return
            }

            let font = attrs[.font] as? UIFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let isMono = traits.contains(.traitMonoSpace) || (font?.fontName.lowercased().contains("mono") == true)
            let isBold = traits.contains(.traitBold)
            let isItalic = traits.contains(.traitItalic)
            let isStrike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
            let link = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String)

            var formatted = piece
            if isMono {
                hasFormatting = true
                formatted = "`\(piece)`"
            } else {
                if isBold { hasFormatting = true; formatted = "**\(formatted)**" }
                if isItalic { hasFormatting = true; formatted = "*\(formatted)*" }
                if isStrike { hasFormatting = true; formatted = "~~\(formatted)~~" }
            }
            if let link, !link.isEmpty {
                hasFormatting = true
                formatted = "[\(formatted)](\(link))"
            }
            out.append(formatted)
        }
        return hasFormatting ? out : nil
    }

    override func deleteBackward() {
        let sel = selectedRange
        if sel.location == 0 && sel.length == 0 {
            coordinator?.parent.onBackspaceAtStart()
            return
        }
        super.deleteBackward()
    }
}

/// Reveals the native `CompactTabBarController` tab bar smoothly the moment a document begins
/// popping (via Back button or interactive zoom-dismiss drag), and re-hides it if an interactive
/// pop is cancelled — preventing the bottom bar from blinking in only after landing.
private struct IOSTabBarDismissRevealBridge: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BridgeViewController {
        BridgeViewController()
    }

    func updateUIViewController(_ uiViewController: BridgeViewController, context: Context) {}

    final class BridgeViewController: UIViewController {
        private var disabledDismissGestures: [ObjectIdentifier: (recognizer: UIGestureRecognizer, wasEnabled: Bool)] = [:]

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            suppressInteractiveDismissGestures()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            suppressInteractiveDismissGestures()
            // iOS 18+ zoom transitions attach their interactive dismissal gesture
            // after the push animation settles; re-check on the next runloop turn.
            DispatchQueue.main.async { [weak self] in
                self?.suppressInteractiveDismissGestures()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if isPoppingFromNavigationStack() {
                restoreInteractiveDismissGestures()
            }
            guard isPoppingFromNavigationStack(),
                  let tabBarController = findCompactTabBarController() else {
                return
            }
            tabBarController.setCompactTabBarHidden(false, animated: true)

            transitionCoordinator?.notifyWhenInteractionChanges { [weak tabBarController] context in
                if context.isCancelled {
                    tabBarController?.setCompactTabBarHidden(true, animated: true)
                }
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if isPoppingFromNavigationStack() || navigationController == nil {
                restoreInteractiveDismissGestures()
            }
        }

        private func suppressInteractiveDismissGestures() {
            guard let nav = findNavigationController() else { return }
            disableGestureIfNeeded(nav.interactivePopGestureRecognizer)
            if #available(iOS 26.0, *) {
                disableGestureIfNeeded(nav.interactiveContentPopGestureRecognizer)
            }
            // Disable UIKit's iOS 18+ zoom / navigation-transition interactive dismissal recognizers
            // while leaving all scroll, tap, and text-editing gestures untouched.
            var viewsToInspect: [UIView] = [nav.view]
            if let topView = nav.topViewController?.view {
                viewsToInspect.append(topView)
            }
            if let superview = nav.topViewController?.view.superview {
                viewsToInspect.append(superview)
            }
            for targetView in viewsToInspect {
                for gr in targetView.gestureRecognizers ?? [] {
                    if isNavigationDismissGesture(gr) {
                        disableGestureIfNeeded(gr)
                    }
                }
            }
        }

        private func isNavigationDismissGesture(_ gesture: UIGestureRecognizer) -> Bool {
            let className = String(describing: type(of: gesture))
            if className.contains("ScrollView") || className.contains("Text") {
                return false
            }
            return className.contains("Zoom")
                || className.contains("NavigationTransition")
                || className.contains("Parallax")
                || className.contains("InteractiveDismiss")
                || className.contains("PopGesture")
                || className.contains("ScreenEdgePan")
        }

        private func disableGestureIfNeeded(_ gesture: UIGestureRecognizer?) {
            guard let gesture else { return }
            let key = ObjectIdentifier(gesture)
            if disabledDismissGestures[key] == nil {
                disabledDismissGestures[key] = (gesture, gesture.isEnabled)
            }
            if gesture.isEnabled {
                gesture.isEnabled = false
            }
        }

        private func restoreInteractiveDismissGestures() {
            for (_, entry) in disabledDismissGestures {
                entry.recognizer.isEnabled = entry.wasEnabled
            }
            disabledDismissGestures.removeAll()
        }

        private func findNavigationController() -> UINavigationController? {
            if let direct = navigationController { return direct }
            var current: UIViewController? = self
            while let vc = current {
                if let nav = vc.navigationController { return nav }
                current = vc.parent
            }
            return nil
        }

        private func isPoppingFromNavigationStack() -> Bool {
            var current: UIViewController? = self
            while let vc = current {
                if vc.isMovingFromParent {
                    return true
                }
                current = vc.parent
            }
            return false
        }

        private func findCompactTabBarController() -> CompactTabBarController? {
            if let direct = tabBarController as? CompactTabBarController {
                return direct
            }
            var current: UIViewController? = self
            while let vc = current {
                if let match = vc as? CompactTabBarController {
                    return match
                }
                if let tbc = vc.tabBarController as? CompactTabBarController {
                    return tbc
                }
                current = vc.parent
            }
            return nil
        }
    }
}

/// Off-main-thread cached image renderer for document image blocks.
private struct IOSCachedDocumentImageView: View {
    let blockId: String
    let imageNamespace: Namespace.ID
    let base64: String
    let largeDocumentImages: Bool
    let pageInkColor: Color
    let onPreview: () -> Void
    let onDelete: () -> Void

    @State private var cgImage: CGImage?
    @State private var failedToDecode = false

    private var maxPixel: Int { largeDocumentImages ? 1600 : 960 }
    private var cacheId: String { "doc-img-\(blockId)-\(maxPixel)-\(RoweImageDimensionProbe.fastBase64CacheId(base64))" }

    var body: some View {
        let resolved = cgImage ?? PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: maxPixel)
        Group {
            if let cg = resolved {
                let imgW = max(1, CGFloat(cg.width))
                let imgH = max(1, CGFloat(cg.height))
                let aspect = imgW / imgH
                let maxH: CGFloat = largeDocumentImages ? 680 : 300
                let effectiveMaxW = maxH * aspect

                ZStack(alignment: .topTrailing) {
                    Image(decorative: cg, scale: 1.0)
                        .resizable()
                        .aspectRatio(aspect, contentMode: .fit)
                        .frame(maxWidth: effectiveMaxW)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(pageInkColor.opacity(0.10), lineWidth: 0.75)
                        )
                        .matchedTransitionSource(id: "doc-img-\(blockId)", in: imageNamespace)
                        .onTapGesture {
                            IOSHaptics.shared.tap()
                            onPreview()
                        }
                        .contextMenu {
                            Button(roweTitle: Text("View Full Screen"), symbol: "arrow.up.left.and.arrow.down.right") {
                                onPreview()
                            }
                            Button(roweTitle: Text("Copy Image"), symbol: "doc.on.doc") {
                                IOSHaptics.shared.tap()
                                UIPasteboard.general.image = UIImage(cgImage: cg)
                            }
                            Button(roweTitle: Text("Save to Photos"), symbol: "square.and.arrow.down") {
                                IOSHaptics.shared.tap()
                                UIImageWriteToSavedPhotosAlbum(UIImage(cgImage: cg), nil, nil, nil)
                            }
                            Button(roweTitle: Text("Delete Image"), symbol: "trash", role: .destructive) {
                                IOSHaptics.shared.destructive()
                                onDelete()
                            }
                        }

                    Button {
                        IOSHaptics.shared.tap()
                        UIPasteboard.general.image = UIImage(cgImage: cg)
                    } label: {
                        RoweIcon("doc.on.doc", size: 12, weight: .semibold)
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(.black.opacity(0.48)))
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Copy image")
                    .buttonStyle(RowePressScaleStyle())
                    .padding(8)
                }
            } else if failedToDecode {
                HStack(spacing: 8) {
                    RoweIcon("photo", size: 15)
                        .foregroundStyle(pageInkColor.opacity(0.45))
                    Text("Image unavailable")
                        .font(.system(size: 13))
                        .foregroundStyle(pageInkColor.opacity(0.55))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(pageInkColor.opacity(0.05)))
            } else {
                let probedSize = RoweImageDimensionProbe.probeBase64(base64)
                let maxH: CGFloat = largeDocumentImages ? 680 : 300
                let aspect = probedSize.map { max(1, $0.width) / max(1, $0.height) } ?? 1.6
                let placeholderW = maxH * aspect
                let placeholderH = probedSize != nil ? min(maxH, placeholderW / max(0.2, aspect)) : 200
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(pageInkColor.opacity(0.06))
                    .frame(maxWidth: placeholderW, minHeight: placeholderH, maxHeight: placeholderH)
                    .overlay(ProgressView())
            }
        }
        .task(id: cacheId) {
            if let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: maxPixel) {
                cgImage = cached
                failedToDecode = false
                return
            }
            let decoded = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: base64, maxPixel: maxPixel)
            cgImage = decoded
            failedToDecode = (decoded == nil)
        }
    }
}

/// Full-screen interactive document photo viewer with pinch/double-tap zoom, pan, Copy Image, and Save to Photos.
private struct IOSDocumentPhotoViewer: View {
    let route: IOSDocumentImagePresentation
    let onDismiss: () -> Void

    private var base64: String { route.base64 }

    @State private var decodedImage: UIImage?
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var didCopy: Bool = false
    @State private var didSave: Bool = false

    private var cacheId: String { "doc-preview-\(route.id)-\(RoweImageDimensionProbe.fastBase64CacheId(base64))" }

    var body: some View {
        let resolvedImage = decodedImage ?? PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 2048).map { UIImage(cgImage: $0) }
        // Show the very same decoded thumbnail on the first frame; upgrade it in
        // place when the full-size decode finishes. Never animate a spinner into a photo.
        let thumbnailID = "doc-img-\(route.id)-\(route.thumbnailPixels)-\(RoweImageDimensionProbe.fastBase64CacheId(base64))"
        let displayImage = resolvedImage ?? PinDecodedImageCache.shared.cachedCGImage(id: thumbnailID, maxPixel: route.thumbnailPixels).map { UIImage(cgImage: $0) }

        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if let image = displayImage {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(scale)
                        .offset(offset)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .gesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    let proposed = lastScale * value.magnification
                                    scale = min(max(proposed, 1.0), 5.0)
                                }
                                .onEnded { _ in
                                    if scale <= 1.04 {
                                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                                            scale = 1.0
                                            lastScale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                    } else {
                                        lastScale = scale
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { value in
                                    if scale > 1.02 {
                                        offset = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                    } else if value.translation.height > 0 {
                                        offset = CGSize(width: 0, height: value.translation.height)
                                    }
                                }
                                .onEnded { value in
                                    if scale <= 1.02 {
                                        if value.translation.height > 90 || value.predictedEndTranslation.height > 160 {
                                            IOSHaptics.shared.tap()
                                            onDismiss()
                                        } else {
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                                offset = .zero
                                            }
                                        }
                                    } else {
                                        lastOffset = offset
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                if scale > 1.05 {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                } else {
                                    scale = 2.5
                                    lastScale = 2.5
                                }
                            }
                        }
                } else {
                    ProgressView()
                        .tint(.white)
                }

                VStack {
                    HStack {
                        Spacer()
                        Button {
                            IOSHaptics.shared.tap()
                            onDismiss()
                        } label: {
                            RoweIcon("xmark", size: 14, weight: .bold)
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("Close image preview")
                        .buttonStyle(RowePressScaleStyle())
                        .roweIOSGlass(in: Circle(), interactive: true)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)

                    Spacer()

                    if let image = resolvedImage {
                        IOSGlassMorphContainer(spacing: 14) {
                            HStack(spacing: 12) {
                                Button {
                                    IOSHaptics.shared.tap()
                                    UIPasteboard.general.image = image
                                    withAnimation { didCopy = true }
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                                        withAnimation { didCopy = false }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        RoweIcon(didCopy ? "checkmark" : "doc.on.doc", size: 14, weight: .semibold)
                                        Text(didCopy ? "Copied" : "Copy Image")
                                            .font(.system(size: 14.5, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .frame(height: 46)
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(RowePressScaleStyle())
                                .roweIOSGlassCapsule(interactive: true)

                                Button {
                                    IOSHaptics.shared.tap()
                                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                                    withAnimation { didSave = true }
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                                        withAnimation { didSave = false }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        RoweIcon(didSave ? "checkmark" : "square.and.arrow.down", size: 14, weight: .semibold)
                                        Text(didSave ? "Saved" : "Download")
                                            .font(.system(size: 14.5, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .frame(height: 46)
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(RowePressScaleStyle())
                                .roweIOSGlassCapsule(interactive: true)
                            }
                        }
                        .padding(.bottom, 26)
                    }
                }
            }
        }
        .task(id: cacheId) {
            if let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 2048) {
                decodedImage = UIImage(cgImage: cached)
                return
            }
            if let cg = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: base64, maxPixel: 2048) {
                decodedImage = UIImage(cgImage: cg)
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func iosEditorNoScrollEdgeEffect() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: [.top, .bottom])
        } else {
            self
        }
        #else
        self
        #endif
    }
}
