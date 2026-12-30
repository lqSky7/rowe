import Portal
import SwiftUI
import UIKit
import RoweCore

enum IOSDocsDisplayStyle: String, CaseIterable {
    case waterfall = "Waterfall"
    case grid = "Grid"
    case list = "List"

    var icon: String {
        switch self {
        case .waterfall: "rectangle.3.group"
        case .grid: "square.grid.2x2"
        case .list: "rectangle.grid.1x2"
        }
    }
}

private struct ConditionalDraggableModifier: ViewModifier {
    let enabled: Bool
    let payload: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload)
        } else {
            content
        }
    }
}

struct IOSAllDocsView: View {
    @Environment(\.documentCardLink) private var cardLink
    @State private var listSourceScope = UUID()
    @State private var gridSourceScope = UUID()
    @State private var waterfallSourceScope = UUID()
    private var cardScope: UUID {
        switch displayStyle { case .list: listSourceScope; case .grid: gridSourceScope; case .waterfall: waterfallSourceScope }
    }
    @State private var layoutGeometry = IOSDocumentLayoutGeometry()
    @State private var layoutAnchorY: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let filterTitle: String
    let folderId: String?
    let isTrashMode: Bool
    let zoomNamespace: Namespace.ID
    let initialSearchText: String
    var onOpenDoc: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Namespace private var layoutNamespace
    @State private var visibility = DocumentVisibility()
    @State private var layoutFocus: String?
    @State private var visibleFocus: String?
    @State private var lastOpened: String?
    private var reduced: Bool { systemReduceMotion || store.settings.reduceAnimations }

    @State private var searchText: String
    @State private var debouncedSearchText: String
    @State private var isSelecting: Bool = false
    @State private var selectedIds: Set<String> = []
    @State private var dropTargetDocId: String? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDraft: String = ""
    @State private var isRenamingFolder: Bool = false
    @State private var renameFolderDraft: String = ""
    @State private var showEmptyTrashDialog: Bool = false
    @State private var showDeleteSelectedForeverDialog: Bool = false
    @State private var docPendingPermanentDelete: RoweDocument? = nil
    @State private var showDeleteFolderDialog: Bool = false

    init(
        store: WorkspaceStore,
        filterTitle: String,
        folderId: String?,
        isTrashMode: Bool,
        zoomNamespace: Namespace.ID,
        initialSearchText: String = "",
        onOpenDoc: @escaping (String) -> Void
    ) {
        self.store = store
        self.filterTitle = filterTitle
        self.folderId = folderId
        self.isTrashMode = isTrashMode
        self.zoomNamespace = zoomNamespace
        self.initialSearchText = initialSearchText
        self.onOpenDoc = onOpenDoc
        self._searchText = State(initialValue: initialSearchText)
        self._debouncedSearchText = State(initialValue: initialSearchText)
    }

    private var accentColor: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var resolvedTitle: String {
        if let folderId, let folder = store.folders.first(where: { $0.id == folderId }) {
            return folder.name
        }
        return filterTitle
    }

    private var displayStyle: IOSDocsDisplayStyle {
        switch store.settings.allDocsViewStyleRaw {
        case "gallery", "Waterfall": .waterfall
        case "list", "List": .list
        default: .grid
        }
    }

    private var sortOrder: AllDocsSortOrder {
        AllDocsSortOrder(rawValue: store.settings.allDocsSortOrderRaw) ?? .updatedDesc
    }

