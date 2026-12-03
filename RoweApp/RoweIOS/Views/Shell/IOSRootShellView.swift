import SwiftUI
import UIKit
import RoweCore

enum IOSTab: Int, CaseIterable, Hashable {
    case home = 0
    case classes = 1
    case pinboard = 2
    case calendar = 3

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .classes: "books.vertical.fill"
        case .pinboard: "pin.fill"
        case .calendar: "calendar"
        }
    }

    var label: String {
        switch self {
        case .home: "Home"
        case .classes: "Classes"
        case .pinboard: "Pinboard"
        case .calendar: "Calendar"
        }
    }
}

enum IOSRoute: Hashable, Codable {
    case allDocs(folderId: String?, title: String, isTrash: Bool, initialSearch: String? = nil)
    case document(String)
    case settings
    case connections
    case sharedWithMe
}

private enum IOSNavigationPersistence {
    private static let tabKey = "rowe.ios.lastSelectedTab"
    private static let homePathKey = "rowe.ios.lastHomePath"
    private static let classesPathKey = "rowe.ios.lastClassesPath"
    private static let pinboardPathKey = "rowe.ios.lastPinboardPath"
    private static let calendarPathKey = "rowe.ios.lastCalendarPath"

    static func loadTab() -> IOSTab {
        let raw = UserDefaults.standard.integer(forKey: tabKey)
        return IOSTab(rawValue: raw) ?? .home
    }

