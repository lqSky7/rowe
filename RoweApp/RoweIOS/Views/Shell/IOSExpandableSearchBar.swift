import SwiftUI
import UIKit
import RoweCore

// MARK: - Expanding Floating Liquid Glass Search Bar

struct IOSExpandableSearchBar: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    @Bindable var store: WorkspaceStore
    @Binding var progress: CGFloat
    @Binding var isExpanded: Bool
    let resolvedAccent: Color
    let contentHeight: CGFloat
    var safeAreaTop: CGFloat = 59
    var screenWidth: CGFloat = 393
    var onNavigateRoute: (IOSRoute, IOSTab?) -> Void
    var onOpenPin: (String) -> Void
    var onCollapse: () -> Void

    @State private var searchText: String = ""
    @State private var focusTask: Task<Void, Never>?
    @State private var didGainInitialFocus: Bool = false
    @FocusState private var isFocused: Bool

    private let searchBarHeight: CGFloat = 48

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var contextDisplayName: String {
        store.tabTitle(for: store.currentDestination)
    }

    private var items: [IOSQuickOpenItem] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            var list: [IOSQuickOpenItem] = [.newDocument]
            list.append(contentsOf: store.visibleDocuments.filter { !$0.isTrashed }.prefix(8).map { .recentDoc($0) })
            return list
        }
        var list: [IOSQuickOpenItem] = store.contextualSearchResponse.hits.map { .searchHit($0) }
        if list.isEmpty {
            list.append(.createDoc(trimmed))
            list.append(.createTask(trimmed))
        }
        return list
    }

    private var darkSurfaceAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: true))
    }

    private var hasDynamicIsland: Bool { safeAreaTop >= 51 }

    var body: some View {
        let clamped = max(0, min(1, progress))
        let overPull = max(0, progress - 1)
        let islandWidth: CGFloat = 126
        let islandHeight: CGFloat = 37
        let islandTop: CGFloat = hasDynamicIsland ? 11 : max(8, safeAreaTop + 4)
        let expandedWidth: CGFloat = min(560, max(280, screenWidth - 24))
        let expandedHeight: CGFloat = max(180, contentHeight) + (hasDynamicIsland ? 42 : 8) + overPull * 64

        let currentWidth = islandWidth + (expandedWidth - islandWidth) * clamped
        let currentHeight = islandHeight + (expandedHeight - islandHeight) * clamped
        let currentCornerRadius: CGFloat = 18.5 + (34.0 - 18.5) * clamped
        let contentOpacity = Double(pow(clamped, 1.8))
        let shape = RoundedRectangle(cornerRadius: currentCornerRadius, style: .continuous)

        ZStack(alignment: .top) {
            // 1. Optical crystal-clear Liquid Glass base (.glassEffect(.clear))
            ExpandableSearchClearGlassBase(
                cornerRadius: currentCornerRadius,
                reduceTransparency: reduceTransparency
            )

            // 2. Deep almost-black vertical veil fading to transparent clear glass
            //    ONLY across the bottom area of the menu. While collapsing back into
            //    the Dynamic Island (clamped -> 0), all stops interpolate smoothly to solid black.
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.28),
                    .init(color: .black.opacity(0.95 * clamped + (1.0 - clamped)), location: 0.52),
                    .init(color: .black.opacity(0.84 * clamped + (1.0 - clamped)), location: 0.69),
                    .init(color: .black.opacity(0.36 * clamped + (1.0 - clamped)), location: 0.84),
                    .init(color: .black.opacity(0.08 * clamped + (1.0 - clamped)), location: 0.93),
                    .init(color: .black.opacity(1.0 - clamped), location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            // 3. Search bar & results
            resultsContainer(clamped: clamped)
                .opacity(contentOpacity)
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
                            .white.opacity(0.07 * clamped),
                            .white.opacity(0.24 * clamped)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .shadow(color: .black.opacity(0.38 * clamped), radius: 22, y: 10)
        .allowsHitTesting(isExpanded)
        .padding(.top, islandTop)
        .geometryGroup()
            .onChange(of: isExpanded) { _, expanded in
                focusTask?.cancel()
                if expanded {
                    // Slight delay so keyboard presentation doesn't stall the bouncy expansion spring
                    focusTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: reduceMotion ? 70_000_000 : 150_000_000)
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

    @ViewBuilder
    private func resultsContainer(clamped: CGFloat) -> some View {
        let topIslandClearance: CGFloat = (hasDynamicIsland ? 40 : 6) * clamped
        if #available(iOS 26.0, *) {
            ScrollView(.vertical) {
                resultsListContent
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Spacer().frame(height: topIslandClearance)
                    searchBarHeader
                }
                .background(
                    LinearGradient(
                        colors: [.black, .black.opacity(0.92), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollDismissesKeyboard(.interactively)
        } else {
            VStack(spacing: 0) {
                Spacer().frame(height: topIslandClearance)
                searchBarHeader
                if isExpanded {
                    Divider().opacity(0.2)
                    ScrollView(.vertical) {
                        resultsListContent
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var resultsListContent: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                rowView(for: item)
            }

            contextFooter
                .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        // Stay clean frosted glass while pulling; reveal rows smoothly once locked open
        .opacity(isExpanded ? 1.0 : 0.0)
        .offset(y: isExpanded ? 0 : 10)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.86),
            value: isExpanded
        )
    }

    private var searchBarHeader: some View {
        HStack(spacing: 10) {
            RoweIcon("magnifyingglass", size: 15.5, weight: .semibold)
                .foregroundStyle(isExpanded ? Color.white : Color.white.opacity(0.72))

            TextField(
                "",
                text: $searchText,
                prompt: Text("Search \(contextDisplayName)…").foregroundStyle(Color.white.opacity(0.54))
            )
            .font(.system(size: 16, weight: .medium))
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
                                Label(depth.label, systemImage: store.settings.searchMaxDepth == depth ? "checkmark" : "")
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
                    Button("Clear Query Cache", systemImage: "trash") {
                        store.clearSearchCache()
                    }
                    Button("Rebuild Index", systemImage: "arrow.clockwise") {
                        store.rebuildSearchIndex()
                    }
                } label: {
                    RoweIcon("slider.horizontal.3", size: 13.5, weight: .medium)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                }

                Button {
                    IOSHaptics.shared.tap()
                    if !searchText.isEmpty {
                        searchText = ""
                    } else {
                        onCollapse()
                    }
                } label: {
                    RoweIcon("xmark", size: 11.5, weight: .bold)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(RowePressScaleStyle())
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: searchBarHeight)
    }

    private var contextFooter: some View {
        HStack(spacing: 8) {
            Label("Context: \(contextDisplayName)", systemImage: "scope")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)

            let activeLabel = searchText.trimmingCharacters(in: .whitespaces).isEmpty
                ? store.settings.searchMaxDepth.label
                : store.contextualSearchResponse.reachedDepth.label
            Text("·")
                .foregroundStyle(.white.opacity(0.45))
            Text(activeLabel)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.76))

            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty && store.contextualSearchResponse.servedFromCache {
                Text("Cached")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.black.opacity(0.32)))
            }

            Spacer()
        }
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 10)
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
            HStack(spacing: 12) {
                RoweIcon(icon, size: 14, weight: .medium)
                    .foregroundStyle(isPrimaryScope ? darkSurfaceAccent : .white.opacity(0.76))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isPrimaryScope ? darkSurfaceAccent.opacity(0.18) : Color.white.opacity(0.10))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isPrimaryScope ? darkSurfaceAccent : .white.opacity(0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(isPrimaryScope ? darkSurfaceAccent.opacity(0.18) : Color.white.opacity(0.10))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.32))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func activate(_ item: IOSQuickOpenItem) {
        onCollapse()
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
            _ = store.addInboxTask(title: title, scheduleDate: Date())
            onNavigateRoute(.allDocs(folderId: nil, title: "All Docs", isTrash: false), .calendar)
        case .searchHit(let hit):
            switch hit.kind {
            case .document(let docId):
                onNavigateRoute(.document(docId), nil)
            case .block(let docId, let blockId):
                store.activeBlockId = blockId
                onNavigateRoute(.document(docId), nil)
            case .task(let docId, _):
                if let doc = store.document(for: docId), !doc.isHiddenTaskDocument {
                    onNavigateRoute(.document(docId), nil)
                } else {
                    onNavigateRoute(.allDocs(folderId: nil, title: "All Docs", isTrash: false), .calendar)
                }
            case .pin(let pinId):
                onOpenPin(pinId)
            case .habit(let habitId):
                store.highlightedHabitId = habitId
                onNavigateRoute(.allDocs(folderId: nil, title: "All Docs", isTrash: false), .calendar)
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
