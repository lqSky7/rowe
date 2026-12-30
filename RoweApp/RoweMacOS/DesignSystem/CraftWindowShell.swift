import AppKit
import SwiftUI
import RoweCore

/// Shared desktop window sizing. Window dimensions are native points; sidebar
/// and content dimensions are logical points before the user-selected UI scale.
enum RoweMacWindowLayout {
    static let minimumWindow = CGSize(width: 900, height: 620)
    static let minimumSidebar = 220.0
    static let preferredSidebar = 240.0
    static let minimumContent = 420.0

    static func sidebarCap(containerWidth: Double) -> Double {
        guard containerWidth.isFinite, containerWidth > minimumSidebar + minimumContent else { return 0 }
        let tier = containerWidth <= 880 ? 280.0 : 400.0
        return min(tier, containerWidth - minimumContent)
    }

    static func sidebarWidth(preferred: Double, containerWidth: Double) -> Double {
        let cap = sidebarCap(containerWidth: containerWidth)
        guard cap >= minimumSidebar else { return 0 }
        return min(max(minimumSidebar, preferred.isFinite ? preferred : preferredSidebar), cap)
    }
}

extension View {
    /// Shared top-level workspace content contract. The SwiftUI WindowGroup
    /// uses .contentMinSize, so the native window derives its minimum from
    /// these exact content constraints. Direct AppKit hosts use the same view
    /// with NSHostingView's corresponding .minSize sizing policy.
    @MainActor
    func roweWorkspaceWindowBounds() -> some View {
        frame(minWidth: RoweMacWindowLayout.minimumWindow.width,
              minHeight: RoweMacWindowLayout.minimumWindow.height)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }
}

/// Main desktop window shell with sidebar-managed vertical tabs and a tiered
/// resizable left sidebar. Narrow windows reserve usable space for both panes.
struct CraftWindowShell: View {
    @Environment(\.accessibilityReduceMotion) private var systemDocumentReduceMotion
    @State private var docFlight: MacDocumentCardFlight

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Bindable var store: WorkspaceStore
    private var shellReducedMotion: Bool { store.settings.reduceAnimations || systemReduceMotion }
    private var modalTransition: AnyTransition { shellReducedMotion ? .opacity : .roweConvergeUnblur }
    @State private var inspectorTab: InspectorTab = .info
    @State private var documentSidebarTab: DocumentSidebarTab = .toc
    @State private var scrollTargetBlockId: String?
    @State private var dragStartSidebarWidth: Double?
    @State private var shortcutPractice = MacShortcutPractice()
    @State private var globalKeyMonitor: Any?
    @State private var sidebarPage: Int = 1
    @State private var taskFlightCoordinator = MacTaskFlightCoordinator()
    @State private var downsyncWaveCoordinator = MacDownsyncWaveCoordinator()
    @State private var showOnboarding: Bool
    @State private var isAppActive: Bool = true

    init(store: WorkspaceStore, documentFlight: MacDocumentCardFlight = MacDocumentCardFlight()) {
        _docFlight = State(initialValue: documentFlight)
        self.store = store
        _showOnboarding = State(initialValue: !store.settings.hasCompletedOnboarding)
    }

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
            let appliedSidebarWidth = RoweMacWindowLayout.sidebarWidth(
                preferred: store.leftSidebarWidth, containerWidth: containerWidth
            )
            let sidebarShown = store.isLeftSidebarVisible && !store.isFocusMode && appliedSidebarWidth > 0
            let retained = docFlight.retains(store)
            let inDocument = store.currentDestination.isDocumentPane || retained
            let contentWidth = max(1, scaledWidth - (sidebarShown ? appliedSidebarWidth : 0))

