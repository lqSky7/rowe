import SwiftUI
import UIKit
import RoweCore

enum IOSTab: Int, CaseIterable, Hashable {
    case home = 0
    case classes = 1
    case pinboard = 2
    case calendar = 3
    case events = 4

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .classes: "books.vertical.fill"
        case .pinboard: "pin.fill"
        case .calendar: "checklist"
        case .events: "calendar"
        }
    }

    var label: String {
        switch self {
        case .home: "Home"
        case .classes: "Classes"
        case .pinboard: "Pinboard"
        case .calendar: "Tasks"
        case .events: "Calendar"
        }
    }
}

enum IOSRoute: Hashable, Codable {
    case allDocs(folderId: String?, title: String, isTrash: Bool, initialSearch: String? = nil)
    case document(String)
    case cardDocument(String, source: String)
    case settings
    case achievements
    case connections
    case sharedWithMe
}

private extension IOSRoute {
    var documentIdentity: String? {
        switch self {
        case .document(let id), .cardDocument(let id, _): id
        default: nil
        }
    }
    var documentSourceID: String? {
        if case .cardDocument(_, let source) = self { return source }
        return nil
    }
}

private enum IOSNavigationPersistence {
    private static let tabKey = "rowe.ios.lastSelectedTab"
    private static let homePathKey = "rowe.ios.lastHomePath"
    private static let classesPathKey = "rowe.ios.lastClassesPath"
    private static let pinboardPathKey = "rowe.ios.lastPinboardPath"
    private static let calendarPathKey = "rowe.ios.lastCalendarPath"
    private static let eventsPathKey = "rowe.ios.lastEventsPath"

    static func loadTab() -> IOSTab {
        let raw = UserDefaults.standard.integer(forKey: tabKey)
        return IOSTab(rawValue: raw) ?? .home
    }

    static func saveTab(_ tab: IOSTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: tabKey)
    }

    private struct StoredRoute: Decodable {
        let value: IOSRoute?
        init(from decoder: Decoder) { value = try? IOSRoute(from: decoder) }
    }

    static func loadPath(for tab: IOSTab) -> [IOSRoute] {
        let key: String = switch tab {
        case .home: homePathKey
        case .classes: classesPathKey
        case .pinboard: pinboardPathKey
        case .calendar: calendarPathKey
        case .events: eventsPathKey
        }
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([StoredRoute].self, from: data) else {
            return []
        }
        // A previous window's namespace cannot be a source in this one.
        var path: [IOSRoute] = []
        for element in decoded {
            // Unknown (e.g. newer app version) or malformed route: keep each
            // valid ancestor, never silently reparent the remainder.
            guard let route = element.value else { break }
            if case .cardDocument(let id, _) = route { path.append(.document(id)) }
            else { path.append(route) }
        }
        return path
    }

    static func savePath(_ path: [IOSRoute], for tab: IOSTab) {
        let key: String = switch tab {
        case .home: homePathKey
        case .classes: classesPathKey
        case .pinboard: pinboardPathKey
        case .calendar: calendarPathKey
        case .events: eventsPathKey
        }
        if let data = try? JSONEncoder().encode(path) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

private struct ConditionalGlassMorphID: ViewModifier {
    let enabled: Bool
    let id: String
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.roweIOSGlassMorphID(id, in: namespace)
        } else {
            content
        }
    }
}