    static func saveTab(_ tab: IOSTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: tabKey)
    }

    static func loadPath(for tab: IOSTab) -> [IOSRoute] {
        let key: String = switch tab {
        case .home: homePathKey
        case .classes: classesPathKey
        case .pinboard: pinboardPathKey
        case .calendar: calendarPathKey
        }
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([IOSRoute].self, from: data) else {
            return []
        }
        return decoded
    }

    static func savePath(_ path: [IOSRoute], for tab: IOSTab) {
        let key: String = switch tab {
        case .home: homePathKey
        case .classes: classesPathKey
        case .pinboard: pinboardPathKey
        case .calendar: calendarPathKey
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

    @State private var selectedTab: IOSTab = IOSNavigationPersistence.loadTab()
    @State private var homePath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .home)
    @State private var classesPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .classes)
    @State private var pinboardPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .pinboard)
    @State private var calendarPath: [IOSRoute] = IOSNavigationPersistence.loadPath(for: .calendar)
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
    @State private var flightCoordinator = IOSTaskFlightCoordinator()
    @State private var downsyncWaveCoordinator = IOSDownsyncWaveCoordinator()
    @State private var pinBubbleCoordinator = IOSPinBubbleCoordinator()
    @State private var showOnboarding: Bool = !UserDefaults.standard.bool(forKey: "rowe.hasCompletedOnboarding")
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

    private var activePath: [IOSRoute] {
        switch selectedTab {
        case .home: homePath
        case .classes: classesPath
        case .pinboard: pinboardPath
        case .calendar: calendarPath
        }
    }

    private var isPinboardRootOpen: Bool {
        selectedTab == .pinboard && pinboardPath.isEmpty && !showOnboarding
    }

    private var isInsideDocument: Bool {
        if case .document = activePath.last { return true }
        return false
    }

    private var isInsideSettings: Bool {
        if case .settings = activePath.last { return true }
        return false
    }

    private var shouldHideBottomControls: Bool {
        isInsideDocument || isInsideSettings || store.isQuickOpenPresented
    }

    private var activeFolderIdForCreation: String? {
        if case .allDocs(let folderId, _, let isTrash, _) = activePath.last, !isTrash {
            return folderId
        }
        return nil
    }

    private var shouldHidePlusOnCurrentHomeRoute: Bool {
        guard selectedTab == .home, let last = activePath.last else { return false }
        switch last {
        case .connections, .sharedWithMe:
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
        let validDocIds = Set(store.documents.filter { !$0.isTrashed }.map(\.id))
        let validFolderIds = Set(store.folders.map(\.id))
        func sanitize(_ path: [IOSRoute]) -> [IOSRoute] {
            path.filter { route in
                switch route {
                case .document(let id):
                    return validDocIds.contains(id)
                case .allDocs(let folderId, _, _, _):
                    if let folderId { return validFolderIds.contains(folderId) }
                    return true
                default:
                    return true
                }
            }
        }
        homePath = sanitize(homePath)
        classesPath = sanitize(classesPath)
        pinboardPath = sanitize(pinboardPath)
        calendarPath = sanitize(calendarPath)
    }

    var body: some View {
        shellWithSyncObservers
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
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                        keyboardHeight = 0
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
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
            .sheet(isPresented: $store.isLoginSheetPresented) {
                IOSLoginSheet(store: store)
                    .presentationDetents([.large])
                    .presentationCornerRadius(28)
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
            .onChange(of: store.hasLoadedFromDisk) { _, loaded in
                IOSHaptics.shared.isEnabled = store.settings.enableHaptics
                if loaded {
                    if !store.settings.hasCompletedOnboarding {
                        showOnboarding = true
                    }
                    sanitizePersistedPaths()
                }
            }
            .onChange(of: store.settings.enableHaptics) { _, enabled in
                IOSHaptics.shared.isEnabled = enabled
            }
            .onChange(of: selectedTab) { _, tab in
                IOSNavigationPersistence.saveTab(tab)
                syncStoreDestination(for: tab)
            }
            .onChange(of: homePath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .home)
            }
            .onChange(of: classesPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .classes)
            }
            .onChange(of: pinboardPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .pinboard)
            }
            .onChange(of: calendarPath) { _, path in
                IOSNavigationPersistence.savePath(path, for: .calendar)
            }
            .onChange(of: store.settings.hasCompletedOnboarding) { _, completed in
                showOnboarding = !completed
            }
    }

    private var shellWithSyncObservers: some View {
        shellWithNavigationObservers
            .onChange(of: isCalendarPageOpen) { _, open in
                if !open {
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
            .onChange(of: store.isQuickOpenPresented) { _, presented in
                if presented {
                    searchDragOffsetY = 0
                    searchDismissOpacity = 1.0
                    isDismissingSearchBySwipe = false
                }
            }
            .onAppear {
                handleShellAppear()
            }
    }

    private func handleKeyboardFrameChange(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let screenH = currentWindowScreenHeight()
        let newHeight = max(0, screenH - frame.minY)
        let isOverlayActive = showQuickAddSheet || showPinQuickAddSheet || store.isQuickOpenPresented || flightCoordinator.activeFlight != nil || pinBubbleCoordinator.isOverlayActive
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
              isCalendarPageOpen,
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
                selectedTab: $selectedTab,
                homePath: $homePath,
                classesPath: $classesPath,
                pinboardPath: $pinboardPath,
                calendarPath: $calendarPath,
                hidesTabBar: shouldHideBottomControls,
                preferredScheme: preferredScheme,
                resolvedAccent: resolvedAccent,
                flightCoordinator: flightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator,
                pinBubbleCoordinator: pinBubbleCoordinator,
                onOpenQuickAdd: { targetDate in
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
                    showOnboarding = true
                },
                onTabBarFrameChange: { rect in
                    tabBarPillRect = rect
                    if rect.width > 60 {
                        flightCoordinator.calendarTabCenter = CGPoint(
                            x: rect.minX + rect.width * (7.0 / 8.0),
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
                                if isPinboardRootOpen && store.settings.crazyPinboardComposer {
                                    pinRestingOrbButton(buttonSize: buttonSize, geoSize: geo.size, collapsedBottom: collapsedBottom)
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
                                        Image(systemName: "plus")
                                            .font(.system(size: 23, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .frame(width: buttonSize, height: buttonSize)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(RowePressScaleStyle())
                                    .roweIOSGlass(in: Circle(), interactive: true)
                                    .roweIOSGlassMorphID("taskComposerMorph", in: composerMorphNS)
                                    .opacity(hideDuringFlight ? 0 : 1)
                                    .scaleEffect(hideDuringFlight ? 0.72 : 1)
                                    .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hideDuringFlight)
                                    .padding(.trailing, 18)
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

            // Calendar-page-only full-rainbow sync wave (never shown on Home, Docs, Tasks, or Settings)
            if isCalendarPageOpen {
                IOSDownsyncWaveOverlay(
                    waveCoordinator: downsyncWaveCoordinator,
                    flightCoordinator: flightCoordinator
                )
            }

            // Global Contextual Search (Spotlight-style top card inside safe area, matching macOS QuickOpenPanel)
            if store.isQuickOpenPresented {
                Color.black.opacity(0.28 * searchDismissOpacity * max(0.25, 1.0 - max(0, searchDragOffsetY) / 280.0))
                    .ignoresSafeArea()
                    .onTapGesture {
                        IOSKeyboard.dismiss()
                        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.isQuickOpenPresented = false
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 8, coordinateSpace: .global)
                            .onChanged { value in
                                handleSearchDragChanged(value)
                            }
                            .onEnded { value in
                                handleSearchDragEnded(value)
                            }
                    )

                GeometryReader { quickGeo in
                    IOSQuickOpenView(
                        store: store,
                        resolvedAccent: resolvedAccent,
                        maxResultsHeight: max(112, min(380, quickGeo.size.height - 148)),
                        dragOffsetY: searchDragOffsetY,
                        onDragChanged: handleSearchDragChanged,
                        onDragEnded: handleSearchDragEnded,
                        onPullDownDismiss: triggerSearchSwipeDismiss,
                        onNavigateRoute: { route, targetTab in
                            if let targetTab { selectedTab = targetTab }
                            switch selectedTab {
                            case .home: homePath.append(route)
                            case .classes: classesPath.append(route)
                            case .pinboard: pinboardPath.append(route)
                            case .calendar: calendarPath.append(route)
                            }
                        },
                        onOpenPin: { pinId in
                            selectedTab = .pinboard
                            pinboardPath.removeAll()
                            store.highlightedPinId = pinId
                        }
                    )
                    .scaleEffect(max(0.94, 1.0 - max(0, searchDragOffsetY) / 1800.0))
                    .offset(y: searchDragOffsetY)
                    .opacity(searchDismissOpacity)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .frame(width: quickGeo.size.width, height: quickGeo.size.height, alignment: .top)
                }
                .transition(.roweConvergeUnblur)
            }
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
        guard isCalendarPageOpen,
              !store.settings.reduceAnimations,
              store.settings.crazySyncAnimation else { return }
        downsyncWaveCoordinator.trigger(
            taskIds: store.downsyncedTaskIds,
            addedTaskIds: store.downsyncedAddedTaskIds,
            rowFrames: flightCoordinator.rowFrames,
            isDarkMode: isDarkMode,
            sourceView: flightCoordinator.snapshotSourceView
        )
    }

    private func syncStoreDestination(for tab: IOSTab) {
        switch tab {
        case .home: store.navigate(to: .allDocs, recordHistory: false)
        case .classes: store.navigate(to: .classes, recordHistory: false)
        case .pinboard: store.navigate(to: .pinboard, recordHistory: false)
        case .calendar: store.navigate(to: .calendar, recordHistory: false)
        }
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
        pinBubbleCoordinator.restingOrbCenter = cornerCenter
        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            pinBubbleCoordinator.launchSurfaceProgress = 0
            pinBubbleCoordinator.overlayOpacity = 1
            pinBubbleCoordinator.animatedMetrics = PinBubbleLensMetrics(
                x: Double(cornerCenter.x),
                y: Double(cornerCenter.y),
                halfW: 62,
                halfH: 62,
                cornerRadius: 62,
                power: 0.72,
                dispersion: 0.48,
                backdropBlur: 0
            )
            pinBubbleCoordinator.mode = .draggingUp
        }

        let targetCenter = CGPoint(x: screenSize.width * 0.5, y: screenSize.height * 0.46)
        let targetW = min(366, max(288, screenSize.width - 28))
        let targetMetrics = PinBubbleLensMetrics(
            x: Double(targetCenter.x),
            y: Double(targetCenter.y),
            halfW: Double(targetW * 0.5),
            halfH: 64,
            cornerRadius: 34,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 6.5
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

    @ViewBuilder
    private func pinRestingOrbButton(buttonSize: CGFloat, geoSize: CGSize, collapsedBottom: CGFloat) -> some View {
        // Bottom-right corner quarter-visible optical Liquid Glass dome (modeled on lnreader-ios onboarding bubble).
        // Centered at (geoSize.width, geoSize.height) with radius 62pt so ONLY the top-left quarter peeks onto screen.
        let orbRadius: CGFloat = 62
        let orbDiameter: CGFloat = orbRadius * 2
        let cornerCenter = CGPoint(x: geoSize.width, y: geoSize.height)

        if !pinBubbleCoordinator.isOverlayActive {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        .white.opacity(isDarkMode ? 0.24 : 0.62),
                                        resolvedAccent.opacity(isDarkMode ? 0.20 : 0.14),
                                        .clear
                                    ],
                                    center: UnitPoint(x: 0.28, y: 0.28),
                                    startRadius: 4,
                                    endRadius: orbRadius * 0.92
                                )
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(isDarkMode ? 0.72 : 0.92),
                                        resolvedAccent.opacity(0.32),
                                        .white.opacity(isDarkMode ? 0.18 : 0.35)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    )
                    .shadow(color: .black.opacity(isDarkMode ? 0.42 : 0.16), radius: 14, x: -3, y: -3)

                Image(systemName: "pin.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                    .offset(x: -23, y: -23)
            }
            .frame(width: orbDiameter, height: orbDiameter)
            .contentShape(Circle())
            .position(x: cornerCenter.x, y: cornerCenter.y)
            .onAppear {
                pinBubbleCoordinator.restingOrbCenter = cornerCenter
                pinBubbleCoordinator.snapshotSourceView = flightCoordinator.snapshotSourceView
            }
            .onChange(of: geoSize) { _, newSize in
                pinBubbleCoordinator.restingOrbCenter = CGPoint(x: newSize.width, y: newSize.height)
            }
            .onTapGesture {
                openPinComposerFromTap(screenSize: geoSize)
            }
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .onChanged { value in
                        if pinBubbleCoordinator.mode == .resting {
                            pinBubbleCoordinator.snapshotSourceView = flightCoordinator.snapshotSourceView
                            pinBubbleCoordinator.captureBackdropIfNeeded()
                            IOSHaptics.shared.playPinTouchDown()
                            pinBubbleCoordinator.didCrossStretchThreshold = false
                            pinBubbleCoordinator.smoothedFingerVelocity = value.velocity
                            var noAnim = Transaction()
                            noAnim.disablesAnimations = true
                            withTransaction(noAnim) {
                                pinBubbleCoordinator.launchSurfaceProgress = 0
                                pinBubbleCoordinator.overlayOpacity = 1
                                pinBubbleCoordinator.animatedMetrics = PinBubbleLensMetrics(
                                    x: Double(cornerCenter.x),
                                    y: Double(cornerCenter.y),
                                    halfW: Double(orbRadius),
                                    halfH: Double(orbRadius),
                                    cornerRadius: Double(orbRadius),
                                    power: 0.72,
                                    dispersion: 0.48,
                                    backdropBlur: 0
                                )
                                pinBubbleCoordinator.mode = .draggingUp
                            }
                        }

                        let smoothed = PinSpringBoardPhysics.smoothVelocity(
                            instantaneous: value.velocity,
                            previous: pinBubbleCoordinator.smoothedFingerVelocity
                        )
                        pinBubbleCoordinator.smoothedFingerVelocity = smoothed

                        let targetCenter = CGPoint(x: geoSize.width * 0.5, y: geoSize.height * 0.46)
                        let dragMetrics = PinSpringBoardPhysics.viscoelasticDragFromResting(
                            startCenter: cornerCenter,
                            targetCenter: targetCenter,
                            fingerLocation: value.location,
                            smoothedVelocity: smoothed,
                            baseRadius: 34.0
                        )
                        withAnimation(.interactiveSpring(response: 0.11, dampingFraction: 0.88)) {
                            pinBubbleCoordinator.animatedMetrics = dragMetrics
                        }

                        if !pinBubbleCoordinator.didCrossStretchThreshold && value.translation.height < -38 {
                            pinBubbleCoordinator.didCrossStretchThreshold = true
                            IOSHaptics.shared.playPinStretchThreshold()
                        }
                    }
                    .onEnded { value in
                        let smoothed = PinSpringBoardPhysics.smoothVelocity(
                            instantaneous: value.velocity,
                            previous: pinBubbleCoordinator.smoothedFingerVelocity
                        )
                        pinBubbleCoordinator.smoothedFingerVelocity = .zero
                        let targetCenter = CGPoint(x: geoSize.width * 0.5, y: geoSize.height * 0.46)

                        if PinSpringBoardPhysics.shouldCommitOpen(
                            startY: cornerCenter.y,
                            currentY: value.location.y,
                            targetY: targetCenter.y,
                            velocityY: smoothed.height
                        ) || value.translation.height < -44 {
                            let cardW = min(366, max(288, geoSize.width - 28))
                            let openTarget = PinBubbleLensMetrics(
                                x: Double(targetCenter.x),
                                y: Double(targetCenter.y),
                                halfW: Double(cardW * 0.5),
                                halfH: 64,
                                cornerRadius: 34,
                                power: 0.72,
                                dispersion: 0.46,
                                backdropBlur: 6.5
                            )
                            let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
                                from: pinBubbleCoordinator.animatedMetrics.center,
                                to: targetCenter,
                                velocity: smoothed,
                                reduceMotion: store.settings.reduceAnimations
                            )
                            IOSHaptics.shared.playPinComposerPop(speedNorm: speedNorm)
                            withAnimation(spring) {
                                pinBubbleCoordinator.mode = .composing
                                pinBubbleCoordinator.animatedMetrics = openTarget
                            }
                        } else {
                            IOSHaptics.shared.playPinRebound()
                            let restMetrics = PinBubbleLensMetrics(
                                x: Double(cornerCenter.x),
                                y: Double(cornerCenter.y),
                                halfW: Double(orbRadius),
                                halfH: Double(orbRadius),
                                cornerRadius: Double(orbRadius),
                                power: 0.72,
                                dispersion: 0.48,
                                backdropBlur: 0
                            )
                            let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                                from: pinBubbleCoordinator.animatedMetrics.center,
                                to: cornerCenter,
                                velocity: smoothed,
                                reduceMotion: store.settings.reduceAnimations
                            )
                            withAnimation(spring) {
                                pinBubbleCoordinator.animatedMetrics = restMetrics
                            }
                            pinBubbleCoordinator.scheduleLaunchCompletion(after: store.settings.reduceAnimations ? 0.14 : 0.28) {
                                var noAnim = Transaction()
                                noAnim.disablesAnimations = true
                                withTransaction(noAnim) {
                                    pinBubbleCoordinator.backdropSnapshot = nil
                                    pinBubbleCoordinator.mode = .resting
                                }
                            }
                        }
                    }
            )
        }
    }

    private func handleShellAppear() {
        IOSHaptics.shared.isEnabled = store.settings.enableHaptics
        syncStoreDestination(for: selectedTab)
        if store.hasLoadedFromDisk {
            if !store.settings.hasCompletedOnboarding {
                showOnboarding = true
            }
            sanitizePersistedPaths()
        }
    }
}

