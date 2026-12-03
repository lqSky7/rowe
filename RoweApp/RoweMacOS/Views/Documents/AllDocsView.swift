import AppKit
import SwiftUI
import RoweCore

struct AllDocsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let filterTitle: String
    let folderId: String?
    let tagFilter: String?
    let isTrashMode: Bool

    @State private var searchText: String = ""
    @State private var isSearchExpanded: Bool = false
    @State private var hoveredDocId: String?
    @State private var dropTargetDocId: String?
    @State private var isSelectModeActive: Bool = false
    @State private var selectedDocIds: Set<String> = []
    @State private var selectionAnchorDocId: String? = nil
    @State private var marqueeInitialSelection: Set<String> = []
    @State private var docFrames: [String: CGRect] = [:]
    @State private var dragStartPoint: CGPoint? = nil
    @State private var dragCurrentPoint: CGPoint? = nil
    @State private var keyMonitor: Any? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDraft: String = ""
    @State private var showEmptyTrashAlert: Bool = false

    private static let monthFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMMM"
        return fmt
    }()

    private var selectedAccent: Color {
        Color(hex: store.settings.accentColor.hex)
    }

    init(
        store: WorkspaceStore,
        filterTitle: String = "All Docs",
        folderId: String? = nil,
        tagFilter: String? = nil,
        isTrashMode: Bool = false
    ) {
        self.store = store
        self.filterTitle = filterTitle
        self.folderId = folderId
        self.tagFilter = tagFilter
        self.isTrashMode = isTrashMode
    }

    private var viewStyle: AllDocsViewStyle {
        AllDocsViewStyle(rawValue: store.settings.allDocsViewStyleRaw) ?? .grid
    }

    private var sortOrder: AllDocsSortOrder {
        AllDocsSortOrder(rawValue: store.settings.allDocsSortOrderRaw) ?? .updatedDesc
    }

    private var viewStyleBinding: Binding<AllDocsViewStyle> {
        Binding(
            get: { viewStyle },
            set: { newStyle in
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    store.updateSettings { $0.allDocsViewStyleRaw = newStyle.rawValue }
                }
            }
        )
    }

    private var filteredDocuments: [RoweDocument] {
        var list = store.visibleDocuments.filter { $0.isTrashed == isTrashMode && (isTrashMode || !$0.isClassDocument) }
        if let folderId {
            list = list.filter { $0.folderId == folderId }
        }
        if let tagFilter {
            list = list.filter { $0.tags.contains(tagFilter) }
        }
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.displayTitle.lowercased().contains(q) || $0.previewSnippet.lowercased().contains(q)
            }
        }
        return WorkspaceStore.sortedDocuments(list, by: sortOrder)
    }

    private var groupedDocuments: [(String, [RoweDocument])] {
        let docs = filteredDocuments
        if sortOrder == .manual || sortOrder == .titleAsc {
            return docs.isEmpty ? [] : [(sortOrder == .manual ? "Custom Order · Drag to Rearrange" : "Alphabetical", docs)]
        }

        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let recent = docs.filter { $0.updatedAt >= cutoff }
        let older = docs.filter { $0.updatedAt < cutoff }

        var groups: [(String, [RoweDocument])] = []
        if !recent.isEmpty {
            groups.append(("Last 30 days", recent))
        }

        var byMonth: [String: [RoweDocument]] = [:]
        var monthOrder: [String] = []
        for doc in older {
            let key = Self.monthFormatter.string(from: doc.updatedAt)
            if byMonth[key] == nil { monthOrder.append(key) }
            byMonth[key, default: []].append(doc)
        }
        for key in monthOrder {
            if let monthDocs = byMonth[key] {
                groups.append((key, monthDocs))
            }
        }
        return groups
    }

    var body: some View {
        let docs = filteredDocuments
        VStack(spacing: 0) {
            topBar(docs: docs)
                .padding(.leading, store.isLeftSidebarVisible ? 20 : 58)
                .padding(.trailing, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)
                .animation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: store.isLeftSidebarVisible)

            if docs.isEmpty {
                emptyState
            } else {
                ZStack(alignment: .bottom) {
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            Group {
                                switch viewStyle {
                                case .list:
                                    listLayout(docs: docs)
                                        .transition(.opacity)
                                case .grid:
                                    gridLayout(docs: docs, cardWidth: 196, isGallery: false)
                                        .transition(.opacity)
                                case .gallery:
                                    gridLayout(docs: docs, cardWidth: 256, isGallery: true)
                                        .transition(.opacity)
                                }
                            }
                            .padding(.bottom, (!selectedDocIds.isEmpty || isSelectModeActive) ? 84 : 20)

                            if let rect = selectionMarqueeRect {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(selectedAccent.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .strokeBorder(selectedAccent.opacity(0.65), lineWidth: 1)
                                    )
                                    .frame(width: rect.width, height: rect.height)
                                    .offset(x: rect.minX, y: rect.minY)
                                    .allowsHitTesting(false)
                            }
                        }
                        .coordinateSpace(name: "allDocsCanvas")
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !selectedDocIds.isEmpty {
                                selectedDocIds.removeAll()
                            }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 12, coordinateSpace: .named("allDocsCanvas"))
                                .onChanged { value in
                                    // Do not start marquee drag on top of a card (let card drag-reorder / drag-to-folder win)
                                    if dragStartPoint == nil {
                                        let startedOnCard = docFrames.values.contains { $0.contains(value.startLocation) }
                                        guard !startedOnCard else { return }
                                        dragStartPoint = value.startLocation
                                        let additive = NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty == false
                                        marqueeInitialSelection = additive ? selectedDocIds : []
                                    }
                                    dragCurrentPoint = value.location
                                    if let marquee = selectionMarqueeRect {
                                        let hitIds = Set(docFrames.compactMap { id, frame in
                                            frame.intersects(marquee) ? id : nil
                                        })
                                        selectedDocIds = marqueeInitialSelection.union(hitIds)
                                    }
                                }
                                .onEnded { _ in
                                    dragStartPoint = nil
                                    dragCurrentPoint = nil
                                    marqueeInitialSelection = []
                                }
                        )
                    }

                    if !selectedDocIds.isEmpty || isSelectModeActive {
                        bulkSelectionBar(docs: docs)
                            .padding(.bottom, 16)
                            .transition(.roweUnblur)
                    }
                }
                .animation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: !selectedDocIds.isEmpty || isSelectModeActive)
            }
        }
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
        .onChange(of: folderId) { _, _ in clearSelection() }
        .onChange(of: isTrashMode) { _, _ in clearSelection() }
        .alert("Rename Document", isPresented: Binding(
            get: { renamingDocId != nil },
            set: { if !$0 { renamingDocId = nil } }
        )) {
            TextField("Document title", text: $renameDraft)
            Button("Save") {
                if let id = renamingDocId {
                    store.updateDocumentTitle(docId: id, title: renameDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                renamingDocId = nil
            }
            Button("Cancel", role: .cancel) { renamingDocId = nil }
        }
        .alert("Empty Trash?", isPresented: $showEmptyTrashAlert) {
            Button("Delete All Permanently", role: .destructive) {
                HapticsManager.shared.destructive()
                store.emptyTrash()
                clearSelection()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All \(docs.count) documents in Trash will be permanently deleted across your devices. This cannot be undone.")
        }
    }

    private func clearSelection() {
        selectedDocIds.removeAll()
        selectionAnchorDocId = nil
        isSelectModeActive = false
    }

    private func handleDocumentClick(_ doc: RoweDocument, in docs: [RoweDocument], forceToggle: Bool = false) {
        HapticsManager.shared.tap()
        let flags = NSEvent.modifierFlags

        if flags.contains(.shift), let anchorId = selectionAnchorDocId ?? selectedDocIds.first,
           let aIdx = docs.firstIndex(where: { $0.id == anchorId }),
           let bIdx = docs.firstIndex(where: { $0.id == doc.id }) {
            let range = min(aIdx, bIdx)...max(aIdx, bIdx)
            let rangeIds = Set(docs[range].map(\.id))
            if flags.contains(.command) {
                selectedDocIds.formUnion(rangeIds)
            } else {
                selectedDocIds = rangeIds
            }
            return
        }

        if forceToggle || flags.contains(.command) || isSelectModeActive || !selectedDocIds.isEmpty {
            if selectedDocIds.contains(doc.id) {
                selectedDocIds.remove(doc.id)
            } else {
                selectedDocIds.insert(doc.id)
                selectionAnchorDocId = doc.id
            }
            return
        }

        selectionAnchorDocId = doc.id
        if !isTrashMode {
            store.navigate(to: .document(doc.id))
        } else {
            selectedDocIds.insert(doc.id)
        }
    }

    private func dragPayload(for docId: String) -> String {
        let ids: [String]
        if selectedDocIds.contains(docId) && selectedDocIds.count > 1 {
            ids = filteredDocuments.filter { selectedDocIds.contains($0.id) }.map(\.id)
        } else {
            ids = [docId]
        }
        return "doc:" + ids.joined(separator: ",")
    }

    private func handleDocDrop(items: [String], onto targetDoc: RoweDocument, in docs: [RoweDocument]) -> Bool {
        guard !isTrashMode, let raw = items.first, raw.hasPrefix("doc:") else { return false }
        let movingIds = raw.dropFirst("doc:".count).split(separator: ",").map(String.init)
        guard !movingIds.isEmpty, !movingIds.contains(targetDoc.id) else { return false }
        let firstIdx = docs.firstIndex(where: { $0.id == movingIds[0] }) ?? 0
        let targetIdx = docs.firstIndex(where: { $0.id == targetDoc.id }) ?? 0
        let placeAfter = firstIdx < targetIdx
        HapticsManager.shared.boundarySnap()
        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
            store.reorderDocuments(
                movingIds: movingIds,
                targetId: targetDoc.id,
                placeAfter: placeAfter,
                inOrderedList: docs
            )
        }
        return true
    }

    private func beginRename(_ doc: RoweDocument) {
        renameDraft = doc.title
        renamingDocId = doc.id
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !store.isQuickOpenPresented, store.activeTaskEditor == nil,
                  store.pinPromptRequest == nil, !store.isLoginSheetPresented,
                  renamingDocId == nil else {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSText {
                return event
            }
            let docs = filteredDocuments
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let ch = event.charactersIgnoringModifiers?.lowercased()

            if mods == .command, ch == "a" {
                HapticsManager.shared.tap()
                selectedDocIds = Set(docs.map(\.id))
                selectionAnchorDocId = docs.first?.id
                return nil
            }
            if mods == .command, ch == "d", !selectedDocIds.isEmpty, !isTrashMode {
                HapticsManager.shared.tap()
                let orderedIds = docs.filter { selectedDocIds.contains($0.id) }.map(\.id)
                _ = store.duplicateDocuments(docIds: orderedIds)
                return nil
            }
            if mods == [.command, .option], selectedDocIds.count == 1, let onlyId = selectedDocIds.first, !isTrashMode {
                if event.keyCode == 126 || event.keyCode == 123 { // Up or Left
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.moveDocumentByOffset(docId: onlyId, delta: -1, in: docs)
                    }
                    return nil
                } else if event.keyCode == 125 || event.keyCode == 124 { // Down or Right
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.moveDocumentByOffset(docId: onlyId, delta: 1, in: docs)
                    }
                    return nil
                }
            }
            if (event.keyCode == 36 || event.keyCode == 76), mods.isEmpty, selectedDocIds.count == 1,
               let onlyId = selectedDocIds.first, !isTrashMode {
                store.navigate(to: .document(onlyId))
                return nil
            }
            if (event.keyCode == 51 || event.keyCode == 117), mods.isEmpty, !selectedDocIds.isEmpty {
                HapticsManager.shared.destructive()
                let ids = selectedDocIds
                selectedDocIds.removeAll()
                if isTrashMode {
                    store.permanentlyDeleteDocuments(docIds: ids)
                } else {
                    store.moveDocumentsToTrash(docIds: ids)
                }
                return nil
            }
            if event.keyCode == 53, mods.isEmpty, (!selectedDocIds.isEmpty || isSelectModeActive) {
                HapticsManager.shared.tap()
                clearSelection()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func topBar(docs: [RoweDocument]) -> some View {
        HStack(spacing: 10) {
            if !isTrashMode {
                GlassCircleButton(systemImage: "plus", helpText: "New Document (⌘N)") {
                    store.createDocument(folderId: folderId)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(filterTitle)
                    .font(.system(size: 16, weight: .semibold))
                if !docs.isEmpty {
                    Text("\(docs.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }

            Spacer()

            if isTrashMode && !docs.isEmpty {
                Button {
                    HapticsManager.shared.tap()
                    store.restoreDocuments(docIds: Set(docs.map(\.id)))
                    clearSelection()
                } label: {
                    Label("Restore All", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .roweGlassCapsule(interactive: true)

                Button {
                    showEmptyTrashAlert = true
                } label: {
                    Label("Empty Trash", systemImage: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .roweGlassCapsule(interactive: true)
            }

            if isSearchExpanded {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Filter documents…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .frame(width: 170)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .roweGlassInput(cornerRadius: 16)
                .transition(.roweUnblur)
            }

            if !docs.isEmpty {
                Button {
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        if isSelectModeActive || !selectedDocIds.isEmpty {
                            clearSelection()
                        } else {
                            isSelectModeActive = true
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: (isSelectModeActive || !selectedDocIds.isEmpty) ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 12.5, weight: .medium))
                        Text((isSelectModeActive || !selectedDocIds.isEmpty) ? "Done" : "Select")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle((isSelectModeActive || !selectedDocIds.isEmpty) ? selectedAccent : .primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .roweGlassCapsule(interactive: true)
                .help("Toggle Multi-Select Mode (or ⌘-click / ⇧-click / drag marquee)")
            }

            LiquidGlassSegmentedControl(
                items: [AllDocsViewStyle.gallery, .grid, .list],
                selection: viewStyleBinding,
                height: 30,
                systemImage: { style in
                    style == .gallery ? "rectangle.grid.1x2" : (style == .grid ? "square.grid.2x2" : "line.3.horizontal")
                }
            )
            .frame(width: 112)

            RoweGlassCircleMenu(
                systemImage: "arrow.up.arrow.down",
                helpText: "Sort (\(sortOrder.rawValue))",
                size: 32,
                items: AllDocsSortOrder.allCases.map { order in
                    RoweGlassActionMenuItem(
                        title: order == .manual ? "Custom (Drag Order)" : order.rawValue,
                        isSelected: sortOrder == order
                    ) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.updateSettings { $0.allDocsSortOrderRaw = order.rawValue }
                        }
                    }
                }
            )

            GlassCircleButton(systemImage: "magnifyingglass", helpText: "Filter Documents") {
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    isSearchExpanded.toggle()
                }
            }
        }
    }

    // MARK: - List Layout

    private func listLayout(docs: [RoweDocument]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Name")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(sortOrder == .lastViewedDesc ? "Last Viewed ↓" : "Last Viewed")
                    .fontWeight(sortOrder == .lastViewedDesc ? .semibold : .regular)
                    .frame(width: 110, alignment: .leading)
                Text(sortOrder == .updatedDesc ? "Updated ↓" : "Updated")
                    .fontWeight(sortOrder == .updatedDesc ? .semibold : .regular)
                    .foregroundStyle(sortOrder == .updatedDesc ? .primary : .secondary)
                    .frame(width: 110, alignment: .leading)
                Text(sortOrder == .createdDesc ? "Created ↓" : "Created")
                    .fontWeight(sortOrder == .createdDesc ? .semibold : .regular)
                    .frame(width: 110, alignment: .leading)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 28)
            .padding(.vertical, 8)

            Divider().opacity(0.35).padding(.horizontal, 20)

            ForEach(groupedDocuments, id: \.0) { groupTitle, groupDocs in
                Text(groupTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 28)
                    .padding(.top, 14)
                    .padding(.bottom, 6)

                LazyVStack(spacing: 0) {
                    ForEach(groupDocs) { doc in
                        documentListRow(doc, in: docs)
                    }
                }
            }
        }
        .padding(.bottom, 32)
    }

    private func documentListRow(_ doc: RoweDocument, in docs: [RoweDocument]) -> some View {
        let folderName = store.folders.first(where: { $0.id == doc.folderId })?.name
        let isHovered = hoveredDocId == doc.id
        let isSelected = selectedDocIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let showCheckbox = isSelectModeActive || !selectedDocIds.isEmpty || isHovered

        return HStack(spacing: 12) {
            Button {
                handleDocumentClick(doc, in: docs, forceToggle: true)
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? selectedAccent : .secondary.opacity(0.75))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(showCheckbox ? 1.0 : 0.0)

            if !isTrashMode {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .opacity(isHovered ? 0.9 : 0.0)
                    .frame(width: 12)
            }

            documentMiniThumbnail(doc)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if doc.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    }
                    if doc.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.yellow)
                    }
                    Text(doc.displayTitle)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    if let folderName {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(folderName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                    }
                    Text(doc.previewSnippet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(doc.lastViewedAt.craftRelativeString)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)

            Text(doc.updatedAt.craftRelativeString)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)

            Text(doc.createdAt.craftRelativeString)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(isSelected ? selectedAccent.opacity(0.14) : (isHovered ? Color.primary.opacity(0.04) : Color.clear))
        .overlay(alignment: .top) {
            if isDropTarget {
                Capsule()
                    .fill(selectedAccent)
                    .frame(height: 2.5)
                    .padding(.horizontal, 20)
            }
        }
        .overlay(alignment: .bottom) {
            Divider().opacity(0.25).padding(.horizontal, 28)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            handleDocumentClick(doc, in: docs)
        }
        .draggable(dragPayload(for: doc.id)) {
            dragPreviewBadge(for: doc)
        }
        .dropDestination(for: String.self) { items, _ in
            handleDocDrop(items: items, onto: doc, in: docs)
        } isTargeted: { targeted in
            dropTargetDocId = targeted ? doc.id : (dropTargetDocId == doc.id ? nil : dropTargetDocId)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("allDocsCanvas")) } action: { docFrames[doc.id] = $0 }
        .onHover { hovering in
            hoveredDocId = hovering ? doc.id : (hoveredDocId == doc.id ? nil : hoveredDocId)
        }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }

    // MARK: - Craft-Style Grid & Gallery Cards

    private func gridLayout(docs: [RoweDocument], cardWidth: CGFloat, isGallery: Bool) -> some View {
        let columns = [GridItem(.adaptive(minimum: cardWidth, maximum: cardWidth + 64), spacing: 18)]
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(docs) { doc in
                documentPreviewCard(doc, in: docs, isGallery: isGallery)
            }
        }
        .padding(24)
    }

    private func documentPreviewCard(_ doc: RoweDocument, in docs: [RoweDocument], isGallery: Bool) -> some View {
        let isHovered = hoveredDocId == doc.id
        let isSelected = selectedDocIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let folderName = store.folders.first(where: { $0.id == doc.folderId })?.name
        let useCrazyFluid = store.settings.crazyRandomCardPreview && doc.isUnstyledForCardPreview
        let palette = cardPalette(for: doc)
        let cardHeight: CGFloat = isGallery ? 196 : 154
        let coverName = resolvedCoverArtworkName(for: doc)
        let showSelectBadge = isSelected || isSelectModeActive || !selectedDocIds.isEmpty || isHovered

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if let coverName, isGallery || doc.style.coverImageName != nil {
                    CraftCoverArtwork(artworkName: coverName)
                        .frame(height: isGallery ? 62 : 42)
                        .clipped()
                } else if doc.style.backdropKind == .gradient && doc.style.backdropColorsHex.count >= 2 {
                    LinearGradient(
                        colors: doc.style.backdropColorsHex.map(Color.init(hex:)),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: isGallery ? 54 : 36)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(doc.displayTitle)
                        .font(.system(
                            size: isGallery ? 13.5 : 12.5,
                            weight: .bold,
                            design: doc.style.fontFamily == .serif ? .serif : (doc.style.fontFamily == .mono ? .monospaced : .default)
                        ))
                        .foregroundStyle(palette.primaryInk)
                        .shadow(color: useCrazyFluid ? .black.opacity(0.22) : .clear, radius: 4, y: 1)
                        .lineLimit(1)
                        .padding(.trailing, 22)

                    if doc.isLocked {
                        VStack(spacing: 6) {
                            Spacer(minLength: 4)
                            Image(systemName: "lock.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(useCrazyFluid ? .white.opacity(0.92) : .orange.opacity(0.85))
                            Text("Locked Note")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryInk)
                            Spacer(minLength: 4)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        let previewBlocks = collectPreviewBlocks(from: doc.blocks, limit: isGallery ? 6 : 5)
                        if previewBlocks.isEmpty {
                            Text("Start writing…")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.secondaryInk.opacity(0.75))
                                .padding(.top, 2)
                        } else {
                            VStack(alignment: .leading, spacing: 3.5) {
                                ForEach(previewBlocks) { blk in
                                    miniBlockPreviewRow(blk, palette: palette)
                                }
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: cardHeight, alignment: .topLeading)
            .background {
                if useCrazyFluid {
                    RoweCrazyFluidCardBackdrop(seedKey: doc.id, isDark: colorScheme == .dark)
                } else {
                    palette.surface
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isDropTarget ? selectedAccent : (isSelected ? selectedAccent : (isHovered ? selectedAccent.opacity(0.45) : palette.border)),
                        lineWidth: isDropTarget ? 2.6 : (isSelected ? 2.2 : (isHovered ? 1.25 : 0.75))
                    )
            )
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 5) {
                    if doc.isStarred && !isSelected {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.yellow)
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    if showSelectBadge {
                        Button {
                            handleDocumentClick(doc, in: docs, forceToggle: true)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(isSelected ? selectedAccent : Color.black.opacity(0.32))
                                    .frame(width: 22, height: 22)
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.white)
                                } else {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.4)
                                        .frame(width: 20, height: 20)
                                }
                            }
                            .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        }
                        .buttonStyle(.plain)
                        .help(isSelected ? "Deselect Document" : "Select Document")
                    }
                }
                .padding(8)
            }
            .scaleEffect(isDropTarget ? 1.02 : 1.0)
            .shadow(color: .black.opacity(isSelected ? 0.15 : 0.08), radius: 6, y: 2)
            .animation(CraftTheme.hoverEase(reduceMotion: store.settings.reduceAnimations), value: isHovered)
            .animation(CraftTheme.hoverEase(reduceMotion: store.settings.reduceAnimations), value: isSelected)
            .animation(CraftTheme.hoverEase(reduceMotion: store.settings.reduceAnimations), value: isDropTarget)

            VStack(alignment: .leading, spacing: 2) {
                Text(doc.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if let folderName {
                        Text(folderName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    Text(doc.updatedAt.craftRelativeString)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            handleDocumentClick(doc, in: docs)
        }
        .draggable(dragPayload(for: doc.id)) {
            dragPreviewBadge(for: doc)
        }
        .dropDestination(for: String.self) { items, _ in
            handleDocDrop(items: items, onto: doc, in: docs)
        } isTargeted: { targeted in
            dropTargetDocId = targeted ? doc.id : (dropTargetDocId == doc.id ? nil : dropTargetDocId)
        }
        .onHover { hovering in
            hoveredDocId = hovering ? doc.id : (hoveredDocId == doc.id ? nil : hoveredDocId)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("allDocsCanvas")) } action: { docFrames[doc.id] = $0 }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }

    private func collectPreviewBlocks(from blocks: [Block], limit: Int) -> [Block] {
        var result: [Block] = []
        result.reserveCapacity(limit)
        for blk in blocks where blk.deletedAt == nil {
            if !blk.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
               blk.kind == .line || blk.kind == .table || blk.kind == .objectList {
                result.append(blk)
                if result.count >= limit { break }
            }
        }
        return result
    }

    private func dragPreviewBadge(for doc: RoweDocument) -> some View {
        let count = (selectedDocIds.contains(doc.id) && selectedDocIds.count > 1) ? selectedDocIds.count : 1
        return HStack(spacing: 7) {
            Image(systemName: count > 1 ? "doc.on.doc.fill" : "doc.text.fill")
                .font(.system(size: 12))
                .foregroundStyle(selectedAccent)
            Text(count > 1 ? "\(count) Documents" : doc.displayTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }

    @ViewBuilder
    private func miniBlockPreviewRow(_ block: Block, palette: CardColorPalette) -> some View {
        switch block.kind {
        case .line:
            Rectangle()
                .fill(palette.secondaryInk.opacity(0.28))
                .frame(height: 1)
                .padding(.vertical, 2)
        case .code:
            Text(block.content.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.primaryInk.opacity(0.06)))
        case .table, .objectList:
            HStack(spacing: 4) {
                Image(systemName: "tablecells")
                    .font(.system(size: 8.5))
                Text(block.collectionData?.title ?? "Table")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.secondaryInk)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(palette.primaryInk.opacity(0.06)))
        default:
            HStack(alignment: .center, spacing: 5) {
                if block.listStyle == .todo {
                    let done = (block.task?.state ?? .pending) != .pending
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .font(.system(size: 8.5))
                        .foregroundStyle(done ? palette.secondaryInk.opacity(0.75) : palette.secondaryInk)
                } else if block.listStyle == .bullet {
                    Circle()
                        .fill(palette.secondaryInk.opacity(0.7))
                        .frame(width: 3, height: 3)
                }
                Text(block.content)
                    .font(.system(
                        size: (block.textStyle == .title || block.textStyle == .subtitle || block.textStyle == .heading) ? 11 : 10.5,
                        weight: (block.textStyle == .title || block.textStyle == .subtitle || block.textStyle == .heading) ? .semibold : .regular
                    ))
                    .strikethrough(block.listStyle == .todo && (block.task?.state ?? .pending) != .pending)
                    .foregroundStyle(
                        (block.textStyle == .title || block.textStyle == .subtitle || block.textStyle == .heading)
                            ? palette.primaryInk.opacity(0.92)
                            : palette.secondaryInk
                    )
                    .lineLimit(1)
            }
        }
    }

    private struct CardColorPalette {
        let surface: Color
        let primaryInk: Color
        let secondaryInk: Color
        let border: Color
    }

    private func cardPalette(for doc: RoweDocument) -> CardColorPalette {
        if store.settings.crazyRandomCardPreview && doc.isUnstyledForCardPreview {
            return CardColorPalette(
                surface: Color(hex: "#18294A"),
                primaryInk: .white,
                secondaryInk: Color.white.opacity(0.84),
                border: Color.white.opacity(0.18)
            )
        }
        if let bgHex = doc.style.documentColorHex {
            let primary = doc.style.textColorHex.map(Color.init(hex:)) ?? Color(hex: "#1F2225")
            return CardColorPalette(
                surface: Color(hex: bgHex),
                primaryInk: primary,
                secondaryInk: primary.opacity(0.66),
                border: primary.opacity(0.12)
            )
        }
        if colorScheme == .dark {
            return CardColorPalette(
                surface: Color(hex: "#25262B"),
                primaryInk: Color(hex: "#F2F3F5"),
                secondaryInk: Color(hex: "#A4A8B3"),
                border: Color.white.opacity(0.09)
            )
        }
        return CardColorPalette(
            surface: Color.white,
            primaryInk: Color(hex: "#1F2225"),
            secondaryInk: Color(hex: "#5F646E"),
            border: Color.black.opacity(0.08)
        )
    }

    private func resolvedCoverArtworkName(for doc: RoweDocument) -> String? {
        doc.style.coverImageName
    }

    @ViewBuilder
    private func documentContextMenu(_ doc: RoweDocument, in docs: [RoweDocument]) -> some View {
        let targetIds: Set<String> = selectedDocIds.contains(doc.id) ? selectedDocIds : [doc.id]
        let isBatch = targetIds.count > 1

        if isTrashMode {
            Button(isBatch ? "Restore \(targetIds.count) Documents" : "Restore Document") {
                HapticsManager.shared.tap()
                store.restoreDocuments(docIds: targetIds)
                selectedDocIds.subtract(targetIds)
            }
            Button(isBatch ? "Delete \(targetIds.count) Permanently" : "Delete Permanently", role: .destructive) {
                HapticsManager.shared.destructive()
                store.permanentlyDeleteDocuments(docIds: targetIds)
                selectedDocIds.subtract(targetIds)
            }
        } else {
            if !isBatch {
                Button("Open") {
                    store.navigate(to: .document(doc.id))
                }
                Button("Open in New Tab") {
                    store.openNewTab(destination: .document(doc.id))
                }
                Button("Rename…") {
                    beginRename(doc)
                }
                Divider()
            }

            Button(isSelectedDocSetAllStarred(targetIds) ? (isBatch ? "Unstar \(targetIds.count) Documents" : "Unstar Document") : (isBatch ? "Star \(targetIds.count) Documents" : "Star Document")) {
                HapticsManager.shared.toggle()
                let shouldStar = !isSelectedDocSetAllStarred(targetIds)
                store.setDocumentsStarred(docIds: targetIds, starred: shouldStar)
            }

            if !isBatch {
                Button(doc.isLocked ? "Unlock / Re-lock Note" : "Lock with PIN") {
                    HapticsManager.shared.tap()
                    store.requestToggleLock(for: doc.id)
                }
            }

            Menu(isBatch ? "Move \(targetIds.count) to Folder" : "Move to Folder") {
                Button("All Docs (Unfiled)") {
                    store.moveDocuments(docIds: targetIds, toFolderId: nil)
                }
                if !store.folders.isEmpty {
                    Divider()
                    ForEach(store.folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Button(folder.name) {
                            store.moveDocuments(docIds: targetIds, toFolderId: folder.id)
                        }
                    }
                }
            }

            if !isBatch, let idx = docs.firstIndex(where: { $0.id == doc.id }) {
                Menu("Arrange Order") {
                    Button("Move Earlier") {
                        store.moveDocumentByOffset(docId: doc.id, delta: -1, in: docs)
                    }
                    .disabled(idx == 0)

                    Button("Move Later") {
                        store.moveDocumentByOffset(docId: doc.id, delta: 1, in: docs)
                    }
                    .disabled(idx >= docs.count - 1)
                }
            }

            Button(isBatch ? "Duplicate \(targetIds.count) Documents" : "Duplicate") {
                let ordered = docs.filter { targetIds.contains($0.id) }.map(\.id)
                _ = store.duplicateDocuments(docIds: ordered, navigateToSingleCopy: !isBatch)
            }

            if !selectedDocIds.contains(doc.id) {
                Button("Select") {
                    isSelectModeActive = true
                    selectedDocIds.insert(doc.id)
                    selectionAnchorDocId = doc.id
                }
            }

            Divider()
            Button(isBatch ? "Move \(targetIds.count) to Trash" : "Move to Trash", role: .destructive) {
                HapticsManager.shared.destructive()
                store.moveDocumentsToTrash(docIds: targetIds)
                selectedDocIds.subtract(targetIds)
            }
        }
    }

    private func isSelectedDocSetAllStarred(_ ids: Set<String>) -> Bool {
        guard !ids.isEmpty else { return false }
        let matching = store.documents.filter { ids.contains($0.id) }
        return !matching.isEmpty && matching.allSatisfy(\.isStarred)
    }

    private func documentMiniThumbnail(_ doc: RoweDocument) -> some View {
        let palette = cardPalette(for: doc)
        return ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(palette.surface)
                .frame(width: 28, height: 36)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(palette.border, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 2.5) {
                RoundedRectangle(cornerRadius: 1).fill(palette.primaryInk.opacity(0.55)).frame(width: 14, height: 2)
                RoundedRectangle(cornerRadius: 1).fill(palette.secondaryInk.opacity(0.4)).frame(width: 18, height: 1.5)
                RoundedRectangle(cornerRadius: 1).fill(palette.secondaryInk.opacity(0.4)).frame(width: 15, height: 1.5)
                RoundedRectangle(cornerRadius: 1).fill(palette.secondaryInk.opacity(0.3)).frame(width: 12, height: 1.5)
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

    private func bulkSelectionBar(docs: [RoweDocument]) -> some View {
        let allIds = Set(docs.map(\.id))
        let allSelected = !docs.isEmpty && selectedDocIds == allIds
        let hasSelection = !selectedDocIds.isEmpty
        let allStarred = isSelectedDocSetAllStarred(selectedDocIds)

        return HStack(spacing: 12) {
            Text(hasSelection ? "\(selectedDocIds.count) Selected" : "Click or drag to select")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(hasSelection ? .primary : .secondary)
                .contentTransition(.numericText())

            Button {
                HapticsManager.shared.tap()
                if allSelected {
                    selectedDocIds.removeAll()
                } else {
                    selectedDocIds = allIds
                    selectionAnchorDocId = docs.first?.id
                }
            } label: {
                Text(allSelected ? "Deselect All" : "Select All")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selectedAccent)
            }
            .buttonStyle(RowePressScaleButtonStyle())

            if hasSelection {
                Divider().frame(height: 18).opacity(0.3)

                if isTrashMode {
                    Button {
                        HapticsManager.shared.tap()
                        store.restoreDocuments(docIds: selectedDocIds)
                        clearSelection()
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(RowePressScaleButtonStyle())

                    Button {
                        HapticsManager.shared.destructive()
                        store.permanentlyDeleteDocuments(docIds: selectedDocIds)
                        clearSelection()
                    } label: {
                        Label("Delete Forever", systemImage: "trash")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                } else {
                    if selectedDocIds.count == 1, let onlyId = selectedDocIds.first,
                       let idx = docs.firstIndex(where: { $0.id == onlyId }) {
                        HStack(spacing: 4) {
                            Button {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                    store.moveDocumentByOffset(docId: onlyId, delta: -1, in: docs)
                                }
                            } label: {
                                Image(systemName: viewStyle == .list ? "arrow.up" : "arrow.left")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(RowePressScaleButtonStyle())
                            .disabled(idx == 0)
                            .help("Move Earlier (⌥⌘←)")

                            Button {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                    store.moveDocumentByOffset(docId: onlyId, delta: 1, in: docs)
                                }
                            } label: {
                                Image(systemName: viewStyle == .list ? "arrow.down" : "arrow.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(RowePressScaleButtonStyle())
                            .disabled(idx >= docs.count - 1)
                            .help("Move Later (⌥⌘→)")
                        }

                        Divider().frame(height: 18).opacity(0.3)
                    }

                    Menu {
                        Button("All Docs (Unfiled)") {
                            store.moveDocuments(docIds: selectedDocIds, toFolderId: nil)
                            clearSelection()
                        }
                        if !store.folders.isEmpty {
                            Divider()
                            ForEach(store.folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                                Button(folder.name) {
                                    store.moveDocuments(docIds: selectedDocIds, toFolderId: folder.id)
                                    clearSelection()
                                }
                            }
                        }
                    } label: {
                        Label("Move", systemImage: "folder")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Button {
                        HapticsManager.shared.toggle()
                        store.setDocumentsStarred(docIds: selectedDocIds, starred: !allStarred)
                    } label: {
                        Label(allStarred ? "Unstar" : "Star", systemImage: allStarred ? "star.slash" : "star")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(RowePressScaleButtonStyle())

                    Button {
                        HapticsManager.shared.tap()
                        let ordered = docs.filter { selectedDocIds.contains($0.id) }.map(\.id)
                        _ = store.duplicateDocuments(docIds: ordered)
                        clearSelection()
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(RowePressScaleButtonStyle())

                    Button {
                        HapticsManager.shared.destructive()
                        store.moveDocumentsToTrash(docIds: selectedDocIds)
                        clearSelection()
                    } label: {
                        Label("Trash", systemImage: "trash")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                }
            }

            Divider().frame(height: 18).opacity(0.3)

            GlassCircleButton(systemImage: "xmark", helpText: "Done (Esc)", size: 26, iconSize: 10) {
                clearSelection()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .roweGlassCapsule(interactive: true)
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }

    private var emptyState: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack {
            Spacer()
            if isSearching {
                RoweIsometricEmptyStateView(
                    kind: .searchEmpty,
                    title: "No matches found.",
                    subtitleHeadline: "Try a different keyword.",
                    message: "No documents matched \"\(searchText)\" in \(filterTitle).",
                    actionTitle: "Clear Filter",
                    isPaused: store.settings.reduceAnimations
                ) {
                    searchText = ""
                }
            } else if isTrashMode {
                RoweIsometricEmptyStateView(
                    kind: .trashEmpty,
                    title: "Trash is empty.",
                    subtitleHeadline: "Nothing to clean up.",
                    message: "Deleted documents stay here until you restore or remove them.",
                    isPaused: store.settings.reduceAnimations
                )
            } else {
                RoweIsometricEmptyStateView(
                    kind: .documents,
                    title: "No documents yet.",
                    subtitleHeadline: "Start your first one.",
                    message: "Create a document to organize notes, tables, and tasks in one place.",
                    actionTitle: "Create Document",
                    isPaused: store.settings.reduceAnimations
                ) {
                    store.createDocument(folderId: folderId)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
