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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let filterTitle: String
    let folderId: String?
    let isTrashMode: Bool
    let zoomNamespace: Namespace.ID
    let initialSearchText: String
    var onOpenDoc: (String) -> Void

    @State private var searchText: String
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
    @State private var showOptionsGlassMenu: Bool = false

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
        var list = store.visibleDocuments.filter { $0.isTrashed == isTrashMode && (isTrashMode || !$0.isClassDocument) }
        if let folderId {
            list = list.filter { $0.folderId == folderId }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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

        let base = docsScrollContent(docs: docs, isSearching: isSearching)
            .scrollDismissesKeyboard(.interactively)
            .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
            .navigationTitle(resolvedTitle)
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search")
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

                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(store.settings.reduceAnimations ? .easeInOut(duration: 0.18) : .interactiveSpring(response: 0.48, dampingFraction: 0.80)) {
                            showOptionsGlassMenu.toggle()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if showOptionsGlassMenu {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(store.settings.reduceAnimations ? .easeInOut(duration: 0.16) : .interactiveSpring(response: 0.42, dampingFraction: 0.82)) {
                                showOptionsGlassMenu = false
                            }
                        }
                }
                allDocsExpandableGlassMenu(docs: docs)
                    .padding(.top, 8)
                    .padding(.trailing, 14)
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                                    }
                                }
                            case .grid:
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                                    ForEach(sectionDocs) { doc in
                                        gridCard(doc, in: docs, height: 184)
                                    }
                                }
                                .padding(.horizontal, 18)
                            case .waterfall:
                                LazyVStack(spacing: 16) {
                                    ForEach(sectionDocs) { doc in
                                        gridCard(doc, in: docs, height: 220)
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        }
                    }
                }
            }
            .animation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: displayStyle)
            .animation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: isSelecting)
            .padding(.top, 6)
            .padding(.bottom, 100)
        }
    }

    @ViewBuilder
    private func allDocsExpandableGlassMenu(docs: [RoweDocument]) -> some View {
        IOSExpandableGlassMenu(
            alignment: .topTrailing,
            progress: showOptionsGlassMenu ? 1 : 0,
            labelSize: CGSize(width: 36, height: 36),
            cornerRadius: 22
        ) {
            VStack(alignment: .leading, spacing: 6) {
                if !isTrashMode {
                    Button {
                        IOSHaptics.shared.tap()
                        showOptionsGlassMenu = false
                        let doc = store.createDocument(folderId: folderId, openImmediately: false)
                        onOpenDoc(doc.id)
                    } label: {
                        Label("New Document", systemImage: "doc.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    Divider().opacity(0.2)
                }

                Text("Display Style")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                HStack(spacing: 6) {
                    ForEach(IOSDocsDisplayStyle.allCases, id: \.self) { style in
                        let active = displayStyle == style
                        Button {
                            IOSHaptics.shared.tap()
                            let rawValue: String = switch style {
                            case .waterfall: "gallery"
                            case .list: "list"
                            case .grid: "grid"
                            }
                            store.updateSettings { $0.allDocsViewStyleRaw = rawValue }
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                showOptionsGlassMenu = false
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: style.icon)
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text(style.rawValue)
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(active ? Color.accentColor : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)

                Divider().opacity(0.2).padding(.vertical, 2)

                Text("Sort By")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                ForEach(AllDocsSortOrder.allCases, id: \.self) { order in
                    Button {
                        IOSHaptics.shared.tap()
                        store.updateSettings { $0.allDocsSortOrderRaw = order.rawValue }
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            showOptionsGlassMenu = false
                        }
                    } label: {
                        HStack {
                            Text(order == .manual ? "Custom (Drag Order)" : order.rawValue)
                                .font(.system(size: 13.5, weight: .medium))
                            Spacer()
                            if sortOrder == order {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if let folderId, let folder = store.folders.first(where: { $0.id == folderId }) {
                    Divider().opacity(0.2)
                    Button {
                        showOptionsGlassMenu = false
                        renameFolderDraft = folder.name
                        isRenamingFolder = true
                    } label: {
                        Label("Rename Folder…", systemImage: "pencil")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) {
                        showOptionsGlassMenu = false
                        showDeleteFolderDialog = true
                    } label: {
                        Label("Delete Folder…", systemImage: "trash")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .frame(width: 244)
        } label: {
            Color.clear.frame(width: 36, height: 36)
        }
        .opacity(showOptionsGlassMenu ? 1 : 0)
        .allowsHitTesting(showOptionsGlassMenu)
    }

    @ViewBuilder
    private func optionsMenu(docs: [RoweDocument], allIds: Set<String>) -> some View {
        Menu {
            if !isTrashMode {
                Button("New Document", systemImage: "doc.badge.plus") {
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
                        Label(
                            order == .manual ? "Custom (Drag Order)" : order.rawValue,
                            systemImage: sortOrder == order ? "checkmark" : ""
                        )
                    }
                }
            } label: {
                Label("Sort By · \(sortOrder.rawValue)", systemImage: "arrow.up.arrow.down")
            }

            Menu {
                ForEach(IOSDocsDisplayStyle.allCases, id: \.self) { style in
                    Button {
                        let rawValue: String = switch style {
                        case .waterfall: "gallery"
                        case .list: "list"
                        case .grid: "grid"
                        }
                        store.updateSettings { $0.allDocsViewStyleRaw = rawValue }
                    } label: {
                        Label(style.rawValue, systemImage: displayStyle == style ? "checkmark" : style.icon)
                    }
                }
            } label: {
                Label("Display Style · \(displayStyle.rawValue)", systemImage: "square.grid.2x2")
            }

            if let folderId, let folder = store.folders.first(where: { $0.id == folderId }) {
                Divider()
                Button("Rename Folder…", systemImage: "pencil") {
                    renameFolderDraft = folder.name
                    isRenamingFolder = true
                }
                Button("Delete Folder…", systemImage: "trash", role: .destructive) {
                    showDeleteFolderDialog = true
                }
            }

            if isTrashMode && !docs.isEmpty {
                Divider()
                Button("Restore All", systemImage: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    store.restoreDocuments(docIds: allIds)
                }
                Button("Empty Trash…", systemImage: "trash", role: .destructive) {
                    showEmptyTrashDialog = true
                }
            }
        } label: {
            Image(systemName: "ellipsis")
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
                    Label("Restore", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .disabled(!hasSelection)

                Spacer()

                Button(role: .destructive) {
                    showDeleteSelectedForeverDialog = true
                } label: {
                    Label("Delete Forever", systemImage: "trash")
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
                        Image(systemName: displayStyle == .grid ? "arrow.left" : "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 30, height: 32)
                    }
                    .disabled(idx == 0)

                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocumentByOffset(docId: onlyId, delta: 1, in: docs)
                        }
                    } label: {
                        Image(systemName: displayStyle == .grid ? "arrow.right" : "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 30, height: 32)
                    }
                    .disabled(idx >= docs.count - 1)
                }

                Spacer(minLength: 4)

                Menu {
                    Button("All Docs (Unfiled)", systemImage: "tray") {
                        IOSHaptics.shared.tap()
                        store.moveDocuments(docIds: selectedIds, toFolderId: nil)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                    ForEach(store.sortedFolders) { folder in
                        Button(folder.name, systemImage: folder.iconName) {
                            IOSHaptics.shared.tap()
                            store.moveDocuments(docIds: selectedIds, toFolderId: folder.id)
                            selectedIds.removeAll()
                            isSelecting = false
                        }
                    }
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 34, height: 34)
                }
                .disabled(!hasSelection)

                Button {
                    IOSHaptics.shared.toggle()
                    store.setDocumentsStarred(docIds: selectedIds, starred: !allStarred)
                } label: {
                    Image(systemName: allStarred ? "star.slash" : "star")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 34, height: 34)
                }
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
                    Image(systemName: "plus.square.on.square")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 34, height: 34)
                }
                .disabled(!hasSelection)

                Button(role: .destructive) {
                    IOSHaptics.shared.destructive()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.moveDocumentsToTrash(docIds: selectedIds)
                        selectedIds.removeAll()
                        isSelecting = false
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(hasSelection ? .red : .secondary)
                        .frame(width: 34, height: 34)
                }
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
            onOpenDoc(doc.id)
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

    private func gridCard(_ doc: RoweDocument, in docs: [RoweDocument], height: CGFloat) -> some View {
        let surface = doc.style.documentColorHex.map(Color.init(hex:)) ?? (colorScheme == .dark ? Color(hex: "#1E1F24") : .white)
        let ink = doc.style.textColorHex.map(Color.init(hex:)) ?? (colorScheme == .dark ? Color(hex: "#F2F3F5") : Color(hex: "#1C1E22"))
        let isPicked = selectedIds.contains(doc.id)
        let isDropTarget = dropTargetDocId == doc.id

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
                            if doc.isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                            }
                            if doc.isStarred && !isSelecting {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.yellow)
                            }
                            Text(doc.displayTitle)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(ink)
                                .lineLimit(2)
                        }
                        if doc.isLocked {
                            Spacer()
                            Label("End-to-End Encrypted", systemImage: "lock.shield.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                            Spacer()
                        } else {
                            Text(doc.previewSnippet)
                                .font(.system(size: 12.5))
                                .foregroundStyle(ink.opacity(0.70))
                                .lineLimit(5)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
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
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isPicked ? Color.accentColor : ink.opacity(0.55))
                        .background(Circle().fill(surface.opacity(0.85)))
                        .padding(12)
                }
            }
        }
        .buttonStyle(RowePressScaleStyle())
        .matchedTransitionSource(id: "doc-\(doc.id)", in: zoomNamespace)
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
        if isTrashMode {
            Section {
                Button("Restore", systemImage: "arrow.uturn.backward") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.restoreDocument(docId: doc.id)
                    }
                }
                Button("Select Multiple", systemImage: "checkmark.circle") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        isSelecting = true
                        selectedIds.insert(doc.id)
                    }
                }
            }
            Section {
                Button("Delete Permanently…", systemImage: "trash", role: .destructive) {
                    docPendingPermanentDelete = doc
                }
            }
        } else {
            Section {
                Button("Open", systemImage: "arrow.right.circle.fill") {
                    IOSHaptics.shared.tap()
                    onOpenDoc(doc.id)
                }
                Button("Rename…", systemImage: "pencil") {
                    renameDraft = doc.title
                    renamingDocId = doc.id
                }
                Button(doc.isStarred ? "Unstar" : "Star", systemImage: doc.isStarred ? "star.slash" : "star") {
                    IOSHaptics.shared.toggle()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.toggleStarDocument(docId: doc.id)
                    }
                }
                Button(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN", systemImage: doc.isLocked ? "lock.open" : "lock") {
                    IOSHaptics.shared.tap()
                    store.requestToggleLock(for: doc.id)
                }
            }
            Section {
                Menu("Move to Folder", systemImage: "folder") {
                    Button("All Docs (None)", systemImage: doc.folderId == nil ? "checkmark" : "tray") {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocument(docId: doc.id, toFolderId: nil)
                        }
                    }
                    ForEach(store.sortedFolders) { folder in
                        Button(folder.name, systemImage: doc.folderId == folder.id ? "checkmark" : folder.iconName) {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocument(docId: doc.id, toFolderId: folder.id)
                            }
                        }
                    }
                }

                if let idx = docs.firstIndex(where: { $0.id == doc.id }), docs.count > 1 {
                    Menu("Arrange Order", systemImage: "arrow.up.arrow.down") {
                        Button("Move Earlier", systemImage: "arrow.up") {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocumentByOffset(docId: doc.id, delta: -1, in: docs)
                            }
                        }
                        .disabled(idx == 0)

                        Button("Move Later", systemImage: "arrow.down") {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.moveDocumentByOffset(docId: doc.id, delta: 1, in: docs)
                            }
                        }
                        .disabled(idx >= docs.count - 1)
                    }
                }

                Button("Duplicate", systemImage: "plus.square.on.square") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        store.duplicateDocument(docId: doc.id)
                    }
                }
                Button("Select Multiple", systemImage: "checkmark.circle") {
                    IOSHaptics.shared.tap()
                    withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        isSelecting = true
                        selectedIds.insert(doc.id)
                    }
                }
                Button("Copy Title", systemImage: "doc.on.doc") {
                    IOSHaptics.shared.tap()
                    UIPasteboard.general.string = doc.displayTitle
                }
            }
            Section {
                Button("Move to Trash", systemImage: "trash", role: .destructive) {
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

        return Button { handleTap(doc) } label: {
            HStack(spacing: 12) {
                if isSelecting {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(isPicked ? Color.accentColor : .secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if doc.isLocked {
                            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        if doc.isStarred {
                            Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(.yellow)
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
        .matchedTransitionSource(id: "doc-\(doc.id)", in: zoomNamespace)
        .modifier(ConditionalDraggableModifier(enabled: !isTrashMode && (sortOrder == .manual || isSelecting), payload: dragPayload(for: doc.id, in: docs)))
        .dropDestination(for: String.self) { items, _ in
            handleDocDrop(items: items, onto: doc, in: docs)
        } isTargeted: { targeted in
            dropTargetDocId = targeted ? doc.id : (dropTargetDocId == doc.id ? nil : dropTargetDocId)
        }
        .contextMenu { documentContextMenu(doc, in: docs) }
    }
}