// MARK: - Native UIKit Compact UITabBarController (No Private APIs)

final class CompactTabBarController: UITabBarController {
    var hidesCompactTabBar: Bool = false {
        didSet {
            setCompactTabBarHidden(hidesCompactTabBar, animated: oldValue != hidesCompactTabBar)
        }
    }
    var onTabBarFrameChange: ((CGRect) -> Void)?
    private var lastReportedPillRect: CGRect = .zero

    func setCompactTabBarHidden(_ hidden: Bool, animated: Bool) {
        if #available(iOS 18.0, *) {
            if isTabBarHidden != hidden {
                setTabBarHidden(hidden, animated: animated)
            }
        } else {
            if animated {
                if !hidden { tabBar.isHidden = false }
                UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                    self.tabBar.alpha = hidden ? 0 : 1
                } completion: { _ in
                    if hidden { self.tabBar.isHidden = true }
                }
            } else {
                tabBar.alpha = hidden ? 0 : 1
                tabBar.isHidden = hidden
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tabBar.itemPositioning = .centered
        tabBar.itemSpacing = 12
        tabBar.itemWidth = 52
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior = .never
        }
        #endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Flush leading x=0 so iOS 26's built-in Liquid Glass pill inset aligns crisply (~18pt from left edge)
        let maxAvailable = max(224, view.bounds.width - 88)
        let targetWidth = min(max(262, view.bounds.width * 0.72), min(304, maxAvailable))
        let currentFrame = tabBar.frame
        let xPosition: CGFloat = 0