/// Root iOS shell:
/// - Native `CompactTabBarController` (`UITabBarController`) with constrained `tabBar.frame`
///   to preserve native Liquid Glass material and droplet animations on bottom-left
/// - Floating Liquid Glass circular '+' button on bottom-right
/// - Full-screen GlassGlow Onboarding on first launch, plus Login & PIN Lock overlays.
struct IOSRootShellView: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable var store: WorkspaceStore

    @State private var navigationPrepared = false
    @State private var selectedTab: IOSTab = IOSNavigationPersistence.loadTab()
    @State private var homePath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .home)
    @State private var classesPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .classes)
    @State private var pinboardPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .pinboard)
    @State private var calendarPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .calendar)
    @State private var eventsPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .events)
    @State private var showQuickAddSheet = false
    @State private var showPinQuickAddSheet = false
    @State private var showNewClassSheet = false
    @State private var quickAddDefaultDate: Date = Calendar.current.startOfDay(for: Date())
    @State private var editingTaskItem: ResolvedTaskItem? = nil
    @State private var tabBarPillRect: CGRect = .zero
    @State private var keyboardHeight: CGFloat = 0
    @State private var lastKnownKeyboardHeight: CGFloat = 312
    @State private var liveComposerFrame: CGRect = .zero
    @State private var composerDragOffsetY: CGFloat = 0
    @State private var composerDismissOpacity: Double = 1.0
    @State private var isDismissingComposerBySwipe: Bool = false
    @State private var searchDragOffsetY: CGFloat = 0
    @State private var searchDismissOpacity: Double = 1.0
    @State private var isDismissingSearchBySwipe: Bool = false
    @Bindable private var searchCoordinator = IOSExpandableSearchCoordinator.shared
    @Bindable private var bottomBarCoordinator = IOSBottomBarCoordinator.shared
    @State private var calendarSearch = IOSCalendarSearchReveal()
    @State private var flightCoordinator = IOSTaskFlightCoordinator()
    @State private var downsyncWaveCoordinator = IOSDownsyncWaveCoordinator()
    @State private var pinBubbleCoordinator = IOSPinBubbleCoordinator()
    @State private var taskBubbleCoordinator = IOSCalendarTaskBubbleCoordinator()
    @State private var showOnboarding: Bool = !UserDefaults.standard.bool(forKey: "rowe.hasCompletedOnboarding")
    @State private var measuredTopSafeArea: CGFloat = 59
    @Namespace private var composerMorphNS

    private var preferredScheme: ColorScheme? {
        switch store.settings.appearanceMode {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    private var isDarkMode: Bool {
        (preferredScheme ?? systemColorScheme) == .dark
    }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDarkMode))
    }

    private var visibleTabs: [IOSTab] {
        IOSTab.allCases.filter { tab in
            switch tab {
            case .classes: !store.settings.hideClassesTab
            case .events: !store.settings.hideCalendarTab
            default: true
            }
        }
    }

    private func ensureSelectedTabIsVisible() {
        let visible = visibleTabs
        guard !visible.contains(selectedTab) else { return }
        let wasInSettings = isInsideSettings
        if selectedTab == .classes {
            classesPath.removeAll()
        } else if selectedTab == .events {
            eventsPath.removeAll()
        }
        if wasInSettings && homePath.last != .settings {
            homePath.append(.settings)
        }
        selectedTab = visible.first ?? .home
    }

    private var activePath: [IOSRoute] {
        switch selectedTab {
        case .home: homePath
        case .classes: classesPath
        case .pinboard: pinboardPath
        case .calendar: calendarPath
        case .events: eventsPath
        }
    }

    private var isPinboardRootOpen: Bool {
        selectedTab == .pinboard && pinboardPath.isEmpty && !showOnboarding
    }

    private var isInsideDocument: Bool {
        if activePath.last?.documentIdentity != nil { return true }
        return false
    }

    private var isInsideSettings: Bool {
        if case .settings = activePath.last { return true }
        return false
    }

    private var shouldHideBottomControls: Bool {
        isInsideDocument || isInsideSettings || activePath.last == .achievements || store.isQuickOpenPresented
    }

    private var activeFolderIdForCreation: String? {
        if case .allDocs(let folderId, _, let isTrash, _) = activePath.last, !isTrash {
            return folderId
        }
        return nil
    }

    private var shouldHidePlusOnCurrentHomeRoute: Bool {
        if selectedTab == .events { return true }
        guard selectedTab == .home, let last = activePath.last else { return false }
        switch last {
        case .achievements, .connections, .sharedWithMe:
            return true
        case .allDocs(_, _, let isTrash, _):
            return isTrash
        default:
            return false
        }
    }

    private var isCalendarPageOpen: Bool {
        selectedTab == .calendar && calendarPath.isEmpty && !showOnboarding
    }

    private func currentWindowScreenHeight() -> CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active.screen.bounds.height
        }
        return scenes.first?.screen.bounds.height ?? 852
    }

    private func sanitizePersistedPaths() {
        func sanitize(_ path: [IOSRoute]) -> [IOSRoute] {
            // Do not reparent a child of a missing/deleted route onto the root.
            Array(path.prefix { route in
                switch route {
                case .document(let id), .cardDocument(let id, _):
                    guard let doc = store.document(for: id) else { return false }
                    return !doc.isTrashed && !doc.isHiddenPreferencesDocument
                case .allDocs(let folderId, _, _, _):
                    if let folderId { return store.folders.contains { $0.id == folderId } }
                    return true
                default:
                    return true
                }
            })
        }
        homePath = sanitize(homePath)
        classesPath = sanitize(classesPath)
        pinboardPath = sanitize(pinboardPath)
        calendarPath = sanitize(calendarPath)
        eventsPath = sanitize(eventsPath)
    }

    var body: some View {
        if navigationPrepared {
            shellWithSyncObservers
                .modifier(RoweAchievementUnlockNotice(store: store, enabled: !showOnboarding) {
                    selectedTab = .home
                    if homePath.last != .achievements { homePath.append(.achievements) }
                })
        } else {
            // No NavigationStack observes temporary paths and writes them back over
            // restored ones. Validate against the *loaded* local workspace first.
            RoweWorkspaceLaunchSurface(store: store)
                .onAppear {
                    let originalTab = selectedTab
                    let oldPaths = [homePath, classesPath, pinboardPath, calendarPath, eventsPath]
                    sanitizePersistedPaths()
                    ensureSelectedTabIsVisible()
                    if originalTab != selectedTab { IOSNavigationPersistence.saveTab(selectedTab) }
                    let paths = [homePath, classesPath, pinboardPath, calendarPath, eventsPath]
                    for (index, tab) in IOSTab.allCases.enumerated() where oldPaths[index] != paths[index] {
                        IOSNavigationPersistence.savePath(paths[index], for: tab)
                    }
                    showOnboarding = !store.settings.hasCompletedOnboarding
                    IOSHaptics.shared.isEnabled = store.settings.enableHaptics
                    syncStoreDestination(for: selectedTab)
                    navigationPrepared = true
                }
        }
    }

    private var shellWithModals: some View {
        shellZStack
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .preferredColorScheme(preferredScheme)
            .tint(resolvedAccent)
            .animation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: shouldHideBottomControls)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                handleKeyboardFrameChange(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if keyboardHeight > 0 {
                    let isOverlayActive = showQuickAddSheet || showPinQuickAddSheet || store.isQuickOpenPresented || flightCoordinator.activeFlight != nil || pinBubbleCoordinator.isOverlayActive || taskBubbleCoordinator.isOverlayActive
                    if isOverlayActive {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                            keyboardHeight = 0
                        }
                    } else {
                        var noAnim = Transaction()
                        noAnim.disablesAnimations = true
                        withTransaction(noAnim) {
                            keyboardHeight = 0
                        }
                    }
                }
            }
            .overlay {
                if showOnboarding {
                    RoweOnboardingView(
                        store: store,
                        onSignInRequested: { store.isLoginSheetPresented = true },
                        onFinish: {
                            withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                showOnboarding = false
                            }
                        }
                    )
                    .transition(.opacity)
                }
            }
            .sheet(isPresented: $store.isLoginSheetPresented) {
                IOSLoginSheet(store: store)
                    .presentationDetents([.large])
                    .presentationCornerRadius(28)
            }
            .sheet(item: $store.offlineLockRequest) { req in
                RoweOfflineLockSheet(store: store, request: req) { id in
                    homePath.removeAll { $0.documentIdentity == id }
                    classesPath.removeAll { $0.documentIdentity == id }
                    calendarPath.removeAll { $0.documentIdentity == id }
                    eventsPath.removeAll { $0.documentIdentity == id }
                    pinboardPath.removeAll { $0.documentIdentity == id }
                }
            }
            .sheet(item: $store.pinPromptRequest) { req in
                IOSPinLockSheet(store: store, request: req) {
                    store.pinPromptRequest = nil
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showNewClassSheet) {
                RoweClassEditorSheet(
                    existingDoc: nil,
                    onSave: { title, style in
                        let doc = store.createClassDocument(title: title, cardStyle: style, openImmediately: false)
                        showNewClassSheet = false
                        classesPath.append(.document(doc.id))
                    },
                    onCancel: {
                        showNewClassSheet = false
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
    }

    private var shellWithNavigationObservers: some View {
        shellWithModals
            .onChange(of: store.settings.hideClassesTab) { _, _ in
                ensureSelectedTabIsVisible()
            }
            .onChange(of: store.settings.hideCalendarTab) { _, _ in
                ensureSelectedTabIsVisible()
            }
            .onChange(of: store.settings.enableHaptics) { _, enabled in
                IOSHaptics.shared.isEnabled = enabled
            }
            .onChange(of: selectedTab) { _, tab in
                IOSNavigationPersistence.saveTab(tab)
                syncStoreDestination(for: tab)
                bottomBarCoordinator.resetOnTabChange(reduceMotion: store.settings.reduceAnimations)
            }
            .onChange(of: homePath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .home)
                if selectedTab == .home { syncStoreDestination(for: selectedTab) }
            }
            .onChange(of: classesPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .classes)
                if selectedTab == .classes { syncStoreDestination(for: selectedTab) }
            }
            .onChange(of: pinboardPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .pinboard)
                if selectedTab == .pinboard { syncStoreDestination(for: selectedTab) }
            }
            .onChange(of: calendarPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .calendar)
                if selectedTab == .calendar { syncStoreDestination(for: selectedTab) }
            }
            .onChange(of: eventsPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .events)
                if selectedTab == .events { syncStoreDestination(for: selectedTab) }
            }
            .onChange(of: store.settings.hasCompletedOnboarding) { _, completed in
                showOnboarding = !completed
            }
    }

    private var shellWithSyncObservers: some View {
        shellWithNavigationObservers
            .onChange(of: showOnboarding) { _, onboarding in
                if onboarding {
                    downsyncWaveCoordinator.reset()
                }
            }
            .onChange(of: store.isSignedIn) { _, signedIn in
                if !signedIn {
                    downsyncWaveCoordinator.reset()
                }
            }
            .onChange(of: store.manualSyncWaveId) { _, _ in
                handleManualSyncWaveTrigger()
            }
            .onChange(of: store.isSyncing) { _, syncing in
                if !syncing {
                    downsyncWaveCoordinator.finishConvergingIfIdle()
                }
            }
            .onChange(of: store.downsyncWaveId) { _, _ in
                handleDownsyncWaveTrigger()
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.top
        } action: { topInset in
            if topInset > 0 {
                measuredTopSafeArea = topInset
            }
        }
        .onChange(of: store.isQuickOpenPresented) { _, presented in
                if presented && !searchCoordinator.isExpanded {
                    searchCoordinator.expand(store: store, reduceMotion: store.settings.reduceAnimations)
                } else if !presented && (searchCoordinator.isExpanded || searchCoordinator.progress > 0) {
                    searchCoordinator.collapse(store: store, reduceMotion: store.settings.reduceAnimations)
                }
            }
            .onChange(of: searchCoordinator.isExpanded) { _, expanded in
                if store.isQuickOpenPresented != expanded {
                    store.isQuickOpenPresented = expanded
                }
            }
    }

    private func handleKeyboardFrameChange(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let screenH = currentWindowScreenHeight()
        let newHeight = max(0, screenH - frame.minY)
        let isOverlayActive = showQuickAddSheet || showPinQuickAddSheet || store.isQuickOpenPresented || flightCoordinator.activeFlight != nil || pinBubbleCoordinator.isOverlayActive || taskBubbleCoordinator.isOverlayActive
        guard isOverlayActive else {
            if newHeight <= 0.5 && keyboardHeight > 0 {
                keyboardHeight = 0
            }
            return
        }
        if newHeight > 120 && abs(newHeight - lastKnownKeyboardHeight) > 0.5 {
            lastKnownKeyboardHeight = newHeight
        }
        if abs(newHeight - keyboardHeight) > 0.5 {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                keyboardHeight = newHeight
            }
        }
    }

    private func handleManualSyncWaveTrigger() {
        guard store.isSignedIn,
              !showOnboarding,
              !store.settings.reduceAnimations,
              store.settings.crazySyncAnimation,
              flightCoordinator.activeFlight == nil else { return }
        downsyncWaveCoordinator.beginConverging(
            isDarkMode: isDarkMode,
            sourceView: flightCoordinator.snapshotSourceView
        )
    }

    private var shellZStack: some View {
        ZStack(alignment: .bottomTrailing) {
            CompactTabBarContainer(
                store: store,
                visibleTabs: visibleTabs,
                calendarSearch: calendarSearch,
                selectedTab: $selectedTab,
                homePath: $homePath,
                classesPath: $classesPath,
                pinboardPath: $pinboardPath,
                calendarPath: $calendarPath,
                eventsPath: $eventsPath,
                hidesTabBar: shouldHideBottomControls,
                tabArtworkObscured: showQuickAddSheet || showPinQuickAddSheet || store.isQuickOpenPresented,
                preferredScheme: preferredScheme,
                resolvedAccent: resolvedAccent,
                flightCoordinator: flightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator,
                pinBubbleCoordinator: pinBubbleCoordinator,
                onOpenQuickAdd: { targetDate in
                    if store.settings.crazyCalendarTaskComposer {
                        taskBubbleCoordinator.openFromExternal(
                            date: targetDate,
                            editing: nil,
                            screenSize: UIScreen.main.bounds.size,
                            reduceMotion: store.settings.reduceAnimations
                        )
                        return
                    }
                    composerDragOffsetY = 0
                    composerDismissOpacity = 1.0
                    isDismissingComposerBySwipe = false
                    editingTaskItem = nil
                    quickAddDefaultDate = Calendar.current.startOfDay(for: targetDate ?? Date())
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        showQuickAddSheet = true
                    }
                },
                onCreateClass: {
                    IOSKeyboard.dismiss()
                    showNewClassSheet = true
                },
                onOpenPinComposer: {
                    openPinComposerFromTap(screenSize: UIScreen.main.bounds.size)
                },
                onEditTask: { item in
                    if store.settings.crazyCalendarTaskComposer {
                        taskBubbleCoordinator.openFromExternal(
                            date: item.block.task?.scheduleDate,
                            editing: item,
                            screenSize: UIScreen.main.bounds.size,
                            reduceMotion: store.settings.reduceAnimations
                        )
                        return
                    }
                    composerDragOffsetY = 0
                    composerDismissOpacity = 1.0
                    isDismissingComposerBySwipe = false
                    editingTaskItem = item
                    flightCoordinator.activeEditingBlockId = item.block.id
                    quickAddDefaultDate = item.block.task?.scheduleDate ?? Calendar.current.startOfDay(for: Date())
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        showQuickAddSheet = true
                    }
                },
                onReplayOnboarding: {
                    homePath.removeAll()
                    classesPath.removeAll()
                    pinboardPath.removeAll()
                    calendarPath.removeAll()
                    eventsPath.removeAll()
                    showOnboarding = true
                },
                onTabBarFrameChange: { rect in
                    tabBarPillRect = rect
                    if rect.width > 60, let calIdx = visibleTabs.firstIndex(of: .calendar), !visibleTabs.isEmpty {
                        let frac = (CGFloat(calIdx) + 0.5) / CGFloat(visibleTabs.count)
                        flightCoordinator.calendarTabCenter = CGPoint(
                            x: rect.minX + rect.width * frac,
                            y: rect.midY
                        )
                    }
                }
            )
            .ignoresSafeArea()
            .accessibilityHidden(showQuickAddSheet || showPinQuickAddSheet || store.isQuickOpenPresented)

            // Smooth scrim behind expanded Task / Pin Composer (close via swipe-down or X)
            Color.black.opacity((showQuickAddSheet || showPinQuickAddSheet) ? 0.24 * composerDismissOpacity * max(0.25, 1.0 - max(0, composerDragOffsetY) / 280.0) : 0)
                .ignoresSafeArea()
                .allowsHitTesting(showQuickAddSheet || showPinQuickAddSheet)
                .animation(.easeInOut(duration: 0.18), value: showQuickAddSheet || showPinQuickAddSheet)

            // Native iOS 26 Liquid Glass morph between '+' button and Task / Pin Composer inside one shared
            // ignoresSafeArea coordinate space so the keyboard never cancels or snaps the morph
            if !shouldHideBottomControls {
                GeometryReader { geo in
                    let buttonSize: CGFloat = tabBarPillRect.height > 44
                        ? min(max(tabBarPillRect.height - 8, 48), 52)
                        : 50
                    let centerY: CGFloat = tabBarPillRect.midY > 0
                        ? tabBarPillRect.midY
                        : (geo.size.height - 52)
                    let collapsedBottom = max(12, geo.size.height - centerY - buttonSize / 2)
                    let expandedBottom = max(keyboardHeight + 12, geo.safeAreaInsets.bottom + 14)
                    let hideDuringFlight = flightCoordinator.activeFlight != nil && !showQuickAddSheet

                    IOSGlassMorphContainer(spacing: 24) {
                        ZStack(alignment: .bottomTrailing) {
                            Color.clear
                                .allowsHitTesting(false)

                            if !showQuickAddSheet && !showPinQuickAddSheet && !shouldHidePlusOnCurrentHomeRoute {
                                if (isPinboardRootOpen && store.settings.crazyPinboardComposer) || (isCalendarPageOpen && store.settings.crazyCalendarTaskComposer) {
                                    Color.clear
                                        .frame(width: 1, height: 1)
                                        .allowsHitTesting(false)
                                } else {
                                    Button {
                                        if selectedTab == .calendar {
                                            IOSHaptics.shared.playComposerMorphHaptic(expanding: true)
                                            composerDragOffsetY = 0
                                            composerDismissOpacity = 1.0
                                            isDismissingComposerBySwipe = false
                                            editingTaskItem = nil
                                            quickAddDefaultDate = Calendar.current.startOfDay(for: Date())
                                            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                                showQuickAddSheet = true
                                            }
                                        } else if selectedTab == .pinboard {
                                            openPinComposerFromTap(screenSize: geo.size)
                                        } else if selectedTab == .classes {
                                            IOSHaptics.shared.tap()
                                            IOSKeyboard.dismiss()
                                            showNewClassSheet = true
                                        } else {
                                            IOSHaptics.shared.tap()
                                            IOSKeyboard.dismiss()
                                            let doc = store.createDocument(folderId: activeFolderIdForCreation, openImmediately: false)
                                            homePath.append(.document(doc.id))
                                        }
                                    } label: {
                                        RoweIcon("plus", size: 22, weight: .semibold)
                                            .foregroundStyle(.primary)
                                            .frame(width: buttonSize, height: buttonSize)
                                            .contentShape(Circle())
                                    }
                                    .accessibilityLabel(selectedTab == .calendar ? "Create task" : selectedTab == .pinboard ? "Create pin" : selectedTab == .classes ? "Create class" : "Create document")
                                    .buttonStyle(RowePressScaleStyle())
                                    .roweIOSGlass(in: Circle(), interactive: true)
                                    .roweIOSGlassMorphID("taskComposerMorph", in: composerMorphNS)
                                    .opacity(hideDuringFlight ? 0 : 1)
                                    .scaleEffect(hideDuringFlight ? 0.72 : 1)
                                    .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hideDuringFlight)
                                    .padding(.trailing, 14)
                                    .padding(.bottom, collapsedBottom)
                                }
                            }

                            if showQuickAddSheet {
                                IOSQuickAddTaskCard(
                                    store: store,
                                    initialDate: quickAddDefaultDate,
                                    editingItem: editingTaskItem,
                                    embedGlassBackground: false,
                                    immediateFocus: true,
                                    onCreatedTaskForFlight: { created, textFieldFrame, cardFrame in
                                        IOSKeyboard.dismiss()
                                        flightCoordinator.activeEditingBlockId = nil
                                        var noAnim = Transaction()
                                        noAnim.disablesAnimations = true
                                        withTransaction(noAnim) {
                                            showQuickAddSheet = false
                                            editingTaskItem = nil
                                        }
                                        flightCoordinator.launchSettleToRow(
                                            blockId: created.block.id,
                                            title: created.block.content,
                                            scheduleDate: created.block.task?.scheduleDate ?? Date(),
                                            hasRepeat: created.block.task?.repeatRule != nil,
                                            imageCount: created.block.task?.attachedImagesBase64.count ?? 0,
                                            isInbox: created.isInbox,
                                            accentColor: resolvedAccent,
                                            isDarkMode: isDarkMode,
                                            textFieldFrame: textFieldFrame,
                                            composerCardFrame: cardFrame
                                        )
                                    },
                                    onOpenDayDocument: { docId in
                                        IOSKeyboard.dismiss()
                                        flightCoordinator.activeEditingBlockId = nil
                                        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                            showQuickAddSheet = false
                                            editingTaskItem = nil
                                        }
                                        switch selectedTab {
                                        case .home: homePath.append(.document(docId))
                                        case .classes: classesPath.append(.document(docId))
                                        case .pinboard: pinboardPath.append(.document(docId))
                                        case .calendar: calendarPath.append(.document(docId))
                                        case .events: eventsPath.append(.document(docId))
                                        }
                                    },
                                    onSwipeDismiss: {
                                        IOSHaptics.shared.playComposerMorphHaptic(expanding: false)
                                        IOSKeyboard.dismiss()
                                        flightCoordinator.activeEditingBlockId = nil
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                            composerDragOffsetY = 0
                                            composerDismissOpacity = 1.0
                                            isDismissingComposerBySwipe = false
                                            showQuickAddSheet = false
                                            editingTaskItem = nil
                                        }
                                    }
                                ) {
                                    IOSHaptics.shared.playComposerMorphHaptic(expanding: false)
                                    IOSKeyboard.dismiss()
                                    flightCoordinator.activeEditingBlockId = nil
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                        composerDragOffsetY = 0
                                        composerDismissOpacity = 1.0
                                        isDismissingComposerBySwipe = false
                                        showQuickAddSheet = false
                                        editingTaskItem = nil
                                    }
                                }
                                .id(editingTaskItem?.id ?? "create-new-task")
                                .frame(width: max(260, geo.size.width - 28))
                                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .roweIOSGlassRoundedRect(radius: 24, interactive: false)
                                .modifier(ConditionalGlassMorphID(enabled: editingTaskItem == nil, id: "taskComposerMorph", namespace: composerMorphNS))
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .global)
                                } action: { frame in
                                    if frame.width > 100 && frame.height > 60 && composerDragOffsetY == 0 {
                                        liveComposerFrame = frame
                                    }
                                }
                                .scaleEffect(max(0.94, 1.0 - max(0, composerDragOffsetY) / 1800.0))
                                .offset(y: composerDragOffsetY)
                                .opacity(composerDismissOpacity)
                                .highPriorityGesture(
                                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                                        .onChanged { value in
                                            guard !isDismissingComposerBySwipe else { return }
                                            let dy = value.translation.height
                                            let dx = value.translation.width
                                            guard abs(dy) > abs(dx) * 0.9 || composerDragOffsetY > 0 else { return }
                                            composerDragOffsetY = dy > 0 ? dy : dy * 0.14
                                        }
                                        .onEnded { value in
                                            guard !isDismissingComposerBySwipe else { return }
                                            let dy = value.translation.height
                                            let predicted = value.predictedEndTranslation.height
                                            if dy > 44 || predicted > 95 {
                                                isDismissingComposerBySwipe = true
                                                IOSHaptics.shared.playComposerMorphHaptic(expanding: false)
                                                IOSKeyboard.dismiss()
                                                flightCoordinator.activeEditingBlockId = nil
                                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                                    composerDragOffsetY = 0
                                                    composerDismissOpacity = 1.0
                                                    showQuickAddSheet = false
                                                    editingTaskItem = nil
                                                }
                                                isDismissingComposerBySwipe = false
                                            } else {
                                                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                                    composerDragOffsetY = 0
                                                }
                                            }
                                        }
                                )
                                .padding(.trailing, 14)
                                .padding(.bottom, expandedBottom)
                            }

                            if showPinQuickAddSheet {
                                IOSQuickAddPinCard(store: store, immediateFocus: true) {
                                    IOSHaptics.shared.playComposerMorphHaptic(expanding: false)
                                    IOSKeyboard.dismiss()
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                        composerDragOffsetY = 0
                                        composerDismissOpacity = 1.0
                                        isDismissingComposerBySwipe = false
                                        showPinQuickAddSheet = false
                                    }
                                }
                                .frame(width: max(260, geo.size.width - 28))
                                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .roweIOSGlassRoundedRect(radius: 24, interactive: false)
                                .roweIOSGlassMorphID("taskComposerMorph", in: composerMorphNS)
                                .scaleEffect(max(0.94, 1.0 - max(0, composerDragOffsetY) / 1800.0))
                                .offset(y: composerDragOffsetY)
                                .opacity(composerDismissOpacity)
                                .highPriorityGesture(
                                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                                        .onChanged { value in
                                            guard !isDismissingComposerBySwipe else { return }
                                            let dy = value.translation.height
                                            let dx = value.translation.width
                                            guard abs(dy) > abs(dx) * 0.9 || composerDragOffsetY > 0 else { return }
                                            composerDragOffsetY = dy > 0 ? dy : dy * 0.14
                                        }
                                        .onEnded { value in
                                            guard !isDismissingComposerBySwipe else { return }
                                            let dy = value.translation.height
                                            let predicted = value.predictedEndTranslation.height
                                            if dy > 44 || predicted > 95 {
                                                isDismissingComposerBySwipe = true
                                                IOSHaptics.shared.playComposerMorphHaptic(expanding: false)
                                                IOSKeyboard.dismiss()
                                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                                    composerDragOffsetY = 0
                                                    composerDismissOpacity = 1.0
                                                    showPinQuickAddSheet = false
                                                }
                                                isDismissingComposerBySwipe = false
                                            } else {
                                                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                                    composerDragOffsetY = 0
                                                }
                                            }
                                        }
                                )
                                .padding(.trailing, 14)
                                .padding(.bottom, expandedBottom)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .ignoresSafeArea()
                .modifier(IOSSearchFadeModifier(coordinator: searchCoordinator))
            }

            // Pure SwiftUI refracting Liquid Glass Bubble flight overlay (zero UIKit layerEffect conflicts)
            IOSTaskBubbleFlightOverlay(
                coordinator: flightCoordinator,
                targetComposerBottomInset: max(keyboardHeight, lastKnownKeyboardHeight) + 12,
                liveComposerFrame: liveComposerFrame
            )

            // Experimental Morphing Liquid Glass Pinboard Bubble Overlay
            if (isPinboardRootOpen && store.settings.crazyPinboardComposer) || pinBubbleCoordinator.isOverlayActive {
                IOSPinComposerOverlay(
                    store: store,
                    coordinator: pinBubbleCoordinator,
                    keyboardHeight: keyboardHeight,
                    resolvedAccent: resolvedAccent
                )
            }


            // Experimental Morphing Liquid Glass Calendar Task Bubble Overlay
            if (isCalendarPageOpen && store.settings.crazyCalendarTaskComposer) || taskBubbleCoordinator.isOverlayActive {
                IOSCalendarTaskComposerOverlay(
                    store: store,
                    coordinator: taskBubbleCoordinator,
                    keyboardHeight: keyboardHeight,
                    resolvedAccent: resolvedAccent,
                    onCreatedTaskForFlight: { created, textFieldFrame, cardFrame in
                        IOSKeyboard.dismiss()
                        flightCoordinator.activeEditingBlockId = nil
                        flightCoordinator.launchSettleToRow(
                            blockId: created.block.id,
                            title: created.block.content,
                            scheduleDate: created.block.task?.scheduleDate ?? Date(),
                            hasRepeat: created.block.task?.repeatRule != nil,
                            imageCount: created.block.task?.attachedImagesBase64.count ?? 0,
                            isInbox: created.isInbox,
                            accentColor: resolvedAccent,
                            isDarkMode: isDarkMode,
                            textFieldFrame: textFieldFrame,
                            composerCardFrame: cardFrame
                        )
                    },
                    onOpenDayDocument: { docId in
                        IOSKeyboard.dismiss()
                        flightCoordinator.activeEditingBlockId = nil
                        switch selectedTab {
                        case .home: homePath.append(.document(docId))
                        case .classes: classesPath.append(.document(docId))
                        case .pinboard: pinboardPath.append(.document(docId))
                        case .calendar: calendarPath.append(.document(docId))
                        case .events: eventsPath.append(.document(docId))
                        }
                    }
                )
            }

            // Workspace-wide full-rainbow sync wave across all tabs and pushed routes
            if !showOnboarding {
                IOSDownsyncWaveOverlay(
                    waveCoordinator: downsyncWaveCoordinator,
                    flightCoordinator: flightCoordinator
                )
            }

            // Floating Pull-to-Search Liquid Glass Expandable Search Bar (isolated observation for locked 60/120fps)
            IOSExpandableSearchOverlay(
                store: store,
                coordinator: searchCoordinator,
                resolvedAccent: resolvedAccent,
                measuredTopSafeArea: measuredTopSafeArea,
                onNavigateRoute: { route, targetTab in
                    if let targetTab {
                        selectedTab = visibleTabs.contains(targetTab) ? targetTab : .home
                    }
                    switch selectedTab {
                    case .home: homePath.append(route)
                    case .classes: classesPath.append(route)
                    case .pinboard: pinboardPath.append(route)
                    case .calendar: calendarPath.append(route)
                    case .events: eventsPath.append(route)
                    }
                },
                onOpenCalendarItem: { item in
                    calendarPath.removeAll()
                    calendarSearch.select(item, from: store)
                    selectedTab = .calendar
                },
                onOpenPin: { pinId in
                    selectedTab = .pinboard
                    pinboardPath.removeAll()
                    store.highlightedPinId = pinId
                }
            )
        }
    }

    private func handleSearchDragChanged(_ value: DragGesture.Value) {
        guard !isDismissingSearchBySwipe else { return }
        let dy = value.translation.height
        let dx = value.translation.width
        guard abs(dy) > abs(dx) * 0.9 || searchDragOffsetY > 0 else { return }
        searchDragOffsetY = dy > 0 ? dy : dy * 0.14
    }

    private func handleSearchDragEnded(_ value: DragGesture.Value) {
        guard !isDismissingSearchBySwipe else { return }
        let dy = value.translation.height
        let predicted = value.predictedEndTranslation.height
        if dy > 44 || predicted > 95 {
            triggerSearchSwipeDismiss()
        } else {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                searchDragOffsetY = 0
            }
        }
    }

    private func triggerSearchSwipeDismiss() {
        guard !isDismissingSearchBySwipe else { return }
        isDismissingSearchBySwipe = true
        IOSHaptics.shared.tap()
        IOSKeyboard.dismiss()
        withAnimation(.easeIn(duration: 0.18)) {
            searchDragOffsetY = 280
            searchDismissOpacity = 0.0
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 185_000_000)
            var noAnim = Transaction()
            noAnim.disablesAnimations = true
            withTransaction(noAnim) {
                store.isQuickOpenPresented = false
                searchDragOffsetY = 0
                searchDismissOpacity = 1.0
                isDismissingSearchBySwipe = false
            }
        }
    }

    private func handleDownsyncWaveTrigger() {
        guard !showOnboarding,
              !store.settings.reduceAnimations,
              store.settings.crazySyncAnimation,
              flightCoordinator.activeFlight == nil else { return }
        downsyncWaveCoordinator.trigger(
            taskIds: isCalendarPageOpen ? store.downsyncedTaskIds : [],
            addedTaskIds: isCalendarPageOpen ? store.downsyncedAddedTaskIds : [],
            rowFrames: isCalendarPageOpen ? flightCoordinator.rowFrames : [:],
            isDarkMode: isDarkMode,
            sourceView: flightCoordinator.snapshotSourceView
        )
    }

    private func syncStoreDestination(for tab: IOSTab) {
        let destination: WorkspaceDestination
        if let route = activePath.last {
            switch route {
            case .document(let id), .cardDocument(let id, _): destination = .document(id)
            case .settings, .achievements: destination = .settings
            case .connections: destination = .connections
            case .sharedWithMe: destination = .sharedWithMe
            case .allDocs(let folder, _, let trash, _):
                destination = trash ? .trash : folder.map(WorkspaceDestination.folder) ?? .allDocs
            }
        } else {
            switch tab {
            case .home: destination = .allDocs
            case .classes: destination = .classes
            case .pinboard: destination = .pinboard
            case .calendar, .events: destination = .calendar
            }
        }
        if store.currentDestination != destination {
            store.navigate(to: destination, recordHistory: false)
        }
    }

    private func restingPinOrbRadius(for screenSize: CGSize) -> CGFloat {
        min(102, max(88, screenSize.width * 0.25))
    }

    private func openPinComposerFromTap(screenSize: CGSize) {
        guard store.settings.crazyPinboardComposer else {
            IOSHaptics.shared.playComposerMorphHaptic(expanding: true)
            composerDragOffsetY = 0
            composerDismissOpacity = 1.0
            isDismissingComposerBySwipe = false
            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                showPinQuickAddSheet = true
            }
            return
        }
        pinBubbleCoordinator.snapshotSourceView = flightCoordinator.snapshotSourceView
        pinBubbleCoordinator.captureBackdropIfNeeded()
        let cornerCenter = CGPoint(x: screenSize.width, y: screenSize.height)
        let orbRadius = Double(restingPinOrbRadius(for: screenSize))
        pinBubbleCoordinator.restingOrbCenter = cornerCenter
        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            pinBubbleCoordinator.cancelSettleBlur()
            pinBubbleCoordinator.settledBlurProgress = 0
            pinBubbleCoordinator.launchSurfaceProgress = 0
            pinBubbleCoordinator.overlayOpacity = 1
            pinBubbleCoordinator.animatedMetrics = PinBubbleLensMetrics(
                x: Double(cornerCenter.x),
                y: Double(cornerCenter.y),
                halfW: orbRadius,
                halfH: orbRadius,
                cornerRadius: orbRadius,
                power: 0.72,
                dispersion: 0.48,
                backdropBlur: 0
            )
            pinBubbleCoordinator.mode = .draggingUp
        }

        let targetCenter = CGPoint(x: screenSize.width * 0.5, y: screenSize.height * 0.44)
        let targetW = min(366, max(288, screenSize.width - 28))
        let targetMetrics = PinBubbleLensMetrics(
            x: Double(targetCenter.x),
            y: Double(targetCenter.y),
            halfW: Double(targetW * 0.5),
            halfH: 64,
            cornerRadius: 34,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 0
        )
        let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: cornerCenter,
            to: targetCenter,
            velocity: CGSize(width: -280, height: -920),
            reduceMotion: store.settings.reduceAnimations
        )
        IOSHaptics.shared.playPinComposerPop(speedNorm: speedNorm)
        withAnimation(spring) {
            pinBubbleCoordinator.mode = .composing
            pinBubbleCoordinator.animatedMetrics = targetMetrics
        }
    }


}

