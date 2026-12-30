import SwiftUI
import UIKit
import RoweCore

private enum CrazyHomeZoomLevel: Equatable {
    case docs
    case overview
}

private enum CrazyHomeScope: Equatable {
    case allDocs
    case folder(String)
    case trash

    var sectionId: String {
        switch self {
        case .allDocs: return CrazyHomeSectionItem.allDocs.id
        case .folder(let id): return "section-folder-\(id)"
        case .trash: return CrazyHomeSectionItem.trash.id
        }
    }
}

struct IOSHomeView: View {
    @Environment(\.documentCardLink) private var cardLink
    @State private var cardScope = UUID()
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var onOpenDoc: (String) -> Void
    var onOpenAllDocs: (String?, String, Bool) -> Void
    var onOpenSettings: @MainActor () -> Void
    var onOpenAchievements: () -> Void
    var onOpenConnections: () -> Void
    var onOpenShared: () -> Void

    @State private var searchText: String = ""
    @State private var debouncedSearchText: String = ""
    @State private var showStarredOnly: Bool = false
    @State private var isCreatingFolder: Bool = false
    @State private var newFolderName: String = ""
    @State private var renamingFolderId: String? = nil
    @State private var renameFolderDraft: String = ""
    @State private var folderPendingDelete: Folder? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDocDraft: String = ""
    @State private var dropTargetFolderId: String? = nil
    @State private var docPendingPermanentDelete: RoweDocument? = nil
    @State private var crazyZoomLevel: CrazyHomeZoomLevel = .docs
    @State private var crazyScope: CrazyHomeScope = .allDocs
    @State private var pinchToOverviewProgress: CGFloat = 0
    @State private var pinchFromOverviewProgress: CGFloat = 0

    private var accentColor: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        let visible = store.documentCards
        let trashedIds = Set(visible.lazy.filter(\.isTrashed).map(\.id))
        let summary: (unfiltered: [RoweDocument], trashed: [RoweDocument], folderDocCounts: [String: Int]) = {
            var unfiltered: [RoweDocument] = []
            var trashed: [RoweDocument] = []
            var folderDocCounts: [String: Int] = [:]
            unfiltered.reserveCapacity(visible.count)
            for doc in visible {
                if doc.isTrashed {
                    let isOrphanedSubdoc = doc.parentDocumentId.map { !trashedIds.contains($0) } ?? false
                    if !doc.isSubdocument || isOrphanedSubdoc {
                        trashed.append(doc)
                    }
                } else if !doc.isClassDocument && !doc.isSubdocument {
                    unfiltered.append(doc)
                    if let fid = doc.folderId {
                        folderDocCounts[fid, default: 0] += 1
                    }
                }
            }
            unfiltered.sort { $0.updatedAt > $1.updatedAt }
            trashed.sort { $0.updatedAt > $1.updatedAt }
            return (unfiltered, trashed, folderDocCounts)
        }()
        let unfiltered = summary.unfiltered
        let trashedDocs = summary.trashed
        let trashedCount = trashedDocs.count
        let folderDocCounts = summary.folderDocCounts

        let trimmedQuery = debouncedSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSearching = !trimmedQuery.isEmpty
        let q = trimmedQuery.lowercased()
        let allActive: [RoweDocument] = isSearching
            ? unfiltered.filter {
                $0.displayTitle.lowercased().contains(q) || $0.previewSnippet.lowercased().contains(q)
            }
            : unfiltered
        let carousel = showStarredOnly ? allActive.filter(\.isStarred) : allActive
        let orderedFolders = store.sortedFolders
        let isCrazyHome = store.settings.crazyAllDocsView
        let crazyNavTitle: String = {
            if !isCrazyHome { return "Home" }
            if crazyZoomLevel == .overview { return "" }
            switch crazyScope {
            case .allDocs: return showStarredOnly ? "Starred" : ""
            case .folder(let fid): return orderedFolders.first(where: { $0.id == fid })?.name ?? "Folder"
            case .trash: return "Recently Deleted"
            }
        }()