        tabBar.frame = CGRect(
            x: xPosition,
            y: currentFrame.origin.y,
            width: targetWidth,
            height: currentFrame.height
        )
        tabBar.layoutIfNeeded()

        let pillRect = resolveVisualTabBarPillRect()
        if abs(pillRect.midY - lastReportedPillRect.midY) > 0.5 ||
           abs(pillRect.height - lastReportedPillRect.height) > 0.5 {
            lastReportedPillRect = pillRect
            DispatchQueue.main.async { [weak self] in
                self?.onTabBarFrameChange?(pillRect)
            }
        }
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

private struct CompactTabBarContainer: UIViewControllerRepresentable {
    @Bindable var store: WorkspaceStore
    @Binding var selectedTab: IOSTab
    @Binding var homePath: [IOSRoute]
    @Binding var classesPath: [IOSRoute]
    @Binding var pinboardPath: [IOSRoute]
    @Binding var calendarPath: [IOSRoute]
    let hidesTabBar: Bool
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

    @Namespace private var homeZoomNS
    @Namespace private var classesZoomNS
    @Namespace private var pinboardZoomNS
    @Namespace private var calendarZoomNS

    private var uiInterfaceStyle: UIUserInterfaceStyle {
        switch preferredScheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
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

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> CompactTabBarController {
        let controller = CompactTabBarController()
        controller.delegate = context.coordinator

        let homeVC = makeTabHostingController(tab: .home, rootView: AnyView(homeNavStack))
        let classesVC = makeTabHostingController(tab: .classes, rootView: AnyView(classesNavStack))
        let pinboardVC = makeTabHostingController(tab: .pinboard, rootView: AnyView(pinboardNavStack))
        let calVC = makeTabHostingController(tab: .calendar, rootView: AnyView(calendarNavStack))

        controller.viewControllers = [homeVC, classesVC, pinboardVC, calVC]
        controller.selectedIndex = selectedTab.rawValue
        controller.tabBar.tintColor = UIColor(resolvedAccent)
        controller.hidesCompactTabBar = hidesTabBar
        controller.onTabBarFrameChange = onTabBarFrameChange
        applyAppearanceStyle(to: controller)
        flightCoordinator.snapshotSourceView = controller.view
        return controller
    }

    func updateUIViewController(_ uiViewController: CompactTabBarController, context: Context) {
        context.coordinator.parent = self
        if uiViewController.selectedIndex != selectedTab.rawValue {
            uiViewController.selectedIndex = selectedTab.rawValue
        }
        uiViewController.tabBar.tintColor = UIColor(resolvedAccent)
        uiViewController.hidesCompactTabBar = hidesTabBar
        uiViewController.onTabBarFrameChange = onTabBarFrameChange
        applyAppearanceStyle(to: uiViewController)
        flightCoordinator.snapshotSourceView = uiViewController.view

        if let vcs = uiViewController.viewControllers, vcs.count == 4 {
            (vcs[0] as? UIHostingController<AnyView>)?.rootView = AnyView(homeNavStack)
            (vcs[1] as? UIHostingController<AnyView>)?.rootView = AnyView(classesNavStack)
            (vcs[2] as? UIHostingController<AnyView>)?.rootView = AnyView(pinboardNavStack)
            (vcs[3] as? UIHostingController<AnyView>)?.rootView = AnyView(calendarNavStack)
        }
    }

    private func makeTabHostingController(tab: IOSTab, rootView: AnyView) -> UIHostingController<AnyView> {
        let vc = UIHostingController(rootView: rootView)
        vc.overrideUserInterfaceStyle = uiInterfaceStyle
        vc.view.backgroundColor = .systemBackground
        let item = UITabBarItem(title: nil, image: UIImage(systemName: tab.icon), tag: tab.rawValue)
        item.accessibilityLabel = tab.label
        if #unavailable(iOS 26.0) {
            item.imageInsets = UIEdgeInsets(top: 6, left: 0, bottom: -6, right: 0)
        }
        vc.tabBarItem = item
        return vc
    }

