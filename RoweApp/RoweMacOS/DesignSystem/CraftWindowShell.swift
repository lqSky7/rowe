import AppKit
import SwiftUI
import RoweCore

/// Main desktop window shell with sidebar-managed vertical tabs (maximizing vertical
/// canvas space) and Craft's tiered resizable left sidebar (200pt min, 152-200pt snap,
/// 280/400pt caps across 640/880pt breakpoints).
struct CraftWindowShell: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Bindable var store: WorkspaceStore
    private var shellReducedMotion: Bool { store.settings.reduceAnimations || systemReduceMotion }
    private var modalTransition: AnyTransition { shellReducedMotion ? .opacity : .roweConvergeUnblur }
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

                HStack(spacing: 0) {
                    if sidebarShown && !isDocumentDest {
                        leftSidebarPane(width: appliedSidebarWidth, containerWidth: containerWidth)
                            .zIndex(2)
                            .ignoresSafeArea(edges: .top)
                    }

                    ZStack {
                        mainContentRouter
                            .id(store.currentDestination)
                            .transition(.opacity)

                        // Workspace-wide full-rainbow sync wave scoped strictly to the content pane
                        // so the live NSVisualEffectView sidebar never turns gray or loses vibrancy
                        if !showOnboarding {
                            MacDownsyncWaveOverlay(
                                waveCoordinator: downsyncWaveCoordinator,
                                flightCoordinator: taskFlightCoordinator
                            )
                        }
                    }
                    .animation(
                        shellReducedMotion ? .linear(duration: 0.08) : .easeInOut(duration: 0.18),
                        value: store.currentDestination
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                    .background(
                        MacSyncCaptureAnchor { view in
                            downsyncWaveCoordinator.captureAnchorView = view
                            taskFlightCoordinator.windowAnchor = view
                        }
                    )
                    .zIndex(1)
                }
                .ignoresSafeArea(edges: .top)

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
                        withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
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
                    .ignoresSafeArea()
                    .transition(.opacity)
                }
            }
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
            .coordinateSpace(name: "macWindowSpace")
            .frame(width: scaledWidth, height: scaledHeight)
            .scaleEffect(uiScale, anchor: .topLeading)
        }
        .tint(resolvedAccentColor)
        .environment(\.roweAccentColor, resolvedAccentColor)
        .environment(\.roweAppReduceMotion, store.settings.reduceAnimations)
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
        .onChange(of: store.hasLoadedFromDisk) { _, loaded in
            if loaded {
                applyAppAppearance(store.settings.appearanceMode)
                if !store.settings.hasCompletedOnboarding {
                    withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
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
            withAnimation(CraftTheme.craftSpring(reduceMotion: shellReducedMotion)) {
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
            taskFlightCoordinator.cancelFlight()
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
    private var mainContentRouter: some View {
        switch store.currentDestination {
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