    private var filteredDocs: [RoweDocument] {
        let visible = store.documentCards
        let trashedIds = isTrashMode ? Set(visible.lazy.filter(\.isTrashed).map(\.id)) : []
        var list = visible.filter { doc in
            guard doc.isTrashed == isTrashMode else { return false }
            if isTrashMode {
                if !doc.isSubdocument { return true }
                return doc.parentDocumentId.map { !trashedIds.contains($0) } ?? true
            }
            return !doc.isClassDocument && !doc.isSubdocument
        }
        if let folderId {
            list = list.filter { $0.folderId == folderId }
        }
        let q = debouncedSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.displayTitle.lowercased().contains(q)
                    || $0.previewSnippet.lowercased().contains(q)
                    || $0.tags.contains(where: { "#\($0.lowercased())".contains(q) || $0.lowercased().contains(q) })
            }
        }
        return WorkspaceStore.sortedDocuments(list, by: sortOrder)
    }

    private func groupedDocs(for docs: [RoweDocument]) -> [(String, [RoweDocument])] {
        if sortOrder == .manual || sortOrder == .titleAsc {
            return docs.isEmpty ? [] : [(sortOrder == .manual ? "Custom Order · Hold & Drag to Rearrange" : "Alphabetical", docs)]
        }
        let cal = Calendar.current
        var today: [RoweDocument] = []
        var rest: [RoweDocument] = []
        for doc in docs {
            if cal.isDateInToday(doc.updatedAt) {
                today.append(doc)
            } else {
                rest.append(doc)
            }
        }
        var groups: [(String, [RoweDocument])] = []
        if !today.isEmpty { groups.append(("Today", today)) }
        if !rest.isEmpty { groups.append(("Earlier", rest)) }
        return groups
    }

    private var deleteSelectedDialogTitle: String {
        let noun = selectedIds.count == 1 ? "document" : "documents"
        return "Permanently delete \(selectedIds.count) selected \(noun)? This cannot be undone."
    }

    private var deleteSingleDocDialogTitle: String {
        "Permanently delete \"\(docPendingPermanentDelete?.displayTitle ?? "")\"? This cannot be undone."
    }

    var body: some View {
        let docs = filteredDocs
        let allIds = Set(docs.map(\.id))
        let allSelected = !docs.isEmpty && selectedIds == allIds
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let base = Group {
            if store.settings.crazyAllDocsView && !docs.isEmpty {
                IOSCrazyAllDocsStackView(
                    store: store,
                    docs: docs,
                    isTrashMode: isTrashMode,
                    isSelecting: isSelecting,
                    selectedIds: $selectedIds,
                    onOpenDoc: onOpenDoc,
                    onRenameDoc: { doc in
                        renameDraft = doc.displayTitle
                        renamingDocId = doc.id
                    },
                    onRequestPermanentDelete: { doc in
                        docPendingPermanentDelete = doc
                    }
                )
            } else {
                docsScrollContent(docs: docs, isSearching: isSearching)
                    .scrollDismissesKeyboard(.interactively)
                    .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
            }
        }
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search")
            .task(id: searchText) {
                let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    debouncedSearchText = ""
                } else {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    guard !Task.isCancelled else { return }
                    debouncedSearchText = searchText
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isSelecting && !docs.isEmpty {
                        Button(allSelected ? "Deselect All" : "Select All") {
                            IOSHaptics.shared.tap()
                            withAnimation(IOSTheme.microSpring(reduceMotion: store.settings.reduceAnimations)) {
                                if allSelected {
                                    selectedIds.removeAll()
                                } else {
                                    selectedIds = allIds
                                }
                            }
                        }
                        .fontWeight(.semibold)
                    }

                    if !docs.isEmpty {
                        Button(isSelecting ? "Done" : "Select") {
                            IOSHaptics.shared.tap()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                isSelecting.toggle()
                                if !isSelecting { selectedIds.removeAll() }
                            }
                        }
                        .fontWeight(.semibold)
                    }

                    optionsMenu(docs: docs, allIds: allIds)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isSelecting {
                    batchSelectionBar(docs: docs)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .transition(.roweConvergeUnblur)
                }
            }
            .animation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: isSelecting)

        applyAllDocsDialogs(to: base, docsCount: docs.count)
    }

    @ViewBuilder
    private func applyAllDocsDialogs<Content: View>(to content: Content, docsCount: Int) -> some View {
        content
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
            .alert("Rename Folder", isPresented: $isRenamingFolder) {
                TextField("Folder name", text: $renameFolderDraft)
                Button("Save") {
                    if let folderId {
                        store.renameFolder(id: folderId, name: renameFolderDraft)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Permanently delete all \(docsCount) documents in Recently Deleted?",
                isPresented: $showEmptyTrashDialog,
                titleVisibility: .visible
            ) {
                Button("Empty Trash", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.emptyTrash()
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                deleteSelectedDialogTitle,
                isPresented: $showDeleteSelectedForeverDialog,
                titleVisibility: .visible
            ) {
                Button("Delete Forever", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.permanentlyDeleteDocuments(docIds: selectedIds)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                deleteSingleDocDialogTitle,
                isPresented: Binding(
                    get: { docPendingPermanentDelete != nil },
                    set: { if !$0 { docPendingPermanentDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Forever", role: .destructive) {
                    if let doc = docPendingPermanentDelete {
                        IOSHaptics.shared.destructive()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.permanentlyDeleteDocument(docId: doc.id)
                        }
                    }
                    docPendingPermanentDelete = nil
                }
                Button("Cancel", role: .cancel) { docPendingPermanentDelete = nil }
            }
            .confirmationDialog(
                "Delete folder \"\(resolvedTitle)\"? Documents inside will stay in All Docs.",
                isPresented: $showDeleteFolderDialog,
                titleVisibility: .visible
            ) {
                Button("Delete Folder", role: .destructive) {
                    if let folderId {
                        IOSHaptics.shared.destructive()
                        store.deleteFolder(id: folderId)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
    }

    private func docsScrollContent(docs: [RoweDocument], isSearching: Bool) -> some View {
        let style = displayStyle.rawValue
        let orderedDocIds = docs.map(\.id)
        return ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CollapsingHeader(
                    resolvedTitle,
                    subtitle: "\(docs.count) \(docs.count == 1 ? "document" : "documents")",
                    snapping: .nearest
                )
                .padding(.horizontal, 18)
                if isTrashMode && !docs.isEmpty && !isSelecting {
                    HStack {
                        Text("\(docs.count) \(docs.count == 1 ? "document" : "documents") in Trash")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(role: .destructive) {
                            showEmptyTrashDialog = true
                        } label: {
                            Text("Empty Trash")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(.horizontal, 18)
                }

                if docs.isEmpty {
                    if isSearching {
                        RoweIsometricEmptyStateView(
                            kind: .searchEmpty,
                            title: "No matches found.",
                            subtitleHeadline: "Try a different keyword.",
                            message: "No documents matched \"\(searchText)\" in \(resolvedTitle).",
                            actionTitle: "Clear Search",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            searchText = ""
                        }
                        .padding(.top, 36)
                    } else if isTrashMode {
                        RoweIsometricEmptyStateView(
                            kind: .trashEmpty,
                            title: "Trash is empty.",
                            subtitleHeadline: "Nothing to clean up.",
                            message: "Deleted documents stay here until you restore or remove them.",
                            isPaused: store.settings.reduceAnimations
                        )
                        .padding(.top, 36)
                    } else {
                        RoweIsometricEmptyStateView(
                            kind: .documents,
                            title: "No documents yet.",
                            subtitleHeadline: "Start your first one.",
                            message: "Create a document to organize notes, tables, and tasks in one place.",
                            actionTitle: "Create Document",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            IOSHaptics.shared.tap()
                            let doc = store.createDocument(folderId: folderId, openImmediately: false)
                            onOpenDoc(doc.id)
                        }
                        .padding(.top, 36)
                    }
                } else {
                    ForEach(groupedDocs(for: docs), id: \.0) { sectionTitle, sectionDocs in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(sectionTitle)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18)

                            switch displayStyle {
                            case .list:
                                LazyVStack(spacing: 0) {
                                    ForEach(sectionDocs) { doc in
                                        VStack(spacing: 0) {
                                            listRow(doc, in: docs)
                                            Divider().opacity(0.2).padding(.leading, 18)
                                        }
                                        .id(doc.id)
                                        .modifier(IOSFrontDocumentPosition(id: doc.id, focused: layoutFocus ?? visibleFocus, geometry: layoutGeometry))
                                        .onScrollVisibilityChange(threshold: 0.15) { visible in
                                            visibility.update(doc.id, style: style, visible: visible) { ids in
                                                guard displayStyle.rawValue == style else { return }
                                                let next = DocumentCardTrip.anchor(ordered: orderedDocIds, visible: ids, selected: selectedIds, recent: lastOpened)
                                                if visibleFocus != next { visibleFocus = next }
                                            }
                                        }
                                        .transition(.identity)
                                    }
                                }
                            case .grid:
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                                    ForEach(sectionDocs) { doc in
                                        gridCard(doc, in: docs, height: 184)
                                        .id(doc.id)
                                        .modifier(IOSFrontDocumentPosition(id: doc.id, focused: layoutFocus ?? visibleFocus, geometry: layoutGeometry))
                                        .onScrollVisibilityChange(threshold: 0.15) { visible in
                                            visibility.update(doc.id, style: style, visible: visible) { ids in
                                                guard displayStyle.rawValue == style else { return }
                                                let next = DocumentCardTrip.anchor(ordered: orderedDocIds, visible: ids, selected: selectedIds, recent: lastOpened)
                                                if visibleFocus != next { visibleFocus = next }
                                            }
                                        }
                                        .transition(.identity)
                                    }
                                }
                                .padding(.horizontal, 18)
                            case .waterfall:
                                LazyVStack(spacing: 16) {
                                    ForEach(sectionDocs) { doc in
                                        gridCard(doc, in: docs, height: 220)
                                        .id(doc.id)
                                        .modifier(IOSFrontDocumentPosition(id: doc.id, focused: layoutFocus ?? visibleFocus, geometry: layoutGeometry))
                                        .onScrollVisibilityChange(threshold: 0.15) { visible in
                                            visibility.update(doc.id, style: style, visible: visible) { ids in
                                                guard displayStyle.rawValue == style else { return }
                                                let next = DocumentCardTrip.anchor(ordered: orderedDocIds, visible: ids, selected: selectedIds, recent: lastOpened)
                                                if visibleFocus != next { visibleFocus = next }
                                            }
                                        }
                                        .transition(.identity)
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        }
                    }
                }
            }
            .animation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: isSelecting)
            .padding(.top, 6)
            .padding(.bottom, 100)
        }
        .coordinateSpace(name: "documentLibraryViewport")
        .onGeometryChange(for: CGSize.self) { $0.size } action: { layoutGeometry.viewport = CGRect(origin: .zero, size: $0) }
        .onChange(of: displayStyle) { _, _ in
            guard let id = layoutFocus else { return }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { reader.scrollTo(id, anchor: UnitPoint(x: 0.5, y: layoutAnchorY)) }
        }
        .onScrollPhaseChange { _, phase in if phase == .interacting { layoutFocus = nil } }
        }
    }

    @ViewBuilder
    private func optionsMenu(docs: [RoweDocument], allIds: Set<String>) -> some View {
        Menu {
            if !isTrashMode {
                Button(roweTitle: Text("New Document"), symbol: "doc.badge.plus") {
                    IOSHaptics.shared.tap()
                    let doc = store.createDocument(folderId: folderId, openImmediately: false)
                    onOpenDoc(doc.id)
                }
                Divider()
            }

            Menu {
                ForEach(AllDocsSortOrder.allCases, id: \.self) { order in
                    Button {
                        store.updateSettings { $0.allDocsSortOrderRaw = order.rawValue }
                    } label: {
                        IOSPackLabel(
                            title: Text(order == .manual ? "Custom (Drag Order)" : order.rawValue), symbol: sortOrder == order ? "checkmark" : ""
                        )
                    }
                }
            } label: {
                IOSPackLabel(title: Text("Sort By · \(sortOrder.rawValue)"), symbol: "arrow.up.arrow.down")
            }

            Menu {
                ForEach(IOSDocsDisplayStyle.allCases, id: \.self) { style in
                    Button {
                        let rawValue: String = switch style {
                        case .waterfall: "gallery"
                        case .list: "list"
                        case .grid: "grid"
                        }
                        layoutFocus = DocumentCardTrip.anchor(ordered: docs.map(\.id), visible: visibility[displayStyle.rawValue], selected: selectedIds, recent: lastOpened)
                        let oldFrame = layoutGeometry.id == layoutFocus ? layoutGeometry.frame : nil
                        layoutAnchorY = DocumentCardTrip.viewportAnchor(item: oldFrame, viewport: layoutGeometry.viewport)
                        withAnimation(reduced ? nil : .spring(duration: 0.32, bounce: 0.09)) {
                            store.updateSettings {
                                $0.crazyAllDocsView = false
                                $0.allDocsViewStyleRaw = rawValue
                            }
                        }
                    } label: {
                        IOSPackLabel(title: Text(style.rawValue), symbol: (!store.settings.crazyAllDocsView && displayStyle == style) ? "checkmark" : style.icon)
                    }
                }
                Divider()
                Toggle(isOn: Binding(
                    get: { store.settings.crazyAllDocsView },
                    set: { val in
                        IOSHaptics.shared.toggle()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.updateSettings { $0.crazyAllDocsView = val }
                        }
                    }
                )) {
                    IOSPackLabel(title: Text("Crazy Stack"), symbol: "sparkles.rectangle.stack")
                }
            } label: {
                IOSPackLabel(title: Text("Display Style · \(store.settings.crazyAllDocsView ? "Crazy Stack" : displayStyle.rawValue)"), symbol: store.settings.crazyAllDocsView ? "sparkles.rectangle.stack" : "square.grid.2x2")
            }

            if let folderId, let folder = store.folders.first(where: { $0.id == folderId }) {
                Divider()
                Button(roweTitle: Text("Rename Folder…"), symbol: "pencil") {
                    renameFolderDraft = folder.name
                    isRenamingFolder = true
                }
                Button(roweTitle: Text("Delete Folder…"), symbol: "trash", role: .destructive) {
                    showDeleteFolderDialog = true
                }
            }

            if isTrashMode && !docs.isEmpty {
                Divider()
                Button(roweTitle: Text("Restore All"), symbol: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    store.restoreDocuments(docIds: allIds)
                }
                Button(roweTitle: Text("Empty Trash…"), symbol: "trash", role: .destructive) {
                    showEmptyTrashDialog = true
                }
            }
        } label: {
            RoweMoreArtwork(store: store, label: "Document list options")
        }
    }

    private func batchSelectionBar(docs: [RoweDocument]) -> some View {
        let hasSelection = !selectedIds.isEmpty
        let allStarred = isAllSelectedStarred()

        return HStack(spacing: 12) {
            Text(hasSelection ? "\(selectedIds.count)" : "0")
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(minWidth: 24, minHeight: 24)
                .padding(.horizontal, 4)
                .background(Circle().fill(hasSelection ? accentColor : Color.secondary.opacity(0.45)))
                .contentTransition(.numericText())

            if isTrashMode {
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.restoreDocuments(docIds: selectedIds)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                } label: {
                    IOSPackLabel(title: Text("Restore"), symbol: "arrow.uturn.backward")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .disabled(!hasSelection)

                Spacer()

                Button(role: .destructive) {
                    showDeleteSelectedForeverDialog = true
                } label: {
                    IOSPackLabel(title: Text("Delete Forever"), symbol: "trash")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(hasSelection ? .red : .secondary)
                }
                .disabled(!hasSelection)
            } else {
                if selectedIds.count == 1, let onlyId = selectedIds.first,
                   let idx = docs.firstIndex(where: { $0.id == onlyId }) {
                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocumentByOffset(docId: onlyId, delta: -1, in: docs)
                        }
                    } label: {
                        RoweIcon(displayStyle == .grid ? "arrow.left" : "arrow.up", size: 15, weight: .semibold)
                            .frame(width: 30, height: 32)
                    }
                    .accessibilityLabel("Move document earlier")
                    .disabled(idx == 0)

                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocumentByOffset(docId: onlyId, delta: 1, in: docs)
                        }
                    } label: {
                        RoweIcon(displayStyle == .grid ? "arrow.right" : "arrow.down", size: 15, weight: .semibold)
                            .frame(width: 30, height: 32)
                    }
                    .accessibilityLabel("Move document later")
                    .disabled(idx >= docs.count - 1)
                }

                Spacer(minLength: 4)

                Menu {
                    Button(roweTitle: Text("All Docs (Unfiled)"), symbol: "tray") {
                        IOSHaptics.shared.tap()
                        store.moveDocuments(docIds: selectedIds, toFolderId: nil)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                    ForEach(store.sortedFolders) { folder in
                        Button(roweTitle: Text(folder.name), symbol: folder.iconName) {
                            IOSHaptics.shared.tap()
                            store.moveDocuments(docIds: selectedIds, toFolderId: folder.id)
                            selectedIds.removeAll()
                            isSelecting = false
                        }
                    }
                } label: {
                    RoweIcon("folder", size: 16, weight: .medium)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("Move selected documents to folder")
                .disabled(!hasSelection)

                Button {
                    IOSHaptics.shared.toggle()
                    store.setDocumentsStarred(docIds: selectedIds, starred: !allStarred)
                } label: {
                    RoweIcon(allStarred ? "star.slash" : "star", size: 16, weight: .medium)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel(allStarred ? "Unstar selected documents" : "Star selected documents")
                .disabled(!hasSelection)

                Button {
                    IOSHaptics.shared.tap()
                    let ordered = docs.filter { selectedIds.contains($0.id) }.map(\.id)
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        _ = store.duplicateDocuments(docIds: ordered)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                } label: {
                    RoweIcon("plus.square.on.square", size: 16, weight: .medium)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("Duplicate selected documents")
                .disabled(!hasSelection)

                Button(role: .destructive) {
                    IOSHaptics.shared.destructive()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.moveDocumentsToTrash(docIds: selectedIds)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                } label: {
                    RoweIcon("trash", size: 16, weight: .medium)
                        .foregroundStyle(hasSelection ? .red : .secondary)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("Move selected documents to trash")
                .disabled(!hasSelection)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .roweIOSGlassCapsule(interactive: false)
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private func isAllSelectedStarred() -> Bool {
        guard !selectedIds.isEmpty else { return false }
        let matching = store.documents.filter { selectedIds.contains($0.id) }
        return !matching.isEmpty && matching.allSatisfy(\.isStarred)
    }

    private func handleTap(_ doc: RoweDocument) {
        IOSHaptics.shared.tap()
        IOSKeyboard.dismiss()
        if isSelecting {
            if selectedIds.contains(doc.id) { selectedIds.remove(doc.id) } else { selectedIds.insert(doc.id) }
        } else if !isTrashMode {
            lastOpened = doc.id
            if let cardLink { cardLink.open(doc.id, scope: cardScope, eligible: !doc.isLocked) { onOpenDoc(doc.id) } }
            else { onOpenDoc(doc.id) }
        } else {
            isSelecting = true
            selectedIds.insert(doc.id)
        }
    }

    private func dragPayload(for docId: String, in docs: [RoweDocument]) -> String {
        let ids: [String]
        if selectedIds.contains(docId) && selectedIds.count > 1 {
            ids = docs.filter { selectedIds.contains($0.id) }.map(\.id)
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
        IOSHaptics.shared.snap()
        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
            store.reorderDocuments(
                movingIds: movingIds,
                targetId: targetDoc.id,
                placeAfter: placeAfter,
                inOrderedList: docs
            )
        }
        return true
    }

    private func layoutThumbnail(_ doc: RoweDocument) -> some View {
        ZStack {
            if let name = doc.style.coverImageName, !doc.isLocked {
                IOSCoverArtwork(artworkName: name)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
                RoweIcon(doc.isLocked ? "lock.fill" : "doc.text", size: 12)
            }
        }
        .frame(width: 23, height: 27)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .modifier(DocumentLayoutFocus(id: doc.id, focused: layoutFocus ?? visibleFocus, namespace: layoutNamespace, reduced: reduced))
        .accessibilityHidden(true)
    }

    private func gridCard(_ doc: RoweDocument, in docs: [RoweDocument], height: CGFloat) -> some View {
        let swatch = doc.style.resolved(forDarkAppearance: colorScheme == .dark)
        let surface = swatch.documentColorHex.map(Color.init(hex:)) ?? (colorScheme == .dark ? Color(hex: "#1E1F24") : .white)
        let ink = swatch.safeTextColorHex.map(Color.init(hex:)) ?? (colorScheme == .dark ? Color(hex: "#F2F3F5") : Color(hex: "#1C1E22"))
        let isPicked = selectedIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let subCount = isTrashMode ? 0 : store.subdocumentCount(for: doc.id)

        return Button { handleTap(doc) } label: {
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .topLeading) {
                    if let cover = doc.style.coverImageName {
                        IOSCoverArtwork(artworkName: cover)
                    } else {
                        surface
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            layoutThumbnail(doc)
                            if doc.isLocked {
                                RoweIcon("lock.fill", size: 12)
                                    .foregroundStyle(.orange)
                            }
                            if doc.isStarred && !isSelecting {
                                RoweIcon("star.fill", size: 11.5)
                                    .foregroundStyle(.yellow)
                            }
                            Text(doc.displayTitle)
                                .font(IOSTheme.specimenFont(doc.style.fontFamily, size: 16, weight: .bold))
                                .foregroundStyle(ink)
                                .lineLimit(2)
                        }
                        if doc.isLocked {
                            Spacer()
                            IOSPackLabel(title: Text("End-to-End Encrypted"), symbol: "lock.shield.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                            Spacer()
                        } else {
                            Text(doc.previewSnippet)
                                .font(.system(size: 12.5))
                                .foregroundStyle(ink.opacity(0.70))
                                .lineLimit(subCount > 0 ? 4 : 5)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if subCount > 0 {
                                HStack {
                                    Spacer(minLength: 0)
                                    HStack(spacing: 3) {
                                        RoweIcon("doc.on.doc", size: 10, weight: .medium)
                                        Text("\(subCount)")
                                            .font(.system(size: 11, weight: .semibold))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(ink.opacity(0.68))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(ink.opacity(0.08)))
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(surface.opacity(doc.style.coverImageName != nil ? 0.88 : 1.0))
                    )
                    .padding(doc.style.coverImageName != nil ? 7 : 0)
                }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            isDropTarget ? Color.accentColor : (isPicked ? Color.accentColor : Color.primary.opacity(0.12)),
                            lineWidth: isDropTarget ? 2.8 : (isPicked ? 2.5 : 0.75)
                        )
                )
                .scaleEffect(isDropTarget ? 1.02 : 1.0)

                if isSelecting {
                    RoweIcon(isPicked ? "checkmark.circle.fill" : "circle", size: 22)
                        .foregroundStyle(isPicked ? Color.accentColor : ink.opacity(0.55))
                        .background(Circle().fill(surface.opacity(0.85)))
                        .padding(12)
                }
            }
        }
        .buttonStyle(RowePressScaleStyle())
        .modifier(IOSDocumentCardSource(id: doc.id, scope: cardScope))
        .modifier(ConditionalDraggableModifier(enabled: !isTrashMode && (sortOrder == .manual || isSelecting), payload: dragPayload(for: doc.id, in: docs)))
        .dropDestination(for: String.self) { items, _ in
            handleDocDrop(items: items, onto: doc, in: docs)
        } isTargeted: { targeted in
            dropTargetDocId = targeted ? doc.id : (dropTargetDocId == doc.id ? nil : dropTargetDocId)
        }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }

    @ViewBuilder
    private func documentContextMenu(_ doc: RoweDocument, in docs: [RoweDocument]) -> some View {
        if store.offlineLockStatus(for: doc.id) != nil {
            Button(roweTitle: Text("Open"), symbol: "doc") { onOpenDoc(doc.id) }
            Button(roweTitle: Text(store.unlockedDocumentIds.contains(doc.id) ? "Re-lock" : "Unlock"), symbol: "lock") { store.requestToggleLock(for: doc.id) }
            RoweOfflineLockMenuItem(store: store, id: doc.id)
        } else if isTrashMode {
            Section {
                Button(roweTitle: Text("Restore"), symbol: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.restoreDocument(docId: doc.id)
                    }
                }
                Button(roweTitle: Text("Select Multiple"), symbol: "checkmark.circle") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        isSelecting = true
                        selectedIds.insert(doc.id)
                    }
                }
            }
            Section {
                Button(roweTitle: Text("Delete Permanently…"), symbol: "trash", role: .destructive) {
                    docPendingPermanentDelete = doc
                }
            }
        } else {
            Section {
                Button(roweTitle: Text("Open"), symbol: "arrow.right.circle.fill") {
                    IOSHaptics.shared.tap()
                    onOpenDoc(doc.id)
                }
                Button(roweTitle: Text("Rename…"), symbol: "pencil") {
                    renameDraft = doc.title
                    renamingDocId = doc.id
                }
                Button(roweTitle: Text(doc.isStarred ? "Unstar" : "Star"), symbol: doc.isStarred ? "star.slash" : "star") {
                    IOSHaptics.shared.toggle()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.toggleStarDocument(docId: doc.id)
                    }
                }
                RoweOfflineLockMenuItem(store: store, id: doc.id)
                Button(roweTitle: Text(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN"), symbol: doc.isLocked ? "lock.open" : "lock") {
                    IOSHaptics.shared.tap()
                    store.requestToggleLock(for: doc.id)
                }
            }
            Section {
                Menu(roweTitle: Text("Move to Folder"), symbol: "folder") {
                    Button(roweTitle: Text("All Docs (None)"), symbol: doc.folderId == nil ? "checkmark" : "tray") {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocument(docId: doc.id, toFolderId: nil)
                        }
                    }
                    ForEach(store.sortedFolders) { folder in
                        Button(roweTitle: Text(folder.name), symbol: doc.folderId == folder.id ? "checkmark" : folder.iconName) {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocument(docId: doc.id, toFolderId: folder.id)
                            }
                        }
                    }
                }

                if let idx = docs.firstIndex(where: { $0.id == doc.id }), docs.count > 1 {
                    Menu(roweTitle: Text("Arrange Order"), symbol: "arrow.up.arrow.down") {
                        Button(roweTitle: Text("Move Earlier"), symbol: "arrow.up") {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocumentByOffset(docId: doc.id, delta: -1, in: docs)
                            }
                        }
                        .disabled(idx == 0)

                        Button(roweTitle: Text("Move Later"), symbol: "arrow.down") {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocumentByOffset(docId: doc.id, delta: 1, in: docs)
                            }
                        }
                        .disabled(idx >= docs.count - 1)
                    }
                }

                Button(roweTitle: Text("Duplicate"), symbol: "plus.square.on.square") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.duplicateDocument(docId: doc.id)
                    }
                }
                Button(roweTitle: Text("Select Multiple"), symbol: "checkmark.circle") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        isSelecting = true
                        selectedIds.insert(doc.id)
                    }
                }
                Button(roweTitle: Text("Copy Title"), symbol: "doc.on.doc") {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = doc.displayTitle
                }
            }
            Section {
                Button(roweTitle: Text("Move to Trash"), symbol: "trash", role: .destructive) {
                    IOSHaptics.shared.destructive()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.moveDocumentToTrash(docId: doc.id)
                    }
                }
            }
        }
    }

    private func listRow(_ doc: RoweDocument, in docs: [RoweDocument]) -> some View {
        let isPicked = selectedIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id
        let subCount = isTrashMode ? 0 : store.subdocumentCount(for: doc.id)

        return Button { handleTap(doc) } label: {
            HStack(spacing: 12) {
                if isSelecting {
                    RoweIcon(isPicked ? "checkmark.circle.fill" : "circle", size: 20)
                        .foregroundStyle(isPicked ? Color.accentColor : .secondary)
                }
                layoutThumbnail(doc)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if doc.isLocked {
                            RoweIcon("lock.fill", size: 11).foregroundStyle(.orange)
                        }
                        if doc.isStarred {
                            RoweIcon("star.fill", size: 11).foregroundStyle(.yellow)
                        }
                        Text(doc.displayTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Text(doc.previewSnippet)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if subCount > 0 {
                    HStack(spacing: 3) {
                        RoweIcon("doc.on.doc", size: 10, weight: .medium)
                        Text("\(subCount)")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                Text(doc.updatedAt.craftRelativeString)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(isPicked ? Color.accentColor.opacity(0.12) : (isDropTarget ? Color.accentColor.opacity(0.16) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(IOSDocumentCardSource(id: doc.id, scope: cardScope))
        .modifier(ConditionalDraggableModifier(enabled: !isTrashMode && (sortOrder == .manual || isSelecting), payload: dragPayload(for: doc.id, in: docs)))
        .dropDestination(for: String.self) { items, _ in
            handleDocDrop(items: items, onto: doc, in: docs)
        } isTargeted: { targeted in
            dropTargetDocId = targeted ? doc.id : (dropTargetDocId == doc.id ? nil : dropTargetDocId)
        }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }
}

@MainActor private final class IOSDocumentLayoutGeometry {
    var viewport: CGRect?
    var id: String?
    var frame: CGRect?
}

private struct IOSFrontDocumentPosition: ViewModifier {
    let id: String
    let focused: String?
    let geometry: IOSDocumentLayoutGeometry
    func body(content: Content) -> some View {
        // Recording only one tile does not publish a scroll offset to the hierarchy.
        let track = id == focused
        content.onGeometryChange(for: CGRect?.self) { proxy in
            track ? proxy.frame(in: .named("documentLibraryViewport")) : nil
        } action: { rect in
            if let rect { geometry.id = id; geometry.frame = rect }
        }
    }
}