            ZStack(alignment: .topLeading) {
                // Keep elevated workspace chrome below modal scrims and dialogs.
                ZStack(alignment: .topLeading) {
                let connected = retained && docFlight.shown
                let libraryRoute = retained ? (docFlight.trip?.library ?? store.currentDestination) : store.currentDestination
                let docSpring: Animation = (systemDocumentReduceMotion || store.settings.reduceAnimations)
                    ? .easeOut(duration: 0.12) : .spring(duration: 0.43, bounce: 0.11)

                if inDocument {
                    DocumentSidebarHost(visible: sidebarShown, reduced: shellReducedMotion) {
                        sidebarPanel(width: appliedSidebarWidth, containerWidth: containerWidth)
                    }
                    .frame(width: appliedSidebarWidth, height: scaledHeight, alignment: .topLeading)
                    .roweSidebarGeometryProbe("documentSidebar")
                    .allowsHitTesting(sidebarShown)
                    .accessibilityHidden(!sidebarShown)
                    .zIndex(2)
                }
                HStack(spacing: 0) {
                    if inDocument {
                        Color.clear.frame(width: sidebarShown ? appliedSidebarWidth : 0)
                    } else if sidebarShown {
                        sidebarPanel(width: appliedSidebarWidth, containerWidth: containerWidth)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                            .zIndex(2)
                    }

                    ZStack {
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
                            docFlight.trip != nil && !retained ? nil : shellReducedMotion ? .linear(duration: 0.08) : .easeInOut(duration: 0.18),
                            value: libraryRoute
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                        .background {
                            if !connected {
                                MacSyncCaptureAnchor { view in
                                    downsyncWaveCoordinator.captureAnchorView = view
                                    taskFlightCoordinator.windowAnchor = view
                                }
                            }
                        }
                        .environment(\.roweArtworkSuspended, connected || showOnboarding || !isAppActive)
                        .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
                        .allowsHitTesting(!connected)
                        .accessibilityHidden(connected)

                        // The library remains mounted behind the editor in the exact same
                        // content pane to the right of the full-height sidebar.
                        ZStack {
                            if connected, let trip = docFlight.trip, let tile = docFlight.tile {
                                mainContentRouter(for: .document(trip.document))
                                    .environment(\.roweArtworkSuspended, showOnboarding || !isAppActive)
                                    .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
                                    .id(trip.document)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color(nsColor: .controlBackgroundColor))
                                    .background { MacSyncCaptureAnchor { view in
                                        downsyncWaveCoordinator.captureAnchorView = view
                                        taskFlightCoordinator.windowAnchor = view
                                    } }
                                    .overlay {
                                        if !showOnboarding {
                                            MacDownsyncWaveOverlay(waveCoordinator: downsyncWaveCoordinator, flightCoordinator: taskFlightCoordinator)
                                        }
                                    }
                                    .transition(documentTransition(tile: tile, size: CGSize(width: contentWidth, height: scaledHeight)))
                            }
                        }
                        .frame(width: contentWidth, height: scaledHeight)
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
                    }
                    .coordinateSpace(name: "macContentSpace")
                    .environment(\.documentSidebarInset, sidebarShown ? appliedSidebarWidth : 0)
                    // Some pane contents have a larger intrinsic width (e.g. toolbars).
                    // An infinity maximum still permits overflow and can center the
                    // whole HStack outside the window, clipping the sidebar's icons.
                    .frame(width: contentWidth, height: scaledHeight, alignment: .topLeading)
                    .clipped()
                    .roweSidebarGeometryProbe("content")
                    .zIndex(1)
                }
                .frame(width: scaledWidth, height: scaledHeight, alignment: .topLeading)

                // Floating glass sidebar-reopen button aligned dead-level with top bar buttons
                if !sidebarShown && !store.isFocusMode {
                    GlassCircleButton(systemImage: "sidebar.left", helpText: "Show Sidebar (⌘[)", size: 32) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                            store.toggleLeftSidebar()
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.top, 14)
                    .zIndex(4)
                }

                } // workspace + document chrome
                .transaction(value: sidebarShown) { layout in
                    if inDocument {
                        layout.animation = nil
                        layout.disablesAnimations = true
                    }
                }

                if store.isQuickOpenPresented {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                                store.isQuickOpenPresented = false
                            }
                        }

                    QuickOpenPanel(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(modalTransition)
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
                        onCommitTaskForFlight: { committedItem, _, cardFrame in
                            taskFlightCoordinator.launchSettleToRow(
                                item: committedItem, accentColor: resolvedAccentColor,
                                isDarkMode: isDarkAppearance, composerCardFrame: cardFrame
                            ) { connected in
                                guard store.activeTaskEditor == taskRequest else { return false }
                                var transaction = Transaction(animation: connected ? nil : .easeOut(duration: 0.12))
                                transaction.disablesAnimations = connected
                                withTransaction(transaction) { store.activeTaskEditor = nil }
                                return true
                            }
                        }
                    ) {
                        taskFlightCoordinator.clearEditingState()
                        store.activeTaskEditor = nil
                    }
                    .offset(x: 44, y: -56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }

                // Optical Metal Liquid Glass Bubble flight overlay (matching iOS behavior)
                MacTaskBubbleFlightOverlay(coordinator: taskFlightCoordinator)

                if let habitRequest = store.activeHabitEditor {
                    Color.black.opacity(0.22)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                                store.activeHabitEditor = nil
                            }
                        }

                    MacHabitEditorPopover(store: store, request: habitRequest) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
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
                        withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                            store.isLoginSheetPresented = false
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(modalTransition)
                }

                if let pinReq = store.pinPromptRequest {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture { store.pinPromptRequest = nil }

                    PinLockSheet(store: store, request: pinReq) {
                        withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                            store.pinPromptRequest = nil
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(modalTransition)
                }

                if showOnboarding {
                    RoweOnboardingView(
                        store: store,
                        onSignInRequested: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                                store.isLoginSheetPresented = true
                            }
                        },
                        onFinish: {
                            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                                showOnboarding = false
                            }
                        }
                    )
                    .environment(shortcutPractice)
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
            .sheet(item: $store.offlineLockRequest) { req in
                RoweOfflineLockSheet(store: store, request: req) { id in
                    if store.currentDestination == .document(id) { store.navigate(to: .allDocs) }
                }
            }
            .environment(\.macCollectFlightAnchors, store.activeTaskEditor != nil || taskFlightCoordinator.needsGeometry)
            .overlayPreferenceValue(MacFlightAnchors.self) { anchors in
                if store.activeTaskEditor != nil || taskFlightCoordinator.needsGeometry {
                    GeometryReader { proxy in
                        let frames = anchors.mapValues { proxy[$0] }
                        Color.clear.onChange(of: frames, initial: true) { _, value in
                            taskFlightCoordinator.updateVisibleAnchors(value, viewport: CGRect(origin: .zero, size: proxy.size))
                        }
                        .onChange(of: proxy.size) { _, size in
                            taskFlightCoordinator.updateVisibleAnchors(frames, viewport: CGRect(origin: .zero, size: size))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: scaledWidth, height: scaledHeight, alignment: .topLeading)
            .background(alignment: .topLeading) {
                // A zero-sized representable can be omitted by SwiftUI before
                // its NSView ever attaches to the actual restored window.
                RoweWindowConfigurator(hideTrafficLights: !sidebarShown)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .coordinateSpace(name: "macWindowSpace")
            .roweSidebarGeometryProbe("shell")
            .scaleEffect(uiScale, anchor: .topLeading)
        }
        .ignoresSafeArea(edges: .top)
        .onDisappear { docFlight.end() }
        .environment(\.documentCardFlight, docFlight)
        .tint(resolvedAccentColor)
        .environment(\.roweAccentColor, resolvedAccentColor)
        .environment(\.roweAppReduceMotion, store.settings.reduceAnimations)
        .environment(\.roweReduceAnimations, store.settings.reduceAnimations)
        .environment(\.roweIconPack, store.settings.iconPack)
        .toggleStyle(SwitchToggleStyle(tint: Color(hex: store.settings.accentColor.toggleTintHex(isDark: isDarkAppearance))))
        .onChange(of: shellReducedMotion) { _, reduced in
            if reduced { taskFlightCoordinator.cancelFlight(finishPendingSave: true); downsyncWaveCoordinator.reset() }
        }
        .onChange(of: store.activeTaskEditor) { _, newReq in
            if newReq != nil { taskFlightCoordinator.cancelFlight() }
            if case .edit(let item) = newReq {
                taskFlightCoordinator.activeEditingBlockId = item.block.id
            } else {
                taskFlightCoordinator.clearEditingState()
            }
        }
        .onChange(of: store.settings.appearanceMode) { _, mode in
            applyAppAppearance(mode)
        }
        .modifier(RoweAchievementUnlockNotice(store: store, enabled: !showOnboarding) {
            store.selectedSettingsSectionId = SettingsCategory.achievements.rawValue
            store.navigate(to: .settings)
        })
        .sheet(isPresented: Binding(
            get: { MacAppUpdater.shared.isRelaunchPromptPresented },
            set: { MacAppUpdater.shared.isRelaunchPromptPresented = $0 }
        )) {
            MacUpdateRelaunchSheet(store: store)
        }
        .onChange(of: store.settings.hasCompletedOnboarding) { _, completed in
            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                showOnboarding = !completed
            }
        }
        .onChange(of: showOnboarding) { _, onboarding in
            if onboarding {
                shortcutPractice = MacShortcutPractice()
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
                  !shellReducedMotion,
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
                  !shellReducedMotion,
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
            MacAppUpdater.shared.scheduleQuietLaunchCheckIfNeeded()
        }
        .onChange(of: store.focusBehavior.isEnabled) { _, enabled in
            if enabled {
                MacFocusTracker.shared.start(with: store)
            } else {
                MacFocusTracker.shared.stop()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
            store.handleAppBecameActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isAppActive = false
            store.sealOfflineDocumentsForPrivacy()
            store.flushPendingSyncImmediately()
        }
        .onDisappear {
            taskFlightCoordinator.cancelFlight()
            if let m = globalKeyMonitor {
                NSEvent.removeMonitor(m)
                globalKeyMonitor = nil
            }
        }
    }

    @ViewBuilder
    private func sidebarPanel(width: Double, containerWidth: Double) -> some View {
        leftSidebarPane(width: width, containerWidth: containerWidth)
            .overlay(alignment: .trailing) {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
            }
    }

    private func leftSidebarPane(width: Double, containerWidth: Double) -> some View {
        ZStack(alignment: .trailing) {
            leftSidebarContent
                .frame(width: width, alignment: .leading)
                .clipped()
                .background(MacSidebarBackdrop())
                .roweSidebarGeometryProbe("sidebar")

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
                                // Start from the allocated width, not a stale preferred
                                // width which may be capped on this display or at this scale.
                                dragStartSidebarWidth = width
                            }
                            let proposed = (dragStartSidebarWidth ?? width) + value.translation.width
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
           let doc = store.document(for: docId), store.isDocumentUnlocked(docId) {
            MacDocumentSidebarPager(page: $sidebarPage, reduceMotion: shellReducedMotion) {
                WorkspaceSidebarView(store: store, flightCoordinator: taskFlightCoordinator)
            } document: {
                DocumentSidebarView(store: store, document: doc, selectedTab: $documentSidebarTab) {
                    scrollTargetBlockId = $0
                }
            }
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
                    document: store.editorPresentation(for: doc),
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

    private func applySidebarResize(proposed: Double, containerWidth: Double) {
        // Keep the existing 48-point snap band below the usable minimum.
        let minimum = RoweMacWindowLayout.minimumSidebar
        guard proposed.isFinite, proposed >= minimum - 48 else { return }
        let snapped = RoweMacWindowLayout.sidebarWidth(preferred: proposed.rounded(), containerWidth: containerWidth)
        guard snapped > 0 else { return }
        if proposed < minimum && store.leftSidebarWidth != minimum {
            HapticsManager.shared.boundarySnap()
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
            if let window = taskFlightCoordinator.windowAnchor?.window, event.window !== window { return event }
            if showOnboarding, let shortcut = MacShortcutPractice.Shortcut(event) {
                if shortcutPractice.active && !event.isARepeat {
                    shortcutPractice.perform(shortcut)
                }
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if mods == .command, (event.keyCode == 33 || event.charactersIgnoringModifiers == "[") {
                HapticsManager.shared.toggle()
                withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
                    store.toggleLeftSidebar()
                }
                return nil
            }
            if mods == .command, (event.keyCode == 37 || event.charactersIgnoringModifiers?.lowercased() == "l") {
                HapticsManager.shared.tap()
                withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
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

/// Drag is one-to-one; only release runs a short spring. Keeping the presentation
/// position in the release model lets a second gesture catch a moving page.
private struct MacDocumentSidebarPager<Workspace: View, Document: View>: View {
    @Binding var page: Int
    let reduceMotion: Bool
    @ViewBuilder var workspace: () -> Workspace
    @ViewBuilder var document: () -> Document
    @State private var dragOrigin: Double?
    @State private var dragPosition: Double?
    @State private var release: Release?

    struct Release: Equatable {
        let start: Date
        let from, to, velocity: Double
    }

    private func position(at date: Date) -> Double {
        if let dragPosition { return dragPosition }
        guard let release else { return Double(page) }
        return RoweDesktopMotion.spring(from: release.from, to: release.to, velocity: release.velocity,
                                        elapsed: date.timeIntervalSince(release.start))
    }

    private func settle(_ destination: Int, velocity: Double = 0) {
        let now = Date()
        let from = position(at: now)
        dragOrigin = nil
        dragPosition = nil
        if page != destination { HapticsManager.shared.tap() }
        page = destination
        release = !reduceMotion && abs(from - Double(destination)) > 0.001
            ? Release(start: now, from: from, to: Double(destination), velocity: velocity) : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            TimelineView(.animation(paused: release == nil)) { timeline in
                let p = reduceMotion ? Double(page) : position(at: timeline.date)
                let moving = !reduceMotion && (release != nil || dragPosition != nil)
                ZStack(alignment: .topLeading) {
                    if page == 0 || moving {
                        workspace()
                            .frame(width: width)
                            .offset(x: -width * CGFloat(p))
                            .allowsHitTesting(page == 0 && !moving)
                            .accessibilityHidden(page != 0)
                    }
                    if page == 1 || moving {
                        document()
                            .frame(width: width)
                            .offset(x: width * CGFloat(1 - p))
                            .allowsHitTesting(page == 1 && !moving)
                            .accessibilityHidden(page != 1)
                    }
                }
                .frame(width: width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(0..<2, id: \.self) { idx in
                            Button { settle(idx) } label: {
                                Circle().fill(Color.primary.opacity(0.28))
                                    .frame(width: 7, height: 7)
                                    .frame(width: 34, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(idx == 0 ? "Workspace sidebar" : "Document sidebar")
                            .accessibilityAddTraits(page == idx ? .isSelected : [])
                        }
                    }
                    .overlay(alignment: .leading) {
                        Circle().fill(.primary).frame(width: 7, height: 7)
                            .offset(x: 13.5 + CGFloat(p) * 34).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .roweGlassCapsule(interactive: true)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(SidebarTwoFingerSwipeMonitor(changed: { delta in
                if dragOrigin == nil {
                    dragOrigin = position(at: Date())
                    release = nil
                }
                dragPosition = RoweDesktopMotion.pageProgress(from: dragOrigin ?? Double(page),
                                                              translation: Double(delta), width: Double(width))
            }, ended: { velocity, cancelled in
                guard let p = dragPosition else { return }
                let next = RoweDesktopMotion.landingPage(start: page, progress: p, velocity: Double(velocity),
                                                         width: Double(width), cancelled: cancelled)
                settle(next, velocity: -Double(velocity / width))
            }))
        }
        .task(id: release?.start) {
            guard let current = release else { return }
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, release == current else { return }
            release = nil
        }
        .onChange(of: reduceMotion) { _, _ in release = nil; dragPosition = nil; dragOrigin = nil }
    }
}

/// Only claim a precise, horizontal gesture that *began* over this sidebar. A
/// vertical gesture and its momentum stay with the underlying document outline.
private struct SidebarTwoFingerSwipeMonitor: NSViewRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (CGFloat, Bool) -> Void
    func makeNSView(context: Context) -> SwipeView { SwipeView() }
    func updateNSView(_ view: SwipeView, context: Context) { view.changed = changed; view.ended = ended }
    static func dismantleNSView(_ view: SwipeView, coordinator: ()) { view.detach() }

    final class SwipeView: NSView {
        var changed: ((CGFloat) -> Void)?
        var ended: ((CGFloat, Bool) -> Void)?
        private enum Axis { case idle, deciding, horizontal, vertical }
        private var axis = Axis.idle
        private var dx: CGFloat = 0, dy: CGFloat = 0, velocity: CGFloat = 0
        private var prev: TimeInterval = 0
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.consume(event) == true ? nil : event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            axis = .idle
        }

        private func consume(_ event: NSEvent) -> Bool {
            guard event.window === window, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return false }
            if event.phase.contains(.began) {
                let inside = bounds.contains(convert(event.locationInWindow, from: nil))
                axis = inside ? .deciding : .idle
                dx = 0; dy = 0; velocity = 0; prev = event.timestamp
            }
            guard axis != .idle else { return false }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                let captured = axis == .horizontal
                if captured { ended?(event.timestamp - prev < 0.09 ? velocity : 0, event.phase.contains(.cancelled)) }
                axis = .idle
                return captured
            }
            let x = event.scrollingDeltaX, y = event.scrollingDeltaY
            dx += x; dy += y
            if axis == .deciding && max(abs(dx), abs(dy)) >= 4 {
                axis = abs(dx) > abs(dy) * 1.2 ? .horizontal : .vertical
            }
            let dt = event.timestamp - prev
            if dt > 0.0001 && dt < 0.12 { velocity = 0.4 * velocity + 0.6 * x / CGFloat(dt) }
            prev = event.timestamp
            guard axis == .horizontal else { return false }
            changed?(dx)
            return true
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

/// Keep the aperture in drawing space. A changing frame inside a mask would
/// propose a fresh layout to the mask subtree on every spring tick.
private struct MacPortalAperture: Shape {
    let origin: PinFlightOrigin
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let aperture = origin.aperture(in: rect, progress: progress).rect
        let radius = 14 / origin.scale(for: rect.size) * max(0, 1 - progress)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: aperture)
    }
}

private struct MacDocumentPortal: ViewModifier {
    var progress: CGFloat
    let origin: PinFlightOrigin
    let size: CGSize
    let tile: AnyView

    func body(content: Content) -> some View {
        // The pose is affine in progress. SwiftUI interpolates the endpoints
        // with the original spring without reconstructing the live editor.
        let pose = origin.pose(for: size, in: size, progress: progress)
        let factor: CGFloat = 1 / origin.scale(for: size)
        let center = CGPoint(x: size.width / 2 + (origin.card.midX - origin.visible.midX) * factor,
                             y: size.height / 2 + (origin.card.midY - origin.visible.midY) * factor)
        return content
            .geometryGroup()
            .modifier(PortalFade(progress: progress, preview: false))
            .overlay {
                tile.frame(width: origin.card.width, height: origin.card.height)
                    .scaleEffect(factor)
                    .position(center)
                    .environment(\.documentIsFlyingReplica, true)
                    .modifier(PortalFade(progress: progress, preview: true))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipShape(MacPortalAperture(origin: origin, progress: progress))
            .scaleEffect(pose.scale, anchor: .topLeading)
            .offset(x: pose.translation.x, y: pose.translation.y)
    }
}

private struct PortalFade: AnimatableModifier {
    var progress: CGFloat
    let preview: Bool
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        #if ROWE_TRANSITION_TEST
        let _ = DocumentTransitionBenchmark.observePortal(progress)
        #endif
        let mix = min(1, max(0, (progress - 0.12) / 0.58))
        let alpha = Double(mix * mix * (3 - 2 * mix))
        // Outside the crossfade only one surface contributes pixels. Keep
        // the pane's full proposal while dropping the invisible subtree.
        if preview ? progress < 0.70 : progress > 0.12 {
            content.opacity(preview ? 1 - alpha : alpha)
        } else {
            Color.clear
        }
    }
}

extension EnvironmentValues {
    @Entry var documentSidebarInset: CGFloat = 0
}

extension View {
    /// Native geometry telemetry exists only in the isolated sidebar fixture.
    @MainActor @ViewBuilder
    func roweSidebarGeometryProbe(_ name: String) -> some View {
        #if ROWE_SIDEBAR_GEOMETRY_TEST
        let generation = SidebarGeometryRegression.sampling.generation
        background {
            GeometryReader { proxy in
                let sample = SidebarGeometryRegression.Sample(generation: generation, frame: proxy.frame(in: .global))
                Color.clear
                    .onChange(of: sample, initial: true) { _, sample in
                        SidebarGeometryRegression.record(name, sample: sample)
                    }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }
}

private extension WorkspaceDestination {
    var isDocumentPane: Bool {
        if case .document = self { return true }
        return false
    }
}

private struct DocumentSidebarHost<Panel: View>: NSViewRepresentable {
    let visible: Bool
    let reduced: Bool
    @ViewBuilder let panel: () -> Panel

    final class SlideView: NSView {
        var wasVisible: Bool?
        var host: NSHostingView<AnyView>?
        var revision = 0
    }

    func makeNSView(context: Context) -> SlideView {
        let view = SlideView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: SlideView, context: Context) {
        if visible {
            let content = AnyView(panel().environment(\.self, context.environment))
            if let host = view.host {
                host.rootView = content
            } else {
                let host = NSHostingView(rootView: content)
                // The shell already extends under the traffic lights. A nested
                // host otherwise insets the sidebar a second time for the title bar.
                host.safeAreaRegions = []
                host.sizingOptions = []
                host.frame = view.bounds
                host.autoresizingMask = [.width, .height]
                view.addSubview(host)
                view.host = host
            }
        }
        guard visible != view.wasVisible, let layer = view.layer else { return }
        let animate = view.wasVisible != nil && !reduced && view.bounds.width > 0
        view.wasVisible = visible
        view.revision += 1
        let revision = view.revision
        let end = visible ? 0 : -view.bounds.width
        let reversing = layer.animation(forKey: "rowe.slide") != nil
        let prior = reversing ? layer.presentation() : nil
        let start = prior?.transform.m41 ?? (visible ? -view.bounds.width : 0)
        let alpha: Float = prior?.opacity ?? (visible ? 0 : 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(end, 0, 0)
        layer.opacity = visible ? 1 : 0
        layer.removeAnimation(forKey: "rowe.slide")
        layer.removeAnimation(forKey: "rowe.fade")
        if animate {
            let slide = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.2)
            slide.keyPath = "transform.translation.x"
            slide.fromValue = start
            slide.toValue = end
            slide.duration = slide.settlingDuration
            layer.add(slide, forKey: "rowe.slide")
            #if ROWE_TRANSITION_TEST
            DocumentTransitionBenchmark.sidebarLayer = layer
            #endif
            let fade = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.2)
            fade.keyPath = "opacity"
            fade.fromValue = alpha
            fade.toValue = layer.opacity
            fade.duration = slide.duration
            layer.add(fade, forKey: "rowe.fade")
        }
        CATransaction.commit()
        if !visible {
            DispatchQueue.main.asyncAfter(deadline: .now() + (animate ? 0.55 : 0)) { [weak view] in
                guard let view, view.revision == revision else { return }
                view.host?.removeFromSuperview()
                view.host = nil
            }
        }
    }
}