// MARK: - Native UIKit Compact UITabBarController (No Private APIs)

final class CompactTabBarController: UITabBarController {
    let iconPlayback = IOSTabIconPlayback()

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        iconPlayback.stop()
    }

    var hidesCompactTabBar: Bool = false {
        didSet {
            setCompactTabBarHidden(hidesCompactTabBar, animated: oldValue != hidesCompactTabBar)
        }
    }
    var onTabBarFrameChange: ((CGRect) -> Void)?
    private var lastReportedPillRect: CGRect = .zero
    private var isApplyingTabBarFrame = false
    private var tabBarObservations: [NSKeyValueObservation] = []

    private var desiredTabBarWidth: CGFloat {
        // Flush leading x=0 so iOS 26's built-in Liquid Glass pill inset aligns crisply (~18pt from left edge).
        // Leave 70pt on the trailing edge so tabs breathe comfortably while staying clear of both
        // the floating '+' circle and the Crazy Composer corner orb.
        let maxAvailable = max(256, view.bounds.width - 70)
        let tabCount = viewControllers?.count ?? 5
        let cap: CGFloat = switch tabCount {
        case ...3: 280
        case 4: 332
        default: 376
        }
        return min(maxAvailable, cap)
    }

    func refreshCompactTabBarLayout() {
        applyCompactTabBarFrame()
    }

    private func applyCompactTabBarFrame(reportChange: Bool = true) {
        guard !isApplyingTabBarFrame, view.bounds.width > 0 else { return }
        let targetWidth = desiredTabBarWidth
        let currentFrame = tabBar.frame
        if abs(currentFrame.origin.x) > 0.5 || abs(currentFrame.width - targetWidth) > 0.5 {
            isApplyingTabBarFrame = true
            tabBar.frame = CGRect(
                x: 0,
                y: currentFrame.origin.y,
                width: targetWidth,
                height: currentFrame.height
            )
            tabBar.setNeedsLayout()
            tabBar.layoutIfNeeded()
            isApplyingTabBarFrame = false
        }
        guard reportChange else { return }
        let pillRect = resolveVisualTabBarPillRect()
        if abs(pillRect.midY - lastReportedPillRect.midY) > 0.5 ||
           abs(pillRect.height - lastReportedPillRect.height) > 0.5 ||
           abs(pillRect.width - lastReportedPillRect.width) > 0.5 {
            lastReportedPillRect = pillRect
            DispatchQueue.main.async { [weak self] in
                self?.onTabBarFrameChange?(pillRect)
            }
        }
    }

    func setCompactTabBarHidden(_ hidden: Bool, animated: Bool) {
        if hidden { iconPlayback.stop() }
        if #available(iOS 18.0, *) {
            if isTabBarHidden != hidden {
                setTabBarHidden(hidden, animated: animated)
            }
            if !hidden {
                applyCompactTabBarFrame()
                DispatchQueue.main.async { [weak self] in
                    self?.applyCompactTabBarFrame()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                    guard let self, !self.hidesCompactTabBar else { return }
                    self.applyCompactTabBarFrame()
                }
            }
        } else {
            if animated {
                if !hidden { tabBar.isHidden = false }
                UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                    self.tabBar.alpha = hidden ? 0 : 1
                } completion: { _ in
                    if hidden { self.tabBar.isHidden = true }
                    else { self.applyCompactTabBarFrame() }
                }
            } else {
                tabBar.alpha = hidden ? 0 : 1
                tabBar.isHidden = hidden
                if !hidden { applyCompactTabBarFrame() }
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) {
            tabBar.itemPositioning = .automatic
        } else {
            tabBar.itemPositioning = .centered
            tabBar.itemSpacing = 12
            tabBar.itemWidth = 52
        }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior = .never
        }
        #endif

        // Clamp immediately whenever UIKit resets tabBar geometry (e.g. after setTabBarHidden(false) on pop from Settings/Document)
        let clampGeometry: @Sendable () -> Void = { [weak self] in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.applyCompactTabBarFrame(reportChange: false)
                }
            } else {
                DispatchQueue.main.async {
                    self?.applyCompactTabBarFrame(reportChange: false)
                }
            }
        }
        tabBarObservations = [
            tabBar.observe(\.frame, options: [.new]) { _, _ in clampGeometry() },
            tabBar.observe(\.bounds, options: [.new]) { _, _ in clampGeometry() },
            tabBar.observe(\.center, options: [.new]) { _, _ in clampGeometry() }
        ]
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyCompactTabBarFrame()
    }

    /// Measures the exact visual pill frame of the native UITabBar in `view` coordinates
    /// across both iOS 26 floating Liquid Glass tab bars and classic bottom-anchored tab bars.
    private func resolveVisualTabBarPillRect() -> CGRect {
        let tf = tabBar.frame
        let viewH = view.bounds.height
        // Case 1: iOS 26 floating UITabBar where tabBar.frame itself floats above the bottom edge
        if tf.height > 30 && tf.height <= 80 && tf.maxY < viewH - 4 {
            return tf
        }
        // Case 2: Inspect up to 3 levels inside tabBar for the actual floating pill platter / tab buttons
        var candidates: [CGRect] = []
        func collect(from parent: UIView, depth: Int) {
            guard depth <= 3 else { return }
            for sub in parent.subviews where !sub.isHidden && sub.alpha > 0.01 {
                let converted = sub.convert(sub.bounds, to: view)
                if converted.height >= 44 && converted.height <= 74 && converted.width >= 44 && converted.maxY <= viewH {
                    candidates.append(converted)
                }
                collect(from: sub, depth: depth + 1)
            }
        }
        collect(from: tabBar, depth: 0)
        // Prefer the widest pill/platter container (width > 120), otherwise union of tab buttons
        if let platter = candidates.filter({ $0.width > 120 }).max(by: { $0.width < $1.width }) {
            return platter
        }
        if let first = candidates.first {
            let union = candidates.dropFirst().reduce(first) { $0.union($1) }
            if union.height <= 74 {
                return union
            }
        }
        // Case 3: Classic bottom-anchored fallback above safeAreaInsets.bottom
        let bottomSafe = view.safeAreaInsets.bottom
        let contentH = max(49, tf.height - bottomSafe)
        return CGRect(x: tf.minX, y: tf.minY, width: tf.width, height: contentH)
    }
}

