import SwiftUI
import RoweCore

struct IOSClassesView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let zoomNamespace: Namespace.ID
    var onOpenDoc: (String) -> Void
    var onOpenSettings: @MainActor () -> Void
    var onCreateClass: () -> Void

    private enum ClassSortOption: String, CaseIterable { case recent = "Recently Updated", title = "Title (A–Z)", starred = "Starred First" }

    @State private var searchText: String = ""
    @State private var sortOption: ClassSortOption = .recent
    @State private var showSortGlassMenu: Bool = false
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

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                                onOpenDoc(doc.id)
                            } label: {
                                RoweClassCardView(document: doc)
                            }
                            .buttonStyle(RowePressScaleStyle())
                            .matchedTransitionSource(id: "doc-\(doc.id)", in: zoomNamespace)
                            .contextMenu {
                                Section {
                                    Button("Open Class", systemImage: "arrow.right.circle") {
                                        store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                        onOpenDoc(doc.id)
                                    }
                                    Button("Customize Card…", systemImage: "paintbrush") {
                                        customizingClassDoc = doc
                                    }
                                    Button("Rename…", systemImage: "pencil") {
                                        renameDraft = doc.title
                                        renamingDocId = doc.id
                                    }
                                    Button(doc.isStarred ? "Unstar" : "Star", systemImage: doc.isStarred ? "star.slash" : "star") {
                                        store.toggleStarDocument(docId: doc.id)
                                    }
                                    Button(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN", systemImage: doc.isLocked ? "lock.open" : "lock") {
                                        store.requestToggleLock(for: doc.id)
                                    }
                                }
                                Section {
                                    Button("Move to Trash", systemImage: "trash", role: .destructive) {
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
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
        .navigationTitle("Classes")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search classes")
        .overlay(alignment: .topTrailing) {
            let menuSpring: Animation = store.settings.reduceAnimations
                ? .easeInOut(duration: 0.16)
                : .interactiveSpring(response: 0.52, dampingFraction: 0.78)
            ZStack(alignment: .topTrailing) {
                if showSortGlassMenu {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(menuSpring) { showSortGlassMenu = false }
                        }
                }
                if showSortGlassMenu {
                    IOSExpandableGlassMenu(
                        alignment: .topTrailing,
                        progress: showSortGlassMenu ? 1 : 0,
                        labelSize: CGSize(width: 40, height: 40),
                        cornerRadius: 20
                    ) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Sort Classes")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    IOSHaptics.shared.tap()
                                    withAnimation(menuSpring) { showSortGlassMenu = false }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(Color.primary.opacity(0.08)))
                                }
                                .buttonStyle(.plain)
                            }
                            ForEach(ClassSortOption.allCases, id: \.self) { option in
                                let isSelected = sortOption == option
                                Button {
                                    IOSHaptics.shared.tap()
                                    withAnimation(menuSpring) {
                                        sortOption = option
                                        showSortGlassMenu = false
                                    }
                                } label: {
                                    HStack {
                                        Text(option.rawValue)
                                            .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark)))
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Color.primary.opacity(0.08) : .clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                        .frame(width: 224)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 40, height: 40)
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 14)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topTrailing)))
                }
            }
            .animation(menuSpring, value: showSortGlassMenu)
        }
        .toolbar {
            iosSettingsAvatarToolbarItem(
                space: store.space,
                syncPulseId: store.syncPulseId,
                syncPulseDirection: store.syncPulseDirection,
                zoomNamespace: zoomNamespace,
                action: onOpenSettings
            )
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    IOSHaptics.shared.tap()
                    withAnimation(store.settings.reduceAnimations ? .easeInOut(duration: 0.16) : .interactiveSpring(response: 0.52, dampingFraction: 0.78)) {
                        showSortGlassMenu.toggle()
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                Button {
                    IOSHaptics.shared.tap()
                    onCreateClass()
                } label: {
                    Image(systemName: "plus")
                }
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
}
