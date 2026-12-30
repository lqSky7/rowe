import SwiftUI
import UIKit
import RoweCore

// MARK: - Expanding Floating Liquid Glass Search Bar (Dynamic Island Morph, 60/120fps)

struct IOSExpandableSearchBar: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Bindable var store: WorkspaceStore
    @Binding var progress: CGFloat
    @Binding var isExpanded: Bool
    let resolvedAccent: Color
    let contentHeight: CGFloat
    var safeAreaTop: CGFloat = 59
    var screenWidth: CGFloat = 393
    var onNavigateRoute: (IOSRoute, IOSTab?) -> Void
    var onOpenPin: (String) -> Void
    var onOpenCalendarItem: (IOSCalendarRowID) -> Void
    var onCommit: (@escaping () -> Void) -> Void
    var onCollapse: () -> Void

    @State private var searchText: String = ""
    @State private var focusTask: Task<Void, Never>?
    @State private var didGainInitialFocus: Bool = false
    @FocusState private var isFocused: Bool

    private let searchBarHeight: CGFloat = 52

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { store.settings.reduceAnimations || systemReduceMotion }

    private var contextDisplayName: String {
        store.tabTitle(for: store.currentDestination)
    }

    private var darkSurfaceAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: true))
    }

    private var items: [IOSQuickOpenItem] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            var list: [IOSQuickOpenItem] = [.newDocument]
            list.append(contentsOf: store.documentCards.filter { !$0.isTrashed }.prefix(8).map { .recentDoc($0) })
            return list
        }
        var list: [IOSQuickOpenItem] = store.contextualSearchResponse.hits.filter { store.allowsSearchHit($0) }.map { .searchHit($0) }
        if list.isEmpty {
            list.append(.createDoc(trimmed))
            list.append(.createTask(trimmed))
        }
        return list
    }

    private var hasDynamicIsland: Bool { safeAreaTop >= 51 }

    // Static gradient so Metal never reallocates gradient stops during open/close frames.
    private static let obsidianToClearGlass = LinearGradient(
        stops: [
            .init(color: .black, location: 0.00),
            .init(color: .black, location: 0.28),
            .init(color: .black.opacity(0.95), location: 0.52),
            .init(color: .black.opacity(0.82), location: 0.68),
            .init(color: .black.opacity(0.34), location: 0.84),
            .init(color: .black.opacity(0.06), location: 0.93),
            .init(color: .clear, location: 1.00)
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    var body: some View {
        let clamped = max(0, min(1, progress))
        let overPull = max(0, progress - 1)
        let islandWidth: CGFloat = 126
        let islandHeight: CGFloat = 37
        let islandTop: CGFloat = hasDynamicIsland ? 11 : max(8, safeAreaTop + 4)
        let expandedWidth: CGFloat = min(560, max(280, screenWidth - 20))
        let topIslandClearance: CGFloat = hasDynamicIsland ? 42 : 8
        let expandedHeight: CGFloat = max(240, contentHeight) + topIslandClearance + (reduceMotion ? 0 : overPull * 56)

        let currentWidth = reduceMotion ? expandedWidth : islandWidth + (expandedWidth - islandWidth) * clamped
        let currentHeight = reduceMotion ? expandedHeight : islandHeight + (expandedHeight - islandHeight) * clamped
        let currentCornerRadius: CGFloat = reduceMotion ? 44 : 18.5 + (44.0 - 18.5) * clamped
        let shape = RoundedRectangle(cornerRadius: currentCornerRadius, style: .continuous)

        ZStack(alignment: .top) {
            // 1. Optical crystal-clear Liquid Glass base (.glassEffect(.clear))
            ExpandableSearchClearGlassBase(
                cornerRadius: currentCornerRadius,
                reduceTransparency: reduceTransparency
            )

            // 2. Static obsidian-black-to-clear-glass veil (clear only at the bottom area)
            Self.obsidianToClearGlass
                .allowsHitTesting(false)

            // 3. Single-float GPU opacity veil that melts back to solid pitch black
            //    as the sheet retracts into the hardware Dynamic Island.
            Color.black
                .opacity(Double(1.0 - clamped))
                .allowsHitTesting(false)
        }
        // Keep the entire inner search header + ScrollView at FIXED expanded dimensions
        // clipped to the morphing container so UIKit ScrollView/TextField NEVER re-layout
        // during the open/close spring — guaranteeing locked 60/120fps frames.
        .overlay(alignment: .top) {
            fixedExpandedContent(topIslandClearance: topIslandClearance)
                .frame(width: expandedWidth, height: expandedHeight, alignment: .top)
                .opacity(isExpanded ? 1.0 : 0.0)
                .offset(y: isExpanded || reduceMotion ? 0 : -10)
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.22),
                    value: isExpanded
                )
                .environment(\.colorScheme, .dark)
        }
        .frame(width: currentWidth, height: currentHeight, alignment: .top)
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.14 * clamped),
                            .white.opacity(0.06 * clamped),
                            .white.opacity(0.26 * clamped)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .opacity(reduceMotion ? Double(clamped) : 1)
        .allowsHitTesting(isExpanded)
        .padding(.top, islandTop)
        .onChange(of: isExpanded) { _, expanded in
            focusTask?.cancel()
            if expanded {
                focusTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: reduceMotion ? 50_000_000 : 90_000_000)
                    guard !Task.isCancelled, isExpanded else { return }
                    isFocused = true
                }
            } else {
                didGainInitialFocus = false
                isFocused = false
                if !searchText.isEmpty {
                    searchText = ""
                }
            }
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                didGainInitialFocus = true
            } else if isExpanded && didGainInitialFocus {
                onCollapse()
            }
        }
        .onChange(of: searchText) { _, newValue in
            store.performContextualSearch(query: newValue)
        }
        .onDisappear {
            focusTask?.cancel()
            focusTask = nil
        }
    }

    private func fixedExpandedContent(topIslandClearance: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer().frame(height: topIslandClearance)

            searchBarHeader

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 0.5)
                .padding(.horizontal, 18)

            ScrollView(.vertical) {
                resultsListContent
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var resultsListContent: some View {
        let currentItems = items
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(currentItems.enumerated()), id: \.element.id) { index, item in
                rowView(for: item)

                if index < currentItems.count - 1 {
                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 0.5)
                        .padding(.leading, 54)
                        .padding(.trailing, 18)
                }
            }

            contextFooter
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 22)
        }
        .padding(.top, 4)
    }

    private var searchBarHeader: some View {
        HStack(spacing: 12) {
            RoweKineticIcon("magnifyingglass", size: 17, weight: .semibold, isActive: isFocused, authoredOnly: true)
                .foregroundStyle(.white.opacity(0.82))

            TextField(
                "",
                text: $searchText,
                prompt: Text("Search \(contextDisplayName)…").foregroundStyle(Color.white.opacity(0.46))
            )
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .tint(darkSurfaceAccent)
            .focused($isFocused)
            .submitLabel(.search)
            .onSubmit {
                if let first = items.first { activate(first) }
            }

            if isExpanded {
                Menu {
                    Section("Maximum Search Depth") {
                        ForEach(SearchMaxDepth.allCases, id: \.self) { depth in
                            Button {
                                store.updateSettings { $0.searchMaxDepth = depth }
                                store.performContextualSearch(query: searchText)
                            } label: {
                                IOSPackLabel(title: Text(depth.label), symbol: store.settings.searchMaxDepth == depth ? "checkmark" : "")
                            }
                        }
                    }
                    Toggle("Auto-Deepen", isOn: Binding(
                        get: { store.settings.searchAutoDeepen },
                        set: { val in
                            store.updateSettings { $0.searchAutoDeepen = val }
                            store.performContextualSearch(query: searchText)
                        }
                    ))
                    Button(roweTitle: Text("Clear Query Cache"), symbol: "trash") {
                        store.clearSearchCache()
                    }
                    Button(roweTitle: Text("Rebuild Index"), symbol: "arrow.clockwise") {
                        store.rebuildSearchIndex()
                    }
                } label: {
                    RoweIcon("slider.horizontal.3", size: 14, weight: .medium)
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
                .accessibilityLabel("Search options")

                RoweIconActionButton {
                    IOSHaptics.shared.tap()
                    if !searchText.isEmpty {
                        searchText = ""
                    } else {
                        isFocused = false
                        onCollapse()
                    }
                } label: { activation in
                    RoweKineticIcon("xmark", size: 12, weight: .bold, trigger: activation, authoredOnly: true)
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                }
                .accessibilityLabel(searchText.isEmpty ? "Close search" : "Clear search")
                .buttonStyle(RowePressScaleStyle())
            }
        }
        .padding(.horizontal, 18)
        .frame(height: searchBarHeight)
    }

    private var contextFooter: some View {
        HStack(spacing: 8) {
            IOSPackLabel(title: Text("Context: \(contextDisplayName)"), symbol: "scope")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)

            let activeLabel = searchText.trimmingCharacters(in: .whitespaces).isEmpty
                ? store.settings.searchMaxDepth.label
                : store.contextualSearchResponse.reachedDepth.label
            Text("·")
                .foregroundStyle(.white.opacity(0.38))
            Text(activeLabel)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.68))

            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty && store.contextualSearchResponse.servedFromCache {
                Text("Cached")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.74))
            }

            Spacer()
        }
        .shadow(color: .black.opacity(0.40), radius: 2, y: 1)
    }

    @ViewBuilder
    private func rowView(for item: IOSQuickOpenItem) -> some View {
        switch item {
        case .searchHit(let hit):
            searchRow(
                hit.title,
                icon: iconForHit(hit.kind),
                subtitle: hit.subtitle,
                badge: hit.scopeLabel,
                isPrimaryScope: hit.depthTier == .currentView
            ) { activate(item) }
        case .recentDoc(let doc):
            searchRow(doc.displayTitle, icon: "doc.text", subtitle: doc.previewSnippet, badge: nil, isPrimaryScope: false) {
                activate(item)
            }
        case .createDoc(let title):
            searchRow("Create \"\(title)\"", icon: "plus.circle", subtitle: "New document with this title", badge: nil, isPrimaryScope: false) {
                activate(item)
            }
        case .createTask(let title):
            searchRow("Add Task: \"\(title)\"", icon: "checkmark.square", subtitle: "Schedule for Today in Inbox", badge: nil, isPrimaryScope: false) {
                activate(item)
            }
        case .newDocument:
            searchRow("New Document", icon: "doc.badge.plus", subtitle: "Create blank page", badge: nil, isPrimaryScope: false) {
                activate(item)
            }
        }
    }

    private func iconForHit(_ kind: GlobalSearchHitKind) -> String {
        switch kind {
        case .document: "doc.text"
        case .block: "text.alignleft"
        case .task: "checkmark.square"
        case .habit: "repeat.circle"
        case .pin: "pin.fill"
        case .folder: "folder"
        case .tag: "number"
        case .connection: "cloud"
        case .sharedDocument: "person.2"
        case .settingsSection: "gearshape"
        }
    }

    private func searchRow(
        _ title: String,
        icon: String,
        subtitle: String,
        badge: String?,
        isPrimaryScope: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                RoweIcon(icon, size: 17, weight: .medium)
                    .foregroundStyle(isPrimaryScope ? darkSurfaceAccent : .white.opacity(0.72))
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isPrimaryScope ? darkSurfaceAccent : .white.opacity(0.50))
                }
            }
            .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func activate(_ item: IOSQuickOpenItem) {
        guard isExpanded else { return }
        isFocused = false
        onCommit { navigate(to: item) }
    }

    private func navigate(to item: IOSQuickOpenItem) {
        switch item {
        case .newDocument:
            let doc = store.createDocument(openImmediately: false)
            onNavigateRoute(.document(doc.id), nil)
        case .recentDoc(let doc):
            onNavigateRoute(.document(doc.id), nil)
        case .createDoc(let title):
            let doc = store.createDocument(title: title, openImmediately: false)
            onNavigateRoute(.document(doc.id), nil)
        case .createTask(let title):
            let task = store.addInboxTask(title: title, scheduleDate: Date())
            onOpenCalendarItem(.task(task.block.id))
        case .searchHit(let hit):
            switch hit.kind {
            case .document(let docId):
                onNavigateRoute(.document(docId), nil)
            case .block(let docId, let blockId):
                store.activeBlockId = blockId
                onNavigateRoute(.document(docId), nil)
            case .task(_, let blockID):
                onOpenCalendarItem(.task(blockID))
            case .pin(let pinId):
                onOpenPin(pinId)
            case .habit(let habitId):
                onOpenCalendarItem(.habit(habitId))
            case .folder(let folderId):
                onNavigateRoute(.allDocs(folderId: folderId, title: hit.title, isTrash: false), .home)
            case .tag(let tagName):
                onNavigateRoute(.allDocs(folderId: nil, title: "#\(tagName)", isTrash: false, initialSearch: "#\(tagName)"), .home)
            case .connection:
                onNavigateRoute(.connections, .home)
            case .sharedDocument:
                onNavigateRoute(.sharedWithMe, .home)
            case .settingsSection:
                onNavigateRoute(.settings, .home)
            }
        }
    }
}