@MainActor
@Observable
private final class IOSTabShellBridge {
    var artworkSuspended = true
    var activeTab: IOSTab?
    var resolvedAccent: Color
    @ObservationIgnored var resolvedAccentHex: String
    @ObservationIgnored var onOpenQuickAdd: (Date?) -> Void
    @ObservationIgnored var onCreateClass: () -> Void
    @ObservationIgnored var onOpenPinComposer: () -> Void
    @ObservationIgnored var onEditTask: (ResolvedTaskItem) -> Void
    @ObservationIgnored var onReplayOnboarding: () -> Void

    init(
        resolvedAccent: Color,
        resolvedAccentHex: String,
        onOpenQuickAdd: @escaping (Date?) -> Void,
        onCreateClass: @escaping () -> Void,
        onOpenPinComposer: @escaping () -> Void,
        onEditTask: @escaping (ResolvedTaskItem) -> Void,
        onReplayOnboarding: @escaping () -> Void
    ) {
        self.resolvedAccent = resolvedAccent
        self.resolvedAccentHex = resolvedAccentHex
        self.onOpenQuickAdd = onOpenQuickAdd
        self.onCreateClass = onCreateClass
        self.onOpenPinComposer = onOpenPinComposer
        self.onEditTask = onEditTask
        self.onReplayOnboarding = onReplayOnboarding
    }
}

