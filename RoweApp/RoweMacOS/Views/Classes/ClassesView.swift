import SwiftUI
import RoweCore

struct ClassesView: View {
    @Bindable var store: WorkspaceStore
    @State private var searchText: String = ""
    @State private var isSearchExpanded: Bool = false
    @State private var showNewClassSheet: Bool = false
    @State private var customizingClassDoc: RoweDocument? = nil
    @State private var hoveredClassId: String? = nil
    @State private var renamingDocId: String? = nil
    @State private var renameDraft: String = ""

    private var filteredClasses: [RoweDocument] {
        let base = store.classDocuments.sorted { $0.updatedAt > $1.updatedAt }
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

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GlassCircleButton(systemImage: "plus", helpText: "New Class") {
                    showNewClassSheet = true
                }

                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("Classes")
                        .font(.system(size: 16, weight: .semibold))
                    if !classes.isEmpty {
                        Text("\(classes.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }

                Spacer()

                if isSearchExpanded {
                    HStack(spacing: 6) {
                        RoweIcon("magnifyingglass", size: 12)
                            .foregroundStyle(.secondary)
                        TextField("Filter classes…", text: $searchText)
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
                            .buttonStyle(.plain)
                        }
                    }
                    .roweGlassInput(cornerRadius: 16)
                    .transition(.roweUnblur)
                }

                GlassCircleButton(systemImage: "magnifyingglass", helpText: "Filter Classes") {
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        isSearchExpanded.toggle()
                    }
                }
            }
            .padding(.leading, store.isLeftSidebarVisible ? 20 : 58)
            .padding(.trailing, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .animation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: store.isLeftSidebarVisible)

            if classes.isEmpty {
                VStack {
                    Spacer()
                    if isSearching {
                        RoweIsometricEmptyStateView(
                            kind: .searchEmpty,
                            title: "No classes matched.",
                            subtitleHeadline: "Try another course or code.",
                            message: "Nothing in Classes matched \"\(searchText)\".",
                            actionTitle: "Clear Filter",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            searchText = ""
                        }
                    } else {
                        RoweIsometricEmptyStateView(
                            kind: .documents,
                            title: "No classes yet.",
                            subtitleHeadline: "Start your first course.",
                            message: "Each class is a living notebook that adds a fresh dated page every day you open it.",
                            actionTitle: "New Class",
                            isPaused: store.settings.reduceAnimations
                        ) {
                            showNewClassSheet = true
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 290, maximum: 390), spacing: 18)],
                        spacing: 18
                    ) {
                        ForEach(classes) { doc in
                            Button {
                                HapticsManager.shared.tap()
                                store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                store.navigate(to: .document(doc.id))
                            } label: {
                                RoweClassCardView(document: doc)
                            }
                            .buttonStyle(RowePressScaleButtonStyle())
                            .roweTactileCard(isHovered: hoveredClassId == doc.id, reduceMotion: store.settings.reduceAnimations)
                            .onHover { hovering in
                                hoveredClassId = hovering ? doc.id : (hoveredClassId == doc.id ? nil : hoveredClassId)
                            }
                            .contextMenu {
                                Button("Open Class") {
                                    store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                    store.navigate(to: .document(doc.id))
                                }
                                Button("Open in New Tab") {
                                    store.ensureDailyClassPageIfNeeded(docId: doc.id)
                                    store.openNewTab(destination: .document(doc.id))
                                }
                                Button("Customize Card…") {
                                    customizingClassDoc = doc
                                }
                                Button("Rename…") {
                                    renameDraft = doc.title
                                    renamingDocId = doc.id
                                }
                                Divider()
                                Button(doc.isStarred ? "Unstar" : "Star") {
                                    store.toggleStarDocument(docId: doc.id)
                                }
                                Button(doc.isLocked ? "Unlock / Re-lock" : "Lock with PIN") {
                                    store.requestToggleLock(for: doc.id)
                                }
                                Divider()
                                Button("Move to Trash", role: .destructive) {
                                    HapticsManager.shared.destructive()
                                    store.moveDocumentToTrash(docId: doc.id)
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .sheet(isPresented: $showNewClassSheet) {
            RoweClassEditorSheet(
                existingDoc: nil,
                onSave: { title, style in
                    showNewClassSheet = false
                    _ = store.createClassDocument(title: title, cardStyle: style, openImmediately: true)
                },
                onCancel: {
                    showNewClassSheet = false
                }
            )
            .frame(width: 440)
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
            .frame(width: 440)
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