        Group {
            if isCrazyHome {
                crazyHomeBody(
                    allDocs: unfiltered,
                    trashedDocs: trashedDocs,
                    orderedFolders: orderedFolders,
                    isSearching: isSearching
                )
            } else {
                classicHomeBody(
                    unfiltered: unfiltered,
                    allActive: allActive,
                    carousel: carousel,
                    orderedFolders: orderedFolders,
                    folderDocCounts: folderDocCounts,
                    trashedCount: trashedCount,
                    isSearching: isSearching
                )
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search in \(store.space.name)")
            }
        }
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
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
        .navigationTitle(crazyNavTitle)
        .navigationBarTitleDisplayMode(isCrazyHome ? .inline : .large)
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            if isCrazyHome {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        IOSHaptics.shared.tap()
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.84)) {
                            pinchToOverviewProgress = 0
                            pinchFromOverviewProgress = 0
                            crazyZoomLevel = (crazyZoomLevel == .docs) ? .overview : .docs
                        }
                    } label: {
                        RoweIcon(crazyZoomLevel == .overview ? "doc.text.fill" : "square.stack.3d.up", size: 15)
                    }
                    .accessibilityLabel(crazyZoomLevel == .overview ? "Show Documents" : "Show Home Sections")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(roweTitle: Text("Achievements"), symbol: "rosette") {
                        onOpenAchievements()
                    }
                    Divider()
                    Button(roweTitle: Text("New Document"), symbol: "doc.badge.plus") {
                        let folderId: String? = {
                            if case .folder(let fid) = crazyScope, isCrazyHome { return fid }
                            return nil
                        }()
                        let d = store.createDocument(folderId: folderId, openImmediately: false)
                        onOpenDoc(d.id)
                    }
                    Button(roweTitle: Text("New Folder…"), symbol: "folder.badge.plus") {
                        newFolderName = ""
                        isCreatingFolder = true
                    }
                    if isCrazyHome {
                        Button(roweTitle: Text("Search"), symbol: "magnifyingglass") {
                            IOSHaptics.shared.tap()
                            IOSExpandableSearchCoordinator.shared.expand(store: store, reduceMotion: store.settings.reduceAnimations)
                        }
                        if crazyScope == .allDocs && allActive.contains(where: \.isStarred) {
                            Toggle(isOn: $showStarredOnly) {
                                IOSPackLabel(title: Text("Starred Only"), symbol: showStarredOnly ? "star.fill" : "star")
                            }
                        }
                        Divider()
                        Button(roweTitle: Text(crazyZoomLevel == .overview ? "Back to Documents" : "Home Sections"), symbol: "square.stack.3d.up") {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.40, dampingFraction: 0.84)) {
                                pinchToOverviewProgress = 0
                                pinchFromOverviewProgress = 0
                                crazyZoomLevel = (crazyZoomLevel == .docs) ? .overview : .docs
                            }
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
                        IOSPackLabel(title: Text("Crazy Home View"), symbol: "sparkles.rectangle.stack")
                    }
                    if store.hasVaultPin && !store.unlockedDocumentIds.isEmpty {
                        Button(roweTitle: Text("Lock All Open Notes"), symbol: "lock.fill") {
                            store.relockAllDocuments()
                        }
                    }
                    Divider()
                    Button(roweTitle: Text(store.isSignedIn ? "Sync Now" : "Sign In to Sync"), symbol: "arrow.triangle.2.circlepath") {
                        if store.isSignedIn {
                            store.triggerManualSync()
                        } else {
                            store.isLoginSheetPresented = true
                        }
                    }
                } label: {
                    RoweMoreArtwork(store: store, label: "Home options")
                }
            }
        }
        .onChange(of: allActive.contains(where: \.isStarred)) { _, hasStarred in
            if !hasStarred && showStarredOnly {
                showStarredOnly = false
            }
        }
        .alert("New Folder", isPresented: $isCreatingFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                _ = store.createFolder(name: newFolderName)
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
        .alert("Rename Folder", isPresented: Binding(
            get: { renamingFolderId != nil },
            set: { if !$0 { renamingFolderId = nil } }
        )) {
            TextField("Folder name", text: $renameFolderDraft)
            Button("Save") {
                if let id = renamingFolderId {
                    store.renameFolder(id: id, name: renameFolderDraft)
                }
                renamingFolderId = nil
            }
            Button("Cancel", role: .cancel) { renamingFolderId = nil }
        }
        .alert("Rename Document", isPresented: Binding(
            get: { renamingDocId != nil },
            set: { if !$0 { renamingDocId = nil } }
        )) {
            TextField("Document title", text: $renameDocDraft)
            Button("Save") {
                if let id = renamingDocId {
                    store.updateDocumentTitle(docId: id, title: renameDocDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                renamingDocId = nil
            }
            Button("Cancel", role: .cancel) { renamingDocId = nil }
        }
        .confirmationDialog(
            "Delete folder \"\(folderPendingDelete?.name ?? "")\"? Documents inside will stay in All Docs.",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Folder", role: .destructive) {
                if let folder = folderPendingDelete {
                    IOSHaptics.shared.destructive()
                    if case .folder(let fid) = crazyScope, fid == folder.id {
                        crazyScope = .allDocs
                    }
                    store.deleteFolder(id: folder.id)
                }
                folderPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { folderPendingDelete = nil }
        }
        .confirmationDialog(
            "Permanently delete \"\(docPendingPermanentDelete?.displayTitle ?? "")\"? This cannot be undone.",
            isPresented: Binding(
                get: { docPendingPermanentDelete != nil },
                set: { if !$0 { docPendingPermanentDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Forever", role: .destructive) {
                if let doc = docPendingPermanentDelete {
                    IOSHaptics.shared.destructive()
                    store.permanentlyDeleteDocument(docId: doc.id)
                }
                docPendingPermanentDelete = nil
            }
            Button("Cancel", role: .cancel) { docPendingPermanentDelete = nil }
        }
    }

    private func scopedCrazyDocs(allDocs: [RoweDocument], trashedDocs: [RoweDocument]) -> [RoweDocument] {
        switch crazyScope {
        case .allDocs:
            return showStarredOnly ? allDocs.filter(\.isStarred) : allDocs
        case .folder(let folderId):
            return allDocs.filter { $0.folderId == folderId }
        case .trash:
            return trashedDocs
        }
    }

    @ViewBuilder
    private func crazyHomeBody(
        allDocs: [RoweDocument],
        trashedDocs: [RoweDocument],
        orderedFolders: [Folder],
        isSearching: Bool
    ) -> some View {
        let docs = scopedCrazyDocs(allDocs: allDocs, trashedDocs: trashedDocs)
        let overviewAmount: CGFloat = (crazyZoomLevel == .overview)
            ? max(0, 1.0 - pinchFromOverviewProgress)
            : pinchToOverviewProgress

        ZStack {
            Color.black
                .opacity(Double(min(1.0, overviewAmount * 1.15)))
                .ignoresSafeArea()

            // Level 0: Home Sections Spatial Accordion Stack (All Docs, each Folder, Connections, Shared, Deleted)
            if overviewAmount > 0.01 {
                IOSCrazyHomeSectionsStackView(
                    store: store,
                    allDocs: allDocs,
                    trashedDocs: trashedDocs,
                    folders: orderedFolders,
                    initialFocusedSectionId: crazyScope.sectionId,
                    onPinchOutProgress: { item, progress in
                        guard item.isInPlaceDocScope else { return }
                        if progress > 0 && crazyScope.sectionId != item.id {
                            applyScope(for: item)
                        }
                        pinchFromOverviewProgress = progress
                    },
                    onSelectSection: { item in
                        handleSelectCrazySection(item)
                    },
                    onNewDocInFolder: { folder in
                        let d = store.createDocument(folderId: folder.id, openImmediately: false)
                        onOpenDoc(d.id)
                    },
                    onRenameFolder: { folder in
                        renameFolderDraft = folder.name
                        renamingFolderId = folder.id
                    },
                    onDeleteFolder: { folder in
                        folderPendingDelete = folder
                    }
                )
                .scaleEffect(1.0 + (1.0 - overviewAmount) * 0.14)
                .opacity(Double(min(1.0, overviewAmount * 1.35)))
                .allowsHitTesting(crazyZoomLevel == .overview && pinchFromOverviewProgress < 0.08)
            }

            // Level 1: Scoped Document Stack (default All Docs, or selected Folder / Recently Deleted)
            if overviewAmount < 0.99 {
                crazyDocsLayer(docs: docs, isSearching: isSearching)
                    .clipShape(
                        CrazyAccordionClipShape(
                            horizontalInset: overviewAmount * CrazyAccordionPinchPhysics.maxNarrowInset,
                            cornerRadius: overviewAmount * 36.0
                        )
                    )
                    .scaleEffect(
                        x: 1.0 - overviewAmount * 0.08,
                        y: max(0.62, 1.0 - overviewAmount * 0.34),
                        anchor: .center
                    )
                    .opacity(Double(max(0.0, 1.0 - overviewAmount * 1.18)))
                    .allowsHitTesting(crazyZoomLevel == .docs && pinchToOverviewProgress < 0.08)
            }
        }
        .animation(CrazyAccordionPinchPhysics.bloomSpring, value: crazyZoomLevel)
    }

    @ViewBuilder
    private func crazyDocsLayer(docs: [RoweDocument], isSearching: Bool) -> some View {
        if docs.isEmpty {
            ScrollView {
                if isSearching {
                    RoweIsometricEmptyStateView(
                        kind: .searchEmpty,
                        title: "No matches found.",
                        subtitleHeadline: "Try a different keyword.",
                        message: "Nothing in \(store.space.name) matched \"\(searchText)\".",
                        actionTitle: "Clear Search",
                        isPaused: store.settings.reduceAnimations
                    ) {
                        searchText = ""
                    }
                    .padding(.top, 64)
                } else if crazyScope == .trash {
                    RoweIsometricEmptyStateView(
                        kind: .trashEmpty,
                        title: "Trash is empty",
                        message: "Deleted documents will appear here for 30 days.",
                        actionTitle: "Home Sections",
                        isPaused: store.settings.reduceAnimations
                    ) {
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.84)) {
                            crazyZoomLevel = .overview
                        }
                    }
                    .padding(.top, 64)
                } else if showStarredOnly && crazyScope == .allDocs {
                    RoweIsometricEmptyStateView(
                        kind: .documents,
                        title: "No starred documents",
                        message: "Star your favorite documents to focus them here.",
                        actionTitle: "Show All Docs",
                        isPaused: store.settings.reduceAnimations
                    ) {
                        showStarredOnly = false
                    }
                    .padding(.top, 64)
                } else {
                    let inFolder: String? = {
                        if case .folder(let fid) = crazyScope { return fid }
                        return nil
                    }()
                    RoweIsometricEmptyStateView(
                        kind: .documents,
                        title: inFolder == nil ? "No documents yet" : "Folder is empty",
                        message: inFolder == nil
                            ? "Create your first document to start your spatial stack."
                            : "Create a document in this folder or pinch in to view all sections.",
                        actionTitle: "New Document",
                        isPaused: store.settings.reduceAnimations
                    ) {
                        let d = store.createDocument(folderId: inFolder, openImmediately: false)
                        onOpenDoc(d.id)
                    }
                    .padding(.top, 64)
                }
            }
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.012)
                    .onChanged { value in
                        guard value.magnification < 0.992 else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            pinchToOverviewProgress = CrazyAccordionPinchPhysics.pinchInProgress(for: value.magnification)
                        }
                    }
                    .onEnded { value in
                        let commit = value.magnification <= 0.80 || pinchToOverviewProgress >= 0.42
                        if commit {
                            CrazyStackTransitionCoordinator.shared.requestBloomOnAppear()
                        }
                        withAnimation(CrazyAccordionPinchPhysics.bloomSpring) {
                            pinchToOverviewProgress = 0
                            if commit { crazyZoomLevel = .overview }
                        }
                    }
            )
        } else {
            IOSCrazyAllDocsStackView(
                store: store,
                docs: docs,
                isTrashMode: crazyScope == .trash,
                isSelecting: false,
                selectedIds: .constant([]),
                onOpenDoc: onOpenDoc,
                onRenameDoc: { doc in
                    renameDocDraft = doc.title
                    renamingDocId = doc.id
                },
                onRequestPermanentDelete: { doc in
                    docPendingPermanentDelete = doc
                },
                onPinchInProgress: { progress in
                    pinchToOverviewProgress = progress
                },
                onPinchInEnded: { shouldZoomOut in
                    if shouldZoomOut {
                        CrazyStackTransitionCoordinator.shared.requestBloomOnAppear()
                    }
                    withAnimation(CrazyAccordionPinchPhysics.bloomSpring) {
                        pinchToOverviewProgress = 0
                        if shouldZoomOut {
                            crazyZoomLevel = .overview
                        }
                    }
                }
            )
        }
    }

    private func applyScope(for item: CrazyHomeSectionItem) {
        switch item {
        case .allDocs:
            crazyScope = .allDocs
            showStarredOnly = false
        case .folder(let folder):
            crazyScope = .folder(folder.id)
        case .trash:
            crazyScope = .trash
        case .connections, .shared:
            break
        }
    }

    private func handleSelectCrazySection(_ item: CrazyHomeSectionItem) {
        switch item {
        case .allDocs, .folder, .trash:
            applyScope(for: item)
            withAnimation(.spring(response: 0.40, dampingFraction: 0.84)) {
                pinchFromOverviewProgress = 0
                pinchToOverviewProgress = 0
                crazyZoomLevel = .docs
            }
        case .connections:
            pinchFromOverviewProgress = 0
            onOpenConnections()
        case .shared:
            pinchFromOverviewProgress = 0
            onOpenShared()
        }
    }

    private func classicHomeBody(
        unfiltered: [RoweDocument],
        allActive: [RoweDocument],
        carousel: [RoweDocument],
        orderedFolders: [Folder],
        folderDocCounts: [String: Int],
        trashedCount: Int,
        isSearching: Bool
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !isSearching {
                    IOSWorkspaceStatusPill(
                        store: store,
                        coordinator: IOSBottomBarCoordinator.shared,
                        resolvedAccent: Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark)),
                        onOpenSearch: {
                            IOSExpandableSearchCoordinator.shared.expand(store: store, reduceMotion: store.settings.reduceAnimations)
                        }
                    )
                    .padding(.horizontal, 18)
                }

                if isSearching && allActive.isEmpty {
                    RoweIsometricEmptyStateView(
                        kind: .searchEmpty,
                        title: "No matches found.",
                        subtitleHeadline: "Try a different keyword.",
                        message: "Nothing in \(store.space.name) matched \"\(searchText)\".",
                        actionTitle: "Clear Search",
                        isPaused: store.settings.reduceAnimations
                    ) {
                        searchText = ""
                    }
                    .padding(.top, 36)
                } else {
                    // Recent / Starred Filter + Horizontal Carousel
                    if !allActive.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if allActive.contains(where: \.isStarred) {
                                HStack(spacing: 8) {
                                    filterChip("Recent", isActive: !showStarredOnly) {
                                        showStarredOnly = false
                                    }
                                    filterChip("Starred", icon: "star.fill", isActive: showStarredOnly) {
                                        showStarredOnly = true
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 18)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 14) {
                                    ForEach(carousel.prefix(12)) { doc in
                                        IOSHomeRecentCard(
                                            doc: doc,
                                            subdocumentCount: store.subdocumentCount(for: doc.id),
                                            colorScheme: colorScheme
                                        ) {
                                            IOSHaptics.shared.tap()
                                            IOSKeyboard.dismiss()
                                            if let cardLink { cardLink.open(doc.id, scope: cardScope, eligible: !doc.isLocked) { onOpenDoc(doc.id) } }
                                            else { onOpenDoc(doc.id) }
                                        }
                                        .equatable()
                                        .modifier(IOSDocumentCardSource(id: doc.id, scope: cardScope))
                                        .contextMenu { documentContextMenu(doc) }
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        }
                    }

                    // Navigation Rows (always show unfiltered counts)
                    VStack(spacing: 0) {
                        homeRow(icon: "doc.text.fill", title: "All Docs", count: unfiltered.count) {
                            onOpenAllDocs(nil, "All Docs", false)
                        }
                        .matchedTransitionSource(id: "row-alldocs", in: zoomNamespace)
                        Divider().opacity(0.25).padding(.leading, 50)
                        homeRow(icon: "rosette", title: "Achievements", count: store.achievements.filter(\.isUnlocked).count) {
                            onOpenAchievements()
                        }
                        Divider().opacity(0.25).padding(.leading, 50)
                        homeRow(icon: "cloud", title: "Connections", count: store.connections.count) {
                            onOpenConnections()
                        }
                        .matchedTransitionSource(id: "row-connections", in: zoomNamespace)
                        Divider().opacity(0.25).padding(.leading, 50)
                        homeRow(icon: "person.2.wave.2", title: "Shared with Me", count: store.sharedDocumentPreviews.count) {
                            onOpenShared()
                        }
                        .matchedTransitionSource(id: "row-shared", in: zoomNamespace)
                        Divider().opacity(0.25).padding(.leading, 50)
                        homeRow(icon: "trash", title: "Recently Deleted", count: trashedCount) {
                            onOpenAllDocs(nil, "Recently Deleted", true)
                        }
                        .matchedTransitionSource(id: "row-trash", in: zoomNamespace)
                    }
                    .padding(.horizontal, 18)

                    // Folders Section (Create, Rename, Reorder, Delete, or Drop Docs)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Folders")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                IOSHaptics.shared.tap()
                                newFolderName = ""
                                isCreatingFolder = true
                            } label: {
                                IOSPackLabel(title: Text("New Folder"), symbol: "plus")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        .padding(.horizontal, 18)

                        if orderedFolders.isEmpty {
                            Button {
                                IOSHaptics.shared.tap()
                                newFolderName = ""
                                isCreatingFolder = true
                            } label: {
                                RoweIsometricEmptyStateView(
                                    kind: .foldersEmpty,
                                    title: "No folders yet",
                                    message: "Create your first folder to organize documents.",
                                    density: .compact,
                                    isPaused: store.settings.reduceAnimations
                                )
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(orderedFolders.enumerated()), id: \.element.id) { idx, folder in
                                    folderListRow(folder: folder, index: idx, orderedFolders: orderedFolders, count: folderDocCounts[folder.id] ?? 0)
                                }
                            }
                            .padding(.horizontal, 10)
                        }
                    }

                    // Customize Home Pill
                    HStack {
                        Spacer()
                        Button {
                            IOSHaptics.shared.tap()
                            onOpenSettings()
                        } label: {
                            Text("Customize Home")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(RowePressScaleStyle())
                        Spacer()
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 100)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func filterChip(_ title: String, icon: String? = nil, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            withAnimation(IOSTheme.microSpring(reduceMotion: store.settings.reduceAnimations)) {
                action()
            }
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    RoweIcon(icon, size: 11)
                        .foregroundStyle(isActive ? .yellow : .secondary)
                }
                Text(title)
                    .font(.system(size: 13, weight: isActive ? .semibold : .medium))
            }
            .foregroundStyle(isActive ? .primary : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(isActive ? 0.12 : 0.05)))
        }
        .buttonStyle(RowePressScaleStyle())
    }

    @ViewBuilder
    private func documentContextMenu(_ doc: RoweDocument) -> some View {
        if store.offlineLockStatus(for: doc.id) != nil {
            Button(roweTitle: Text("Open"), symbol: "doc") { onOpenDoc(doc.id) }
            Button(roweTitle: Text(store.unlockedDocumentIds.contains(doc.id) ? "Re-lock" : "Unlock"), symbol: "lock") { store.requestToggleLock(for: doc.id) }
            RoweOfflineLockMenuItem(store: store, id: doc.id)
        } else {
        Section {
            Button(roweTitle: Text("Open"), symbol: "arrow.right.circle.fill") {
                IOSHaptics.shared.tap()
                onOpenDoc(doc.id)
            }
            Button(roweTitle: Text("Rename…"), symbol: "pencil") {
                renameDocDraft = doc.title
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
            Button(roweTitle: Text("Duplicate"), symbol: "plus.square.on.square") {
                IOSHaptics.shared.tap()
                withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    store.duplicateDocument(docId: doc.id)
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

    @ViewBuilder
    private func folderListRow(folder: Folder, index idx: Int, orderedFolders: [Folder], count: Int) -> some View {
        let isDropTarget = dropTargetFolderId == folder.id

        homeRow(icon: folder.iconName, title: folder.name, count: count) {
            onOpenAllDocs(folder.id, folder.name, false)
        }
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDropTarget ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .matchedTransitionSource(id: "folder-\(folder.id)", in: zoomNamespace)
        .draggable("folder:\(folder.id)")
        .dropDestination(for: String.self) { items, _ in
            handleFolderDrop(items: items, targetFolderId: folder.id)
        } isTargeted: { targeted in
            dropTargetFolderId = targeted ? folder.id : (dropTargetFolderId == folder.id ? nil : dropTargetFolderId)
        }
        .contextMenu {
            Button(roweTitle: Text("New Document in Folder"), symbol: "doc.badge.plus") {
                let doc = store.createDocument(folderId: folder.id, openImmediately: false)
                onOpenDoc(doc.id)
            }
            Button(roweTitle: Text("Rename Folder…"), symbol: "pencil") {
                renameFolderDraft = folder.name
                renamingFolderId = folder.id
            }
            if orderedFolders.count > 1 {
                if idx > 0 {
                    Button(roweTitle: Text("Move Up"), symbol: "arrow.up") {
                        store.reorderFolder(sourceId: folder.id, targetId: orderedFolders[idx - 1].id)
                    }
                }
                if idx + 1 < orderedFolders.count {
                    Button(roweTitle: Text("Move Down"), symbol: "arrow.down") {
                        store.reorderFolder(sourceId: folder.id, targetId: orderedFolders[idx + 1].id)
                    }
                }
            }
            Divider()
            Button(roweTitle: Text("Delete Folder"), symbol: "trash", role: .destructive) {
                folderPendingDelete = folder
            }
        }

        if idx < orderedFolders.count - 1 {
            Divider().opacity(0.2).padding(.leading, 50)
        }
    }

    private func handleFolderDrop(items: [String], targetFolderId: String) -> Bool {
        guard let raw = items.first else { return false }
        if raw.hasPrefix("doc:") {
            let ids = Set(raw.dropFirst("doc:".count).split(separator: ",").map(String.init))
            guard !ids.isEmpty else { return false }
            IOSHaptics.shared.snap()
            store.moveDocuments(docIds: ids, toFolderId: targetFolderId)
            return true
        } else if raw.hasPrefix("folder:") {
            let sourceId = String(raw.dropFirst("folder:".count))
            IOSHaptics.shared.snap()
            store.reorderFolder(sourceId: sourceId, targetId: targetFolderId)
            return true
        }
        return false
    }

    private func homeRow(icon: String, title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            IOSKeyboard.dismiss()
            action()
        } label: {
            HStack(spacing: 14) {
                RoweIcon(icon, size: 17, weight: .medium)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 16.5, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                RoweIcon("chevron.right", size: 12, weight: .semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct IOSHomeRecentCard: View, Equatable {
    let doc: RoweDocument
    var subdocumentCount: Int = 0
    let colorScheme: ColorScheme
    let action: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.doc.id == rhs.doc.id &&
        lhs.doc.title == rhs.doc.title &&
        lhs.doc.updatedAt == rhs.doc.updatedAt &&
        lhs.doc.style == rhs.doc.style &&
        lhs.doc.isStarred == rhs.doc.isStarred &&
        lhs.doc.isLocked == rhs.doc.isLocked &&
        lhs.subdocumentCount == rhs.subdocumentCount &&
        lhs.colorScheme == rhs.colorScheme
    }

    private var surfaceColor: Color {
        if let hex = doc.style.resolved(forDarkAppearance: colorScheme == .dark).documentColorHex { return Color(hex: hex) }
        return colorScheme == .dark ? Color(hex: "#1E1F24") : .white
    }

    private var inkColor: Color {
        if let hex = doc.style.resolved(forDarkAppearance: colorScheme == .dark).safeTextColorHex { return Color(hex: hex) }
        return colorScheme == .dark ? Color(hex: "#F2F3F5") : Color(hex: "#1C1E22")
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                if let cover = doc.style.coverImageName {
                    IOSCoverArtwork(artworkName: cover)
                } else {
                    surfaceColor
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        if doc.isStarred {
                            RoweIcon("star.fill", size: 10.5)
                                .foregroundStyle(.yellow)
                        }
                        Text(doc.displayTitle)
                            .font(IOSTheme.specimenFont(doc.style.fontFamily, size: 14.5, weight: .bold))
                            .foregroundStyle(inkColor)
                            .lineLimit(2)
                    }

                    if doc.isLocked {
                        Spacer()
                        HStack {
                            Spacer()
                            VStack(spacing: 6) {
                                RoweIcon("lock.fill", size: 22, weight: .semibold)
                                    .foregroundStyle(.orange)
                                Text("Locked")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(inkColor.opacity(0.65))
                            }
                            Spacer()
                        }
                        Spacer()
                    } else {
                        Text(doc.previewSnippet)
                            .font(.system(size: 11.5))
                            .foregroundStyle(inkColor.opacity(0.68))
                            .lineLimit(subdocumentCount > 0 ? 5 : 6)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if subdocumentCount > 0 {
                            HStack {
                                Spacer(minLength: 0)
                                HStack(spacing: 3) {
                                    RoweIcon("doc.on.doc", size: 9.5, weight: .medium)
                                    Text("\(subdocumentCount)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .monospacedDigit()
                                }
                                .foregroundStyle(inkColor.opacity(0.68))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(inkColor.opacity(0.08)))
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(surfaceColor.opacity(doc.style.coverImageName != nil ? 0.90 : 1.0))
                )
                .padding(doc.style.coverImageName != nil ? 6 : 0)
            }
            .frame(width: 152, height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )
        }
        .buttonStyle(RowePressScaleStyle())
    }
}