private struct IOSRouteDestinationView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.documentCardLink) private var documentCardLink
    let route: IOSRoute
    @Binding var path: [IOSRoute]
    let zoomNS: Namespace.ID
    let bridge: IOSTabShellBridge

    var body: some View {
        switch route {
        case .allDocs(let folderId, let title, let isTrash, let initialSearch):
            let srcId = isTrash ? "row-trash" : (folderId.map { "folder-\($0)" } ?? "row-alldocs")
            IOSAllDocsView(
                store: store,
                filterTitle: title,
                folderId: folderId,
                isTrashMode: isTrash,
                zoomNamespace: zoomNS,
                initialSearchText: initialSearch ?? "",
                onOpenDoc: { id in if path.last?.documentIdentity != id { path.append(documentCardLink?.route(for: id) ?? .document(id)) } }
            )
            .modifier(IOSConnectedPresentationZoom(sourceID: srcId, namespace: zoomNS, reduceMotion: store.settings.reduceAnimations))
        case .document(let docId), .cardDocument(let docId, _):
            Group {
                if let doc = store.document(for: docId) {
                    IOSDocumentEditorView(
                        store: store,
                        document: store.editorPresentation(for: doc),
                        ownsNativeZoom: route.documentSourceID != nil && !doc.isLocked,
                        onOpenDocument: { targetId in
                            store.navigate(to: .document(targetId))
                            if let existingIdx = path.lastIndex(where: { $0.documentIdentity == targetId }) {
                                path = Array(path.prefix(existingIdx + 1))
                            } else {
                                path.append(.document(targetId))
                            }
                        }
                    )
                        .onAppear {
                            store.ensureDailyClassPageIfNeeded(docId: docId)
                        }
                        .onDisappear {
                            store.pruneEmptyDocumentIfNeeded(docId: docId)
                        }
                } else {
                    RoweIsometricEmptyStateView(
                        kind: .documentMissing,
                        title: "Document not found.",
                        subtitleHeadline: "It may have been removed.",
                        isPaused: store.settings.reduceAnimations
                    )
                }
            }
            .modifier(IOSConnectedPresentationZoom(sourceID: store.document(for: docId)?.isLocked == false ? route.documentSourceID : nil, namespace: zoomNS, reduceMotion: store.settings.reduceAnimations))
        case .settings:
            IOSSettingsView(store: store, onReplayOnboarding: { bridge.onReplayOnboarding() })
                .roweNavigationZoom(sourceID: "settings-avatar", in: zoomNS, appReduceMotion: store.settings.reduceAnimations)
        case .achievements:
            RoweAchievementsDestination(store: store)
                .navigationTitle("Achievements")
                .navigationBarTitleDisplayMode(.inline)
        case .connections:
            IOSConnectionsView(store: store)
                .roweNavigationZoom(sourceID: "row-connections", in: zoomNS, appReduceMotion: store.settings.reduceAnimations)
        case .sharedWithMe:
            IOSSharedPlaceholderView(store: store, resolvedAccent: bridge.resolvedAccent) {
                path = [.allDocs(folderId: nil, title: "All Docs", isTrash: false)]
            }
            .roweNavigationZoom(sourceID: "row-shared", in: zoomNS, appReduceMotion: store.settings.reduceAnimations)
        }
    }
}