private struct ExpandableSearchClearGlassBase: View {
    let cornerRadius: CGFloat
    let reduceTransparency: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *), !reduceTransparency {
            Color.clear
                .glassEffect(.clear, in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
        }
    }
}

// MARK: - Calendar result identity and lazy-row readiness

enum IOSCalendarRowID: Hashable { case task(String), habit(String) }
struct IOSCalendarSearchAnchor: Hashable {
    let item: IOSCalendarRowID
    let day: Date
}
struct IOSCalendarSearchRequest: Equatable {
    let ticket = UUID()
    let anchor: IOSCalendarSearchAnchor
    let isFinished: Bool
}

/// Per window and transient: a Quick Open result is not a persisted route/editor request.
@MainActor @Observable final class IOSCalendarSearchReveal {
    private(set) var request: IOSCalendarSearchRequest?
    private(set) var missing = false

    func select(_ item: IOSCalendarRowID, from store: WorkspaceStore) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let day: Date
        let finished: Bool
        switch item {
        case .task(let id):
            guard let task = store.allTasks().first(where: { $0.block.id == id }) else {
                request = nil; missing = true; return
            }
            finished = (task.block.task?.state ?? .pending) != .pending
            day = WorkspaceNavigationPolicy.taskDisplayDay(scheduled: task.block.task?.scheduleDate,
                    pending: !finished, today: today, calendar: calendar)
        case .habit(let id):
            guard let habit = store.allHabits().first(where: { $0.id == id }) else {
                request = nil; missing = true; return
            }
            day = today
            finished = habit.habitMetadata?.isCompleted(on: today) ?? false
        }
        missing = false
        request = IOSCalendarSearchRequest(anchor: .init(item: item, day: day), isFinished: finished)
    }
}

struct IOSCalendarVisibleSearchTicket: PreferenceKey {
    static let defaultValue: UUID? = nil
    static func reduce(value: inout UUID?, nextValue: () -> UUID?) {
        if let next = nextValue() { value = next }
    }
}

/// Only the exact (row, day) emits a readiness receipt. Recurring habits can occur on several days.
struct IOSCalendarSearchMarker: ViewModifier {
    let anchor: IOSCalendarSearchAnchor
    let request: IOSCalendarSearchRequest?
    let focus: AccessibilityFocusState<IOSCalendarSearchAnchor?>.Binding

    func body(content: Content) -> some View {
        let selected = request?.anchor == anchor
        content
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.09))
                }
            }
            .id(anchor)
            .accessibilityFocused(focus, equals: anchor)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .preference(key: IOSCalendarVisibleSearchTicket.self, value: selected ? request?.ticket : nil)
    }
}
