import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision
import RoweCore

enum MacPinMediaFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case media = "Photos"
    case text = "Notes"
    case link = "Links"

    var id: String { rawValue }
}

struct PinboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Bindable var store: WorkspaceStore

    @State private var selectedFilter: MacPinMediaFilter = .all
    @State private var selectedTag: String? = nil
    @State private var searchText: String = ""
    @State private var activeDetailPinId: String? = nil
    @State private var hiddenSourceID: String?
    @State private var presentationGeneration = 0
    @State private var isDropTargeted: Bool = false
    @State private var keyMonitor: Any? = nil

    // Batch selection & marquee drag state
    @State private var selectedPinIds: Set<String> = []
    @State private var selectionAnchorPinId: String? = nil
    @State private var marqueeInitialSelection: Set<String> = []
    @State private var pinFrameBox = MacPinFrameBox()
    @State private var dragStartPoint: CGPoint? = nil
    @State private var dragCurrentPoint: CGPoint? = nil
    @State private var showBatchTagField: Bool = false
    @State private var batchTagDraft: String = ""
    @State private var batchCopyConfirmed: Bool = false
    @State private var recentlyDeletedPinIds: [String] = []
    @State private var debouncedSearchText: String = ""
    @State private var searchDebounceTask: Task<Void, Never>? = nil

    private var reduceDetailMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }
    private var detailSpring: Animation {
        reduceDetailMotion ? .easeOut(duration: 0.14) : .spring(response: 0.42, dampingFraction: 0.84)
    }

    private var isDark: Bool { colorScheme == .dark }

    private var resolvedAccentHex: String {
        store.settings.accentColor.resolvedHex(isDark: isDark)
    }

    private var resolvedAccent: Color {
        Color(hex: resolvedAccentHex)
    }

    private var onAccentForeground: Color {
        (DocumentStyle.isHexLight(resolvedAccentHex) || store.settings.accentColor.prefersDarkForeground(isDark: isDark))
            ? Color(hex: "#111317")
            : .white
    }

    private var allPins: [RoweDocument] {
        store.allPins()
    }

    private var topTags: [(tag: String, count: Int)] {
        Array(store.allPinTags().prefix(18))
    }

    private var filteredPins: [RoweDocument] {
        let q = debouncedSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedFilter == .all && selectedTag == nil && q.isEmpty {
            return allPins
        }
        return allPins.filter { doc in
            guard let pin = doc.pinMetadata else { return false }
            switch selectedFilter {
            case .all: break
            case .media: if pin.kind != .media { return false }
            case .text: if pin.kind != .text { return false }
            case .link: if pin.kind != .link { return false }
            }
            if let selectedTag, !pin.effectiveTags.contains(selectedTag) {
                return false
            }
            if !q.isEmpty {
                let matched = pin.text.localizedCaseInsensitiveContains(q)
                    || (pin.link?.title?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.domain.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.siteName?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.authorName?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.authorHandle?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.summary?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.link?.quotedText?.localizedCaseInsensitiveContains(q) ?? false)
                    || (pin.extractedOCRText?.localizedCaseInsensitiveContains(q) ?? false)
                    || pin.effectiveTags.contains(where: { $0.localizedCaseInsensitiveContains(q) || (q.hasPrefix("#") && $0.localizedCaseInsensitiveContains(String(q.dropFirst()))) })
                if !matched { return false }
            }
            return true
        }
    }

    var body: some View {
        let pins = filteredPins
        let isFiltered = selectedFilter != .all || selectedTag != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        GeometryReader { geo in
            let cols = adaptiveColumns(for: geo.size.width)

            ZStack {
                ScrollView {
                    if pins.isEmpty {
                            emptyStateView(isFiltered: isFiltered)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 72)
                        } else {
                            let layoutAnimationKey = pins.map { doc -> String in
                                let tagCount = doc.pinMetadata?.effectiveTags.count ?? 0
                                let tagging = doc.pinMetadata?.isTaggingInFlight == true ? 1 : 0
                                let previewVer = doc.pinMetadata?.link?.previewVersion ?? 0
                                let hasImg = doc.pinMetadata?.link?.previewImageBase64 != nil ? 1 : 0
                                return "\(doc.id)-\(tagCount)-\(tagging)-\(previewVer)-\(hasImg)"
                            }
                            let layoutFingerprint: Int = {
                                var fpHasher = Hasher()
                                for doc in pins {
                                    let meta = doc.pinMetadata
                                    fpHasher.combine(doc.id)
                                    fpHasher.combine(meta?.effectiveTags.count ?? 0)
                                    fpHasher.combine(meta?.isTaggingInFlight == true)
                                    fpHasher.combine(meta?.link?.previewVersion ?? 0)
                                    fpHasher.combine(meta?.link?.previewImageBase64 != nil)
                                    fpHasher.combine(meta?.text.utf8.count ?? 0)
                                }
                                return fpHasher.finalize()
                            }()
                            let needsDetailAnchors = activeDetailPinId != nil || hiddenSourceID != nil
                            ZStack(alignment: .topLeading) {
                                PinboardMasonryLayout(columns: cols, spacing: 14, layoutFingerprint: layoutFingerprint) {
                                    ForEach(pins) { doc in
                                        if let pin = doc.pinMetadata {
                                            let isPicked = selectedPinIds.contains(doc.id)
                                            MacPinMasonryCard(
                                                doc: doc,
                                                pin: pin,
                                                isHighlighted: store.highlightedPinId == doc.id,
                                                isSelecting: !selectedPinIds.isEmpty,
                                                isSelected: isPicked,
                                                resolvedAccent: resolvedAccent,
                                                onAccentForeground: onAccentForeground,
                                                reduceMotion: reduceDetailMotion,
                                                onTap: {
                                                    handlePinClick(doc, in: pins)
                                                },
                                                onToggleSelect: {
                                                    HapticsManager.shared.tap()
                                                    toggleSelection(doc.id)
                                                },
                                                onConvertToDoc: {
                                                    _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                                                },
                                                onRefreshPreview: {
                                                    HapticsManager.shared.tap()
                                                    store.refreshPinLinkPreview(id: doc.id)
                                                },
                                                onDelete: {
                                                    HapticsManager.shared.destructive()
                                                    store.deletePin(id: doc.id)
                                                    showUndoToast(for: [doc.id])
                                                }
                                            )
                                            .equatable()
                                            .opacity(hiddenSourceID == doc.id ? 0 : 1)
                                            .anchorPreference(key: MacPinAnchors.self, value: .bounds) { anchor in
                                                needsDetailAnchors ? MacPinAnchorValues(cards: [doc.id: anchor]) : MacPinAnchorValues()
                                            }
                                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pinboardCanvas")) } action: { rect in
                                                pinFrameBox.frames[doc.id] = rect
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 24)
                                .padding(.top, 14)
                                .padding(.bottom, 120)
                                .animation(
                                    reduceDetailMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.40, dampingFraction: 0.82),
                                    value: layoutAnimationKey
                                )

                                if let rect = selectionMarqueeRect {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(resolvedAccent.opacity(0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(resolvedAccent.opacity(0.70), lineWidth: 1.2)
                                        )
                                        .frame(width: rect.width, height: rect.height)
                                        .offset(x: rect.minX, y: rect.minY)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(minHeight: max(360, geo.size.height - 130), alignment: .topLeading)
                            .coordinateSpace(name: "pinboardCanvas")
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if !selectedPinIds.isEmpty {
                                    exitSelectionMode()
                                }
                            }
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 8, coordinateSpace: .named("pinboardCanvas"))
                                    .onChanged { value in
                                        guard !store.isPinComposerPresented && activeDetailPinId == nil else { return }
                                        if dragStartPoint == nil {
                                            dragStartPoint = value.startLocation
                                            let additive = NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty == false
                                            marqueeInitialSelection = additive ? selectedPinIds : []
                                        }
                                        dragCurrentPoint = value.location
                                        if let marquee = selectionMarqueeRect {
                                            let hitIds = Set(pinFrameBox.frames.compactMap { id, frame in
                                                frame.intersects(marquee) ? id : nil
                                            })
                                            selectedPinIds = marqueeInitialSelection.union(hitIds)
                                        }
                                    }
                                    .onEnded { _ in
                                        dragStartPoint = nil
                                        dragCurrentPoint = nil
                                        marqueeInitialSelection = []
                                    }
                            )
                        }
                    }
                    .transformAnchorPreference(key: MacPinAnchors.self, value: .bounds) { $0.viewport = $1 }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            headerBar
                            filterStrip
                        }
                        .roweStickyTopBarGlass()
                    }
                    .onChange(of: searchText) { _, newValue in
                        searchDebounceTask?.cancel()
                        if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            debouncedSearchText = ""
                        } else {
                            searchDebounceTask = Task {
                                try? await Task.sleep(nanoseconds: 120_000_000)
                                guard !Task.isCancelled else { return }
                                debouncedSearchText = newValue
                            }
                        }
                    }
                    .allowsHitTesting(activeDetailPinId == nil && hiddenSourceID == nil)
                    .accessibilityHidden(activeDetailPinId != nil)

                // Bottom Floating Batch Action Dock or Undo Banner
                VStack {
                    Spacer()
                    if !selectedPinIds.isEmpty {
                        batchActionDock(pins: pins)
                            .padding(.bottom, 22)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if !recentlyDeletedPinIds.isEmpty {
                        undoDeleteBanner(pinIds: recentlyDeletedPinIds)
                            .padding(.bottom, 24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduceDetailMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: !selectedPinIds.isEmpty)

                // Clean Task-Style Centered Pin Composer Popover
                if store.isPinComposerPresented {
                    Color.black.opacity(0.2)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                                store.isPinComposerPresented = false
                            }
                        }
                        .transition(.opacity)

                    MacPinComposerPopover(
                        store: store,
                        resolvedAccent: resolvedAccent,
                        onAccentForeground: onAccentForeground,
                        onClose: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                                store.isPinComposerPresented = false
                            }
                        }
                    )
                    .offset(y: -56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.roweUnblur)
                }

            }
            // Resolve anchors in the overlay's coordinate space: unlike marquee rects,
            // these account for scroll offset, window resizing and masonry reflow.
            .overlayPreferenceValue(MacPinAnchors.self) { anchors in
                GeometryReader { board in
                    ZStack {
                        if let id = activeDetailPinId,
                           let doc = store.documents.first(where: { $0.id == id && $0.isPinboardItem }),
                           let pin = doc.pinMetadata {
                            let viewport = anchors.viewport.map { board[$0] } ?? CGRect(origin: .zero, size: board.size)
                            let origin = anchors.cards[id].flatMap { PinFlightOrigin(card: board[$0], viewport: viewport) }
                            Color.black.opacity(isDark ? 0.38 : 0.20)
                                .ignoresSafeArea()
                                .onTapGesture { closeDetailModal() }
                                .transition(.opacity)

                            MacPinDetailModal(
                                store: store,
                                doc: doc,
                                resolvedAccent: resolvedAccent,
                                onAccentForeground: onAccentForeground,
                                onDeleted: {
                                    closeDetailModal()
                                    showUndoToast(for: [id])
                                },
                                onClose: closeDetailModal
                            )
                            .id(id)
                            .shadow(color: .black.opacity(isDark ? 0.40 : 0.16), radius: 26, y: 12)
                            .transition(pinFlight(origin: origin, board: board.size, doc: doc, pin: pin))
                            .accessibilityAddTraits(.isModal)
                            .zIndex(1)
                        }
                    }
                    .frame(width: board.size.width, height: board.size.height)
                }
                .allowsHitTesting(activeDetailPinId != nil)
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(resolvedAccent, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                        .background(resolvedAccent.opacity(0.06))
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.image, .fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
                handleBoardDrop(providers)
                return true
            }
        }
        .onAppear {
            installBoardKeyMonitor()
            store.backfillIncompleteLinkPreviewsIfNeeded()
            if let highlight = store.highlightedPinId {
                presentDetail(highlight)
                store.highlightedPinId = nil
            }
        }
        .onDisappear {
            removeBoardKeyMonitor()
            presentationGeneration += 1
            hiddenSourceID = nil
            activeDetailPinId = nil
        }
        .onChange(of: activeDetailPinId.map { id in allPins.contains { $0.id == id } }) { _, exists in
            if exists == false { closeDetailModal() }
        }
        .onChange(of: store.highlightedPinId) { _, newId in
            if let newId {
                presentDetail(newId)
                store.highlightedPinId = nil
            }
        }
    }

    private var selectionMarqueeRect: CGRect? {
        guard let start = dragStartPoint, let cur = dragCurrentPoint else { return nil }
        let minX = min(start.x, cur.x)
        let minY = min(start.y, cur.y)
        let w = abs(cur.x - start.x)
        let h = abs(cur.y - start.y)
        guard w > 4 || h > 4 else { return nil }
        return CGRect(x: minX, y: minY, width: w, height: h)
    }

    private func handlePinClick(_ doc: RoweDocument, in pins: [RoweDocument]) {
        HapticsManager.shared.tap()
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchorId = selectionAnchorPinId ?? selectedPinIds.first,
           let aIdx = pins.firstIndex(where: { $0.id == anchorId }),
           let bIdx = pins.firstIndex(where: { $0.id == doc.id }) {
            let range = min(aIdx, bIdx)...max(aIdx, bIdx)
            let rangeIds = Set(pins[range].map(\.id))
            selectedPinIds = flags.contains(.command) ? selectedPinIds.union(rangeIds) : rangeIds
            return
        }
        if flags.contains(.command) || !selectedPinIds.isEmpty {
            toggleSelection(doc.id)
            return
        }
        selectionAnchorPinId = doc.id
        presentDetail(doc.id)
    }

    private func toggleSelection(_ id: String) {
        if selectedPinIds.contains(id) {
            selectedPinIds.remove(id)
        } else {
            selectedPinIds.insert(id)
            selectionAnchorPinId = id
        }
    }

    private func exitSelectionMode() {
        withAnimation(reduceDetailMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
            selectedPinIds.removeAll()
            selectionAnchorPinId = nil
            showBatchTagField = false
            batchTagDraft = ""
        }
    }

    private func presentDetail(_ id: String) {
        guard activeDetailPinId != id else { return }
        presentationGeneration += 1
        hiddenSourceID = reduceDetailMotion ? nil : id
        withAnimation(detailSpring) { activeDetailPinId = id }
    }

    private func closeDetailModal() {
        guard activeDetailPinId != nil else { return }
        let generation = presentationGeneration
        withAnimation(detailSpring, completionCriteria: .removed) {
            activeDetailPinId = nil
        } completion: {
            // A later open shouldn't unhide the new card when the old flight ends.
            if generation == presentationGeneration, activeDetailPinId == nil {
                hiddenSourceID = nil
            }
        }
    }

    private func pinFlight(origin: PinFlightOrigin?, board: CGSize, doc: RoweDocument, pin: PinMetadata) -> AnyTransition {
        guard !reduceDetailMotion, let origin else { return .opacity }
        let tile = MacPinMasonryCard(
            doc: doc, pin: pin, isHighlighted: false, isSelecting: false, isSelected: false,
            resolvedAccent: resolvedAccent, onAccentForeground: onAccentForeground, reduceMotion: true,
            onTap: {}, onToggleSelect: {}, onConvertToDoc: {}, onRefreshPreview: {}, onDelete: {}
        )
        return .modifier(
            active: MacPinFlight(progress: 0, origin: origin, board: board, tile: tile),
            identity: MacPinFlight(progress: 1, origin: origin, board: board, tile: tile)
        )
    }

    private func adaptiveColumns(for width: CGFloat) -> Int {
        if width >= 1220 { return 5 }
        if width >= 940 { return 4 }
        return 3
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text("Pinboard")
                .font(.system(size: 24, weight: .bold))

            Spacer()

            HStack(spacing: 6) {
                RoweIcon("magnifyingglass", size: 12, weight: .medium)
                    .foregroundStyle(.secondary)
                TextField("Search pins, #tags, or OCR…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .frame(width: 214)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        RoweIcon("xmark.circle.fill", size: 12)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(Text("Clear pin search"))
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .roweGlassCapsule(interactive: true)

            GlassPillButton("Add Pin", systemImage: "plus", tint: resolvedAccent) {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                    store.isPinComposerPresented = true
                }
            }
            .help("New Pin (⌘L or ⌘N)")

            RoweGlassCircleMenu(
                systemImage: "square.and.arrow.up",
                helpText: "Export Pinboard",
                size: 32,
                items: [
                    RoweGlassActionMenuItem(title: "Export as Markdown…", icon: "doc.text") {
                        exportPinboard(format: "md")
                    },
                    RoweGlassActionMenuItem(title: "Export as Plain Text…", icon: "doc.plaintext") {
                        exportPinboard(format: "txt")
                    },
                    RoweGlassActionMenuItem(title: "Export as HTML Gallery…", icon: "globe") {
                        exportPinboard(format: "html")
                    }
                ]
            )
        }
        .padding(.leading, store.isLeftSidebarVisible ? 24 : 62)
        .padding(.trailing, 24)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .animation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion), value: store.isLeftSidebarVisible)
    }

    private func batchActionDock(pins: [RoweDocument]) -> some View {
        let allIds = Set(pins.map(\.id))
        let allSelected = !pins.isEmpty && selectedPinIds == allIds
        let count = selectedPinIds.count

        return VStack(spacing: 8) {
            if showBatchTagField {
                HStack(spacing: 8) {
                    RoweIcon("number", size: 12, weight: .semibold)
                        .foregroundStyle(.secondary)
                    TextField("Add tag to \(count) pins…", text: $batchTagDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .frame(width: 190)
                        .onSubmit(applyBatchTag)
                    Button(action: applyBatchTag) {
                        Text("Apply")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(onAccentForeground)
                            .padding(.horizontal, 12)
                            .frame(height: 26)
                            .background(Capsule().fill(resolvedAccent))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(batchTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .roweGlassCapsule(interactive: false)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 6) {
                Text("\(count) Selected")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .padding(.leading, 6)
                    .padding(.trailing, 4)

                MacSelectionBarButton(
                    title: allSelected ? "Deselect All" : "Select All",
                    tint: resolvedAccent
                ) {
                    HapticsManager.shared.tap()
                    selectedPinIds = allSelected ? [] : allIds
                }

                Divider().frame(height: 18).opacity(0.3).padding(.horizontal, 2)

                MacSelectionBarButton(
                    title: "Tag",
                    systemImage: showBatchTagField ? "tag.fill" : "tag",
                    tint: showBatchTagField ? resolvedAccent : .primary
                ) {
                    HapticsManager.shared.tap()
                    withAnimation(reduceDetailMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        showBatchTagField.toggle()
                    }
                }

                MacSelectionBarButton(
                    title: "Merge to Doc",
                    systemImage: "doc.text"
                ) {
                    HapticsManager.shared.tap()
                    let ordered = pins.filter { selectedPinIds.contains($0.id) }.map(\.id)
                    _ = store.convertPinsToDocument(pinIds: ordered, openImmediately: true)
                    exitSelectionMode()
                }

                MacSelectionBarButton(
                    title: batchCopyConfirmed ? "Copied" : "Copy",
                    systemImage: batchCopyConfirmed ? "checkmark" : "doc.on.doc",
                    tint: batchCopyConfirmed ? .green : .primary
                ) {
                    HapticsManager.shared.tap()
                    copySelectedPins(pins: pins)
                }

                MacSelectionBarButton(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red
                ) {
                    HapticsManager.shared.destructive()
                    let toDelete = Array(selectedPinIds)
                    store.deletePins(ids: selectedPinIds)
                    exitSelectionMode()
                    showUndoToast(for: toDelete)
                }

                Divider().frame(height: 18).opacity(0.3).padding(.horizontal, 2)

                Button {
                    HapticsManager.shared.tap()
                    exitSelectionMode()
                } label: {
                    RoweIcon("xmark", size: 11, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text("Done"))
                .buttonStyle(.plain)
                .help("Done (Esc)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .roweGlassCapsule(interactive: false)
            .shadow(color: .black.opacity(0.20), radius: 18, y: 6)
        }
    }

    private func applyBatchTag() {
        let cleaned = batchTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !selectedPinIds.isEmpty else { return }
        HapticsManager.shared.tap()
        store.addPinTag(ids: selectedPinIds, tag: cleaned)
        batchTagDraft = ""
        withAnimation(reduceDetailMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
            showBatchTagField = false
        }
    }

    private func copySelectedPins(pins: [RoweDocument]) {
        let chosen = pins.filter { selectedPinIds.contains($0.id) }
        var textChunks: [String] = []
        var images: [NSImage] = []
        for doc in chosen {
            guard let pin = doc.pinMetadata else { continue }
            let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { textChunks.append(trimmed) }
            if let url = pin.link?.urlString, !url.isEmpty { textChunks.append(url) }
            for att in pin.attachments {
                if let data = Data(base64Encoded: att.imageBase64), let img = NSImage(data: data) {
                    images.append(img)
                }
            }
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        if !images.isEmpty && textChunks.isEmpty {
            pb.writeObjects(images)
        } else if !textChunks.isEmpty {
            pb.setString(textChunks.joined(separator: "\n\n"), forType: .string)
        }
        withAnimation { batchCopyConfirmed = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation { batchCopyConfirmed = false }
        }
    }

    private func undoDeleteBanner(pinIds: [String]) -> some View {
        let label = pinIds.count == 1 ? "Pin deleted" : "\(pinIds.count) pins deleted"
        return HStack(spacing: 14) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
            Button("Undo") {
                HapticsManager.shared.tap()
                store.restorePins(ids: Set(pinIds))
                withAnimation { recentlyDeletedPinIds = [] }
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(resolvedAccent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .roweGlassCapsule(interactive: true)
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private func showUndoToast(for pinIds: [String]) {
        withAnimation(reduceDetailMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
            recentlyDeletedPinIds = pinIds
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if recentlyDeletedPinIds == pinIds {
                withAnimation { recentlyDeletedPinIds = [] }
            }
        }
    }

    private var filterStrip: some View {
        HStack(spacing: 12) {
            LiquidGlassSegmentedControl(
                items: MacPinMediaFilter.allCases,
                selection: $selectedFilter,
                height: 32,
                title: \.rawValue
            )
            .frame(width: 276, height: 32)

            if !topTags.isEmpty {
                Divider().frame(height: 16).opacity(0.30)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(topTags, id: \.tag) { entry in
                            let isActive = selectedTag == entry.tag
                            Button {
                                HapticsManager.shared.toggle()
                                withAnimation(reduceDetailMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                    selectedTag = isActive ? nil : entry.tag
                                }
                            } label: {
                                Text("#\(entry.tag)")
                                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? onAccentForeground : .primary.opacity(0.84))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule()
                                            .fill(isActive ? resolvedAccent : Color.primary.opacity(isDark ? 0.12 : 0.07))
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.primary.opacity(isActive ? 0 : (isDark ? 0.10 : 0.07)), lineWidth: 0.65)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func emptyStateView(isFiltered: Bool) -> some View {
        if isFiltered {
            RoweIsometricEmptyStateView(
                kind: .searchEmpty,
                title: "No pins matched.",
                subtitleHeadline: "Try clearing a filter or tag.",
                message: "Nothing on your Pinboard matched the active filter.",
                actionTitle: "Reset Filters",
                isPaused: reduceDetailMotion
            ) {
                selectedFilter = .all
                selectedTag = nil
                searchText = ""
            }
        } else {
            RoweIsometricEmptyStateView(
                kind: .pinboardEmpty,
                title: "Your Pinboard is clear.",
                subtitleHeadline: "Click or drag up the bottom bubble to pin.",
                message: "Drop images, paste (⌘V), or type a quick thought. Everything auto-tags on device and stays searchable.",
                actionTitle: "Open Pin Bubble",
                isPaused: reduceDetailMotion
            ) {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                    store.isPinComposerPresented = true
                }
            }
        }
    }

    private func exportPinboard(format: String) {
        Task { @MainActor in
            let content: String
            switch format {
            case "txt": content = await store.exportPinboardPlainText()
            case "html": content = await store.exportPinboardHTML()
            default: content = await store.exportPinboardMarkdown()
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Rowe-Pinboard.\(format)"
            if panel.runModal() == .OK, let url = panel.url {
                try? content.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    private func handleBoardDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: url) {
                            _ = store.createPin(attachments: [att])
                        } else if url.scheme?.hasPrefix("http") == true {
                            _ = store.createPin(linkURL: url.absoluteString)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let nsImg = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: nsImg) {
                            _ = store.createPin(attachments: [att])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String? = (item as? String) ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    Task { @MainActor in
                        _ = store.createPin(text: text)
                    }
                }
            }
        }
    }

    private func installBoardKeyMonitor() {
        removeBoardKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                if activeDetailPinId != nil {
                    closeDetailModal()
                    return nil
                }
                if store.isPinComposerPresented {
                    withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                        store.isPinComposerPresented = false
                    }
                    return nil
                }
                if !selectedPinIds.isEmpty {
                    exitSelectionMode()
                    return nil
                }
            }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased()
            let isTypingInField = (NSApp.keyWindow?.firstResponder as? NSTextView) != nil

            if mods == .command && key == "a" && !isTypingInField && activeDetailPinId == nil && !store.isPinComposerPresented {
                selectedPinIds = Set(filteredPins.map(\.id))
                return nil
            }
            if (event.keyCode == 51 || event.keyCode == 117) && !isTypingInField && !selectedPinIds.isEmpty && activeDetailPinId == nil {
                HapticsManager.shared.destructive()
                let toDelete = Array(selectedPinIds)
                store.deletePins(ids: selectedPinIds)
                exitSelectionMode()
                showUndoToast(for: toDelete)
                return nil
            }
            if mods == .command && key == "n" && !store.isPinComposerPresented && activeDetailPinId == nil {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reduceDetailMotion)) {
                    store.isPinComposerPresented = true
                }
                return nil
            }
            if mods == .command && key == "v" && !isTypingInField && !store.isPinComposerPresented && activeDetailPinId == nil {
                if handleClipboardPaste() {
                    return nil
                }
            }
            return event
        }
    }

    private func removeBoardKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleClipboardPaste() -> Bool {
        let pb = NSPasteboard.general
        if let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], !imgs.isEmpty {
            let attachments = imgs.compactMap { MacPinImageEncoder.makeAttachment(from: $0) }
            if !attachments.isEmpty {
                HapticsManager.shared.boundarySnap()
                _ = store.createPin(attachments: attachments)
                return true
            }
        }
        if let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            HapticsManager.shared.boundarySnap()
            _ = store.createPin(text: str)
            return true
        }
        return false
    }
}

// MARK: - Connected pin presentation

private struct MacPinAnchorValues {
    var cards: [String: Anchor<CGRect>] = [:]
    var viewport: Anchor<CGRect>?
}

private enum MacPinAnchors: PreferenceKey {
    static var defaultValue: MacPinAnchorValues { MacPinAnchorValues() }
    static func reduce(value: inout MacPinAnchorValues, nextValue: () -> MacPinAnchorValues) {
        let next = nextValue()
        value.cards.merge(next.cards) { _, latest in latest }
        value.viewport = next.viewport ?? value.viewport
    }
}

/// One reversible spring drives travel, clipping and the hand-off. Layout the card
/// and the detail once at their own sizes instead of animating the layout proposal
/// (which rewraps text, recalculates media sizes, and makes the image rubber-band).
private struct MacPinFlight: AnimatableModifier {
    var progress: CGFloat
    let origin: PinFlightOrigin
    let board: CGSize
    let tile: MacPinMasonryCard

    // Animation interpolates only a value-type scalar, never UI or store state.
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if progress < 0.72 {
                    GeometryReader { geo in
                        MacPinFlightTile(tile: tile, origin: origin, canvas: geo.size, progress: progress)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(MacPinAperture(origin: origin, progress: progress))
            .modifier(MacPinTravel(origin: origin, board: board, progress: progress))
    }
}

private struct MacPinFlightTile: View {
    let tile: MacPinMasonryCard
    let origin: PinFlightOrigin
    let canvas: CGSize
    let progress: CGFloat

    var body: some View {
        let scale: CGFloat = 1 / origin.scale(for: canvas)
        let dx: CGFloat = (origin.card.midX - origin.visible.midX) * scale
        let dy: CGFloat = (origin.card.midY - origin.visible.midY) * scale
        let center = CGPoint(x: canvas.width / 2 + dx, y: canvas.height / 2 + dy)
        let mix: CGFloat = min(1, max(0, (progress - 0.12) / 0.6))
        let alpha: Double = Double(1 - mix * mix * (3 - 2 * mix))
        let fitted = tile.frame(width: origin.card.width, height: origin.card.height)
        return fitted.scaleEffect(scale).position(center).opacity(alpha)
    }
}

private struct MacPinAperture: Shape {
    let origin: PinFlightOrigin
    let progress: CGFloat

    func path(in rect: CGRect) -> Path {
        let aperture = origin.aperture(in: rect, progress: progress)
        return RoundedRectangle(cornerRadius: aperture.radius, style: .continuous).path(in: aperture.rect)
    }
}

private struct MacPinTravel: GeometryEffect {
    let origin: PinFlightOrigin
    let board: CGSize
    let progress: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let pose = origin.pose(for: size, in: board, progress: progress)
        return ProjectionTransform(CGAffineTransform(a: pose.scale, b: 0, c: 0, d: pose.scale,
                                                     tx: pose.translation.x, ty: pose.translation.y))
    }
}

// MARK: - macOS Masonry Card (Zero Main-Thread Image Decode)

private struct MacPinMasonryCard: View, Equatable {
    @Environment(\.colorScheme) private var colorScheme
    let doc: RoweDocument
    let pin: PinMetadata
    let isHighlighted: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let resolvedAccent: Color
    let onAccentForeground: Color
    let reduceMotion: Bool
    let onTap: () -> Void
    let onToggleSelect: () -> Void
    let onConvertToDoc: () -> Void
    let onRefreshPreview: () -> Void
    let onDelete: () -> Void

    nonisolated static func == (lhs: MacPinMasonryCard, rhs: MacPinMasonryCard) -> Bool {
        lhs.doc.id == rhs.doc.id
            && lhs.doc.updatedAt == rhs.doc.updatedAt
            && lhs.pin == rhs.pin
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.isSelecting == rhs.isSelecting
            && lhs.isSelected == rhs.isSelected
            && lhs.resolvedAccent == rhs.resolvedAccent
            && lhs.onAccentForeground == rhs.onAccentForeground
            && lhs.reduceMotion == rhs.reduceMotion
    }

    @State private var isHovered: Bool = false
    @State private var isGlowRunning: Bool = false
    @State private var glowIntensity: Double = 0.0
    @State private var glowExpandScale: Double = 1.0
    @State private var glowFadeTask: Task<Void, Never>? = nil

    var body: some View {
        let trimmed = pin.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRedundantURL = pin.link.map { PinLinkMetadata.textIsOnlyURL(trimmed, urlString: $0.urlString) } ?? false
        let showUserText = !trimmed.isEmpty && !isRedundantURL
        let isShortQuote = pin.kind == .text && showUserText && trimmed.count <= 72
        let showSelectBadge = isSelecting || isSelected || isHovered

        VStack(alignment: .leading, spacing: 0) {
            if let first = pin.attachments.first {
                ZStack(alignment: .topTrailing) {
                    Color(hex: first.dominantHex ?? (colorScheme == .dark ? "#222326" : "#EAEAE6"))
                        .aspectRatio(CGFloat(first.aspectRatio), contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            PinCachedCGImageView(
                                attachmentId: first.id,
                                base64: first.imageBase64,
                                dominantHex: first.dominantHex,
                                maxPixel: 720,
                                contentMode: .fill
                            )
                        }
                        .clipped()

                    if pin.attachments.count > 1 {
                        HStack(spacing: 3) {
                            RoweIcon("square.stack.fill", size: 9.5, weight: .bold)
                            Text("\(pin.attachments.count)")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.black.opacity(0.62)))
                        .padding(8)
                    }
                }
            } else if let link = pin.link, link.previewImageBase64 != nil {
                PinRichLinkCardHero(docId: doc.id, link: link, maxHeight: 192)
            }

            if hasBodyContent {
                VStack(alignment: .leading, spacing: 7) {
                    if let link = pin.link {
                        PinRichLinkCardBody(
                            docId: doc.id,
                            link: link,
                            resolvedAccent: resolvedAccent,
                            isFetching: pin.isTaggingInFlight,
                            isCompact: false
                        )
                    }

                    if showUserText {
                        Text(trimmed)
                            .font(.system(
                                size: isShortQuote ? 16.5 : (pin.kind == .text ? 14 : 12),
                                weight: isShortQuote ? .semibold : (pin.kind == .text ? .medium : .regular),
                                design: isShortQuote ? .serif : .default
                            ))
                            .foregroundStyle(pin.link != nil ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(pin.kind == .text ? 9 : 3)
                    }

                    if !pin.effectiveTags.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(pin.effectiveTags.prefix(2), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.primary.opacity(0.76))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)))
                                    .lineLimit(1)
                            }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.76 : 0.96))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    (isSelected || isHighlighted) ? resolvedAccent : Color.primary.opacity(isHovered ? 0.20 : 0.09),
                    lineWidth: (isSelected || isHighlighted) ? 2.2 : 0.9
                )
        )
        .overlay(alignment: .topLeading) {
            if showSelectBadge {
                Button(action: onToggleSelect) {
                    ZStack {
                        Circle()
                            .fill(isSelected ? resolvedAccent : Color.black.opacity(0.36))
                            .frame(width: 22, height: 22)
                        if isSelected {
                            RoweIcon("checkmark", size: 10.5, weight: .bold)
                                .foregroundStyle(onAccentForeground)
                        } else {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.4)
                                .frame(width: 20, height: 20)
                        }
                    }
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                }
                .accessibilityLabel(Text(isSelected ? "Deselect pin" : "Select pin"))
                .buttonStyle(.plain)
                .padding(8)
                .transition(.opacity)
            }
        }
        .overlay {
            if isGlowRunning {
                MacPinCardAppleGlowOverlay(
                    cornerRadius: 16,
                    intensity: glowIntensity,
                    expandScale: glowExpandScale,
                    isDark: colorScheme == .dark,
                    reduceMotion: reduceMotion
                )
            }
        }
        .shadow(color: .black.opacity(isHovered ? 0.16 : 0.06), radius: isHovered ? 14 : 6, y: isHovered ? 5 : 2)
        .scaleEffect(reduceMotion ? 1 : (isSelected ? 0.985 : (isHovered ? 1.01 : 1.0)))
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: isSelected)
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.80), value: pin.effectiveTags)
        .onHover { isHovered = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onTap)
        .onAppear {
            if pin.isTaggingInFlight {
                isGlowRunning = true
                glowIntensity = 1.0
                glowExpandScale = 1.0
            }
        }
        .onChange(of: pin.isTaggingInFlight) { wasTagging, isNowTagging in
            glowFadeTask?.cancel()
            if isNowTagging {
                isGlowRunning = true
                withAnimation(.easeOut(duration: 0.24)) {
                    glowIntensity = 1.0
                    glowExpandScale = 1.0
                }
            } else if wasTagging {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    glowExpandScale = 1.045
                    glowIntensity = 1.15
                }
                glowFadeTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.88)) {
                        glowIntensity = 0.0
                        glowExpandScale = 1.07
                    }
                    try? await Task.sleep(nanoseconds: 920_000_000)
                    guard !Task.isCancelled else { return }
                    isGlowRunning = false
                    glowExpandScale = 1.0
                }
            }
        }
        .onDisappear {
            glowFadeTask?.cancel()
        }
        .contextMenu {
            if let first = pin.attachments.first {
                Button("Copy Image") {
                    if let data = Data(base64Encoded: first.imageBase64), let img = NSImage(data: data) {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.writeObjects([img])
                    }
                }
            }
            if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                Button("Open Link") { NSWorkspace.shared.open(url) }
                Button("Refresh Preview", action: onRefreshPreview)
            }
            Button("Convert to Document", action: onConvertToDoc)
            if !pin.text.isEmpty {
                Button("Copy Text") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pin.text, forType: .string)
                }
            }
            Button(isSelected ? "Deselect" : "Select Multiple", action: onToggleSelect)
            Divider()
            Button("Delete Pin", role: .destructive, action: onDelete)
        }
    }

    private var hasBodyContent: Bool {
        !pin.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pin.link != nil
            || !pin.effectiveTags.isEmpty
    }
}

