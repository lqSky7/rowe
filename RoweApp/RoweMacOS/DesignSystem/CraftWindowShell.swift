import AppKit
import SwiftUI
import RoweCore

/// Main desktop window shell with sidebar-managed vertical tabs (maximizing vertical
/// canvas space) and Craft's tiered resizable left sidebar (200pt min, 152-200pt snap,
/// 280/400pt caps across 640/880pt breakpoints).
struct CraftWindowShell: View {
    @Environment(\.accessibilityReduceMotion) private var systemDocumentReduceMotion
    @State private var docFlight = MacDocumentCardFlight()

    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable var store: WorkspaceStore
    @State private var inspectorTab: InspectorTab = .info
    @State private var documentSidebarTab: DocumentSidebarTab = .toc
    @State private var scrollTargetBlockId: String?
    @State private var dragStartSidebarWidth: Double?
    @State private var globalKeyMonitor: Any?
    @State private var sidebarPage: Int = 1
    @State private var taskFlightCoordinator = MacTaskFlightCoordinator()
    @State private var downsyncWaveCoordinator = MacDownsyncWaveCoordinator()
    @State private var showOnboarding: Bool = !UserDefaults.standard.bool(forKey: "rowe.hasCompletedOnboarding")

    private var isDarkAppearance: Bool {
        switch store.settings.appearanceMode {
        case .light: false
        case .dark: true
        case .system: systemColorScheme == .dark
        }
    }

    private func applyAppAppearance(_ mode: AppearanceMode) {
        let target: NSAppearance? = switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = target
        for window in NSApp.windows {
            window.appearance = target
        }
    }

