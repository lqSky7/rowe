import AppKit
import UniformTypeIdentifiers
import SwiftUI
import RoweCore

struct AllDocsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.documentCardFlight) private var cardFlight
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var viewport = MacDocumentViewport()
    @State private var layoutAnchorY: CGFloat = 0
    @State private var layoutFocus: String?
    @State private var visibility = DocumentVisibility()
    @State private var visibleFocus: String?
    @Namespace private var layoutNamespace
    @Bindable var store: WorkspaceStore
    let filterTitle: String
    let folderId: String?
    let tagFilter: String?
    let isTrashMode: Bool

    @State private var searchText: String = ""
    @State private var debouncedSearchText: String = ""
    @State private var isSearchExpanded: Bool = false
    @State private var dropTargetDocId: String?
    @State private var dropTargetAfter = false
    @State private var gapPredecessor: String?
    @State private var gapSuccessor: String?
    @RoweMacReducedMotion private var reducedReorderMotion
    @State private var isSelectModeActive: Bool = false
    @State private var selectedDocIds: Set<String> = []
    @State private var selectionAnchorDocId: String? = nil
    @State private var marqueeInitialSelection: Set<String> = []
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
                guard newStyle != viewStyle else { return }
                layoutFocus = currentLayoutAnchor
                layoutAnchorY = DocumentCardTrip.viewportAnchor(item: layoutFocus.flatMap { origin(for: $0)?.card }, viewport: viewport.clip)
                withAnimation(reducedReorderMotion ? nil : .spring(duration: 0.32, bounce: 0.09)) {
                    store.updateSettings { $0.allDocsViewStyleRaw = newStyle.rawValue }
                }
            }
        )
    }

    // Marquee rectangles live in scroll content coordinates; flight/visibility
    // live in the window's own (possibly user-scaled) logical coordinates.
    private func origin(for id: String) -> PinFlightOrigin? {
        guard let frame = viewport.frames[id], let canvas = viewport.canvas, let clip = viewport.clip else { return nil }
        return PinFlightOrigin(card: frame.offsetBy(dx: canvas.minX, dy: canvas.minY), viewport: clip)
    }

    private var currentLayoutAnchor: String? {
        DocumentCardTrip.anchor(ordered: filteredDocuments.map(\.id), visible: visibility[viewStyle.rawValue], selected: selectedDocIds, recent: selectionAnchorDocId)
    }

    private var filteredDocuments: [RoweDocument] {
        var list = store.documentCards.filter {
            $0.isTrashed == isTrashMode && (isTrashMode || (!$0.isClassDocument && !$0.isSubdocument))
        }
        if let folderId {
            list = list.filter { $0.folderId == folderId }
        }
        if let tagFilter {
            list = list.filter { $0.tags.contains(tagFilter) }
        }
        if !debouncedSearchText.trimmingCharacters(in: .whitespaces).isEmpty {
            let q = debouncedSearchText.lowercased()
            list = list.filter {
                $0.displayTitle.lowercased().contains(q) || $0.previewSnippet.lowercased().contains(q)
            }
        }
        return WorkspaceStore.sortedDocuments(list, by: sortOrder)
    }

    private func groupedDocuments(for docs: [RoweDocument]) -> [(String, [RoweDocument])] {
        if sortOrder == .manual || sortOrder == .titleAsc {
            return docs.isEmpty ? [] : [(sortOrder == .manual ? "Custom Order · Drag to Rearrange" : "Alphabetical", docs)]
        }

        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        var recent: [RoweDocument] = []
        var byMonth: [String: [RoweDocument]] = [:]
        var monthOrder: [String] = []
        for doc in docs {
            if doc.updatedAt >= cutoff {
                recent.append(doc)
            } else {
                let key = Self.monthFormatter.string(from: doc.updatedAt)
                if byMonth[key] == nil { monthOrder.append(key) }
                byMonth[key, default: []].append(doc)
            }
        }

        var groups: [(String, [RoweDocument])] = []
        if !recent.isEmpty {
            groups.append(("Last 30 days", recent))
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
        Group {
            if docs.isEmpty {
                // Empty-state artwork need not even be mounted behind the editor.
                if cardFlight?.shown == true { Color.clear } else { emptyState }
            } else {
                ZStack(alignment: .bottom) {
                    ScrollViewReader { reader in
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
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("macContentSpace")) } action: { viewport.canvas = $0 }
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
                                        let startedOnCard = viewport.frames.values.contains { $0.contains(value.startLocation) }
                                        guard !startedOnCard else { return }
                                        dragStartPoint = value.startLocation
                                        let additive = NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty == false
                                        marqueeInitialSelection = additive ? selectedDocIds : []
                                    }
                                    dragCurrentPoint = value.location
                                    if let marquee = selectionMarqueeRect {
                                        let hitIds = Set(viewport.frames.compactMap { id, frame in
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

                    .onScrollPhaseChange { _, phase in if phase == .interacting { layoutFocus = nil } }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("macContentSpace")) } action: { viewport.clip = $0 }
                    .onChange(of: viewStyle) { _, _ in
                        guard let id = layoutFocus else { return }
                        var placement = Transaction()
                        placement.disablesAnimations = true
                        withTransaction(placement) { reader.scrollTo(id, anchor: UnitPoint(x: 0.5, y: layoutAnchorY)) }
                    }
                    }

                    if !selectedDocIds.isEmpty || isSelectModeActive {
                        bulkSelectionBar(docs: docs)
                            .padding(.bottom, 16)
                            .transition(.roweUnblur)
                    }
                }
                .animation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion), value: !selectedDocIds.isEmpty || isSelectModeActive)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            topBar(docs: docs)
                .roweStickyTopBarGlass()
        }
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
        .task(id: searchText) {
            let trimmed = searchText.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                debouncedSearchText = ""
            } else {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                debouncedSearchText = searchText
            }
        }
        .onChange(of: folderId) { _, _ in
            viewport.frames.removeAll(keepingCapacity: true)
            clearSelection()
        }
        .onChange(of: isTrashMode) { _, _ in
            viewport.frames.removeAll(keepingCapacity: true)
            clearSelection()
        }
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

    private func handleDocumentClick(_ doc: RoweDocument, in docs: [RoweDocument], forceToggle: Bool = false, preview: AnyView? = nil) {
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
            if !systemReduceMotion, !store.settings.reduceAnimations, let cardFlight, let preview,
               let tapped = origin(for: doc.id),
               let trip = DocumentCardTrip(document: doc.id, tab: store.activeTabId, library: store.currentDestination, locked: doc.isLocked) {
                let revision = DocumentPreviewRevision(doc)
                let initialStyle = viewStyle
                let initialFolderName = doc.folderId.flatMap { id in store.folders.first { $0.id == id }?.name }
                cardFlight.begin(trip, owner: MacDocumentCardFlight.owner(for: store), tile: preview, tapped: tapped) {
                    let currentFolderName = doc.folderId.flatMap { id in store.folders.first { $0.id == id }?.name }
                    guard viewStyle == initialStyle, currentFolderName == initialFolderName,
                          let current = store.document(for: doc.id), !current.isLocked, !current.isTrashed,
                          DocumentPreviewRevision(current) == revision,
                          visibility[viewStyle.rawValue].contains(doc.id) else { return nil }
                    return origin(for: doc.id)
                }
            }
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

    private func documentDragProvider(for id: String) -> NSItemProvider {
        let payload = dragPayload(for: id)
        // Sidebar/folder drops already consume the text representation. Only Rowe
        // drags advertise the process-local type used for reordering the library.
        let provider = NSItemProvider(object: payload as NSString)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.roweDocumentReorder.identifier, visibility: .ownProcess) { complete in
            complete(Data(payload.utf8), nil)
            return nil
        }
        return provider
    }

    private func handleDocDrop(items: [String], onto targetDoc: RoweDocument, in docs: [RoweDocument], placeAfter: Bool) -> Bool {
        guard !isTrashMode, let raw = items.first, raw.hasPrefix("doc:") else { return false }
        let movingIds = raw.dropFirst("doc:".count).split(separator: ",").map(String.init)
        guard !movingIds.isEmpty, !movingIds.contains(targetDoc.id) else { return false }
        HapticsManager.shared.boundarySnap()
        withAnimation(reducedReorderMotion ? nil : .spring(response: 0.25, dampingFraction: 0.9)) {
            store.reorderDocuments(
                movingIds: movingIds,
                targetId: targetDoc.id,
                placeAfter: placeAfter,
                inOrderedList: docs
            )
        }
        return true
    }

    private func dropDelegate(for doc: RoweDocument, in docs: [RoweDocument], horizontal: Bool) -> MacDocumentDrop {
        return MacDocumentDrop(horizontal: horizontal, extent: { [viewport, id = doc.id] in
            let frame = viewport.frames[id] ?? .zero
            return horizontal ? frame.width : frame.height
        }, enabled: !isTrashMode) { edge in
            if let after = edge {
                guard dropTargetDocId != doc.id || dropTargetAfter != after else { return }
                dropTargetDocId = doc.id
                dropTargetAfter = after
                if !horizontal, let i = docs.firstIndex(where: { $0.id == doc.id }) {
                    let gap = i + (after ? 1 : 0)
                    gapPredecessor = gap > 0 ? docs[gap - 1].id : nil
                    gapSuccessor = gap < docs.count ? docs[gap].id : nil
                }
            } else if dropTargetDocId == doc.id {
                dropTargetDocId = nil
                gapPredecessor = nil
                gapSuccessor = nil
            }
        } commit: { raw, after in
            _ = handleDocDrop(items: [raw], onto: doc, in: docs, placeAfter: after)
        }
    }

    private func beginRename(_ doc: RoweDocument) {
        renameDraft = doc.title
        renamingDocId = doc.id
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if case .document = store.currentDestination { return event } // Retained underneath the editor.
            guard !store.isQuickOpenPresented, store.activeTaskEditor == nil,
                  store.pinPromptRequest == nil, !store.isLoginSheetPresented,
                  renamingDocId == nil else {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSText {
                return event
            }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let ch = event.charactersIgnoringModifiers?.lowercased()

            if mods == .command, ch == "a" {
                HapticsManager.shared.tap()
                let docs = filteredDocuments
                selectedDocIds = Set(docs.map(\.id))
                selectionAnchorDocId = docs.first?.id
                return nil
            }
            if mods == .command, ch == "d", !selectedDocIds.isEmpty, !isTrashMode {
                HapticsManager.shared.tap()
                let orderedIds = filteredDocuments.filter { selectedDocIds.contains($0.id) }.map(\.id)
                _ = store.duplicateDocuments(docIds: orderedIds)
                return nil
            }
            if mods == [.command, .option], selectedDocIds.count == 1, let onlyId = selectedDocIds.first, !isTrashMode {
                if event.keyCode == 126 || event.keyCode == 123 { // Up or Left
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                        store.moveDocumentByOffset(docId: onlyId, delta: -1, in: filteredDocuments)
                    }
                    return nil
                } else if event.keyCode == 125 || event.keyCode == 124 { // Down or Right
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                        store.moveDocumentByOffset(docId: onlyId, delta: 1, in: filteredDocuments)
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
        let subtitleText = docs.isEmpty
            ? (isTrashMode ? "Trash is empty" : "No documents")
            : "\(docs.count.formatted(.number)) \(docs.count == 1 ? "document" : "documents")"
        return RowePageHeader(
            title: filterTitle,
            subtitle: subtitleText,
            isSidebarVisible: store.isLeftSidebarVisible,
            reduceMotion: reducedReorderMotion,
            leading: {
                if !isTrashMode {
                    GlassCircleButton(systemImage: "plus", helpText: "New Document (⌘N)") {
                        store.createDocument(folderId: folderId)
                    }
                }
            }
        ) {

            if isTrashMode && !docs.isEmpty {
                Button {
                    HapticsManager.shared.tap()
                    store.restoreDocuments(docIds: Set(docs.map(\.id)))
                    clearSelection()
                } label: {
                    RoweMacIconLabel(Text("Restore All"), icon: "arrow.uturn.backward", size: 12)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .roweGlassCapsule(interactive: true)

                Button {
                    showEmptyTrashAlert = true
                } label: {
                    RoweMacIconLabel(Text("Empty Trash"), icon: "trash", size: 12)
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
                    RoweIcon("magnifyingglass", size: 12)
                        .foregroundStyle(.secondary)
                    TextField("Filter documents…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .frame(width: 170)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            RoweIcon("xmark.circle.fill", size: 12)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(Text("Clear document filter"))
                        .buttonStyle(.plain)
                    }
                }
                .roweGlassInput(cornerRadius: 16)
                .transition(.roweUnblur)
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
                        withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                            store.updateSettings { $0.allDocsSortOrderRaw = order.rawValue }
                        }
                    }
                }
            )

            GlassCircleButton(systemImage: "magnifyingglass", helpText: "Filter Documents") {
                withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                    isSearchExpanded.toggle()
                }
            }
        }
    }

    // MARK: - List Layout

    private func listLayout(docs: [RoweDocument]) -> some View {
        let cardFill = colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.022)
        let cardStroke = Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08)
        let folderNamesById = Dictionary(uniqueKeysWithValues: store.folders.map { ($0.id, $0.name) })
        let orderedDocIds = docs.map(\.id)
        return VStack(alignment: .leading, spacing: 0) {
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
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 8)

            ForEach(groupedDocuments(for: docs), id: \.0) { groupTitle, groupDocs in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(groupTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("\(groupDocs.count)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 10)

                    LazyVStack(spacing: 0) {
                        ForEach(groupDocs) { doc in
                            DocumentHover { hovered in
                                documentListRow(doc, in: docs, orderedDocIds: orderedDocIds, folderName: doc.folderId.flatMap { folderNamesById[$0] }, isHovered: hovered)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(cardFill)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(cardStroke, lineWidth: 1)
                    )
                }
            }
        }
        .frame(maxWidth: 920)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 32)
    }

    private func documentListRow(_ doc: RoweDocument, in docs: [RoweDocument], orderedDocIds: [String], folderName: String?, isHovered: Bool) -> some View {
        let isSelected = selectedDocIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let showCheckbox = isSelectModeActive || !selectedDocIds.isEmpty || isHovered

        let tile = HStack(spacing: 12) {
            Button {
                handleDocumentClick(doc, in: docs, forceToggle: true)
            } label: {
                RoweIcon(isSelected ? "checkmark.circle.fill" : "circle", size: 15, weight: .medium)
                    .foregroundStyle(isSelected ? selectedAccent : .secondary.opacity(0.75))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(isSelected ? "Deselect document" : "Select document"))
            .buttonStyle(.plain)
            .opacity(showCheckbox ? 1.0 : 0.0)

            if !isTrashMode {
                RoweIcon("line.3.horizontal", size: 11)
                    .foregroundStyle(.tertiary)
                    .opacity(isHovered ? 0.9 : 0.0)
                    .frame(width: 12)
            }

            documentMiniThumbnail(doc)
                .modifier(DocumentLayoutFocus(id: doc.id, focused: layoutFocus ?? visibleFocus, namespace: layoutNamespace,
                                              reduced: systemReduceMotion || store.settings.reduceAnimations))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if doc.isLocked {
                        RoweIcon("lock.fill", size: 10.5)
                            .foregroundStyle(.orange)
                    }
                    if doc.isStarred {
                        RoweIcon("star.fill", size: 11)
                            .foregroundStyle(.yellow)
                    }
                    Text(doc.displayTitle)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    if let folderName {
                        RoweIcon("folder", size: 10.5)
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
        // Only the two neighboring row surfaces make room. Layout and drop geometry stay still.
        .offset(y: reducedReorderMotion ? 0 : (gapPredecessor == doc.id ? -2 : (gapSuccessor == doc.id ? 2 : 0)))
        .animation(reducedReorderMotion ? nil : .easeOut(duration: 0.10), value: gapPredecessor)
        .animation(reducedReorderMotion ? nil : .easeOut(duration: 0.10), value: gapSuccessor)
        .overlay(alignment: dropTargetAfter ? .bottom : .top) {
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
        return tile
            .opacity(cardFlight?.hiddenID == doc.id ? 0 : 1)
            .id(doc.id)
            .onScrollVisibilityChange(threshold: 0.15) { [style = viewStyle.rawValue] visible in
                visibility.update(doc.id, style: style, visible: visible) { ids in
                    guard viewStyle.rawValue == style else { return }
                    let next = DocumentCardTrip.anchor(ordered: orderedDocIds, visible: ids, selected: selectedDocIds, recent: selectionAnchorDocId)
                    if visibleFocus != next { visibleFocus = next }
                }
            }
        .contentShape(Rectangle())
        .onTapGesture {
            handleDocumentClick(doc, in: docs, preview: AnyView(tile))
        }
        .onDrag({ documentDragProvider(for: doc.id) }) {
            dragPreviewBadge(for: doc)
        }
        .onDrop(of: [.roweDocumentReorder], delegate: dropDelegate(for: doc, in: docs, horizontal: false))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("allDocsCanvas")) } action: { viewport.frames[doc.id] = $0 }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }

    // MARK: - Craft-Style Grid & Gallery Cards

    private func gridLayout(docs: [RoweDocument], cardWidth: CGFloat, isGallery: Bool) -> some View {
        let columns = [GridItem(.adaptive(minimum: cardWidth, maximum: cardWidth + 64), spacing: 18)]
        let folderNamesById = Dictionary(uniqueKeysWithValues: store.folders.map { ($0.id, $0.name) })
        let orderedDocIds = docs.map(\.id)
        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(docs) { doc in
                DocumentHover { hovered in
                    documentPreviewCard(doc, in: docs, orderedDocIds: orderedDocIds, folderName: doc.folderId.flatMap { folderNamesById[$0] }, isGallery: isGallery, isHovered: hovered)
                }
            }
        }
        .padding(24)
    }

    private func documentPreviewCard(_ doc: RoweDocument, in docs: [RoweDocument], orderedDocIds: [String], folderName: String?, isGallery: Bool, isHovered: Bool) -> some View {
        let isSelected = selectedDocIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let palette = cardPalette(for: doc)
        let cardHeight: CGFloat = isGallery ? 196 : 154
        let coverName = resolvedCoverArtworkName(for: doc)
        let showSelectBadge = isSelected || isSelectModeActive || !selectedDocIds.isEmpty || isHovered

        let tile = VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if let coverName, isGallery || doc.style.coverImageName != nil {
                    CraftCoverArtwork(artworkName: coverName)
                        .frame(height: isGallery ? 62 : 42)
                        .clipped()
                } else if doc.style.backdropKind == .gradient && doc.style.backdropColorsHex.count >= 2 {
                    LinearGradient(
                        colors: doc.style.resolved(forDarkAppearance: colorScheme == .dark).backdropColorsHex.map(Color.init(hex:)),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: isGallery ? 54 : 36)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(doc.displayTitle)
                        .font(CraftTheme.specimenFont(doc.style.fontFamily, size: isGallery ? 13.5 : 12.5, weight: .bold))
                        .foregroundStyle(palette.primaryInk)
                        .lineLimit(1)
                        .padding(.trailing, 22)

                    if doc.isLocked {
                        VStack(spacing: 6) {
                            Spacer(minLength: 4)
                            RoweIcon("lock.fill", size: 18, weight: .semibold)
                                .foregroundStyle(.orange.opacity(0.85))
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
            .background(palette.surface)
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
                        RoweIcon("star.fill", size: 10.5)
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
                                    RoweIcon("checkmark", size: 10.5, weight: .bold)
                                        .foregroundStyle(.white)
                                } else {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.88), lineWidth: 1.4)
                                        .frame(width: 20, height: 20)
                                }
                            }
                            .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        }
                        .accessibilityLabel(Text(isSelected ? "Deselect Document" : "Select Document"))
                        .buttonStyle(.plain)
                        .help(isSelected ? "Deselect Document" : "Select Document")
                    }
                }
                .padding(8)
            }
            .modifier(DocumentLayoutFocus(id: doc.id, focused: layoutFocus ?? visibleFocus, namespace: layoutNamespace,
                                              reduced: systemReduceMotion || store.settings.reduceAnimations))
            .overlay(alignment: dropTargetAfter ? .trailing : .leading) {
                if isDropTarget { Capsule().fill(selectedAccent).frame(width: 2.5).padding(.vertical, 6) }
            }
            .shadow(color: .black.opacity(isSelected ? 0.15 : 0.08), radius: 6, y: 2)
            .animation(CraftTheme.hoverEase(reduceMotion: reducedReorderMotion), value: isHovered)
            .animation(CraftTheme.hoverEase(reduceMotion: reducedReorderMotion), value: isSelected)
            .animation(CraftTheme.hoverEase(reduceMotion: reducedReorderMotion), value: isDropTarget)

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
        return tile
            .opacity(cardFlight?.hiddenID == doc.id ? 0 : 1)
            .id(doc.id)
            .onScrollVisibilityChange(threshold: 0.15) { [style = viewStyle.rawValue] visible in
                visibility.update(doc.id, style: style, visible: visible) { ids in
                    guard viewStyle.rawValue == style else { return }
                    let next = DocumentCardTrip.anchor(ordered: orderedDocIds, visible: ids, selected: selectedDocIds, recent: selectionAnchorDocId)
                    if visibleFocus != next { visibleFocus = next }
                }
            }
        .contentShape(Rectangle())
        .onTapGesture {
            handleDocumentClick(doc, in: docs, preview: AnyView(tile))
        }
        .onDrag({ documentDragProvider(for: doc.id) }) {
            dragPreviewBadge(for: doc)
        }
        .onDrop(of: [.roweDocumentReorder], delegate: dropDelegate(for: doc, in: docs, horizontal: true))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("allDocsCanvas")) } action: { viewport.frames[doc.id] = $0 }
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
            RoweIcon(count > 1 ? "doc.on.doc.fill" : "doc.text.fill", size: 12)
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
            Text(String(block.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180)))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(palette.primaryInk.opacity(0.06)))
        case .table, .objectList:
            HStack(spacing: 4) {
                RoweIcon("tablecells", size: 8.5)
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
                    RoweIcon(done ? "checkmark.square.fill" : "square", size: 8.5)
                        .foregroundStyle(done ? palette.secondaryInk.opacity(0.75) : palette.secondaryInk)
                } else if block.listStyle == .bullet {
                    Circle()
                        .fill(palette.secondaryInk.opacity(0.7))
                        .frame(width: 3, height: 3)
                }
                Text(String(block.content.prefix(180)))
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
        let swatch = doc.style.resolved(forDarkAppearance: colorScheme == .dark)
        if let bgHex = swatch.documentColorHex {
            let primary = swatch.safeTextColorHex.map(Color.init(hex:)) ?? Color(hex: "#1F2225")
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

        if store.offlineLockStatus(for: doc.id) != nil {
            Button {
                store.navigate(to: .document(doc.id))
            } label: {
                RoweMacIconLabel(Text("Open"), icon: "doc")
            }
            Button {
                store.requestToggleLock(for: doc.id)
            } label: {
                RoweMacIconLabel(Text(store.unlockedDocumentIds.contains(doc.id) ? "Re-lock" : "Unlock"), icon: "lock")
            }
            RoweOfflineLockMenuItem(store: store, id: doc.id)
        } else if isTrashMode {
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
                RoweOfflineLockMenuItem(store: store, id: doc.id)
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
                    ForEach(store.sortedFolders) { folder in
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

        return HStack(spacing: 6) {
            Text(hasSelection ? "\(selectedDocIds.count) Selected" : "Drag to select")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(hasSelection ? .primary : .secondary)
                .contentTransition(.numericText())
                .padding(.leading, 6)
                .padding(.trailing, 4)

            MacSelectionBarButton(
                title: allSelected ? "Deselect All" : "Select All",
                tint: selectedAccent
            ) {
                HapticsManager.shared.tap()
                if allSelected {
                    selectedDocIds.removeAll()
                } else {
                    selectedDocIds = allIds
                    selectionAnchorDocId = docs.first?.id
                }
            }

            if hasSelection {
                Divider().frame(height: 18).opacity(0.3).padding(.horizontal, 2)

                if isTrashMode {
                    MacSelectionBarButton(title: "Restore", systemImage: "arrow.uturn.backward") {
                        HapticsManager.shared.tap()
                        store.restoreDocuments(docIds: selectedDocIds)
                        clearSelection()
                    }

                    MacSelectionBarButton(title: "Delete Forever", systemImage: "trash", tint: .red) {
                        HapticsManager.shared.destructive()
                        store.permanentlyDeleteDocuments(docIds: selectedDocIds)
                        clearSelection()
                    }
                } else {
                    if selectedDocIds.count == 1, let onlyId = selectedDocIds.first,
                       let idx = docs.firstIndex(where: { $0.id == onlyId }) {
                        HStack(spacing: 4) {
                            Button {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                                    store.moveDocumentByOffset(docId: onlyId, delta: -1, in: docs)
                                }
                            } label: {
                                RoweIcon(viewStyle == .list ? "arrow.up" : "arrow.left", size: 12, weight: .semibold)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .accessibilityLabel(Text("Move Earlier"))
                            .buttonStyle(.plain)
                            .disabled(idx == 0)
                            .help("Move Earlier (⌥⌘←)")

                            Button {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.craftSpring(reduceMotion: reducedReorderMotion)) {
                                    store.moveDocumentByOffset(docId: onlyId, delta: 1, in: docs)
                                }
                            } label: {
                                RoweIcon(viewStyle == .list ? "arrow.down" : "arrow.right", size: 12, weight: .semibold)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .accessibilityLabel(Text("Move Later"))
                            .buttonStyle(.plain)
                            .disabled(idx >= docs.count - 1)
                            .help("Move Later (⌥⌘→)")
                        }

                        Divider().frame(height: 18).opacity(0.3).padding(.horizontal, 2)
                    }

                    RoweGlassActionMenu(
                        items: [
                            RoweGlassActionMenuItem(id: "unfiled", title: "All Docs (Unfiled)", icon: "tray") {
                                store.moveDocuments(docIds: selectedDocIds, toFolderId: nil)
                                clearSelection()
                            }
                        ] + store.sortedFolders.map { folder in
                            RoweGlassActionMenuItem(id: folder.id, title: folder.name, icon: "folder") {
                                store.moveDocuments(docIds: selectedDocIds, toFolderId: folder.id)
                                clearSelection()
                            }
                        },
                        minWidth: 185,
                        helpText: "Move to Folder"
                    ) {
                        RoweMacIconLabel(Text("Move"), icon: "folder", size: 12.5)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .contentShape(Capsule())
                    }

                    MacSelectionBarButton(
                        title: allStarred ? "Unstar" : "Star",
                        systemImage: allStarred ? "star.slash" : "star"
                    ) {
                        HapticsManager.shared.toggle()
                        store.setDocumentsStarred(docIds: selectedDocIds, starred: !allStarred)
                    }

                    MacSelectionBarButton(title: "Duplicate", systemImage: "plus.square.on.square") {
                        HapticsManager.shared.tap()
                        let ordered = docs.filter { selectedDocIds.contains($0.id) }.map(\.id)
                        _ = store.duplicateDocuments(docIds: ordered)
                        clearSelection()
                    }

                    MacSelectionBarButton(title: "Trash", systemImage: "trash", tint: .red) {
                        HapticsManager.shared.destructive()
                        store.moveDocumentsToTrash(docIds: selectedDocIds)
                        clearSelection()
                    }
                }
            }

            Divider().frame(height: 18).opacity(0.3).padding(.horizontal, 2)

            Button {
                HapticsManager.shared.tap()
                clearSelection()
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
                    isPaused: reducedReorderMotion
                ) {
                    searchText = ""
                }
            } else if isTrashMode {
                RoweIsometricEmptyStateView(
                    kind: .trashEmpty,
                    title: "Trash is empty.",
                    subtitleHeadline: "Nothing to clean up.",
                    message: "Deleted documents stay here until you restore or remove them.",
                    isPaused: reducedReorderMotion
                )
            } else {
                RoweIsometricEmptyStateView(
                    kind: .documents,
                    title: "No documents yet.",
                    subtitleHeadline: "Start your first one.",
                    message: "Create a document to organize notes, tables, and tasks in one place.",
                    actionTitle: "Create Document",
                    isPaused: reducedReorderMotion
                ) {
                    store.createDocument(folderId: folderId)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

@MainActor
private final class MacDocumentViewport {
    // Input geometry for clicks, marquee selection and drop edges, not UI
    // state. Publishing every row's rectangle used to invalidate the library.
    var frames: [String: CGRect] = [:]
    var canvas: CGRect?
    var clip: CGRect?
}

private extension UTType {
    static let roweDocumentReorder = UTType(exportedAs: "app.rowe.document-reorder", conformingTo: .data)
}

/// Render and commit the same gap from the pointer, not from the source row's index.
@MainActor
private struct MacDocumentDrop: @preconcurrency DropDelegate {
    let horizontal: Bool
    let extent: @MainActor () -> CGFloat
    let enabled: Bool
    let preview: @MainActor (Bool?) -> Void
    let commit: @MainActor @Sendable (String, Bool) -> Void

    private func edge(_ info: DropInfo) -> Bool {
        RoweDesktopMotion.insertsAfter(pointer: horizontal ? info.location.x : info.location.y, extent: extent())
    }

    func validateDrop(info: DropInfo) -> Bool { enabled && extent() > 0 && info.hasItemsConforming(to: [.roweDocumentReorder]) }
    func dropEntered(info: DropInfo) { preview(edge(info)) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        preview(edge(info))
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { preview(nil) }
    func performDrop(info: DropInfo) -> Bool {
        let after = edge(info)
        preview(nil)
        guard enabled, let provider = info.itemProviders(for: [.roweDocumentReorder]).first else { return false }
        let commit = self.commit
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.roweDocumentReorder.identifier) { data, _ in
            guard let data, let raw = String(data: data, encoding: .utf8), raw.hasPrefix("doc:") else { return }
            Task { @MainActor in commit(raw, after) }
        }
        return true
    }
}

/// Pointer movement should invalidate only the card under the pointer.
private struct DocumentHover<Content: View>: View {
    @State private var hovered = false
    let content: (Bool) -> Content

    var body: some View {
        content(hovered).onHover { hovered = $0 }
    }
}