// MARK: - Sculptural Frosted-Glass Pin Detail Modal (Luna Ring 4 Dock + On-Demand OCR)

private enum MacPinOCRCopyState: Equatable {
    case idle
    case scanning
    case copied
    case empty
}

private struct MacPinDetailModal: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let doc: RoweDocument
    let resolvedAccent: Color
    let onAccentForeground: Color
    let onDeleted: () -> Void
    let onClose: () -> Void

    @State private var noteDraft: String = ""
    @State private var newTagDraft: String = ""
    @State private var isAddingTag: Bool = false
    @State private var currentPhotoIndex: Int = 0
    @State private var isTrashHovered: Bool = false
    @State private var imageCopiedFeedback: Bool = false
    @State private var noteCopiedFeedback: Bool = false
    @State private var ocrState: MacPinOCRCopyState = .idle
    @FocusState private var tagFieldFocused: Bool

    init(store: WorkspaceStore, doc: RoweDocument, resolvedAccent: Color, onAccentForeground: Color,
         onDeleted: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.store = store
        self.doc = doc
        self.resolvedAccent = resolvedAccent
        self.onAccentForeground = onAccentForeground
        self.onDeleted = onDeleted
        self.onClose = onClose
        // Lay out the note at its actual height on the very first frame.
        _noteDraft = State(initialValue: doc.pinMetadata?.text ?? "")
    }

    private var isDark: Bool { colorScheme == .dark }

    private var livePin: PinMetadata? {
        store.document(for: doc.id)?.pinMetadata
    }

    private var kindTitle: String {
        switch livePin?.kind ?? .text {
        case .media: return "Photo Pin"
        case .link: return "Link Pin"
        case .text: return "Note Pin"
        }
    }

    private var dockTileFill: Color {
        isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.86)
    }

    private var dockPrimaryFill: Color {
        isDark ? Color.white.opacity(0.92) : Color.white
    }

    private var dockPrimaryInk: Color {
        Color(hex: "#14161A")
    }

    var body: some View {
        let hasPhotos = !(livePin?.attachments.isEmpty ?? true)

        VStack(alignment: .leading, spacing: 16) {
            // 1. Minimal Floating Header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kindTitle)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    if let created = livePin?.createdAt {
                        Text(created.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                Button {
                    HapticsManager.shared.destructive()
                    store.deletePin(id: doc.id)
                    onDeleted()
                } label: {
                    RoweIcon("trash", size: 12.5, weight: .medium)
                        .foregroundStyle(isTrashHovered ? Color.red : .secondary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.primary.opacity(isDark ? 0.10 : 0.06)))
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text("Delete Pin"))
                .buttonStyle(.plain)
                .onHover { isTrashHovered = $0 }
                .help("Delete Pin")

                Button {
                    HapticsManager.shared.tap()
                    onClose()
                } label: {
                    RoweIcon("xmark", size: 11.5, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.primary.opacity(isDark ? 0.10 : 0.06)))
                        .contentShape(Circle())
                }
                .accessibilityLabel(Text("Close"))
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Close (Esc)")
            }

            if let pin = livePin {
                // 2. Hero Photo Stage
                if !pin.attachments.isEmpty {
                    photoHeroStage(pin.attachments)
                }

                // 3. Compact Link Banner
                if let link = pin.link {
                    linkBanner(link)
                }

                // 4. Borderless Editorial Note directly on frosted surface (debounced to avoid per-keystroke fastSync storms)
                TextField("Add a note…", text: $noteDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: hasPhotos ? 14.5 : 16.5, weight: hasPhotos ? .regular : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1...8)
                    .padding(.horizontal, 2)
                    .task(id: noteDraft) {
                        guard noteDraft != (livePin?.text ?? "") else { return }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        store.updatePin(id: doc.id) { $0.text = noteDraft }
                    }
                    .onDisappear {
                        if noteDraft != (livePin?.text ?? "") {
                            store.updatePin(id: doc.id) { $0.text = noteDraft }
                        }
                    }

                // 5. Compact Inline Tag Strip (+ expands inline)
                inlineTagStrip(pin)

                // 6. Sculptural 3-Node Bottom Action Dock
                sculpturalActionDock(pin)
                    .padding(.top, 2)
            }
        }
        .padding(22)
        .frame(width: hasPhotos ? 520 : (livePin?.link?.previewImageBase64 != nil ? 500 : (livePin?.link?.hasRichPreview == true ? 480 : 440)))
        .fixedSize(horizontal: false, vertical: true)
        .roweGlassRoundedRect(radius: 28, interactive: false)
    }

    private func photoHeroStage(_ attachments: [PinMediaAttachment]) -> some View {
        let safeIndex = min(max(0, currentPhotoIndex), attachments.count - 1)
        let currentAtt = attachments[safeIndex]
        return ZStack {
            PinCachedCGImageView(
                attachmentId: currentAtt.id,
                base64: currentAtt.imageBase64,
                dominantHex: currentAtt.dominantHex,
                maxPixel: 1280,
                previewPixel: 720,
                contentMode: .fit
            )
            .frame(maxWidth: .infinity)
            // The decoded image and its placeholder must have the same proposed size.
            .frame(height: min(300, 476 / max(0.45, CGFloat(currentAtt.aspectRatio))))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contextMenu {
                Button("Copy Image") {
                    copyImageAttachment(currentAtt)
                }
                Button("Copy Image Text") {
                    if let pin = livePin {
                        runOnDemandOCRAndCopy(pin: pin)
                    }
                }
            }

            if attachments.count > 1 {
                HStack {
                    Button {
                        HapticsManager.shared.tap()
                        currentPhotoIndex = (safeIndex - 1 + attachments.count) % attachments.count
                    } label: {
                        RoweIcon("chevron.left", size: 12, weight: .bold)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(Text("Previous attachment"))
                    .buttonStyle(.plain)
                    .roweGlass(in: Circle(), interactive: true)

                    Spacer()

                    Button {
                        HapticsManager.shared.tap()
                        currentPhotoIndex = (safeIndex + 1) % attachments.count
                    } label: {
                        RoweIcon("chevron.right", size: 12, weight: .bold)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel(Text("Next attachment"))
                    .buttonStyle(.plain)
                    .roweGlass(in: Circle(), interactive: true)
                }
                .padding(.horizontal, 10)

                VStack {
                    Spacer()
                    Text("\(safeIndex + 1) / \(attachments.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .roweGlassCapsule(interactive: false)
                        .padding(.bottom, 8)
                }
            }
        }
    }

    private func linkBanner(_ link: PinLinkMetadata) -> some View {
        PinRichLinkDetailCard(
            docId: doc.id,
            link: link,
            resolvedAccent: resolvedAccent,
            isRefreshing: livePin?.isTaggingInFlight == true,
            onRefresh: {
                HapticsManager.shared.tap()
                store.refreshPinLinkPreview(id: doc.id)
            },
            onOpen: {
                if let url = URL(string: link.urlString) {
                    NSWorkspace.shared.open(url)
                }
            }
        )
    }

    private func inlineTagStrip(_ pin: PinMetadata) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(pin.effectiveTags, id: \.self) { tag in
                    HStack(spacing: 5) {
                        Text("#\(tag)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.9))
                        Button {
                            HapticsManager.shared.tap()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.removePinTag(id: doc.id, tag: tag)
                            }
                        } label: {
                            RoweIcon("xmark", size: 8.5, weight: .bold)
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 14)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 7)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.11 : 0.07)))
                }

                if isAddingTag {
                    HStack(spacing: 4) {
                        Text("#")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("tag", text: $newTagDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .focused($tagFieldFocused)
                            .frame(width: 78)
                            .onSubmit {
                                commitTag()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                    isAddingTag = false
                                }
                            }
                        Button {
                            if !newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                commitTag()
                            }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                isAddingTag = false
                            }
                        } label: {
                            RoweIcon(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "xmark" : "checkmark", size: 9.5, weight: .bold)
                                .foregroundStyle(.primary)
                        }
                        .accessibilityLabel(Text(newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Cancel new tag" : "Add tag"))
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.15 : 0.09)))
                    .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .opacity))
                } else {
                    Button {
                        HapticsManager.shared.tap()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            isAddingTag = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                            tagFieldFocused = true
                        }
                    } label: {
                        HStack(spacing: 3) {
                            RoweIcon("plus", size: 10, weight: .bold)
                            if pin.effectiveTags.isEmpty {
                                Text("Tag")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, pin.effectiveTags.isEmpty ? 10 : 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(isDark ? 0.08 : 0.055)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func sculpturalActionDock(_ pin: PinMetadata) -> some View {
        let hasPhotos = !pin.attachments.isEmpty
        return HStack(spacing: 10) {
            if hasPhotos {
                // Left Circle: Copy Image
                Button {
                    let safeIndex = min(max(0, currentPhotoIndex), pin.attachments.count - 1)
                    copyImageAttachment(pin.attachments[safeIndex])
                } label: {
                    VStack(spacing: 2) {
                        RoweIcon(imageCopiedFeedback ? "checkmark" : "photo.on.rectangle", size: 14.5, weight: .semibold)
                            .foregroundStyle(imageCopiedFeedback ? .green : .primary)
                        Text(imageCopiedFeedback ? "Copied" : "Image")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(dockTileFill))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.7))
                    .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .help("Copy Image to Clipboard")

                // Center Wide Pill: On-Demand Copy Text (OCR direct to clipboard)
                Button {
                    runOnDemandOCRAndCopy(pin: pin)
                } label: {
                    HStack(spacing: 7) {
                        switch ocrState {
                        case .idle:
                            RoweIcon("text.viewfinder", size: 14, weight: .semibold)
                            Text("Copy Text")
                                .font(.system(size: 14, weight: .semibold))
                        case .scanning:
                            ProgressView()
                                .controlSize(.small)
                            Text("Reading…")
                                .font(.system(size: 14, weight: .semibold))
                        case .copied:
                            RoweIcon("checkmark", size: 13.5, weight: .bold)
                            Text("Copied Text")
                                .font(.system(size: 14, weight: .semibold))
                        case .empty:
                            RoweIcon("text.magnifyingglass", size: 13.5, weight: .semibold)
                            Text("No Text Found")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(dockPrimaryInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(dockPrimaryFill))
                    .shadow(color: .black.opacity(isDark ? 0.22 : 0.08), radius: 10, y: 4)
                    .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .disabled(ocrState == .scanning)
                .help("Detect and copy text from image directly to clipboard")

                // Right Circle: Open as Doc
                Button {
                    HapticsManager.shared.tap()
                    _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                    onClose()
                } label: {
                    VStack(spacing: 2) {
                        RoweIcon("doc.text", size: 14.5, weight: .semibold)
                            .foregroundStyle(.primary)
                        Text("Doc")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(dockTileFill))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.7))
                    .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .help("Convert Pin into a Rowe Document")
            } else {
                // Non-Photo 3-Node Dock: [Copy] [Open as Doc] [Open Link / Delete]
                Button {
                    HapticsManager.shared.tap()
                    let payload = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? (pin.link?.urlString ?? "")
                        : noteDraft
                    if !payload.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(payload, forType: .string)
                        withAnimation { noteCopiedFeedback = true }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_400_000_000)
                            withAnimation { noteCopiedFeedback = false }
                        }
                    }
                } label: {
                    VStack(spacing: 2) {
                        RoweIcon(noteCopiedFeedback ? "checkmark" : "doc.on.doc", size: 14.5, weight: .semibold)
                            .foregroundStyle(noteCopiedFeedback ? .green : .primary)
                        Text(noteCopiedFeedback ? "Copied" : "Copy")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(dockTileFill))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.7))
                    .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleButtonStyle())

                Button {
                    HapticsManager.shared.tap()
                    _ = store.convertPinToDocument(pinId: doc.id, openImmediately: true)
                    onClose()
                } label: {
                    HStack(spacing: 7) {
                        RoweIcon("doc.text", size: 14, weight: .semibold)
                        Text("Open as Doc")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(dockPrimaryInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(dockPrimaryFill))
                    .shadow(color: .black.opacity(isDark ? 0.22 : 0.08), radius: 10, y: 4)
                    .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())

                if let urlStr = pin.link?.urlString, let url = URL(string: urlStr) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        VStack(spacing: 2) {
                            RoweIcon("safari", size: 14.5, weight: .semibold)
                                .foregroundStyle(.primary)
                            Text("Open")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(dockTileFill))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.7))
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                } else {
                    Button {
                        HapticsManager.shared.destructive()
                        store.deletePin(id: doc.id)
                        onDeleted()
                    } label: {
                        VStack(spacing: 2) {
                            RoweIcon("trash", size: 14.5, weight: .semibold)
                                .foregroundStyle(.red)
                            Text("Delete")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.red.opacity(0.85))
                        }
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(dockTileFill))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.08), lineWidth: 0.7))
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                }
            }
        }
    }

    private func copyImageAttachment(_ att: PinMediaAttachment) {
        HapticsManager.shared.tap()
        if let data = Data(base64Encoded: att.imageBase64), let img = NSImage(data: data) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([img])
            withAnimation { imageCopiedFeedback = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                withAnimation { imageCopiedFeedback = false }
            }
        }
    }

    private func runOnDemandOCRAndCopy(pin: PinMetadata) {
        HapticsManager.shared.tap()
        if let cached = pin.extractedOCRText?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cached, forType: .string)
            withAnimation { ocrState = .copied }
            resetOCRFeedback()
            return
        }

        let base64List = pin.attachments.map(\.imageBase64)
        guard !base64List.isEmpty else {
            withAnimation { ocrState = .empty }
            resetOCRFeedback()
            return
        }

        withAnimation { ocrState = .scanning }
        Task {
            let recognized = await Task.detached(priority: .userInitiated) { () -> String in
                var chunks: [String] = []
                for b64 in base64List {
                    guard let data = Data(base64Encoded: b64),
                          let src = CGImageSourceCreateWithData(data as CFData, nil),
                          let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.usesLanguageCorrection = true
                    let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
                    try? handler.perform([req])
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { chunks.append(joined) }
                }
                return chunks.joined(separator: "\n\n")
            }.value

            await MainActor.run {
                if !recognized.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(recognized, forType: .string)
                    store.updatePin(id: doc.id) { $0.extractedOCRText = recognized }
                    HapticsManager.shared.tap()
                    withAnimation { ocrState = .copied }
                } else {
                    withAnimation { ocrState = .empty }
                }
                resetOCRFeedback()
            }
        }
    }

    private func resetOCRFeedback() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            withAnimation { ocrState = .idle }
        }
    }

    private func commitTag() {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        HapticsManager.shared.tap()
        store.addPinTag(id: doc.id, tag: cleaned)
        newTagDraft = ""
    }
}

private final class MacPinFrameBox {
    var frames: [String: CGRect] = [:]
}

private struct MacPinCardAppleGlowOverlay: View {
    @Environment(\.scenePhase) private var scenePhase
    let cornerRadius: CGFloat
    let intensity: Double
    let expandScale: Double
    let isDark: Bool
    let reduceMotion: Bool

    private let pad: CGFloat = 18

    var body: some View {
        if reduceMotion || intensity <= 0.002 || scenePhase != .active {
            EmptyView()
        } else {
            GeometryReader { geo in
                let w = geo.size.width + pad * 2
                let h = geo.size.height + pad * 2
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let phase = Float(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 628.0) * 1.45)
                    Color.clear
                        .frame(width: w, height: h)
                        .colorEffect(
                            ShaderLibrary.pinCardAppleGlow(
                                .float2(Float(w), Float(h)),
                                .float(Float(pad)),
                                .float(Float(cornerRadius)),
                                .float(phase),
                                .float(Float(intensity)),
                                .float(Float(expandScale)),
                                .float(isDark ? 1.0 : 0.0)
                            )
                        )
                }
                .frame(width: w, height: h)
                .offset(x: -pad, y: -pad)
            }
            .allowsHitTesting(false)
        }
    }
}
