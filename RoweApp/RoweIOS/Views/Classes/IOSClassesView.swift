import Portal
import SwiftUI
import RoweCore

struct IOSClassesView: View {
    @Environment(\.documentCardLink) private var cardLink
    @State private var cardScope = UUID()
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var onOpenDoc: (String) -> Void
    var onOpenSettings: @MainActor () -> Void
    var onCreateClass: () -> Void

    private enum ClassSortOption: String, CaseIterable { case recent = "Recently Updated", title = "Title (A–Z)", starred = "Starred First" }

    @State private var searchText: String = ""
    @State private var sortOption: ClassSortOption = .recent
    @State private var customizingClassDoc: RoweDocument? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDraft: String = ""

    private var filteredClasses: [RoweDocument] {
        let base: [RoweDocument]
        switch sortOption {
        case .recent:
            base = store.classDocuments.sorted { $0.updatedAt > $1.updatedAt }
        case .title:
            base = store.classDocuments.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .starred:
            base = store.classDocuments.sorted {
                if $0.isStarred != $1.isStarred { return $0.isStarred }
                return $0.updatedAt > $1.updatedAt
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { doc in
            doc.displayTitle.lowercased().contains(q)
                || (doc.classCardStyle?.courseCode.lowercased().contains(q) ?? false)
                || (doc.classCardStyle?.subtitle.lowercased().contains(q) ?? false)
                || doc.previewSnippet.lowercased().contains(q)
        }
    }

    var body: some View {
        let classes = filteredClasses
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isCrazyClass = store.settings.crazyClassView

        Group {
            if isCrazyClass && !classes.isEmpty {
                IOSCrazyAllDocsStackView(
                    store: store,
                    docs: classes,
                    isTrashMode: false,
                    isSelecting: false,
                    selectedIds: .constant([]),
                    onOpenDoc: { docId in
                        IOSKeyboard.dismiss()
                        store.ensureDailyClassPageIfNeeded(docId: docId)
                        onOpenDoc(docId)
                    },
                    onRenameDoc: { doc in
                        renameDraft = doc.title
                        renamingDocId = doc.id
                    },
                    onRequestPermanentDelete: { _ in },
                    onCustomizeClass: { doc in
                        customizingClassDoc = doc
                    },
                    onToggleLock: { doc in
                        store.requestToggleLock(for: doc.id)
                    }
                )
            } else {
                classicClassesScrollView(classes: classes, isSearching: isSearching)
                    .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search classes")
            }
        }
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort Classes", selection: $sortOption) {
                        ForEach(ClassSortOption.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    if isCrazyClass {
                        Divider()
                        Button(roweTitle: Text("Search"), symbol: "magnifyingglass") {
                            IOSHaptics.shared.tap()
                            IOSExpandableSearchCoordinator.shared.expand(store: store, reduceMotion: store.settings.reduceAnimations)
                        }
                    }
                    Divider()
                    Toggle(isOn: Binding(
                        get: { store.settings.crazyClassView },
                        set: { val in
                            IOSHaptics.shared.toggle()
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.updateSettings { $0.crazyClassView = val }
                            }
                        }
                    )) {
                        IOSPackLabel(title: Text("Crazy Class View"), symbol: "sparkles.rectangle.stack")
                    }
                } label: {
                    if isCrazyClass {
                        RoweMoreArtwork(store: store, label: "Class options")
                    } else {
                        RoweIcon("arrow.up.arrow.down", size: 15)
                            .frame(width: 44, height: 44)
                            .accessibilityLabel("Sort classes")
                    }
                }
                Button {
                    IOSHaptics.shared.tap()
                    onCreateClass()
                } label: {
                    RoweIcon("plus", size: 15)
                }
                .accessibilityLabel("Create class")
            }
        }
        .sheet(item: $customizingClassDoc) { doc in
            RoweClassEditorSheet(
                existingDoc: doc,
                onSave: { newTitle, newStyle in
                    store.updateDocumentTitle(docId: doc.id, title: newTitle)
                    store.updateClassCardStyle(docId: doc.id) { $0 = newStyle }
                    customizingClassDoc = nil
                },
                onCancel: {
                    customizingClassDoc = nil
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
        }
        .alert("Rename Class", isPresented: Binding(
            get: { renamingDocId != nil },
            set: { if !$0 { renamingDocId = nil } }
        )) {
            TextField("Class name", text: $renameDraft)
            Button("Save") {
                if let id = renamingDocId {
                    store.updateDocumentTitle(docId: id, title: renameDraft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                renamingDocId = nil
            }
            Button("Cancel", role: .cancel) { renamingDocId = nil }
        }
    }

    private func classicClassesScrollView(classes: [RoweDocument], isSearching: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CollapsingHeader(
                    "Classes",
                    subtitle: classes.isEmpty ? "Living course notebooks" : "\(classes.count) \(classes.count == 1 ? "course" : "courses")",
                    snapping: .nearest
                )
                .padding(.horizontal, 18)
                if classes.isEmpty {
                    if isSearching {
                        RoweIsometricEmptyStateView(
                            kind: .searchEmpty,
                            title: "No classes matched.",
                            subtitleHeadline: "Try another course or code.",
                            message: "Nothing in Classes matched \"\(searchText)\".",
                            actionTitle: "Clear Search",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            searchText = ""
                        }
                        .padding(.top, 36)
                    } else {
                        RoweIsometricEmptyStateView(
                            kind: .documents,
                            title: "No classes yet.",
                            subtitleHeadline: "Start your first course.",
                            message: "Each class is a living notebook that adds a fresh dated page every day you open it.",
                            actionTitle: "New Class",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            IOSHaptics.shared.tap()
                            onCreateClass()
                        }
                        .padding(.top, 36)
                    }
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(classes) { doc in
                            Button {
                                IOSHaptics.shared.tap()
                                IOSKeyboard.dismiss()
                                store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                if let cardLink { cardLink.open(doc.id, scope: cardScope, eligible: !doc.isLocked) { onOpenDoc(doc.id) } }
                                else { onOpenDoc(doc.id) }
                            } label: {
                                RoweClassCardView(document: doc)
                            }
                            .buttonStyle(RowePressScaleStyle())
                            .modifier(IOSDocumentCardSource(id: doc.id, scope: cardScope))
                            .contextMenu {
                                Section {
                                    Button(roweTitle: Text("Open Class"), symbol: "arrow.right.circle") {
                                        store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                        onOpenDoc(doc.id)
                                    }
                                    Button(roweTitle: Text("Customize Card…"), symbol: "paintbrush") {
                                        customizingClassDoc = doc
                                    }
                                    Button(roweTitle: Text("Rename…"), symbol: "pencil") {
                                        renameDraft = doc.title
                                        renamingDocId = doc.id
                                    }
                                    Button(roweTitle: Text(doc.isStarred ? "Unstar" : "Star"), symbol: doc.isStarred ? "star.slash" : "star") {
                                        store.toggleStarDocument(docId: doc.id)
                                    }
                                    Button(roweTitle: Text(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN"), symbol: doc.isLocked ? "lock.open" : "lock") {
                                        store.requestToggleLock(for: doc.id)
                                    }
                                }
                                Section {
                                    Button(roweTitle: Text("Move to Trash"), symbol: "trash", role: .destructive) {
                                        IOSHaptics.shared.destructive()
                                        store.moveDocumentToTrash(docId: doc.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
