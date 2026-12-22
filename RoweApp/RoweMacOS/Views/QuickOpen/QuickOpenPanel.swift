import AppKit
import SwiftUI
import RoweCore

private enum QuickOpenItem: Identifiable {
    case searchHit(GlobalSearchHit)
    case recentDoc(RoweDocument)
    case createDoc(String)
    case createTask(String)
    case newDocument

    var id: String {
        switch self {
        case .searchHit(let h): return "hit-\(h.id)"
        case .recentDoc(let d): return "doc-\(d.id)"
        case .createDoc(let q): return "create-doc-\(q)"
        case .createTask(let q): return "create-task-\(q)"
        case .newDocument: return "action-new-doc"
        }
    }
}

/// Global Cmd+K contextual search palette powered by SearchIndexActor's inverted index,
/// LRU cache, and 3-tier deepening (Current View -> Related -> Everything).
struct QuickOpenPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var visibleResultIDs: Set<String> = []
    @State private var keyboardPointerLocation: NSPoint?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var keyMonitor: Any?
    @FocusState private var isFocused: Bool
    @Namespace private var quickOpenNS
    @State private var selectionTrigger: Int = 0

    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private var contextDisplayName: String {
        store.tabTitle(for: store.currentDestination)
    }

    private var items: [QuickOpenItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            var list: [QuickOpenItem] = [.newDocument]
            list.append(contentsOf: store.visibleDocuments.map(store.cardPresentation(for:)).filter { !$0.isTrashed }.prefix(8).map { .recentDoc($0) })
            return list
        }

        var list: [QuickOpenItem] = store.contextualSearchResponse.hits.filter { store.allowsSearchHit($0) }.map { .searchHit($0) }
        if list.isEmpty {
            list.append(.createDoc(trimmed))
            list.append(.createTask(trimmed))
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                RoweKineticIcon("magnifyingglass", size: 16, trigger: selectionTrigger, reduceMotion: reduceMotion)
                    .foregroundStyle(.secondary)
                TextField("Search \(contextDisplayName) or anything…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isFocused)
                    .onSubmit {
                        activateSelected()
                    }
                Button {
                    HapticsManager.shared.tap()
                    store.isQuickOpenPresented = false
                } label: {
                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(14)

            // Context & search depth status strip
            HStack(spacing: 8) {
                Label("Context: \(contextDisplayName)", systemImage: "scope")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    let reached = store.contextualSearchResponse.reachedDepth
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text("Depth: \(reached.label)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(reached == .currentView ? Color.accentColor : .secondary)

                    if store.contextualSearchResponse.servedFromCache {
                        Text("Cached")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }

                Spacer()

                Text("Max: \(store.settings.searchMaxDepth.label)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            Divider().opacity(0.3)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        let currentItems = items
                        ForEach(Array(currentItems.enumerated()), id: \.element.id) { idx, item in
                            rowView(for: item, isSelected: idx == selectedIndex)
                                .id(item.id)
                                .onContinuousHover { phase in
                                    guard case .active = phase,
                                          keyboardPointerLocation != NSEvent.mouseLocation else { return }
                                    keyboardPointerLocation = nil
                                    guard selectedIndex != idx else { return }
                                    selectedIndex = idx
                                }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(8)
                }
                .frame(maxHeight: 370)
                .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.99) {
                    visibleResultIDs = Set($0)
                }
                .onAppear { installKeyMonitor(proxy: proxy) }
            }
        }
        .frame(width: 560)
        .roweGlassRoundedRect(radius: 18)
        .onAppear {
            selectedIndex = 0
            selectionTrigger += 1
            isFocused = true
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: query) { _, newValue in
            selectedIndex = 0
            store.performContextualSearch(query: newValue)
        }
    }

    @ViewBuilder
    private func rowView(for item: QuickOpenItem, isSelected: Bool) -> some View {
        switch item {
        case .searchHit(let hit):
            quickJumpRow(
                hit.title,
                icon: iconForHit(hit.kind),
                subtitle: hit.subtitle,
                badge: hit.scopeLabel,
                isPrimaryScope: hit.depthTier == .currentView,
                isSelected: isSelected
            ) {
                activate(item)
            }
        case .recentDoc(let doc):
            quickJumpRow(doc.displayTitle, icon: "doc.text", subtitle: doc.previewSnippet, badge: nil, isPrimaryScope: false, isSelected: isSelected) {
                activate(item)
            }
        case .createDoc(let title):
            quickJumpRow("Create \"\(title)\"", icon: "plus.circle", subtitle: "New document with this title", badge: nil, isPrimaryScope: false, isSelected: isSelected) {
                activate(item)
            }
        case .createTask(let title):
            quickJumpRow("Add Task: \"\(title)\"", icon: "checkmark.square", subtitle: "Schedule for Today in Inbox", badge: nil, isPrimaryScope: false, isSelected: isSelected) {
                activate(item)
            }
        case .newDocument:
            quickJumpRow("New Document", icon: "doc.badge.plus", subtitle: "Create blank page", badge: "⌘N", isPrimaryScope: false, isSelected: isSelected) {
                activate(item)
            }
        }
    }

    private func iconForHit(_ kind: GlobalSearchHitKind) -> String {
        switch kind {
        case .document: return "doc.text"
        case .block: return "text.alignleft"
        case .task: return "checkmark.square"
        case .habit: return "repeat.circle"
        case .pin: return "pin.fill"
        case .folder: return "folder"
        case .tag: return "number"
        case .connection: return "cloud"
        case .sharedDocument: return "person.2"
        case .settingsSection: return "gearshape"
        }
    }

    private func quickJumpRow(
        _ title: String,
        icon: String,
        subtitle: String,
        badge: String?,
        isPrimaryScope: Bool,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticsManager.shared.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                RoweKineticIcon(icon, size: 13.5, isActive: isSelected, reduceMotion: reduceMotion)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: isPrimaryScope ? .semibold : .regular))
                        .foregroundStyle(isPrimaryScope ? Color.accentColor : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(isPrimaryScope ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.11))
                        .matchedGeometryEffect(id: "quickOpenActivePill", in: quickOpenNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func activateSelected() {
        let current = items
        guard !current.isEmpty else { return }
        let idx = min(max(0, selectedIndex), current.count - 1)
        activate(current[idx])
    }

    private func activate(_ item: QuickOpenItem) {
        HapticsManager.shared.tap()
        store.isQuickOpenPresented = false
        switch item {
        case .searchHit(let hit):
            switch hit.kind {
            case .document(let docId):
                store.navigate(to: .document(docId))
            case .block(let docId, let blockId):
                store.navigate(to: .document(docId))
                store.activeBlockId = blockId
            case .task(let docId, let blockId):
                if let resolved = store.allTasks().first(where: { $0.documentId == docId && $0.block.id == blockId }) {
                    store.activeTaskEditor = .edit(resolved)
                } else {
                    store.navigate(to: .document(docId))
                }
            case .pin(let pinId):
                store.highlightedPinId = pinId
                store.navigate(to: .pinboard)
            case .habit(let habitId):
                store.highlightedHabitId = habitId
                store.navigate(to: .calendar)
            case .folder(let folderId):
                store.navigate(to: .folder(folderId))
            case .tag(let name):
                store.navigate(to: .tag(name))
            case .connection:
                store.navigate(to: .connections)
            case .sharedDocument:
                store.navigate(to: .sharedWithMe)
            case .settingsSection(let sectionId):
                store.selectedSettingsSectionId = sectionId
                store.navigate(to: .settings)
            }
        case .recentDoc(let doc):
            store.navigate(to: .document(doc.id))
        case .createDoc(let title):
            store.createDocument(title: title)
        case .createTask(let title):
            _ = store.addInboxTask(title: title, scheduleDate: Calendar.current.startOfDay(for: Date()))
        case .newDocument:
            store.createDocument()
        }
    }

    private func moveSelection(_ step: Int, proxy: ScrollViewProxy) {
        let results = items
        guard let move = WorkspaceNavigationPolicy.paletteStep(from: selectedIndex, by: step,
            ids: results.map(\.id), visible: visibleResultIDs) else { return }
        keyboardPointerLocation = NSEvent.mouseLocation
        selectedIndex = move.index
        guard let id = move.revealID else { return }
        // No anchor: move the minimum distance needed, never recenter a visible row.
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            proxy.scrollTo(id)
        }
    }

    private func installKeyMonitor(proxy: ScrollViewProxy) {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: // Escape
                HapticsManager.shared.tap()
                store.isQuickOpenPresented = false
                return nil
            case 126: // Up Arrow
                moveSelection(-1, proxy: proxy)
                HapticsManager.shared.tap()
                return nil
            case 125: // Down Arrow
                moveSelection(1, proxy: proxy)
                HapticsManager.shared.tap()
                return nil
            case 36, 76: // Return / Enter
                activateSelected()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