    private var homeNavStack: some View {
        NavigationStack(path: $homePath) {
            IOSHomeView(
                store: store,
                zoomNamespace: homeZoomNS,
                onOpenDoc: { id in homePath.append(.document(id)) },
                onOpenAllDocs: { folderId, title, isTrash in
                    homePath.append(.allDocs(folderId: folderId, title: title, isTrash: isTrash))
                },
                onOpenSettings: { homePath.append(.settings) },
                onOpenConnections: { homePath.append(.connections) },
                onOpenShared: { homePath.append(.sharedWithMe) }
            )
            .navigationDestination(for: IOSRoute.self) { route in
                destinationView(for: route, path: $homePath, zoomNS: homeZoomNS)
            }
        }
    }

    private var classesNavStack: some View {
        NavigationStack(path: $classesPath) {
            IOSClassesView(
                store: store,
                zoomNamespace: classesZoomNS,
                onOpenDoc: { id in classesPath.append(.document(id)) },
                onOpenSettings: { classesPath.append(.settings) },
                onCreateClass: onCreateClass
            )
            .navigationDestination(for: IOSRoute.self) { route in
                destinationView(for: route, path: $classesPath, zoomNS: classesZoomNS)
            }
        }
    }

    private var pinboardNavStack: some View {
        NavigationStack(path: $pinboardPath) {
            IOSPinboardView(
                store: store,
                zoomNamespace: pinboardZoomNS,
                bubbleCoordinator: pinBubbleCoordinator,
                onOpenDoc: { id in pinboardPath.append(.document(id)) },
                onOpenSettings: { pinboardPath.append(.settings) },
                onOpenComposer: onOpenPinComposer
            )
            .navigationDestination(for: IOSRoute.self) { route in
                destinationView(for: route, path: $pinboardPath, zoomNS: pinboardZoomNS)
            }
        }
    }

