import SwiftUI
import UniformTypeIdentifiers
import RoweCore

struct WorkspaceSidebarView: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Bindable var store: WorkspaceStore
    var flightCoordinator: MacTaskFlightCoordinator? = nil
    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolderId: String? = nil
    @State private var renameFolderDraft = ""
    @State private var dropHighlightTarget: String? = nil
    @State private var isImportingMarkdown = false
    @Namespace private var sidebarNavNS
    @State private var hoveredRowId: String? = nil
    @State private var rowTriggers: [String: Int] = [:]

    private var starredSection: SidebarSectionState {
        store.sidebarSections.first(where: { $0.type == .starred }) ?? SidebarSectionState(type: .starred)
    }
    private var foldersSection: SidebarSectionState {
        store.sidebarSections.first(where: { $0.type == .folders }) ?? SidebarSectionState(type: .folders)
    }
    private var tagsSection: SidebarSectionState {
        store.sidebarSections.first(where: { $0.type == .tags }) ?? SidebarSectionState(type: .tags)
    }

    private var activeVisibleDocs: [RoweDocument] {
        store.documentCards.filter { !$0.isTrashed && !$0.isClassDocument && !$0.isSubdocument }
    }

    var body: some View {
        let visibleDocs = activeVisibleDocs
        // Keep child rows anchored at the leading edge even if one of
        // their intrinsic widths exceeds a constrained sidebar proposal.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Spacer()
                GlassCircleButton(systemImage: "sidebar.left", helpText: "Hide Sidebar (⌘[)", size: 32) {
                    withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                        store.toggleLeftSidebar()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if store.tabs.count > 1 {
                        SidebarTabsSection(store: store)

                        Divider()
                            .opacity(0.35)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                    }

                    sidebarActionRow(title: "New Document", icon: "doc.badge.plus", isSelected: false) {
                        let currentFolder: String? = if case .folder(let fId) = store.currentDestination { fId } else { nil }
                        store.createDocument(folderId: currentFolder)
                    }

                    Divider()
                        .opacity(0.35)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)

                    sidebarActionRow(
                        title: "All Docs",
                        icon: "doc.text",
                        badgeCount: visibleDocs.count,
                        isSelected: store.currentDestination == .allDocs,
                        isDropTarget: dropHighlightTarget == "allDocs"
                    ) {
                        store.navigate(to: .allDocs)
                    }
                    .dropDestination(for: String.self) { items, _ in
                        guard let docIds = extractDroppedDocIds(from: items) else { return false }
                        HapticsManager.shared.boundarySnap()
                        store.moveDocuments(docIds: docIds, toFolderId: nil)
                        return true
                    } isTargeted: { targeted in
                        dropHighlightTarget = targeted ? "allDocs" : (dropHighlightTarget == "allDocs" ? nil : dropHighlightTarget)
                    }

                    if !store.settings.hideClassesTab {
                        sidebarActionRow(
                            title: "Classes",
                            icon: "books.vertical",
                            badgeCount: store.classDocuments.count,
                            isSelected: store.currentDestination == .classes
                        ) {
                            store.navigate(to: .classes)
                        }
                    }

                    sidebarActionRow(
                        title: "Pinboard",
                        icon: "pin",
                        badgeCount: store.allPins().count,
                        isSelected: store.currentDestination == .pinboard
                    ) {
                        store.navigate(to: .pinboard)
                    }

                    sidebarActionRow(title: "Tasks", icon: "checkmark.circle", isSelected: store.currentDestination == .tasks) {
                        store.navigate(to: .tasks)
                    }
                    .macFlightAnchor(store.settings.hideCalendarTab ? .navigation : nil)
                    if !store.settings.hideCalendarTab {
                        sidebarActionRow(title: "Calendar", icon: "calendar", isSelected: store.currentDestination == .calendar) {
                            store.navigate(to: .calendar)
                        }
                        .macFlightAnchor(.navigation)
                    }

                    Divider()
                        .opacity(0.35)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)

                    sidebarActionRow(
                        title: "Achievements", icon: "rosette",
                        isSelected: store.currentDestination == .settings && store.selectedSettingsSectionId == SettingsCategory.achievements.rawValue
                    ) {
                        store.selectedSettingsSectionId = SettingsCategory.achievements.rawValue
                        store.navigate(to: .settings)
                    }
                    sidebarActionRow(title: "Connections", icon: "cloud", isSelected: store.currentDestination == .connections) {
                        store.navigate(to: .connections)
                    }
                    sidebarActionRow(title: "Shared with Me", icon: "person.2.wave.2", isSelected: store.currentDestination == .sharedWithMe) {
                        store.navigate(to: .sharedWithMe)
                    }

                    // Starred (drag to reorder, drop docs to star, right-click to unstar)
                    sectionHeader("Starred", type: .starred, isCollapsed: starredSection.isCollapsed)
                        .dropDestination(for: String.self) { items, _ in
                            guard let docIds = extractDroppedDocIds(from: items) else { return false }
                            HapticsManager.shared.boundarySnap()
                            store.setDocumentsStarred(docIds: docIds, starred: true)
                            return true
                        }
                    if !starredSection.isCollapsed {
                        let starred = visibleDocs.filter(\.isStarred)
                        if starred.isEmpty {
                            Text("Star or drag documents here for quick access")
                                .font(.system(size: 11.5))
                                .italic()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 2)
                                .dropDestination(for: String.self) { items, _ in
                                    guard let docIds = extractDroppedDocIds(from: items) else { return false }
                                    HapticsManager.shared.boundarySnap()
                                    store.setDocumentsStarred(docIds: docIds, starred: true)
                                    return true
                                }
                        } else {
                            ForEach(starred) { doc in
                                sidebarActionRow(
                                    rowId: "starred-\(doc.id)",
                                    title: doc.displayTitle,
                                    icon: "star.fill",
                                    iconColor: .yellow,
                                    isSelected: store.currentDestination == .document(doc.id)
                                ) {
                                    store.navigate(to: .document(doc.id))
                                }
                                .draggable("starred:\(doc.id)")
                                .dropDestination(for: String.self) { items, _ in
                                    if let docIds = extractDroppedDocIds(from: items) {
                                        HapticsManager.shared.boundarySnap()
                                        store.setDocumentsStarred(docIds: docIds, starred: true)
                                        return true
                                    }
                                    guard let raw = items.first, raw.hasPrefix("starred:") else { return false }
                                    let sourceId = String(raw.dropFirst("starred:".count))
                                    HapticsManager.shared.boundarySnap()
                                    store.reorderStarredDocument(sourceId: sourceId, targetId: doc.id)
                                    return true
                                }
                                .contextMenu {
                                    RoweOfflineLockMenuItem(store: store, id: doc.id)
                                    Button("Open in New Tab") { store.openNewTab(destination: .document(doc.id)) }
                                    Button("Unpin from Starred") {
                                        HapticsManager.shared.toggle()
                                        store.toggleStarDocument(docId: doc.id)
                                    }
                                }
                            }
                        }
                    }

                    // Folders (drag folders to reorder, drop documents onto a folder to move, right-click to rename/delete)
                    HStack {
                        sectionHeader("Folders", type: .folders, isCollapsed: foldersSection.isCollapsed)
                        Spacer()
                        GlassCircleButton(systemImage: "plus", helpText: "New Folder", size: 22, iconSize: 10) {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                                isCreatingFolder.toggle()
                            }
                        }
                        .padding(.trailing, 8)
                        .padding(.top, 10)
                    }

                    if isCreatingFolder {
                        HStack(spacing: 6) {
                            TextField("Folder name", text: $newFolderName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .onSubmit {
                                    _ = store.createFolder(name: newFolderName)
                                    newFolderName = ""
                                    isCreatingFolder = false
                                }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }

                    if !foldersSection.isCollapsed {
                        let folderDocCounts = Dictionary(visibleDocs.compactMap { $0.folderId.map { ($0, 1) } }, uniquingKeysWith: +)
                        ForEach(store.sortedFolders) { folder in
                            let folderDocCount = folderDocCounts[folder.id] ?? 0
                            sidebarFolderRow(folder, count: folderDocCount)
                                .draggable("folder:\(folder.id)")
                                .dropDestination(for: String.self) { items, _ in
                                    if let docIds = extractDroppedDocIds(from: items) {
                                        HapticsManager.shared.boundarySnap()
                                        store.moveDocuments(docIds: docIds, toFolderId: folder.id)
                                        return true
                                    }
                                    guard let raw = items.first, raw.hasPrefix("folder:") else { return false }
                                    let sourceId = String(raw.dropFirst("folder:".count))
                                    HapticsManager.shared.boundarySnap()
                                    store.reorderFolder(sourceId: sourceId, targetId: folder.id)
                                    return true
                                } isTargeted: { targeted in
                                    let key = "folder:\(folder.id)"
                                    dropHighlightTarget = targeted ? key : (dropHighlightTarget == key ? nil : dropHighlightTarget)
                                }
                                .contextMenu {
                                    Button("New Document in Folder") {
                                        store.createDocument(folderId: folder.id)
                                    }
                                    Button("Rename Folder…") {
                                        renameFolderDraft = folder.name
                                        renamingFolderId = folder.id
                                    }
                                    Divider()
                                    Button("Delete Folder", role: .destructive) {
                                        HapticsManager.shared.destructive()
                                        store.deleteFolder(id: folder.id)
                                    }
                                }
                        }
                    }

                    // Tags (drag to reorder, right-click to unpin)
                    sectionHeader("Tags", type: .tags, isCollapsed: tagsSection.isCollapsed)
                    if !tagsSection.isCollapsed {
                        let pinned = store.tags.filter(\.isPinned)
                        if pinned.isEmpty {
                            Text("Pin your key tags for quick access")
                                .font(.system(size: 11.5))
                                .italic()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 2)
                        } else {
                            ForEach(pinned) { tag in
                                sidebarActionRow(
                                    rowId: "tag-\(tag.id)",
                                    title: tag.name,
                                    icon: "number",
                                    isSelected: store.currentDestination == .tag(tag.name)
                                ) {
                                    store.navigate(to: .tag(tag.name))
                                }
                                .draggable("tag:\(tag.id)")
                                .dropDestination(for: String.self) { items, _ in
                                    guard let raw = items.first, raw.hasPrefix("tag:") else { return false }
                                    let sourceId = String(raw.dropFirst("tag:".count))
                                    HapticsManager.shared.boundarySnap()
                                    store.reorderTag(sourceId: sourceId, targetId: tag.id)
                                    return true
                                }
                                .contextMenu {
                                    Button("Unpin Tag") {
                                        HapticsManager.shared.toggle()
                                        store.unpinTag(id: tag.id)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(RoweMotion.pillGlide(reduceMotion: macMotionReduced), value: store.currentDestination)
            }
            .roweSidebarGeometryProbe("workspaceScroll")
            .macFlightAnchor(.sidebarViewport)

            Divider().opacity(0.28).padding(.horizontal, 14)

            spaceHeader
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            bottomUtilityBar
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 16)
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
        .fileImporter(
            isPresented: $isImportingMarkdown,
            allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let name = url.deletingPathExtension().lastPathComponent
                Task {
                    await store.importMarkdownFile(content: text, filename: name)
                }
            }
        }
    }

    private func extractDroppedDocIds(from items: [String]) -> Set<String>? {
        guard let raw = items.first, raw.hasPrefix("doc:") else { return nil }
        let ids = Set(raw.dropFirst("doc:".count).split(separator: ",").map(String.init))
        return ids.isEmpty ? nil : ids
    }

    private var spaceHeader: some View {
        let isDark = store.settings.appearanceMode == .dark
        let accent = Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
        let mascotColor = BloubMascotView.resolvedColor(for: store.settings.mascotColor, accent: accent, isDark: isDark)

        return HStack(spacing: 9) {
            HStack(spacing: 9) {
                sidebarAvatarGraphic
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                    )
                    .frame(width: 26, height: 26)
                    .roweSidebarGeometryProbe("spaceAvatar")

                Text(store.space.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .help(store.isSignedIn ? "Signed in (\(store.authSession?.user.email ?? ""))" : "Sign In / Space Settings")
            .onTapGesture {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                    if store.isSignedIn {
                        store.selectedSettingsSectionId = SettingsCategory.account.rawValue
                        store.navigate(to: .settings)
                    } else {
                        store.isLoginSheetPresented = true
                    }
                }
            }

            Spacer(minLength: 4)

            if store.settings.showSidebarMascot {
                WorkspaceSidebarMascotSlot(
                    store: store,
                    mascotColor: mascotColor,
                    reducedMotion: macMotionReduced
                )
            }
        }
        .contextMenu {
            Toggle("Show Sidebar Mascot", isOn: Binding(
                get: { store.settings.showSidebarMascot },
                set: { value in
                    store.updateSettings { $0.showSidebarMascot = value }
                }
            ))
        }
        .onChange(of: store.currentDestination) { _, newDest in
            guard store.settings.showSidebarMascot else { return }
            switch newDest {
            case .allDocs:
                RoweMascotReactionBus.shared.triggerSidebar(state: .idle, expression: .attentive, duration: 1.4)
            case .tasks:
                RoweMascotReactionBus.shared.triggerSidebar(state: .play, expression: .excited, duration: 1.8)
            case .calendar:
                RoweMascotReactionBus.shared.triggerSidebar(state: .hexagon, expression: .curious, duration: 1.8)
            case .pinboard:
                RoweMascotReactionBus.shared.triggerSidebar(state: .notify, expression: .happy, duration: 1.8)
            case .classes:
                RoweMascotReactionBus.shared.triggerSidebar(state: .egg, expression: .curious, duration: 1.8)
            case .trash:
                RoweMascotReactionBus.shared.triggerSidebar(state: .alert, expression: .wary, duration: 1.8)
            case .settings:
                RoweMascotReactionBus.shared.triggerSidebar(state: .swirl, expression: .proud, duration: 1.8)
            case .connections:
                RoweMascotReactionBus.shared.triggerSidebar(state: .orbit, expression: .excited, duration: 2.2)
            case .sharedWithMe:
                RoweMascotReactionBus.shared.triggerSidebar(state: .wink, expression: .happy, duration: 1.8)
            case .document, .folder, .tag:
                RoweMascotReactionBus.shared.triggerSidebar(state: .thinking, expression: .curious, duration: 1.5)
            }
        }
    }

    private func sectionHeader(_ title: String, type: SidebarSectionType, isCollapsed: Bool) -> some View {
        Button {
            HapticsManager.shared.toggle()
            withAnimation(CraftTheme.craftSpring(reduceMotion: macMotionReduced)) {
                store.toggleSidebarSection(type)
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                Spacer()
                RoweIcon("chevron.right", size: 9.5, weight: .semibold)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .animation(RoweMotion.pillGlide(reduceMotion: macMotionReduced), value: isCollapsed)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarActionRow(
        rowId: String? = nil,
        title: String,
        icon: String,
        iconColor: Color = .secondary,
        badgeCount: Int? = nil,
        isSelected: Bool,
        isDropTarget: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let id = rowId ?? title
        let isHovered = hoveredRowId == id
        let reduceMotion = macMotionReduced
        return Button {
            HapticsManager.shared.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                RoweKineticIcon(
                    icon,
                    size: 16.5,
                    weight: .medium,
                    trigger: rowTriggers[id, default: 0],
                    reduceMotion: reduceMotion
                )
                .foregroundStyle(isSelected ? Color.primary : iconColor)
                .frame(width: 24, height: 24)
                .roweSidebarGeometryProbe("icon.\(title)")
                Text(title)
                    .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .roweSidebarGeometryProbe("label.\(title)")
                Spacer()
                if let badgeCount, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(RoweMotion.pillGlide(reduceMotion: reduceMotion), value: badgeCount)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.18))
                } else if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.11))
                        .matchedGeometryEffect(id: "sidebarSelectedPill", in: sidebarNavNS)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                        .matchedGeometryEffect(id: "sidebarHoverPill", in: sidebarNavNS)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isDropTarget ? Color.accentColor : Color.clear, lineWidth: 1.2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                hoveredRowId = hovering ? id : (hoveredRowId == id ? nil : hoveredRowId)
            }
            if hovering {
                rowTriggers[id, default: 0] += 1
            }
        }
    }

    private func sidebarFolderRow(_ folder: Folder, count: Int) -> some View {
        let rowId = "folder-\(folder.id)"
        let isSelected = store.currentDestination == .folder(folder.id)
        let isDropTarget = dropHighlightTarget == "folder:\(folder.id)"
        let isHovered = hoveredRowId == rowId
        let reduceMotion = macMotionReduced
        return Button {
            HapticsManager.shared.tap()
            store.navigate(to: .folder(folder.id))
        } label: {
            HStack(spacing: 8) {
                RoweIcon("chevron.right", size: 10.5, weight: .semibold)
                    .foregroundStyle(.tertiary)
                    .frame(width: 12)
                RoweKineticIcon(
                    folder.iconName,
                    size: 15.5,
                    weight: .medium,
                    trigger: rowTriggers[rowId, default: 0],
                    reduceMotion: reduceMotion
                )
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                Text(folder.name)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(RoweMotion.pillGlide(reduceMotion: reduceMotion), value: count)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.18))
                } else if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.11))
                        .matchedGeometryEffect(id: "sidebarSelectedPill", in: sidebarNavNS)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                        .matchedGeometryEffect(id: "sidebarHoverPill", in: sidebarNavNS)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isDropTarget ? Color.accentColor : Color.clear, lineWidth: 1.2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                hoveredRowId = hovering ? rowId : (hoveredRowId == rowId ? nil : hoveredRowId)
            }
            if hovering {
                rowTriggers[rowId, default: 0] += 1
            }
        }
    }

    private var bottomUtilityBar: some View {
        let isTrashDrop = dropHighlightTarget == "trash"
        let isTrashSelected = store.currentDestination == .trash
        let trashedCount = store.visibleDocuments.lazy.filter(\.isTrashed).count
        let reduceMotion = macMotionReduced
        return HStack(spacing: 12) {
            Button {
                HapticsManager.shared.tap()
                store.navigate(to: .trash)
            } label: {
                HStack(spacing: 5) {
                    RoweKineticIcon(
                        isTrashDrop ? "trash.fill" : "trash",
                        size: 13.5,
                        weight: .medium,
                        trigger: rowTriggers["util-trash", default: 0],
                        reduceMotion: reduceMotion
                    )
                    if trashedCount > 0 {
                        Text("\(trashedCount.formatted(.number))")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                .foregroundStyle(isTrashDrop ? .red : (isTrashSelected ? .primary : .secondary))
                .padding(.horizontal, trashedCount > 0 ? 9 : 7)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(
                            isTrashDrop
                                ? Color.red.opacity(0.16)
                                : (isTrashSelected ? Color.primary.opacity(0.11) : Color.primary.opacity(0.055))
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isTrashDrop ? Color.red.opacity(0.45) : Color.primary.opacity(0.09),
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help("Trash (Drop documents here to move to Trash)")
            .onHover { if $0 { rowTriggers["util-trash", default: 0] += 1 } }
            .dropDestination(for: String.self) { items, _ in
                guard let docIds = extractDroppedDocIds(from: items) else { return false }
                HapticsManager.shared.destructive()
                store.moveDocumentsToTrash(docIds: docIds)
                return true
            } isTargeted: { targeted in
                dropHighlightTarget = targeted ? "trash" : (dropHighlightTarget == "trash" ? nil : dropHighlightTarget)
            }

            Button {
                HapticsManager.shared.tap()
                store.navigate(to: .settings)
            } label: {
                RoweKineticIcon("gearshape", size: 13, trigger: rowTriggers["util-settings", default: 0], reduceMotion: reduceMotion)
                    .foregroundStyle(store.currentDestination == .settings ? .primary : .secondary)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
            .onHover { if $0 { rowTriggers["util-settings", default: 0] += 1 } }

            Spacer()

            Button {
                HapticsManager.shared.tap()
                store.isQuickOpenPresented = true
            } label: {
                RoweKineticIcon("magnifyingglass", size: 13, trigger: rowTriggers["util-search", default: 0], reduceMotion: reduceMotion)
                    .foregroundStyle(.secondary)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .help("Quick Open (⌘O)")
            .onHover { if $0 { rowTriggers["util-search", default: 0] += 1 } }
        }
    }

    private var sidebarAvatarGraphic: some View {
        WorkspaceAvatarImage(payload: store.space.avatarImageBase64) {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "#2D323E"), Color(hex: "#191C24")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(String(store.space.name.prefix(2)).uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// Isolates `RoweMascotReactionBus.shared.sidebarReaction` observation so mascot ticks/reactions
/// never invalidate the entire `WorkspaceSidebarView` body.
private struct WorkspaceSidebarMascotSlot: View {
    let store: WorkspaceStore
    let mascotColor: Color
    let reducedMotion: Bool

    var body: some View {
        let reaction = RoweMascotReactionBus.shared.sidebarReaction
        BloubMascotView(
            state: reaction.state,
            expression: reaction.expression,
            shape: store.settings.mascotShape,
            style: store.settings.mascotStyle,
            plushTransition: store.settings.mascotPlushTransition,
            color: mascotColor,
            size: 36,
            reducedMotion: reducedMotion,
            interactive: true,
            companionReaction: reaction
        ) {
            HapticsManager.shared.tap()
            _ = RoweMascotReactionBus.shared.reactSidebarTap()
        }
        .help("Bloub companion — click to interact, right-click to hide")
        .contextMenu {
            Button("Play Random Animation") {
                _ = RoweMascotReactionBus.shared.reactSidebarTap()
            }
            Button("Customize Mascot…") {
                store.selectedSettingsSectionId = SettingsCategory.appearance.rawValue
                store.navigate(to: .settings)
            }
            Divider()
            Button("Hide Sidebar Mascot") {
                store.updateSettings { $0.showSidebarMascot = false }
            }
        }
        .transition(.scale(scale: 0.75).combined(with: .opacity))
    }
}