    /// Uses high-contrast accent shades in Light Mode and calm pastels in Dark Mode.
    private var resolvedAccentColor: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDarkAppearance))
    }

    var body: some View {
        GeometryReader { geo in
            let uiScale = CGFloat(min(max(store.settings.macOSUIScale, 0.85), 1.35))
            let scaledWidth = geo.size.width / uiScale
            let scaledHeight = geo.size.height / uiScale
            let containerWidth = scaledWidth
            let appliedSidebarWidth = computeAppliedSidebarWidth(containerWidth: containerWidth)
            let sidebarShown = store.isLeftSidebarVisible && !store.isFocusMode && appliedSidebarWidth > 0

            ZStack(alignment: .topLeading) {
                RoweWindowConfigurator(hideTrafficLights: !sidebarShown)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)

                let isDocumentDest: Bool = {
                    if case .document = store.currentDestination { return true }
                    return false
                }()

                let retained = docFlight.retains(store)
                let connected = retained && docFlight.shown
                let libraryRoute = retained ? (docFlight.trip?.library ?? store.currentDestination) : store.currentDestination
                let docSpring: Animation = (systemDocumentReduceMotion || store.settings.reduceAnimations)
                    ? .easeOut(duration: 0.12) : .spring(duration: 0.43, bounce: 0.11)

                HStack(spacing: 0) {
                    if sidebarShown && isDocumentDest && retained {
                        Color.clear.frame(width: appliedSidebarWidth)
                    } else if sidebarShown && !isDocumentDest {
                        leftSidebarPane(width: appliedSidebarWidth, containerWidth: containerWidth)
                            .zIndex(2)
                            .ignoresSafeArea(edges: .top)
                    }

                    ZStack {
                        mainContentRouter(for: libraryRoute)
                            .id(libraryRoute)
                            .transition(.opacity)

                        // Workspace-wide full-rainbow sync wave scoped strictly to the content pane
                        // so the live NSVisualEffectView sidebar never turns gray or loses vibrancy
                        if !showOnboarding && !connected {
                            MacDownsyncWaveOverlay(
                                waveCoordinator: downsyncWaveCoordinator,
                                flightCoordinator: taskFlightCoordinator
                            )
                        }
                    }
                    .animation(
                        docFlight.trip != nil && !retained ? nil : .easeInOut(duration: (systemDocumentReduceMotion || store.settings.reduceAnimations) ? 0.08 : 0.18),
                        value: libraryRoute
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                    .background {
                        if !connected {
                            MacSyncCaptureAnchor { downsyncWaveCoordinator.captureAnchorView = $0 }
                        }
                    }
                    .zIndex(1)
                }
                .ignoresSafeArea(edges: .top)

                .allowsHitTesting(!connected)
                .accessibilityHidden(connected)

                // The library remains mounted at its original width, including its
                // sidebar slot. The editor occupies the final window size throughout.
                ZStack {
                    if connected, let trip = docFlight.trip, let tile = docFlight.tile {
                        mainContentRouter(for: .document(trip.document))
                            .id(trip.document)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .background { MacSyncCaptureAnchor { downsyncWaveCoordinator.captureAnchorView = $0 } }
                            .overlay {
                                if !showOnboarding {
                                    MacDownsyncWaveOverlay(waveCoordinator: downsyncWaveCoordinator, flightCoordinator: taskFlightCoordinator)
                                }
                            }
                            .onExitCommand {
                                guard !(NSApp.keyWindow?.firstResponder is NSText),
                                      store.selectedBlockIds.isEmpty, !store.isQuickOpenPresented,
                                      store.pinPromptRequest == nil, !store.isLoginSheetPresented,
                                      store.activeTaskEditor == nil, store.canGoBack else { return }
                                store.goBack()
                            }
                            .transition(documentTransition(tile: tile, size: CGSize(width: scaledWidth, height: scaledHeight)))
                    }
                }
                .frame(width: scaledWidth, height: scaledHeight)
                .allowsHitTesting(connected)
                .animation(docSpring, value: connected)
                // Outside the animating subtree: a previous frame containing
                // readable content must not finish flying after a lock/delete.
                .opacity(retained ? 1 : 0)
                .transaction { t in
                    if !retained { t.animation = nil; t.disablesAnimations = true }
                }
                .onChange(of: store.currentDestination) { _, route in
                    guard let trip = docFlight.trip else { return }
                    if trip.presents(route, in: store.activeTabId) { return }
                    if route == trip.library, trip.tab == store.activeTabId {
                        let generation = docFlight.generation
                        withAnimation(docSpring, completionCriteria: .removed) {
                            docFlight.shown = false
                        } completion: {
                            if docFlight.generation == generation, !docFlight.shown { docFlight.end() }
                        }
                    } else { docFlight.end() }
                }
                .onChange(of: store.activeTabId) { _, _ in docFlight.end() }
                .onChange(of: retained) { _, valid in
                    if !valid, docFlight.trip != nil { docFlight.end() }
                }

                // In Document views, float the left sidebar as a GPU-composited glass drawer so
                // opening/closing it NEVER resizes or re-lays out large documents.
                if sidebarShown && isDocumentDest {
                    leftSidebarPane(width: appliedSidebarWidth, containerWidth: containerWidth)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(width: 1)
                        }
                        .shadow(color: .black.opacity(isDarkAppearance ? 0.42 : 0.14), radius: 22, x: 4, y: 0)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(3)
                        .ignoresSafeArea(edges: .top)
                }

                // Floating glass sidebar-reopen button aligned dead-level with top bar buttons
                if !sidebarShown && !store.isFocusMode {
                    GlassCircleButton(systemImage: "sidebar.left", helpText: "Show Sidebar (⌘[)", size: 32) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.toggleLeftSidebar()
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.top, 14)
                    .ignoresSafeArea(edges: .top)
                    .zIndex(4)
                }

                if store.isQuickOpenPresented {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.isQuickOpenPresented = false
                            }
                        }

                    QuickOpenPanel(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.roweConvergeUnblur)
                }

                if let taskRequest = store.activeTaskEditor {
                    Color.black.opacity(0.2)
                        .ignoresSafeArea()
                        .onTapGesture {
                            taskFlightCoordinator.clearEditingState()
                            store.activeTaskEditor = nil
                        }

                    TaskEditorPopover(
                        store: store,
                        request: taskRequest,
                        onCommitTaskForFlight: { committedItem, textFieldFrame, cardFrame in
                            var noAnim = Transaction()
                            noAnim.disablesAnimations = true
                            withTransaction(noAnim) {
                                store.activeTaskEditor = nil
                            }
                            taskFlightCoordinator.launchSettleToRow(
                                item: committedItem,
                                accentColor: resolvedAccentColor,
                                isDarkMode: isDarkAppearance,
                                textFieldFrame: textFieldFrame,
                                composerCardFrame: cardFrame
                            )
                        }
                    ) {
                        taskFlightCoordinator.clearEditingState()
                        store.activeTaskEditor = nil
                    }
                    .offset(x: 44, y: -56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.roweUnblur)
                }

                // Optical Metal Liquid Glass Bubble flight overlay (matching iOS behavior)
                MacTaskBubbleFlightOverlay(coordinator: taskFlightCoordinator)

                if let habitRequest = store.activeHabitEditor {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.activeHabitEditor = nil
                            }
                        }

                    MacHabitEditorPopover(store: store, request: habitRequest) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.activeHabitEditor = nil
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.roweUnblur)
                }

                if store.isLoginSheetPresented {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture { store.isLoginSheetPresented = false }

                    LoginModalView(store: store) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.isLoginSheetPresented = false
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.roweConvergeUnblur)
                }

                if let pinReq = store.pinPromptRequest {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture { store.pinPromptRequest = nil }

                    PinLockSheet(store: store, request: pinReq) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            store.pinPromptRequest = nil
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.roweConvergeUnblur)
                }

                if showOnboarding {
                    RoweOnboardingView(
                        store: store,
                        onSignInRequested: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                store.isLoginSheetPresented = true
                            }
                        },
                        onFinish: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                showOnboarding = false
                            }
                        }
                    )
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
            .coordinateSpace(name: "macWindowSpace")
            .frame(width: scaledWidth, height: scaledHeight)
            .scaleEffect(uiScale, anchor: .topLeading)
        }
        .onDisappear { docFlight.end() }
        .environment(\.documentCardFlight, docFlight)
        .tint(resolvedAccentColor)
        .environment(\.roweAccentColor, resolvedAccentColor)
        .environment(\.roweIconPack, store.settings.iconPack)
        .toggleStyle(SwitchToggleStyle(tint: Color(hex: store.settings.accentColor.toggleTintHex(isDark: isDarkAppearance))))
        .onChange(of: store.activeTaskEditor) { _, newReq in
            if case .edit(let item) = newReq {
                taskFlightCoordinator.activeEditingBlockId = item.block.id
            } else {
                taskFlightCoordinator.clearEditingState()
            }
        }
        .onChange(of: store.settings.appearanceMode) { _, mode in
            applyAppAppearance(mode)
        }
        .onChange(of: store.hasLoadedFromDisk) { _, loaded in
            if loaded {
                applyAppAppearance(store.settings.appearanceMode)
                if !store.settings.hasCompletedOnboarding {
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        showOnboarding = true
                    }
                }
            }
        }
        .modifier(RoweAchievementUnlockNotice(store: store, enabled: !showOnboarding) {
            store.selectedSettingsSectionId = SettingsCategory.achievements.rawValue
            store.navigate(to: .settings)
        })
        .onChange(of: store.settings.hasCompletedOnboarding) { _, completed in
            withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                showOnboarding = !completed
            }
        }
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
            guard store.isSignedIn,
                  !showOnboarding,
                  !store.settings.reduceAnimations,
                  store.settings.crazySyncAnimation,
                  taskFlightCoordinator.activeFlight == nil else { return }
            downsyncWaveCoordinator.beginConverging(isDarkMode: isDarkAppearance)
        }
        .onChange(of: store.isSyncing) { _, syncing in
            if !syncing {
                downsyncWaveCoordinator.finishConvergingIfIdle()
            }
        }
        .onChange(of: store.downsyncWaveId) { _, _ in
            guard !showOnboarding,
                  !store.settings.reduceAnimations,
                  store.settings.crazySyncAnimation,
                  taskFlightCoordinator.activeFlight == nil else { return }
            let isCalendar = store.currentDestination == .calendar
            downsyncWaveCoordinator.trigger(
                taskIds: isCalendar ? store.downsyncedTaskIds : [],
                addedTaskIds: isCalendar ? store.downsyncedAddedTaskIds : [],
                rowFrames: isCalendar ? taskFlightCoordinator.rowFrames : [:],
                isDarkMode: isDarkAppearance
            )
        }
        .onAppear {
            applyAppAppearance(store.settings.appearanceMode)
            HapticsManager.shared.isEnabled = store.settings.enableHaptics
            SoundManager.shared.isEnabled = store.settings.enableSound
            RoweAppIconRenderer.applyDockIcon(
                variantIndex: store.settings.selectedAppIconIndex,
                accentHex: store.settings.accentColor.hex
            )
            if store.hasLoadedFromDisk && !store.settings.hasCompletedOnboarding {
                showOnboarding = true
            }
            installGlobalShortcutMonitor()
            if store.focusBehavior.isEnabled {
                MacFocusTracker.shared.start(with: store)
            } else {
                MacFocusTracker.shared.stop()
            }
            MacBubbleMetalCache.shared.prewarm()
        }
        .onChange(of: store.focusBehavior.isEnabled) { _, enabled in
            if enabled {
                MacFocusTracker.shared.start(with: store)
            } else {
                MacFocusTracker.shared.stop()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.handleAppBecameActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            store.flushPendingSyncImmediately()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            store.flushPendingSyncImmediately()
        }
        .onDisappear {
            if let m = globalKeyMonitor {
                NSEvent.removeMonitor(m)
                globalKeyMonitor = nil
            }
        }
    }

    @ViewBuilder
    private func leftSidebarPane(width: Double, containerWidth: Double) -> some View {
        ZStack(alignment: .trailing) {
            leftSidebarContent
                .frame(width: width)
                .background(MacSidebarBackdrop())

            Rectangle()
                .fill(Color.clear)
                .frame(width: 6)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            if dragStartSidebarWidth == nil {
                                dragStartSidebarWidth = store.leftSidebarWidth
                            }
                            let proposed = (dragStartSidebarWidth ?? 240) + value.translation.width
                            applySidebarResize(proposed: proposed, containerWidth: containerWidth)
                        }
                        .onEnded { _ in
                            dragStartSidebarWidth = nil
                        }
                )
        }
    }

    @ViewBuilder
    private var leftSidebarContent: some View {
        if case .document(let docId) = store.currentDestination,
           let doc = store.document(for: docId) {
            Group {
                if sidebarPage == 0 {
                    WorkspaceSidebarView(store: store, flightCoordinator: taskFlightCoordinator)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    DocumentSidebarView(
                        store: store,
                        document: doc,
                        selectedTab: $documentSidebarTab,
                        onScrollToBlock: { blockId in
                            scrollTargetBlockId = blockId
                        }
                    )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations), value: sidebarPage)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 9) {
                    ForEach(0..<2, id: \.self) { idx in
                        Circle()
                            .fill(sidebarPage == idx ? Color.primary.opacity(0.88) : Color.primary.opacity(0.28))
                            .frame(width: 7, height: 7)
                            .scaleEffect(sidebarPage == idx ? 1.15 : 1.0)
                            .onTapGesture {
                                HapticsManager.shared.tap()
                                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                                    sidebarPage = idx
                                }
                            }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .roweGlassCapsule(interactive: true)
                .contentShape(Capsule())
                .onTapGesture {
                    HapticsManager.shared.tap()
                    withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                        sidebarPage = (sidebarPage == 0) ? 1 : 0
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .help("Two-finger swipe or click to switch between Workspace & Document Sidebar")
            }
            .background(
                SidebarTwoFingerSwipeMonitor(
                    onSwipeToWorkspace: {
                        guard sidebarPage != 0 else { return }
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            sidebarPage = 0
                        }
                    },
                    onSwipeToDocument: {
                        guard sidebarPage != 1 else { return }
                        HapticsManager.shared.tap()
                        withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                            sidebarPage = 1
                        }
                    }
                )
                .allowsHitTesting(false)
            )
            .clipped()
        } else {
            WorkspaceSidebarView(store: store, flightCoordinator: taskFlightCoordinator)
        }
    }

    @ViewBuilder
    private func mainContentRouter(for destination: WorkspaceDestination) -> some View {
        switch destination {
        case .allDocs:
            AllDocsView(store: store, filterTitle: "All Docs")
        case .classes:
            ClassesView(store: store)
        case .pinboard:
            PinboardView(store: store)
        case .folder(let folderId):
            let name = store.folders.first(where: { $0.id == folderId })?.name ?? "Folder"
            AllDocsView(store: store, filterTitle: name, folderId: folderId)
        case .tag(let tagName):
            AllDocsView(store: store, filterTitle: "#\(tagName)", tagFilter: tagName)
        case .trash:
            AllDocsView(store: store, filterTitle: "Trash", isTrashMode: true)
        case .tasks:
            AllTasksView(store: store, flightCoordinator: taskFlightCoordinator)
        case .calendar:
            CalendarTasksView(
                store: store,
                flightCoordinator: taskFlightCoordinator,
                downsyncWaveCoordinator: downsyncWaveCoordinator
            )
        case .connections:
            ConnectionsView(store: store)
        case .sharedWithMe:
            SharedWithMeView(store: store)
        case .settings:
            SettingsView(store: store)
        case .document(let docId):
            if let doc = store.document(for: docId) {
                DocumentEditorView(
                    store: store,
                    document: doc,
                    inspectorTab: $inspectorTab,
                    documentSidebarTab: $documentSidebarTab,
                    scrollTargetBlockId: $scrollTargetBlockId
                )
            } else {
                AllDocsView(store: store, filterTitle: "All Docs")
            }
        }
    }

    private func documentTransition(tile: AnyView, size: CGSize) -> AnyTransition {
        guard !systemDocumentReduceMotion, !store.settings.reduceAnimations,
              let trip = docFlight.trip, let geometry = docFlight.geometry else { return .opacity }
        let returning = !trip.presents(store.currentDestination, in: store.activeTabId)
        guard let origin = geometry.resolve(returning: returning, current: returning ? docFlight.liveOrigin?() : nil,
                                            eligible: docFlight.retains(store)) else { return .opacity }
        return .modifier(active: MacDocumentPortal(progress: 0, origin: origin, size: size, tile: tile),
                         identity: MacDocumentPortal(progress: 1, origin: origin, size: size, tile: tile))
    }

    /// Mirrors Craft's recovered LukiSplitViewController width tiering:
    /// <= 640 -> 0 cap, 640..<880 -> 280 cap, > 880 -> 400 cap.
    private func computeAppliedSidebarWidth(containerWidth: Double) -> Double {
        let cap: Double
        if containerWidth <= 640 {
            cap = 0
        } else if containerWidth <= 880 {
            cap = 280
        } else {
            cap = 400
        }
        guard cap > 0 else { return 0 }
        return min(max(200, store.leftSidebarWidth), cap)
    }

    private func applySidebarResize(proposed: Double, containerWidth: Double) {
        if proposed < 152 { return }
        let cap = containerWidth <= 880 ? 280.0 : 400.0
        let snapped: Double
        if proposed < 200 {
            if store.leftSidebarWidth != 200 {
                HapticsManager.shared.boundarySnap()
            }
            snapped = 200
        } else {
            snapped = min(proposed.rounded(), cap)
        }
        store.leftSidebarWidth = snapped
    }

    /// Guarantees ⌘[ (sidebar toggle), ⌘L (new task), and ⌘R (manual sync) fire reliably from any responder.
    private func installGlobalShortcutMonitor() {
        if let existing = globalKeyMonitor {
            NSEvent.removeMonitor(existing)
            globalKeyMonitor = nil
        }
        globalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if mods == .command, (event.keyCode == 33 || event.charactersIgnoringModifiers == "[") {
                HapticsManager.shared.toggle()
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    store.toggleLeftSidebar()
                }
                return nil
            }
            if mods == .command, (event.keyCode == 37 || event.charactersIgnoringModifiers?.lowercased() == "l") {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: store.settings.reduceAnimations)) {
                    if store.currentDestination == .pinboard {
                        store.isPinComposerPresented.toggle()
                    } else if store.activeTaskEditor != nil {
                        store.activeTaskEditor = nil
                    } else {
                        store.activeTaskEditor = .create(defaultDate: Calendar.current.startOfDay(for: Date()))
                    }
                }
                return nil
            }
            if mods == .command, (event.keyCode == 15 || event.charactersIgnoringModifiers?.lowercased() == "r") {
                guard store.isSignedIn else { return nil }
                HapticsManager.shared.tap()
                store.triggerManualSync()
                return nil
            }
            return event
        }
    }
}