    private var calendarNavStack: some View {
        NavigationStack(path: $calendarPath) {
            IOSCalendarTasksView(
                store: store,
                mode: .calendar,
                zoomNamespace: calendarZoomNS,
                flightCoordinator: flightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator,
                onOpenSettings: { calendarPath.append(.settings) },
                onOpenQuickAdd: onOpenQuickAdd,
                onEditTask: onEditTask
            )
            .navigationDestination(for: IOSRoute.self) { route in
                destinationView(for: route, path: $calendarPath, zoomNS: calendarZoomNS)
            }
        }
    }

    @ViewBuilder
    private func destinationView(for route: IOSRoute, path: Binding<[IOSRoute]>, zoomNS: Namespace.ID) -> some View {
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
                onOpenDoc: { id in path.wrappedValue.append(.document(id)) }
            )
            .navigationTransition(.zoom(sourceID: srcId, in: zoomNS))
        case .document(let docId):
            Group {
                if let doc = store.documents.first(where: { $0.id == docId }) {
                    IOSDocumentEditorView(store: store, document: doc)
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
            .navigationTransition(.zoom(sourceID: "doc-\(docId)", in: zoomNS))
        case .settings:
            IOSSettingsView(store: store, onReplayOnboarding: onReplayOnboarding)
                .navigationTransition(.zoom(sourceID: "settings-avatar", in: zoomNS))
        case .connections:
            IOSConnectionsView(store: store)
                .navigationTransition(.zoom(sourceID: "row-connections", in: zoomNS))
        case .sharedWithMe:
            IOSSharedPlaceholderView(store: store, resolvedAccent: resolvedAccent)
                .navigationTransition(.zoom(sourceID: "row-shared", in: zoomNS))
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var parent: CompactTabBarContainer
        init(parent: CompactTabBarContainer) { self.parent = parent }

        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            IOSHaptics.shared.toggle()
            IOSKeyboard.dismiss()
            guard let tab = IOSTab(rawValue: tabBarController.selectedIndex) else { return }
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
                }
            } else {
                parent.selectedTab = tab
            }
        }
    }
}



