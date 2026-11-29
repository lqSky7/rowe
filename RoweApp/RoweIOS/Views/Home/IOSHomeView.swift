import SwiftUI
import UIKit
import RoweCore

struct IOSHomeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var onOpenDoc: (String) -> Void
    var onOpenAllDocs: (String?, String, Bool) -> Void
    var onOpenSettings: () -> Void
    var onOpenConnections: () -> Void
    var onOpenShared: () -> Void

    @State private var searchText: String = ""
    @State private var showStarredOnly: Bool = false
    @State private var isCreatingFolder: Bool = false
    @State private var newFolderName: String = ""
    @State private var renamingFolderId: String? = nil
    @State private var renameFolderDraft: String = ""
    @State private var folderPendingDelete: Folder? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDocDraft: String = ""
    @State private var dropTargetFolderId: String? = nil

    private var accentColor: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    private var allUnfilteredDocs: [RoweDocument] {
        store.visibleDocuments.filter { !$0.isTrashed }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var activeDocs: [RoweDocument] {
        let base = allUnfilteredDocs
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.displayTitle.lowercased().contains(q) || $0.previewSnippet.lowercased().contains(q)
        }
    }

    private var carouselDocs: [RoweDocument] {
        let docs = activeDocs
        return showStarredOnly ? docs.filter(\.isStarred) : docs
    }

    private var trashedCount: Int {
        store.visibleDocuments.filter(\.isTrashed).count
    }

    var body: some View {
        let unfiltered = allUnfilteredDocs
        let allActive = activeDocs
        let carousel = carouselDocs
        let orderedFolders = store.folders.sorted(by: { $0.sortOrder < $1.sortOrder })
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isSearching && allActive.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .padding(.top, 48)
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
                                HStack(spacing: 14) {
                                    ForEach(carousel.prefix(12)) { doc in
                                        IOSHomeRecentCard(doc: doc, colorScheme: colorScheme) {
                                            IOSHaptics.shared.tap()
                                            IOSKeyboard.dismiss()
                                            onOpenDoc(doc.id)
                                        }
                                        .matchedTransitionSource(id: "doc-\(doc.id)", in: zoomNamespace)
                                        .draggable("doc:\(doc.id)")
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
                        homeRow(icon: "cloud", title: "Connections", count: store.connections.count) {
                            onOpenConnections()
                        }
                        .matchedTransitionSource(id: "row-connections", in: zoomNamespace)
                        Divider().opacity(0.25).padding(.leading, 50)
                        homeRow(icon: "person.2.wave.2", title: "Shared with Me", count: store.sharedDocuments.count) {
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
                                Label("New Folder", systemImage: "plus")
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
                                HStack(spacing: 10) {
                                    Image(systemName: "folder.badge.plus")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.secondary)
                                    Text("Create your first folder to organize documents")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 18)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(orderedFolders.enumerated()), id: \.element.id) { idx, folder in
                                    let count = unfiltered.filter { $0.folderId == folder.id }.count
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
                                        guard let raw = items.first else { return false }
                                        if raw.hasPrefix("doc:") {
                                            let ids = Set(raw.dropFirst("doc:".count).split(separator: ",").map(String.init))
                                            guard !ids.isEmpty else { return false }
                                            IOSHaptics.shared.snap()
                                            store.moveDocuments(docIds: ids, toFolderId: folder.id)
                                            return true
                                        } else if raw.hasPrefix("folder:") {
                                            let sourceId = String(raw.dropFirst("folder:".count))
                                            IOSHaptics.shared.snap()
                                            store.reorderFolder(sourceId: sourceId, targetId: folder.id)
                                            return true
                                        }
                                        return false
                                    } isTargeted: { targeted in
                                        dropTargetFolderId = targeted ? folder.id : (dropTargetFolderId == folder.id ? nil : dropTargetFolderId)
                                    }
                                    .contextMenu {
                                        Button("New Document in Folder", systemImage: "doc.badge.plus") {
                                            let doc = store.createDocument(folderId: folder.id, openImmediately: false)
                                            onOpenDoc(doc.id)
                                        }
                                        Button("Rename Folder…", systemImage: "pencil") {
                                            renameFolderDraft = folder.name
                                            renamingFolderId = folder.id
                                        }
                                        if orderedFolders.count > 1 {
                                            if idx > 0 {
                                                Button("Move Up", systemImage: "arrow.up") {
                                                    store.reorderFolder(sourceId: folder.id, targetId: orderedFolders[idx - 1].id)
                                                }
                                            }
                                            if idx + 1 < orderedFolders.count {
                                                Button("Move Down", systemImage: "arrow.down") {
                                                    store.reorderFolder(sourceId: folder.id, targetId: orderedFolders[idx + 1].id)
                                                }
                                            }
                                        }
                                        Divider()
                                        Button("Delete Folder", systemImage: "trash", role: .destructive) {
                                            folderPendingDelete = folder
                                        }
                                    }

                                    if idx < orderedFolders.count - 1 {
                                        Divider().opacity(0.2).padding(.leading, 50)
                                    }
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
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search in \(store.space.name)")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    IOSHaptics.shared.tap()
                    IOSKeyboard.dismiss()
                    onOpenSettings()
                } label: {
                    IOSSpaceAvatar(
                        space: store.space,
                        size: 32,
                        cornerRadius: 9,
                        syncPulseId: store.syncPulseId,
                        syncPulseDirection: store.syncPulseDirection
                    )
                }
                .matchedTransitionSource(id: "settings-avatar", in: zoomNamespace)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New Document", systemImage: "doc.badge.plus") {
                        let d = store.createDocument(openImmediately: false)
                        onOpenDoc(d.id)
                    }
                    Button("New Folder…", systemImage: "folder.badge.plus") {
                        newFolderName = ""
                        isCreatingFolder = true
                    }
                    if store.hasVaultPin && !store.unlockedDocumentIds.isEmpty {
                        Button("Lock All Open Notes", systemImage: "lock.fill") {
                            store.relockAllDocuments()
                        }
                    }
                    Divider()
                    Button(store.isSignedIn ? "Sync Now" : "Sign In to Sync", systemImage: "arrow.triangle.2.circlepath") {
                        if store.isSignedIn {
                            store.triggerManualSync()
                        } else {
                            store.isLoginSheetPresented = true
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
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
                    store.deleteFolder(id: folder.id)
                }
                folderPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { folderPendingDelete = nil }
        }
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
                    Image(systemName: icon)
                        .font(.system(size: 11))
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
        Section {
            Button("Open", systemImage: "arrow.right.circle.fill") {
                IOSHaptics.shared.tap()
                onOpenDoc(doc.id)
            }
            Button("Rename…", systemImage: "pencil") {
                renameDocDraft = doc.title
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
                ForEach(store.folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                    Button(folder.name, systemImage: doc.folderId == folder.id ? "checkmark" : folder.iconName) {
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.moveDocument(docId: doc.id, toFolderId: folder.id)
                        }
                    }
                }
            }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                IOSHaptics.shared.tap()
                withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    store.duplicateDocument(docId: doc.id)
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

    private func homeRow(icon: String, title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            IOSKeyboard.dismiss()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 17))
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
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct IOSHomeRecentCard: View {
    let doc: RoweDocument
    let colorScheme: ColorScheme
    let action: () -> Void

    private var surfaceColor: Color {
        if let hex = doc.style.documentColorHex { return Color(hex: hex) }
        return colorScheme == .dark ? Color(hex: "#1E1F24") : .white
    }

    private var inkColor: Color {
        if let hex = doc.style.textColorHex { return Color(hex: hex) }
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
                            Image(systemName: "star.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.yellow)
                        }
                        Text(doc.displayTitle)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(inkColor)
                            .lineLimit(2)
                    }

                    if doc.isLocked {
                        Spacer()
                        HStack {
                            Spacer()
                            VStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 22, weight: .semibold))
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
                            .lineLimit(6)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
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