/// Captures native macOS two-finger horizontal trackpad swipes over the sidebar
/// without interfering with vertical scrolling or momentum bounce.
private struct SidebarTwoFingerSwipeMonitor: NSViewRepresentable {
    var onSwipeToWorkspace: () -> Void
    var onSwipeToDocument: () -> Void

    func makeNSView(context: Context) -> SwipeCatcherView {
        let view = SwipeCatcherView()
        view.onSwipeToWorkspace = onSwipeToWorkspace
        view.onSwipeToDocument = onSwipeToDocument
        return view
    }

    func updateNSView(_ nsView: SwipeCatcherView, context: Context) {
        nsView.onSwipeToWorkspace = onSwipeToWorkspace
        nsView.onSwipeToDocument = onSwipeToDocument
    }

    static func dismantleNSView(_ nsView: SwipeCatcherView, coordinator: ()) {
        nsView.teardownMonitor()
    }

    final class SwipeCatcherView: NSView {
        var onSwipeToWorkspace: (() -> Void)?
        var onSwipeToDocument: (() -> Void)?
        private var monitor: Any?
        private var accumulatedX: CGFloat = 0
        private var didTriggerThisGesture = false
        private var lastTriggerUptime: TimeInterval = 0

        /// Never intercept clicks, hovers, or drags — only measure bounds for the scrollWheel monitor.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    self?.handleScroll(event)
                    return event
                }
            } else if window == nil {
                teardownMonitor()
            }
        }

        func teardownMonitor() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }

        private func handleScroll(_ event: NSEvent) {
            guard event.window === self.window else { return }

            // Always reset gesture state even if fingers lifted outside sidebar bounds.
            if event.phase == .began {
                accumulatedX = 0
                didTriggerThisGesture = false
            } else if event.phase == .ended || event.phase == .cancelled {
                accumulatedX = 0
                didTriggerThisGesture = false
                return
            }

            let localPoint = convert(event.locationInWindow, from: nil)
            guard bounds.contains(localPoint) else { return }

            // Ignore inertia/momentum phase so a single swipe never double-flips.
            guard event.momentumPhase.isEmpty, !didTriggerThisGesture else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastTriggerUptime > 0.35 else { return }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            guard abs(dx) > abs(dy) * 1.15 else { return }

            accumulatedX += dx
            let threshold: CGFloat = 20
            if accumulatedX >= threshold {
                didTriggerThisGesture = true
                lastTriggerUptime = now
                accumulatedX = 0
                onSwipeToWorkspace?()
            } else if accumulatedX <= -threshold {
                didTriggerThisGesture = true
                lastTriggerUptime = now
                accumulatedX = 0
                onSwipeToDocument?()
            }
        }
    }
}