private struct IOSHomeTabRoot: View {
    @Bindable var store: WorkspaceStore
    @Binding var path: [IOSRoute]
    let bridge: IOSTabShellBridge
    @State private var docTap = IOSDocumentTapContext()
    @Namespace private var zoomNS

    var body: some View {
        NavigationStack(path: $path) {
            IOSHomeView(
                store: store,
                zoomNamespace: zoomNS,
                onOpenDoc: { id in if path.last?.documentIdentity != id { path.append(docTap.route(for: id)) } },
                onOpenAllDocs: { folderId, title, isTrash in
                    path.append(.allDocs(folderId: folderId, title: title, isTrash: isTrash))
                },
                onOpenSettings: { path.append(.settings) },
                onOpenAchievements: { path.append(.achievements) },
                onOpenConnections: { path.append(.connections) },
                onOpenShared: { path.append(.sharedWithMe) }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                IOSRouteDestinationView(store: store, route: route, path: $path, zoomNS: zoomNS, bridge: bridge)
            }
        }
        .environment(\.documentCardLink, IOSDocumentCardLink(namespace: zoomNS, context: docTap))
        .modifier(RoweReduceMotionPath(path: path, appReduced: store.settings.reduceAnimations))
    }
}

private struct IOSClassesTabRoot: View {
    @Bindable var store: WorkspaceStore
    @Binding var path: [IOSRoute]
    let bridge: IOSTabShellBridge
    @State private var docTap = IOSDocumentTapContext()
    @Namespace private var zoomNS

    var body: some View {
        NavigationStack(path: $path) {
            IOSClassesView(
                store: store,
                zoomNamespace: zoomNS,
                onOpenDoc: { id in if path.last?.documentIdentity != id { path.append(docTap.route(for: id)) } },
                onOpenSettings: { path.append(.settings) },
                onCreateClass: { bridge.onCreateClass() }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                IOSRouteDestinationView(store: store, route: route, path: $path, zoomNS: zoomNS, bridge: bridge)
            }
        }
        .environment(\.documentCardLink, IOSDocumentCardLink(namespace: zoomNS, context: docTap))
        .modifier(RoweReduceMotionPath(path: path, appReduced: store.settings.reduceAnimations))
    }
}

private struct IOSPinboardTabRoot: View {
    @Bindable var store: WorkspaceStore
    @Binding var path: [IOSRoute]
    let pinBubbleCoordinator: IOSPinBubbleCoordinator
    let bridge: IOSTabShellBridge
    @State private var docTap = IOSDocumentTapContext()
    @Namespace private var zoomNS

    var body: some View {
        NavigationStack(path: $path) {
            IOSPinboardView(
                store: store,
                zoomNamespace: zoomNS,
                bubbleCoordinator: pinBubbleCoordinator,
                onOpenDoc: { id in if path.last?.documentIdentity != id { path.append(docTap.route(for: id)) } },
                onOpenSettings: { path.append(.settings) },
                onOpenComposer: { bridge.onOpenPinComposer() }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                IOSRouteDestinationView(store: store, route: route, path: $path, zoomNS: zoomNS, bridge: bridge)
            }
        }
        .environment(\.documentCardLink, IOSDocumentCardLink(namespace: zoomNS, context: docTap))
        .modifier(RoweReduceMotionPath(path: path, appReduced: store.settings.reduceAnimations))
    }
}

private struct IOSCalendarTabRoot: View {
    @Bindable var store: WorkspaceStore
    @Binding var path: [IOSRoute]
    let calendarSearch: IOSCalendarSearchReveal
    let flightCoordinator: IOSTaskFlightCoordinator
    let downsyncWaveCoordinator: IOSDownsyncWaveCoordinator
    let bridge: IOSTabShellBridge
    @State private var docTap = IOSDocumentTapContext()
    @Namespace private var zoomNS

    var body: some View {
        NavigationStack(path: $path) {
            IOSCalendarTasksView(
                store: store,
                mode: .calendar,
                zoomNamespace: zoomNS,
                searchReveal: calendarSearch,
                flightCoordinator: flightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator,
                onOpenSettings: { path.append(.settings) },
                onOpenQuickAdd: { bridge.onOpenQuickAdd($0) },
                onEditTask: { bridge.onEditTask($0) }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                IOSRouteDestinationView(store: store, route: route, path: $path, zoomNS: zoomNS, bridge: bridge)
            }
        }
        .environment(\.documentCardLink, IOSDocumentCardLink(namespace: zoomNS, context: docTap))
        .modifier(RoweReduceMotionPath(path: path, appReduced: store.settings.reduceAnimations))
    }
}

private struct IOSEventsTabRoot: View {
    @Bindable var store: WorkspaceStore
    @Binding var path: [IOSRoute]
    let bridge: IOSTabShellBridge
    @State private var docTap = IOSDocumentTapContext()
    @Namespace private var zoomNS