private struct IOSSharedPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var resolvedAccent: Color? = nil

    private var effectiveAccent: Color {
        resolvedAccent ?? Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        List {
            if store.sharedDocuments.isEmpty {
                RoweIsometricEmptyStateView(
                    kind: .sharedSpace,
                    title: "Nothing shared yet.",
                    subtitleHeadline: "Collaborations appear here.",
                    message: "Documents shared with your space will show up here automatically.",
                    isPaused: store.settings.reduceAnimations
                )
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
            } else {
                ForEach(store.sharedDocuments) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        Text("Shared by \(item.sharedByName)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Shared with Me")
    }
}

// MARK: - Ported Global Contextual Search (QuickOpenPanel parity)

private enum IOSQuickOpenItem: Identifiable {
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

private struct IOSQuickOpenView: View {
    @Bindable var store: WorkspaceStore
    let resolvedAccent: Color
    var maxResultsHeight: CGFloat = 380
    var dragOffsetY: CGFloat = 0
    var onDragChanged: (DragGesture.Value) -> Void
    var onDragEnded: (DragGesture.Value) -> Void
    var onPullDownDismiss: () -> Void
    var onNavigateRoute: (IOSRoute, IOSTab?) -> Void
    var onOpenPin: (String) -> Void

    @State private var query: String = ""
    @State private var isResultsScrolledDown: Bool = false
    @FocusState private var isFocused: Bool

    private var contextDisplayName: String {
        store.tabTitle(for: store.currentDestination)
    }

    private var items: [IOSQuickOpenItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(resolvedAccent)

                TextField("Search \(contextDisplayName) or anything…", text: $query)
                    .font(.system(size: 16))
                    .focused($isFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        if let first = items.first { activate(first) }
                    }

                Menu {
                    Section("Maximum Search Depth") {
                        ForEach(SearchMaxDepth.allCases, id: \.self) { depth in
                            Button {
                                store.updateSettings { $0.searchMaxDepth = depth }
                                store.performContextualSearch(query: query)
                            } label: {
                                Label(depth.label, systemImage: store.settings.searchMaxDepth == depth ? "checkmark" : "")
                            }
                        }
                    }
                    Toggle("Auto-Deepen", isOn: Binding(
                        get: { store.settings.searchAutoDeepen },
                        set: { val in
                            store.updateSettings { $0.searchAutoDeepen = val }
                            store.performContextualSearch(query: query)
                        }
                    ))
                    Button("Clear Query Cache", systemImage: "trash") {
                        store.clearSearchCache()
                    }
                    Button("Rebuild Index", systemImage: "arrow.clockwise") {
                        store.rebuildSearchIndex()
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }

                Button {
                    if !query.isEmpty {
                        query = ""
                    } else {
                        dismissSearch()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.10)))
                }
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider().opacity(0.25)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        rowView(for: item)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: maxResultsHeight)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, offsetY in
                isResultsScrolledDown = offsetY > 4
                if offsetY < -32 {
                    onPullDownDismiss()
                }
            }

            Divider().opacity(0.2)

            HStack(spacing: 8) {
                Label("Context: \(contextDisplayName)", systemImage: "scope")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                let activeLabel = query.trimmingCharacters(in: .whitespaces).isEmpty
                    ? store.settings.searchMaxDepth.label
                    : store.contextualSearchResponse.reachedDepth.label
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(activeLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if !query.trimmingCharacters(in: .whitespaces).isEmpty && store.contextualSearchResponse.servedFromCache {
                    Text("Cached")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .roweIOSGlassRoundedRect(radius: 26, interactive: false)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    guard !isResultsScrolledDown || dragOffsetY > 0 else { return }
                    onDragChanged(value)
                }
                .onEnded { value in
                    guard !isResultsScrolledDown || dragOffsetY > 0 else { return }
                    onDragEnded(value)
                }
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { isFocused = true }
        }
        .onChange(of: query) { _, newValue in
            store.performContextualSearch(query: newValue)
        }
    }

    private func dismissSearch() {
        IOSKeyboard.dismiss()
        withAnimation(IOSTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
            store.isQuickOpenPresented = false
        }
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
        case .pin: "pin.fill"
        case .folder: "folder"
        case .tag: "number"
        case .connection: "cloud"
        case .sharedDocument: "person.2"
        case .settingsSection: "gearshape"
        }
    }

    private func searchRow(_ title: String, icon: String, subtitle: String, badge: String?, isPrimaryScope: Bool, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(isPrimaryScope ? resolvedAccent : .secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let badge {
                    Text(badge)
                        .font(.system(size: 11, weight: isPrimaryScope ? .semibold : .regular))
                        .foregroundStyle(isPrimaryScope ? resolvedAccent : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(isPrimaryScope ? resolvedAccent.opacity(0.14) : Color.primary.opacity(0.08)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private func activate(_ item: IOSQuickOpenItem) {
        IOSHaptics.shared.tap()
        dismissSearch()
        switch item {
        case .searchHit(let hit):
            switch hit.kind {
            case .document(let docId):
                onNavigateRoute(.document(docId), nil)
            case .block(let docId, let blockId):
                store.activeBlockId = blockId
                onNavigateRoute(.document(docId), nil)
            case .task(let docId, _):
                onNavigateRoute(.document(docId), nil)
            case .pin(let pinId):
                onOpenPin(pinId)
            case .folder(let folderId):
                let name = store.folders.first(where: { $0.id == folderId })?.name ?? "Folder"
                onNavigateRoute(.allDocs(folderId: folderId, title: name, isTrash: false), .home)
            case .tag(let name):
                onNavigateRoute(.allDocs(folderId: nil, title: "#\(name)", isTrash: false, initialSearch: "#\(name)"), .home)
            case .connection:
                onNavigateRoute(.connections, .home)
            case .sharedDocument:
                onNavigateRoute(.sharedWithMe, .home)
            case .settingsSection:
                onNavigateRoute(.settings, nil)
            }
        case .recentDoc(let doc):
            onNavigateRoute(.document(doc.id), nil)
        case .createDoc(let title):
            let doc = store.createDocument(title: title, openImmediately: false)
            onNavigateRoute(.document(doc.id), nil)
        case .createTask(let title):
            _ = store.addInboxTask(title: title, scheduleDate: Calendar.current.startOfDay(for: Date()))
        case .newDocument:
            let doc = store.createDocument(openImmediately: false)
            onNavigateRoute(.document(doc.id), nil)
        }
    }
}