// The session belongs to one shell, not the workspace/store shared between windows.
@MainActor @Observable
final class MacDocumentCardFlight {
    private(set) var owner: DocumentFlightOwner?
    private(set) var generation = 0
    var shown = false
    private(set) var trip: DocumentCardTrip?
    private(set) var tile: AnyView?
    private(set) var geometry: DocumentFlightGeometry?
    private(set) var liveOrigin: (@MainActor () -> PinFlightOrigin?)?
    var hiddenID: String? { trip?.document }

    static func owner(for store: WorkspaceStore) -> DocumentFlightOwner {
        DocumentFlightOwner(server: store.serverURL, sessionServer: store.authSession?.serverURL, user: store.authSession?.user.id)
    }

    func retains(_ store: WorkspaceStore) -> Bool {
        guard owner == Self.owner(for: store), let trip, trip.retains(store.currentDestination, in: store.activeTabId),
              let doc = store.document(for: trip.document) else { return false }
        return !doc.isLocked && !doc.isTrashed
    }

    func begin(_ trip: DocumentCardTrip, owner: DocumentFlightOwner, tile: AnyView, tapped: PinFlightOrigin,
               resolve: @escaping @MainActor () -> PinFlightOrigin?) {
        generation += 1
        self.owner = owner
        self.shown = true
        self.trip = trip
        self.tile = tile
        self.geometry = DocumentFlightGeometry(tapped: tapped)
        self.liveOrigin = resolve
    }
    func end() { owner = nil; shown = false; trip = nil; tile = nil; geometry = nil; liveOrigin = nil }
}
private enum MacDocumentCardFlightKey: EnvironmentKey {
    static var defaultValue: MacDocumentCardFlight? { nil }
}
extension EnvironmentValues {
    var documentCardFlight: MacDocumentCardFlight? {
        get { self[MacDocumentCardFlightKey.self] }
        set { self[MacDocumentCardFlightKey.self] = newValue }
    }
}