    var body: some View {
        NavigationStack(path: $path) {
            IOSDayCalendarView(
                store: store,
                zoomNamespace: zoomNS,
                onOpenSettings: { path.append(.settings) }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                IOSRouteDestinationView(store: store, route: route, path: $path, zoomNS: zoomNS, bridge: bridge)
            }
        }
        .environment(\.documentCardLink, IOSDocumentCardLink(namespace: zoomNS, context: docTap))
        .modifier(RoweReduceMotionPath(path: path, appReduced: store.settings.reduceAnimations))
    }
}

/// A UIHostingController starts a new SwiftUI environment. Observe the source
/// preferences in each root so changing pack or Reduce Motion updates already
/// mounted tabs and pushed destinations without rebuilding navigation stacks.
private struct IOSHostedTabPreferences<Content: View>: View {
    let store: WorkspaceStore
    let bridge: IOSTabShellBridge
    let tab: IOSTab
    let content: Content

    var body: some View {
        content
            .environment(\.roweIconPack, store.settings.iconPack)
            .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
            .environment(\.roweArtworkSuspended, bridge.artworkSuspended || bridge.activeTab != tab)
    }
}

private struct CompactTabBarContainer: UIViewControllerRepresentable {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.roweArtworkSuspended) private var artworkSuspended
    @Bindable var store: WorkspaceStore
    let visibleTabs: [IOSTab]
    let calendarSearch: IOSCalendarSearchReveal
    @Binding var selectedTab: IOSTab
    @Binding var homePath: [IOSRoute]
    @Binding var classesPath: [IOSRoute]
    @Binding var pinboardPath: [IOSRoute]
    @Binding var calendarPath: [IOSRoute]
    @Binding var eventsPath: [IOSRoute]
    let hidesTabBar: Bool
    let tabArtworkObscured: Bool
    let preferredScheme: ColorScheme?
    let resolvedAccent: Color
    let flightCoordinator: IOSTaskFlightCoordinator
    let downsyncWaveCoordinator: IOSDownsyncWaveCoordinator
    let pinBubbleCoordinator: IOSPinBubbleCoordinator
    let onOpenQuickAdd: (Date?) -> Void
    let onCreateClass: () -> Void
    let onOpenPinComposer: () -> Void
    let onEditTask: (ResolvedTaskItem) -> Void
    let onReplayOnboarding: () -> Void
    let onTabBarFrameChange: (CGRect) -> Void

    private var uiInterfaceStyle: UIUserInterfaceStyle {
        switch preferredScheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
    }

    private var resolvedAccentKey: String {
        "\(store.settings.accentColor.rawValue)-\(uiInterfaceStyle.rawValue)"
    }

    private func applyAppearanceStyle(to controller: CompactTabBarController) {
        let style = uiInterfaceStyle
        controller.overrideUserInterfaceStyle = style
        controller.view.backgroundColor = .systemBackground
        controller.view.window?.overrideUserInterfaceStyle = style
        controller.view.window?.backgroundColor = .systemBackground
        for child in controller.viewControllers ?? [] {
            child.overrideUserInterfaceStyle = style
            child.view.backgroundColor = .systemBackground
        }
    }

    private var allowsTabIconPlayback: Bool {
        store.settings.iconPack == .iconSe && !store.settings.reduceAnimations
            && !artworkSuspended && !hidesTabBar && !tabArtworkObscured
    }

    static func dismantleUIViewController(_ controller: CompactTabBarController, coordinator: Coordinator) {
        controller.iconPlayback.stop()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> CompactTabBarController {
        let controller = CompactTabBarController()
        controller.delegate = context.coordinator
        let bridge = context.coordinator.bridge
        bridge.artworkSuspended = artworkSuspended
        bridge.activeTab = selectedTab

        let homeVC = makeTabHostingController(
            tab: .home, bridge: bridge,
            rootView: IOSHomeTabRoot(store: store, path: $homePath, bridge: bridge)
        )
        let classesVC = makeTabHostingController(
            tab: .classes, bridge: bridge,
            rootView: IOSClassesTabRoot(store: store, path: $classesPath, bridge: bridge)
        )
        let pinboardVC = makeTabHostingController(
            tab: .pinboard, bridge: bridge,
            rootView: IOSPinboardTabRoot(store: store, path: $pinboardPath, pinBubbleCoordinator: pinBubbleCoordinator, bridge: bridge)
        )
        let calVC = makeTabHostingController(
            tab: .calendar, bridge: bridge,
            rootView: IOSCalendarTabRoot(
                store: store,
                path: $calendarPath,
                calendarSearch: calendarSearch,
                flightCoordinator: flightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator,
                bridge: bridge
            )
        )

        let eventsVC = makeTabHostingController(
            tab: .events, bridge: bridge,
            rootView: IOSEventsTabRoot(store: store, path: $eventsPath, bridge: bridge)
        )

        let allTabControllers: [IOSTab: UIViewController] = [
            .home: homeVC,
            .classes: classesVC,
            .pinboard: pinboardVC,
            .calendar: calVC,
            .events: eventsVC
        ]
        context.coordinator.tabControllers = allTabControllers
        context.coordinator.lastVisibleTabs = visibleTabs

        controller.viewControllers = visibleTabs.compactMap { allTabControllers[$0] }
        controller.selectedIndex = visibleTabs.firstIndex(of: selectedTab) ?? 0
        controller.tabBar.tintColor = UIColor(resolvedAccent)
        controller.hidesCompactTabBar = hidesTabBar
        controller.onTabBarFrameChange = onTabBarFrameChange
        applyAppearanceStyle(to: controller)
        context.coordinator.lastInterfaceStyle = uiInterfaceStyle
        context.coordinator.lastAccentKey = resolvedAccentKey
        context.coordinator.lastIconPack = store.settings.iconPack
        context.coordinator.lastIconScale = displayScale
        flightCoordinator.snapshotSourceView = controller.view
        return controller
    }

    func updateUIViewController(_ uiViewController: CompactTabBarController, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        if !allowsTabIconPlayback || coord.lastVisibleTabs != visibleTabs {
            // Restore before replacing a pack's resting images or reordering items.
            uiViewController.iconPlayback.stop()
        }
        if coord.bridge.artworkSuspended != artworkSuspended {
            coord.bridge.artworkSuspended = artworkSuspended
        }
        if coord.bridge.activeTab != selectedTab { coord.bridge.activeTab = selectedTab }
        coord.bridge.onOpenQuickAdd = onOpenQuickAdd
        coord.bridge.onCreateClass = onCreateClass
        coord.bridge.onOpenPinComposer = onOpenPinComposer
        coord.bridge.onEditTask = onEditTask
        coord.bridge.onReplayOnboarding = onReplayOnboarding

        if coord.lastVisibleTabs != visibleTabs {
            coord.lastVisibleTabs = visibleTabs
            let nextVCs = visibleTabs.compactMap { coord.tabControllers[$0] }
            uiViewController.setViewControllers(nextVCs, animated: false)
            applyAppearanceStyle(to: uiViewController)
            uiViewController.refreshCompactTabBarLayout()
        }

        let targetIdx = visibleTabs.firstIndex(of: selectedTab) ?? 0
        if uiViewController.selectedIndex != targetIdx,
           targetIdx < (uiViewController.viewControllers?.count ?? 0) {
            uiViewController.iconPlayback.stop()
            uiViewController.selectedIndex = targetIdx
        }
        if uiViewController.hidesCompactTabBar != hidesTabBar {
            uiViewController.hidesCompactTabBar = hidesTabBar
        }
        uiViewController.onTabBarFrameChange = onTabBarFrameChange

        let accentKey = resolvedAccentKey
        if coord.lastAccentKey != accentKey {
            coord.lastAccentKey = accentKey
            coord.bridge.resolvedAccentHex = accentKey
            coord.bridge.resolvedAccent = resolvedAccent
            uiViewController.tabBar.tintColor = UIColor(resolvedAccent)
        }

        let style = uiInterfaceStyle
        if coord.lastInterfaceStyle != style {
            coord.lastInterfaceStyle = style
            applyAppearanceStyle(to: uiViewController)
        }

        if coord.lastIconPack != store.settings.iconPack || coord.lastIconScale != displayScale {
            uiViewController.iconPlayback.stop()
            coord.lastIconPack = store.settings.iconPack
            coord.lastIconScale = displayScale
            for (tab, vc) in coord.tabControllers {
                let imgs = RoweIconRenderer.tabBarImages(systemName: tab.icon, size: 22, pack: store.settings.iconPack, displayScale: displayScale)
                vc.tabBarItem.image = imgs.image
                vc.tabBarItem.selectedImage = imgs.selectedImage
            }
        }

        if flightCoordinator.snapshotSourceView !== uiViewController.view {
            flightCoordinator.snapshotSourceView = uiViewController.view
        }
    }

    private func makeTabHostingController<Content: View>(tab: IOSTab, bridge: IOSTabShellBridge, rootView: Content) -> UIViewController {
        let vc = UIHostingController(rootView: IOSHostedTabPreferences(store: store, bridge: bridge, tab: tab, content: rootView))
        vc.overrideUserInterfaceStyle = uiInterfaceStyle
        vc.view.backgroundColor = .systemBackground
        let imgs = RoweIconRenderer.tabBarImages(systemName: tab.icon, size: 22, pack: store.settings.iconPack, displayScale: displayScale)
        let item = UITabBarItem(title: nil, image: imgs.image, selectedImage: imgs.selectedImage)
        item.tag = tab.rawValue
        item.accessibilityLabel = tab.label
        if #unavailable(iOS 26.0) {
            item.imageInsets = UIEdgeInsets(top: 6, left: 0, bottom: -6, right: 0)
        }
        vc.tabBarItem = item
        return vc
    }

    @MainActor
    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var parent: CompactTabBarContainer
        let bridge: IOSTabShellBridge
        var lastInterfaceStyle: UIUserInterfaceStyle?
        var lastAccentKey: String = ""
        var lastIconPack: IconPackChoice?
        var lastIconScale: CGFloat?
        var tabControllers: [IOSTab: UIViewController] = [:]
        var lastVisibleTabs: [IOSTab] = IOSTab.allCases

        init(parent: CompactTabBarContainer) {
            self.parent = parent
            self.bridge = IOSTabShellBridge(
                resolvedAccent: parent.resolvedAccent,
                resolvedAccentHex: parent.resolvedAccentKey,
                onOpenQuickAdd: parent.onOpenQuickAdd,
                onCreateClass: parent.onCreateClass,
                onOpenPinComposer: parent.onOpenPinComposer,
                onEditTask: parent.onEditTask,
                onReplayOnboarding: parent.onReplayOnboarding
            )
        }

        func tabBarController(
            _ tabBarController: UITabBarController,
            animationControllerForTransitionFrom fromVC: UIViewController,
            to toVC: UIViewController
        ) -> UIViewControllerAnimatedTransitioning? {
            guard fromVC !== toVC,
                  let vcs = tabBarController.viewControllers,
                  let fromIdx = vcs.firstIndex(of: fromVC),
                  let toIdx = vcs.firstIndex(of: toVC) else {
                return nil
            }
            return CompactTabSpringTransitionAnimator(direction: toIdx >= fromIdx ? 1 : -1,
                reduced: parent.store.settings.reduceAnimations || UIAccessibility.isReduceMotionEnabled)
        }

        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            IOSHaptics.shared.toggle()
            IOSKeyboard.dismiss()
            guard let tab = IOSTab(rawValue: viewController.tabBarItem.tag) else { return }
            if let host = tabBarController as? CompactTabBarController {
                host.iconPlayback.play(tab.icon, in: host, allowed: parent.allowsTabIconPlayback)
            }
            if tab == parent.selectedTab {
                switch tab {
                case .home:
                    if !parent.homePath.isEmpty { parent.homePath.removeAll() }
                case .classes:
                    if !parent.classesPath.isEmpty { parent.classesPath.removeAll() }
                case .pinboard:
                    if !parent.pinboardPath.isEmpty { parent.pinboardPath.removeAll() }
                case .calendar:
                    if !parent.calendarPath.isEmpty { parent.calendarPath.removeAll() }
                case .events:
                    if !parent.eventsPath.isEmpty { parent.eventsPath.removeAll() }
                }
            } else {
                parent.selectedTab = tab
            }
        }
    }
}

/// Minimal, critically-damped native UIKit spring cross-fade & micro-lift for iOS tab switches:
/// Incoming tab blooms subtly upward/inward (`0.982 → 1.0`, `+5pt` lift, `±10pt` directional parallax)
/// while the outgoing tab softens out cleanly at 120Hz with zero NavigationStack teardown.
@MainActor
private final class CompactTabSpringTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let direction: CGFloat
    let reduced: Bool

    init(direction: CGFloat, reduced: Bool) {
        self.direction = direction
        self.reduced = reduced
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        reduced ? 0.12 : 0.26
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let toVC = transitionContext.viewController(forKey: .to),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view,
              let toView = transitionContext.view(forKey: .to) ?? toVC.view else {
            transitionContext.completeTransition(false)
            return
        }

        let container = transitionContext.containerView
        let finalFrame = transitionContext.finalFrame(for: toVC)
        toView.frame = finalFrame.isEmpty ? container.bounds : finalFrame
        toView.alpha = 0
        toView.transform = reduced ? .identity : CGAffineTransform(translationX: direction * 10, y: 5)
            .scaledBy(x: 0.982, y: 0.982)
        container.addSubview(toView)

        let spring = UISpringTimingParameters(
            dampingRatio: 0.90,
            initialVelocity: CGVector(dx: 0.22, dy: 0.22)
        )
        let duration = transitionDuration(using: transitionContext)
        let animator = reduced
            ? UIViewPropertyAnimator(duration: duration, curve: .easeOut, animations: nil)
            : UIViewPropertyAnimator(duration: duration, timingParameters: spring)
        animator.addAnimations {
            toView.alpha = 1
            toView.transform = .identity
            fromView.alpha = 0
            fromView.transform = self.reduced ? .identity : CGAffineTransform(translationX: -self.direction * 6, y: -2)
                .scaledBy(x: 0.992, y: 0.992)
        }
        animator.addCompletion { _ in
            let cancelled = transitionContext.transitionWasCancelled
            fromView.alpha = 1
            fromView.transform = .identity
            toView.alpha = 1
            toView.transform = .identity
            if cancelled {
                toView.removeFromSuperview()
            }
            transitionContext.completeTransition(!cancelled)
        }
        animator.startAnimation()
    }
}



private struct IOSSharedPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var resolvedAccent: Color? = nil
    var onBrowseAllDocs: (() -> Void)? = nil

    private var effectiveAccent: Color {
        resolvedAccent ?? Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        List {
            if store.sharedDocumentPreviews.isEmpty {
                RoweIsometricEmptyStateView(
                    kind: .sharedSpace,
                    title: "Nothing shared yet.",
                    subtitleHeadline: "Collaborations appear here.",
                    message: "Documents shared with your space will show up here automatically.",
                    actionTitle: onBrowseAllDocs != nil ? "Browse All Docs" : nil,
                    isPaused: store.settings.reduceAnimations
                ) {
                    IOSHaptics.shared.tap()
                    onBrowseAllDocs?()
                }
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
            } else {
                ForEach(store.sharedDocumentPreviews) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        Text("Shared by \(item.sharedByName)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .iosPullDownToSearch(isPresented: $store.isQuickOpenPresented, reduceMotion: store.settings.reduceAnimations)
        .navigationTitle("Shared with Me")
    }
}

// MARK: - Ported Global Contextual Search (QuickOpenPanel parity)

enum IOSQuickOpenItem: Identifiable {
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

// MARK: - Isolated Search Overlay & Fade Modifier (Prevents Root Shell Re-renders During Search Morph)

private struct IOSSearchFadeModifier: ViewModifier {
    let coordinator: IOSExpandableSearchCoordinator

    func body(content: Content) -> some View {
        let clamped = max(0, min(1, coordinator.progress))
        content
            .opacity(Double(max(0, 1 - clamped * 1.6)))
            .allowsHitTesting(clamped < 0.05)
    }
}

private struct IOSExpandableSearchOverlay: View {
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSExpandableSearchCoordinator
    let resolvedAccent: Color
    let measuredTopSafeArea: CGFloat
    var onNavigateRoute: (IOSRoute, IOSTab?) -> Void
    var onOpenCalendarItem: (IOSCalendarRowID) -> Void
    var onOpenPin: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    var body: some View {
        if coordinator.isVisible || coordinator.progress > 0.005 || coordinator.isExpanded {
            let clampedProgress = max(0, min(1, coordinator.progress))
            ZStack(alignment: .top) {
                Color.black.opacity(0.18 * clampedProgress)
                    .ignoresSafeArea()
                    .allowsHitTesting(coordinator.isExpanded)
                    .onTapGesture {
                        coordinator.collapse(store: store, reduceMotion: reduceMotion)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onEnded { value in
                                if value.translation.height < -32 || value.translation.height > 48 {
                                    coordinator.collapse(store: store, reduceMotion: reduceMotion)
                                }
                            }
                    )

                GeometryReader { quickGeo in
                    // Fixed height independent of keyboardHeight so opening/closing the keyboard never resizes mid-spring
                    let stableContentH = max(280, min(430, quickGeo.size.height * 0.50))
                    IOSExpandableSearchBar(
                        store: store,
                        progress: $coordinator.progress,
                        isExpanded: $coordinator.isExpanded,
                        resolvedAccent: resolvedAccent,
                        contentHeight: stableContentH,
                        safeAreaTop: measuredTopSafeArea,
                        screenWidth: quickGeo.size.width,
                        onNavigateRoute: onNavigateRoute,
                        onOpenPin: onOpenPin,
                        onOpenCalendarItem: onOpenCalendarItem,
                        onCommit: { navigation in
                            coordinator.collapse(store: store, reduceMotion: reduceMotion, onCollapsed: navigation)
                        },
                        onCollapse: {
                            coordinator.collapse(store: store, reduceMotion: reduceMotion)
                        }
                    )
                    .frame(width: quickGeo.size.width, height: quickGeo.size.height, alignment: .top)
                }
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(coordinator.isExpanded)
            }
        }
    }
}