private struct MacDocumentPortal: AnimatableModifier {
    var progress: CGFloat
    let origin: PinFlightOrigin
    let size: CGSize
    let tile: AnyView

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let pose = origin.pose(for: size, in: size, progress: progress)
        let aperture = origin.aperture(in: CGRect(origin: .zero, size: size), progress: progress).rect
        let factor: CGFloat = 1 / origin.scale(for: size)
        let center = CGPoint(x: size.width / 2 + (origin.card.midX - origin.visible.midX) * factor,
                             y: size.height / 2 + (origin.card.midY - origin.visible.midY) * factor)
        let mix: CGFloat = min(1, max(0, (progress - 0.12) / 0.58))
        let alpha = Double(1 - mix * mix * (3 - 2 * mix))
        let radius: CGFloat = 14 * factor * max(0, 1 - progress)
        return content
            .opacity(1 - alpha) // transparent list rows must not expose editor text on frame zero
            .overlay {
                if progress < 0.70 {
                    tile.frame(width: origin.card.width, height: origin.card.height)
                        .scaleEffect(factor)
                        .position(center)
                        .environment(\.documentIsFlyingReplica, true)
                        .opacity(alpha)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .mask {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .frame(width: aperture.width, height: aperture.height)
            }
            .scaleEffect(pose.scale, anchor: .topLeading)
            .offset(x: pose.translation.x, y: pose.translation.y)
    }
}
