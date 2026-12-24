import SwiftUI
import RoweCore

/// An opaque destination may keep its source mounted for the return morph. Its
/// artwork must retain state/layout without continuing to schedule invisible frames.
private struct RoweArtworkSuspendedKey: EnvironmentKey {
    static let defaultValue = false
}
private struct RoweReduceAnimationsKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var roweArtworkSuspended: Bool {
        get { self[RoweArtworkSuspendedKey.self] }
        set { self[RoweArtworkSuspendedKey.self] = newValue }
    }
    var roweReduceAnimations: Bool {
        get { self[RoweReduceAnimationsKey.self] }
        set { self[RoweReduceAnimationsKey.self] = newValue }
    }
}

// MARK: - Reactive Mascot Bus (Settings, Tasks, Sidebar)

public struct BloubReactionPayload: Equatable, Sendable {
    public var state: BloubStateId
    public var expression: BloubExpressionId
    public var caption: String?
    public var cue: MascotChoreography.Input?
    public var token: UUID

    public init(state: BloubStateId, expression: BloubExpressionId, caption: String? = nil, cue: MascotChoreography.Input? = nil, token: UUID = UUID()) {
        self.state = state
        self.expression = expression
        self.caption = caption
        self.cue = cue
        self.token = token
    }
}

@MainActor
@Observable
public final class RoweMascotReactionBus {
    public static let shared = RoweMascotReactionBus()

    public var settingsReaction = BloubReactionPayload(state: .idle, expression: .attentive)
    public var tasksReaction = BloubReactionPayload(state: .idle, expression: .neutral)
    public var sidebarReaction = BloubReactionPayload(state: .idle, expression: .neutral)

    private var settingsResetTask: Task<Void, Never>?
    private var tasksResetTask: Task<Void, Never>?
    private var sidebarResetTask: Task<Void, Never>?

    private init() {}

    private func pickRandom(
        from pool: [(BloubStateId, BloubExpressionId)],
        avoiding current: BloubReactionPayload
    ) -> (BloubStateId, BloubExpressionId) {
        let filtered = pool.filter { $0.0 != current.state || $0.1 != current.expression }
        return (filtered.isEmpty ? pool : filtered).randomElement() ?? (.idle, .neutral)
    }

    private func pickRandomCaptioned(
        from pool: [(BloubStateId, BloubExpressionId, String)],
        avoiding current: BloubReactionPayload
    ) -> (BloubStateId, BloubExpressionId, String) {
        let filtered = pool.filter { $0.0 != current.state || $0.1 != current.expression }
        return (filtered.isEmpty ? pool : filtered).randomElement() ?? (.burst, .happy, "Nice!")
    }

    // MARK: - Settings Reactions

    public func triggerSettings(
        state: BloubStateId,
        expression: BloubExpressionId,
        caption: String? = nil,
        duration: Double = 2.6,
        cue: MascotChoreography.Input = .inspect,
        mirrorToSidebar: Bool = true
    ) {
        let payload = BloubReactionPayload(state: state, expression: expression, caption: caption, cue: cue)
        settingsReaction = payload
        settingsResetTask?.cancel()
        settingsResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.settingsReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
        if mirrorToSidebar {
            triggerSidebar(state: state, expression: expression, duration: min(duration, 2.2), cue: cue)
        }
    }

    public func reactSettingCategorySelected(_ categoryTitle: String) {
        let lower = categoryTitle.lowercased()
        let pool: [(BloubStateId, BloubExpressionId)]
        let caption: String
        let duration: Double
        if lower.contains("appearance") || lower.contains("theme") {
            pool = [(.swirl, .curious), (.play, .excited), (.orbit, .proud), (.wide, .happy)]
            caption = "Styling mode"
            duration = 1.8
        } else if lower.contains("general") || lower.contains("workspace") {
            pool = [(.hexagon, .attentive), (.wide, .curious), (.egg, .neutral), (.wink, .attentive)]
            caption = "Workspace"
            duration = 1.8
        } else if lower.contains("notification") {
            pool = [(.notify, .surprised), (.notify, .attentive), (.alert, .curious), (.wide, .surprised)]
            caption = "Alerts & pings"
            duration = 2.0
        } else if lower.contains("search") {
            pool = [(.thinking, .curious), (.wide, .attentive), (.hexagon, .curious), (.orbit, .attentive)]
            caption = "Deep search"
            duration = 2.0
        } else if lower.contains("sync") || lower.contains("cloud") {
            pool = [(.orbit, .excited), (.comet, .proud), (.swirl, .happy), (.play, .excited)]
            caption = "Cloud sync"
            duration = 2.2
        } else if lower.contains("import") || lower.contains("export") || lower.contains("backup") {
            pool = [(.egg, .curious), (.hexagon, .attentive), (.thinking, .attentive), (.swirl, .curious)]
            caption = "Data & backups"
            duration = 1.9
        } else if lower.contains("account") || lower.contains("profile") {
            pool = [(.wink, .happy), (.play, .proud), (.wide, .happy), (.burst, .excited)]
            caption = "Account"
            duration = 1.8
        } else if lower.contains("shortcut") || lower.contains("keyboard") {
            pool = [(.play, .proud), (.comet, .excited), (.burst, .happy), (.wink, .proud)]
            caption = "Shortcuts"
            duration = 1.8
        } else {
            pool = [(.wide, .attentive), (.wink, .curious), (.swirl, .attentive), (.hexagon, .curious)]
            caption = categoryTitle
            duration = 1.6
        }
        let pick = pickRandom(from: pool, avoiding: settingsReaction)
        triggerSettings(state: pick.0, expression: pick.1, caption: caption, duration: duration, mirrorToSidebar: false)
    }

    public func reactSettingToggle(_ name: String, isOn: Bool) {
        let lower = name.lowercased()
        let pool: [(BloubStateId, BloubExpressionId)]
        let caption: String
        if lower.contains("reduce") && lower.contains("animation") {
            pool = isOn
                ? [(.sleep, .sleepy), (.idle, .shy), (.egg, .neutral)]
                : [(.comet, .excited), (.burst, .happy), (.play, .laughing)]
            caption = isOn ? "Calm motion" : "Full motion!"
        } else if lower.contains("sound") || lower.contains("haptic") {
            pool = isOn
                ? [(.notify, .happy), (.burst, .excited), (.play, .laughing)]
                : [(.idle, .unimpressed), (.wink, .shy), (.sleep, .sleepy)]
            caption = isOn ? "\(name) on" : "\(name) muted"
        } else if lower.contains("crazy") || lower.contains("liquid") {
            pool = isOn
                ? [(.burst, .laughing), (.comet, .excited), (.swirl, .laughing), (.orbit, .excited)]
                : [(.wink, .shy), (.idle, .neutral), (.egg, .unimpressed)]
            caption = isOn ? "Extra playful!" : "Kept subtle"
        } else if lower.contains("notification") || lower.contains("email") || lower.contains("reminder") {
            pool = isOn
                ? [(.notify, .attentive), (.notify, .surprised), (.wide, .excited)]
                : [(.sleep, .sleepy), (.wink, .shy), (.idle, .unimpressed)]
            caption = isOn ? "Alerts active" : "Quiet hours"
        } else if lower.contains("diagnostic") || lower.contains("debug") {
            pool = isOn
                ? [(.exclaim, .wary), (.thinking, .curious), (.alert, .attentive)]
                : [(.idle, .neutral), (.wink, .happy), (.egg, .neutral)]
            caption = isOn ? "Diagnostics on" : "Diagnostics off"
        } else if lower.contains("hide") {
            pool = isOn
                ? [(.wink, .shy), (.sleep, .shy), (.egg, .wary)]
                : [(.wide, .surprised), (.play, .happy), (.burst, .excited)]
            caption = isOn ? "Tucked away" : "Back in view"
        } else if lower.contains("sidebar") && lower.contains("mascot") {
            pool = isOn
                ? [(.play, .happy), (.burst, .excited), (.wink, .laughing)]
                : [(.idle, .sad), (.sleep, .sad), (.egg, .shy)]
            caption = isOn ? "Hanging out in sidebar!" : "I'll wait here"
        } else if lower.contains("search") {
            pool = isOn
                ? [(.thinking, .curious), (.orbit, .attentive), (.hexagon, .curious)]
                : [(.idle, .unimpressed), (.wink, .neutral), (.egg, .unimpressed)]
            caption = isOn ? "Auto-deepen on" : "Manual depth"
        } else {
            pool = isOn
                ? [(.swirl, .happy), (.play, .excited), (.wink, .proud), (.burst, .happy)]
                : [(.wink, .neutral), (.egg, .shy), (.idle, .unimpressed)]
            caption = isOn ? "\(name) enabled" : "\(name) off"
        }
        let pick = pickRandom(from: pool, avoiding: settingsReaction)
        triggerSettings(state: pick.0, expression: pick.1, caption: caption)
    }

    public func reactSettingPicker(_ name: String, value: String) {
        let lower = name.lowercased()
        let valLower = value.lowercased()
        let pool: [(BloubStateId, BloubExpressionId)]
        let caption: String
        if lower.contains("appearance") {
            if valLower.contains("dark") {
                pool = [(.sleep, .sleepy), (.wink, .shy), (.orbit, .attentive)]
                caption = "Dark mode"
            } else if valLower.contains("light") {
                pool = [(.wide, .excited), (.burst, .happy), (.comet, .proud)]
                caption = "Bright & clear"
            } else {
                pool = [(.swirl, .attentive), (.hexagon, .curious), (.play, .happy)]
                caption = "Matches system"
            }
        } else if lower.contains("accent") || lower.contains("color") {
            pool = [(.orbit, .proud), (.burst, .excited), (.swirl, .happy), (.play, .laughing)]
            caption = value
        } else if lower.contains("icon") {
            pool = [(.hexagon, .curious), (.swirl, .excited), (.wink, .proud), (.play, .happy)]
            caption = value
        } else if lower.contains("scale") {
            pool = [(.wide, .surprised), (.burst, .curious), (.egg, .surprised)]
            caption = "Scale \(value)"
        } else if lower.contains("shape") {
            pool = [(.swirl, .proud), (.play, .happy), (.burst, .excited), (.wink, .laughing)]
            caption = value
        } else if lower.contains("style") {
            pool = [(.play, .excited), (.orbit, .proud), (.swirl, .happy)]
            caption = value
        } else if lower.contains("transition") {
            pool = [(.comet, .excited), (.swirl, .curious), (.burst, .happy)]
            caption = "\(value) transition"
        } else if lower.contains("search") || lower.contains("depth") {
            pool = [(.thinking, .curious), (.hexagon, .attentive), (.orbit, .curious)]
            caption = value
        } else if lower.contains("week") || lower.contains("hour") || lower.contains("date") {
            pool = [(.egg, .attentive), (.hexagon, .curious), (.wink, .happy)]
            caption = value
        } else {
            pool = [(.wink, .happy), (.swirl, .curious), (.play, .proud)]
            caption = value
        }
        let pick = pickRandom(from: pool, avoiding: settingsReaction)
        triggerSettings(state: pick.0, expression: pick.1, caption: caption)
    }

    public func reactSettingAction(_ action: String, isDestructive: Bool = false) {
        let lower = action.lowercased()
        let pool: [(BloubStateId, BloubExpressionId)]
        let duration: Double
        if isDestructive {
            pool = [(.alert, .scared), (.exclaim, .wary), (.alert, .sad)]
            duration = 2.8
        } else if lower.contains("sync") {
            pool = [(.orbit, .excited), (.comet, .proud), (.swirl, .happy)]
            duration = 3.0
        } else if lower.contains("error") || lower.contains("fail") {
            pool = [(.exclaim, .angry), (.alert, .confused), (.exclaim, .wary)]
            duration = 2.8
        } else if lower.contains("onboard") || lower.contains("welcome") {
            pool = [(.comet, .excited), (.burst, .happy), (.play, .laughing)]
            duration = 2.4
        } else {
            pool = [(.burst, .proud), (.play, .happy), (.wink, .excited)]
            duration = 2.4
        }
        let pick = pickRandom(from: pool, avoiding: settingsReaction)
        triggerSettings(state: pick.0, expression: pick.1, caption: action, duration: duration)
    }

    // MARK: - Tasks Header Reactions

    public func triggerTasks(
        state: BloubStateId,
        expression: BloubExpressionId,
        caption: String? = nil,
        duration: Double = 2.6,
        cue: MascotChoreography.Input = .nod,
        mirrorToSidebar: Bool = true
    ) {
        let payload = BloubReactionPayload(state: state, expression: expression, caption: caption, cue: cue)
        tasksReaction = payload
        tasksResetTask?.cancel()
        tasksResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.tasksReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
        if mirrorToSidebar {
            triggerSidebar(state: state, expression: expression, duration: min(duration, 2.2), cue: cue)
        }
    }

    public func reactTaskAdded() {
        let pick = pickRandom(from: [
            (.wide, .excited),
            (.notify, .attentive),
            (.play, .happy),
            (.comet, .curious),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "New task!", duration: 2.2)
    }

    public func reactTaskCompleted(remaining: Int, total: Int) {
        if remaining == 0 && total > 0 {
            let pick = pickRandomCaptioned(from: [
                (.orbit, .proud, "All clear!"),
                (.burst, .laughing, "All done!"),
                (.comet, .excited, "Zero left!"),
            ], avoiding: tasksReaction)
            triggerTasks(state: pick.0, expression: pick.1, caption: pick.2, duration: 3.4, cue: .celebrate)
            return
        }
        let choice = pickRandomCaptioned(from: [
            (.burst, .happy, "Nice!"),
            (.wink, .laughing, "Done!"),
            (.swirl, .excited, "Keep going!"),
            (.comet, .proud, "Crushed it!"),
            (.play, .happy, "Checked off!"),
            (.orbit, .excited, "Smooth!"),
        ], avoiding: tasksReaction)
        triggerTasks(state: choice.0, expression: choice.1, caption: choice.2, duration: 2.4, cue: .celebrate)
    }

    public func reactTaskUncompleted() {
        let pick = pickRandom(from: [
            (.thinking, .confused),
            (.egg, .wary),
            (.wide, .curious),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Back on the list", duration: 2.0)
    }

    public func reactTaskCanceled() {
        let pick = pickRandom(from: [
            (.alert, .unimpressed),
            (.wink, .shy),
            (.idle, .unimpressed),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Crossed out", duration: 2.2)
    }

    public func reactTaskDeleted() {
        let pick = pickRandom(from: [
            (.exclaim, .sad),
            (.alert, .scared),
            (.egg, .sad),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Deleted", duration: 2.2)
    }

    public func reactTaskPinned(isPinned: Bool) {
        let pool: [(BloubStateId, BloubExpressionId)] = isPinned
            ? [(.notify, .attentive), (.wide, .proud), (.hexagon, .excited)]
            : [(.wink, .shy), (.egg, .neutral), (.idle, .unimpressed)]
        let pick = pickRandom(from: pool, avoiding: tasksReaction)
        triggerTasks(
            state: pick.0,
            expression: pick.1,
            caption: isPinned ? "Pinned!" : "Unpinned",
            duration: 2.0
        )
    }

    public func reactTaskRescheduled() {
        let pick = pickRandom(from: [
            (.hexagon, .curious),
            (.swirl, .attentive),
            (.thinking, .attentive),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Rescheduled", duration: 2.2, cue: .inspect)
    }

    public func reactHabitCompleted() {
        let pick = pickRandom(from: [
            (.play, .proud),
            (.burst, .excited),
            (.comet, .happy),
            (.orbit, .laughing),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Habit streak!", duration: 2.4, cue: .celebrate)
    }

    // MARK: - Sidebar Reactions

    public func triggerSidebar(
        state: BloubStateId,
        expression: BloubExpressionId,
        duration: Double = 2.2,
        cue: MascotChoreography.Input = .inspect
    ) {
        sidebarReaction = BloubReactionPayload(state: state, expression: expression, cue: cue)
        sidebarResetTask?.cancel()
        sidebarResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.sidebarReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
    }

    public func reactSidebarTap() -> (BloubStateId, BloubExpressionId) {
        let pool: [(BloubStateId, BloubExpressionId)] = [
            (.wink, .happy), (.wide, .surprised), (.idle, .shy), (.swirl, .laughing)
        ]
        let pick = pickRandom(from: pool, avoiding: sidebarReaction)
        triggerSidebar(state: pick.0, expression: pick.1, duration: 2.4)
        return pick
    }
}

// MARK: - Scene-local activity
// Publish only semantic interactions, never typed text or global input events.
@MainActor @Observable
private final class BloubRoom {
    var input: MascotChoreography.Input = .activity
    var sequence: UInt = 0
    private var lastPresence = -Double.infinity
    func send(_ input: MascotChoreography.Input) {
        // Typing updates document timestamps frequently. A quiet-period hint every
        // two seconds is sufficient; don't publish a new pose for each character.
        if input == .activity {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastPresence >= 2 else { return }
            lastPresence = now
        }
        self.input = input
        sequence &+= 1
    }
}

private struct BloubRoomKey: EnvironmentKey {
    static let defaultValue: BloubRoom? = nil
}

private extension EnvironmentValues {
    var bloubRoom: BloubRoom? {
        get { self[BloubRoomKey.self] }
        set { self[BloubRoomKey.self] = newValue }
    }
}

@MainActor
struct RoweMascotActivityScope: ViewModifier {
    let store: WorkspaceStore
    @State private var room = BloubRoom()

    func body(content: Content) -> some View {
        content
            .environment(\.bloubRoom, room)
            .background { BloubActivityObserver(store: store, room: room) }
    }
}

/// Reads of the active document (including typing) register on this leaf, not the
/// ancestor that wraps the entire iOS or macOS shell. This view never handles input.
private struct BloubActivityObserver: View {
    let store: WorkspaceStore
    let room: BloubRoom

    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: store.currentDestination) { _, _ in room.send(.activity) }
            .onChange(of: store.activeDocument?.updatedAt) { _, _ in room.send(.activity) }
            .onChange(of: store.isQuickOpenPresented) { _, open in room.send(open ? .inspect : .activity) }
            .onChange(of: store.activeTaskEditor != nil) { _, editing in room.send(editing ? .inspect : .activity) }
    }
}

// MARK: - AppSettings Helpers

public extension AppSettings {
    var mascotShape: BloubShapeId {
        BloubShapeId(rawValue: mascotShapeRaw) ?? .circle
    }

    var mascotStyle: BloubRenderStyle {
        BloubRenderStyle(rawValue: mascotStyleRaw) ?? .plush
    }

    var mascotColor: BloubColorId {
        BloubColorId(rawValue: mascotColorRaw) ?? .accent
    }

    var mascotPlushTransition: BloubPlushTransition {
        BloubPlushTransition(rawValue: mascotPlushTransitionRaw) ?? .flip
    }
}

// MARK: - BloubMascotView (Native SwiftUI Canvas + TimelineView)

public struct BloubMascotView: View {
    public var state: BloubStateId
    public var expression: BloubExpressionId
    public var shape: BloubShapeId
    public var style: BloubRenderStyle
    public var plushTransition: BloubPlushTransition
    public var color: Color
    public var size: CGFloat
    public var frozenAt: Double?
    public var reducedMotion: Bool
    public var interactive: Bool
    public var companionReaction: BloubReactionPayload?
    private var onPet: (() -> Void)? = nil
    public var onTap: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roweArtworkSuspended) private var artworkSuspended
    @Environment(\.bloubRoom) private var room
    @State private var choreography = MascotChoreography()
    @State private var wakingFace: BloubFrame?
    @State private var quietCuddle = false
    @State private var rendering = BloubRenderFrames()
    private var engine: BloubBotEngine { rendering.live(state: state, shape: shape, expression: expression) }
    @State private var originUptime = ProcessInfo.processInfo.systemUptime
    @State private var transitionStartedAt: Double = -10
    @State private var tapBounceAt: Double = -10
    @State private var isHovered: Bool = false
    @State private var lastHoverActivity = -Double.infinity
    @State private var appeared = false
    @State private var lastActivity = 0.0
    @State private var restingFrame: Double?

    public init(
        state: BloubStateId = .idle,
        expression: BloubExpressionId = .neutral,
        shape: BloubShapeId = .circle,
        style: BloubRenderStyle = .plush,
        plushTransition: BloubPlushTransition = .flip,
        color: Color = Color.accentColor,
        size: CGFloat = 72,
        frozenAt: Double? = nil,
        reducedMotion: Bool = false,
        interactive: Bool = true,
        companionReaction: BloubReactionPayload? = nil,
        onTap: (() -> Void)? = nil
    ) {
        self.state = state
        self.expression = expression
        self.shape = shape
        self.style = style
        self.plushTransition = plushTransition
        self.color = color
        self.size = size
        self.frozenAt = frozenAt
        self.reducedMotion = reducedMotion
        self.interactive = interactive
        self.companionReaction = companionReaction
        self.onTap = onTap
    }

    // A modifier keeps existing trailing closures unambiguously bound to onTap.
    func onCompanionPet(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.onPet = action
        return view
    }

    public static func resolvedColor(for choice: BloubColorId, accent: Color, isDark: Bool) -> Color {
        accent
    }

    private static let notifBlue = colorFromHex(BloubGeometry.notifBlueHex)

    private static func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt32(cleaned, radix: 16) else { return .primary }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private var elapsedNow: Double {
        ProcessInfo.processInfo.systemUptime - originUptime
    }

    private var calm: Bool { reducedMotion || systemReduceMotion }
    private var isLiveCompanion: Bool { interactive && companionReaction != nil && frozenAt == nil }

    public var body: some View {
        Group {
            if isLiveCompanion {
                picture
                    .contentShape(Rectangle())
                    .gesture(LongPressGesture(minimumDuration: 0.45)
                        .exclusively(before: TapGesture())
                        .onEnded { gesture in
                            switch gesture {
                            case .first: pet(hold: true)
                            case .second: pet(hold: false)
                            }
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Bloub")
                    .accessibilityHint("Activate to play, or choose Pet Bloub.")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { pet(hold: false) }
                    .accessibilityAction(named: Text("Pet Bloub")) { pet(hold: true) }
            } else if interactive && frozenAt == nil {
                // The independently directed onboarding mascot keeps its original tap semantics.
                picture.contentShape(Circle()).onTapGesture { pet(hold: false) }
            } else {
                picture.accessibilityHidden(true)
            }
        }
        .task(id: lastActivity) {
            guard isLiveCompanion else { return }
            do { try await Task.sleep(for: .seconds(MascotChoreography.sleepAfter + 1)) }
            catch { return }
            while !Task.isCancelled {
                if choreography.sample(at: elapsedNow).beat == .asleep {
                    restingFrame = elapsedNow
                    return
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
        .onChange(of: companionReaction?.token) { _, _ in
            guard let cue = companionReaction?.cue else { return }
            receive(cue)
        }
        .onChange(of: isLiveCompanion ? room?.sequence : nil) { _, _ in
            if let room { receive(room.input) }
        }
        .onChange(of: calm) { _, _ in quietCuddle = false }
        .onChange(of: frozenAt != nil) { _, frozen in
            if frozen { rendering.discardLive() } else { resetPerformance() }
        }
        .onChange(of: scenePhase) { _, phase in
            // No activity queue or catch-up animations from a background window.
            if phase == .active { resetPerformance() }
        }
        .onChange(of: state) { _, newState in
            let now = elapsedNow
            rendering.currentEngine?.setState(newState, now: now, forceRestart: true)
            transitionStartedAt = now
        }
        .onChange(of: expression) { _, newExpr in
            rendering.currentEngine?.setExpression(newExpr, now: elapsedNow)
        }
        .onChange(of: shape) { _, newShape in
            rendering.currentEngine?.setShape(newShape, now: elapsedNow)
        }
        .onAppear { appeared = true; resetPerformance() }
        .onDisappear { appeared = false; rendering.discardStill() }
        #if os(macOS)
        .onContinuousHover { phase in
            guard interactive, frozenAt == nil, !calm, scenePhase == .active else { return }
            switch phase {
            case .active(let pt):
                if !isHovered || elapsedNow - lastHoverActivity > 2 {
                    receive(.activity)
                    lastHoverActivity = elapsedNow
                }
                isHovered = true
                let nx = BloubGeometry.clamp((Double(pt.x / max(size, 1)) - 0.5) * 2.0, -1, 1)
                let ny = BloubGeometry.clamp((Double(pt.y / max(size, 1)) - 0.5) * 2.0, -1, 1)
                let target = BloubLook(
                    yaw: -26 + nx * 16,
                    pitch: 10 - ny * 13,
                    mix: 0.85,
                    spin: 0,
                    wander: 0.15
                )
                engine.setLook(target, now: elapsedNow, morph: 0.14)
            case .ended:
                isHovered = false
                engine.setLook(nil, now: elapsedNow, morph: 0.30)
            }
        }
        #endif
    }

    @ViewBuilder private var picture: some View {
        Group {
            if let frozenAt {
                still(at: frozenAt)
            } else if calm || scenePhase != .active || (!interactive && state == .idle) {
                // Non-interactive idle mascots (e.g. toolbar icons, calendar empty states)
                // stay completely static instead of ticking a 15 FPS TimelineView forever.
                still(at: state.previewPoseTime)
            } else {
                TimelineView(.animation(minimumInterval: state == .idle && !isHovered ? 1 / 15.0 : 1 / 48.0, paused: artworkSuspended || !appeared || (isLiveCompanion && restingFrame != nil && state == .idle && !isHovered))) { _ in
                    let t = elapsedNow
                    let pose = isLiveCompanion ? choreography.sample(at: t, ambient: state == .idle) : .init()
                    let frame = (pose.beat == .wake ? wakingFace : nil) ?? engine.sample(now: t, reusingContours: true)
                    canvasView(at: t, frame: frame, pose: pose)
                }
            }
        }
        .frame(width: size, height: size)
        #if os(iOS)
        .frame(minWidth: interactive && frozenAt == nil ? 44 : 0, minHeight: interactive && frozenAt == nil ? 44 : 0)
        #endif
    }

    private func still(at time: Double) -> some View {
        let frame = rendering.still(state: state, shape: shape, expression: expression, time: time)
        var pose = MascotChoreography.Pose()
        if isLiveCompanion && calm && scenePhase == .active && quietCuddle {
            // A steady blush acknowledges a pet without starting a timeline or timer.
            pose.cheeks = 1
            pose.eyelid = 0.52
        }
        return canvasView(at: time, frame: frame, pose: pose, stationary: true)
    }

    private func receive(_ cue: MascotChoreography.Input) {
        guard isLiveCompanion, scenePhase == .active else { return }
        guard !calm else {
            if quietCuddle { quietCuddle = false }
            return
        }
        let now = elapsedNow
        let wasWaking = choreography.sample(at: now).beat == .wake
        restingFrame = nil
        lastActivity = now
        choreography.receive(cue, at: now)
        if !wasWaking && choreography.sample(at: now).beat == .wake {
            // A task completion can switch the live engine to a faceless comet in
            // the same update. Keep Bloub visible until its yawn has finished.
            wakingFace = BloubBotEngine(shape: shape, expression: .neutral).sample(now: 0.4)
        }
    }

    private func resetPerformance() {
        guard frozenAt == nil else { return }
        restingFrame = nil
        lastActivity = elapsedNow
        choreography = MascotChoreography(at: elapsedNow)
        wakingFace = nil
        quietCuddle = false
        isHovered = false
        rendering.currentEngine?.setLook(nil, now: elapsedNow, morph: 0.01)
    }

    private func pet(hold: Bool) {
        guard interactive, frozenAt == nil, scenePhase == .active else { return }
        if calm {
            quietCuddle = hold
        } else {
            receive(hold ? .cuddle : .tap)
            engine.triggerBlink(now: elapsedNow)
            tapBounceAt = elapsedNow
        }
        // An ordinary tap retains its original context-specific action/haptic.
        // A hold plays only the cuddle, not a second tap or a surprise navigation.
        if hold { onPet?() } else { onTap?() }
    }

    private func canvasView(at t: Double, frame: BloubFrame, pose: MascotChoreography.Pose, stationary: Bool = false) -> some View {
        let transProgress = BloubGeometry.clamp((t - transitionStartedAt) / 0.42)
        let tapProgress = BloubGeometry.clamp((t - tapBounceAt) / 0.34)
        let tapScale: CGFloat = !stationary && !isLiveCompanion && tapProgress < 1
            ? CGFloat(1.0 + 0.08 * sin(tapProgress * Double.pi))
            : 1.0

        let bodyPath = frame.bodyAlpha > 0.01 ? Self.bodyPath(for: frame) : nil
        return Canvas { context, canvasSize in
            let scaleFactor = min(canvasSize.width, canvasSize.height) / CGFloat(BloubGeometry.halfViewBox * 2)
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: scaleFactor * tapScale, y: scaleFactor * tapScale)

            let backdrop = context
            context.translateBy(x: CGFloat(pose.dx), y: CGFloat(pose.dy))
            context.rotate(by: .degrees(pose.angle))
            context.scaleBy(x: CGFloat(pose.sx), y: CGFloat(pose.sy))

            // Apply Plush transition transform when switching states in Plush style
            if !stationary && pose.beat != .wake && style == .plush && transProgress < 1 && frozenAt == nil {
                applyPlushTransition(&context, progress: transProgress, mode: plushTransition)
            }

            let baseInk = color

            // 1. Back arcs
            drawArcs(in: &context, arcs: frame.arcs, back: true)

            // 2. Dots behind body
            if frame.dotsBehind {
                drawDots(in: &context, dots: frame.dots, tearPoly: frame.tearPolygon, ink: baseInk)
            }

            // 3. Body + Eyes + Notch
            if let bodyPath {
                drawBody(
                    in: &context,
                    bodyPath: bodyPath,
                    frame: frame,
                    ink: baseInk,
                    pose: pose
                )
            }

            // 4. Dots in front of body
            if !frame.dotsBehind {
                drawDots(in: &context, dots: frame.dots, tearPoly: frame.tearPolygon, ink: baseInk)
            }

            // 5. Notification badge
            if let notif = frame.notif, notif.r > 0.2 {
                let rect = CGRect(x: notif.x - notif.r, y: notif.y - notif.r, width: notif.r * 2, height: notif.r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(Self.notifBlue))
                if style == .plush {
                    let sheenRect = CGRect(
                        x: notif.x - notif.r * 0.55,
                        y: notif.y - notif.r * 0.65,
                        width: notif.r * 0.65,
                        height: notif.r * 0.45
                    )
                    context.fill(Path(ellipseIn: sheenRect), with: .color(.white.opacity(0.45)))
                }
            }

            // 6. Front arcs
            drawArcs(in: &context, arcs: frame.arcs, back: false)
            drawAccents(in: backdrop, pose: pose, at: t)
        }
    }

    private func applyPlushTransition(_ context: inout GraphicsContext, progress p: Double, mode: BloubPlushTransition) {
        let ease = BloubGeometry.easeOutCubic(p)
        switch mode {
        case .flip:
            let sx = max(0.08, abs(cos((1 - ease) * Double.pi)))
            context.scaleBy(x: CGFloat(sx), y: 1.0)
        case .pop:
            let s = 1.0 + 0.16 * sin(p * Double.pi) * (1 - p * 0.35)
            context.scaleBy(x: CGFloat(s), y: CGFloat(s))
        case .warp:
            let wave = sin(p * Double.pi)
            context.scaleBy(x: CGFloat(1.0 + 0.18 * wave), y: CGFloat(1.0 - 0.14 * wave))
        case .dissolve:
            context.opacity *= (0.45 + 0.55 * ease)
        case .cut:
            break
        }
    }

    /// Immutable drawing instructions, not rasterized art. The same gradients are
    /// still sampled in the original coordinates and the actual live contour is
    /// still used as the shadow mask at every frame.
    @MainActor private struct PlushPaint {
        static let light = PlushPaint(dark: false)
        static let dark = PlushPaint(dark: true)

        let shadow: GraphicsContext.Filter
        let dome: GraphicsContext.Shading
        let lower: GraphicsContext.Shading
        let rim: GraphicsContext.Shading

        init(dark: Bool) {
            shadow = .shadow(color: .black.opacity(dark ? 0.36 : 0.16), radius: 14, x: 0, y: 10)
            dome = .radialGradient(
                Gradient(colors: [.white.opacity(dark ? 0.34 : 0.42), .white.opacity(0.08), .clear]),
                center: CGPoint(x: -36, y: -44), startRadius: 6, endRadius: 125
            )
            lower = .linearGradient(
                Gradient(colors: [.clear, .black.opacity(0.08), .black.opacity(dark ? 0.32 : 0.22)]),
                startPoint: CGPoint(x: -60, y: -70), endPoint: CGPoint(x: 75, y: 95)
            )
            rim = .linearGradient(
                Gradient(colors: [.white.opacity(0.42), .clear, .black.opacity(0.14)]),
                startPoint: CGPoint(x: -80, y: -90), endPoint: CGPoint(x: 80, y: 90)
            )
        }
    }

    private func drawBody(
        in context: inout GraphicsContext,
        bodyPath: Path,
        frame: BloubFrame,
        ink: Color,
        pose: MascotChoreography.Pose
    ) {
        context.drawLayer { layer in
            layer.opacity = frame.bodyAlpha

            if style == .plush {
                let paint = colorScheme == .dark ? PlushPaint.dark : PlushPaint.light
                // Soft ambient drop shadow
                layer.drawLayer { shadowCtx in
                    shadowCtx.addFilter(paint.shadow)
                    shadowCtx.fill(bodyPath, with: .color(ink))
                }

                // Volumetric plush gradient fill
                layer.fill(bodyPath, with: .color(ink))
                layer.clip(to: bodyPath)

                layer.fill(bodyPath, with: paint.dome)
                layer.fill(bodyPath, with: paint.lower)
                layer.stroke(bodyPath, with: paint.rim, lineWidth: 3.0)
            } else {
                // Flat style (exact Bloub flat silhouette)
                layer.fill(bodyPath, with: .color(ink))
            }

            // Punch out eyes & notification notch
            if style == .flat {
                layer.blendMode = .destinationOut
                for eye in frame.eyes {
                    var eyeCtx = layer
                    eyeCtx.opacity = eye.alpha
                    eyeCtx.concatenate(CGAffineTransform(
                        a: CGFloat(eye.a), b: CGFloat(eye.b),
                        c: CGFloat(eye.c), d: CGFloat(eye.d),
                        tx: CGFloat(eye.x), ty: CGFloat(eye.y)
                    ))
                    eyeCtx.scaleBy(x: 1, y: CGFloat(pose.eyelid))
                    eyeCtx.fill(capsulePath(w: eye.w, h: eye.h), with: .color(.black))
                }
                if let notch = frame.notch, notch.r > 0.2 {
                    let rect = CGRect(x: notch.x - notch.r, y: notch.y - notch.r, width: notch.r * 2, height: notch.r * 2)
                    layer.fill(Path(ellipseIn: rect), with: .color(.black))
                }
            } else {
                // Plush eyes: deep dark glossy wells with subtle specular catchlight
                for eye in frame.eyes {
                    var eyeCtx = layer
                    eyeCtx.opacity = eye.alpha
                    eyeCtx.concatenate(CGAffineTransform(
                        a: CGFloat(eye.a), b: CGFloat(eye.b),
                        c: CGFloat(eye.c), d: CGFloat(eye.d),
                        tx: CGFloat(eye.x), ty: CGFloat(eye.y)
                    ))
                    eyeCtx.scaleBy(x: 1, y: CGFloat(pose.eyelid))
                    let cap = capsulePath(w: eye.w, h: eye.h)
                    let eyeWellColor = Color(red: 0.07, green: 0.07, blue: 0.10)
                    eyeCtx.fill(cap, with: .color(eyeWellColor))
                    if eye.open > 0.35 && eye.w > 8 {
                        let glR = min(eye.w, eye.h) * 0.22
                        let glintRect = CGRect(
                            x: -eye.w * 0.18 - glR * 0.5,
                            y: -eye.h * 0.22 - glR * 0.5,
                            width: glR,
                            height: glR
                        )
                        eyeCtx.fill(Path(ellipseIn: glintRect), with: .color(.white.opacity(0.65)))
                    }
                }
                if let notch = frame.notch, notch.r > 0.2 {
                    var notchCtx = layer
                    notchCtx.blendMode = .destinationOut
                    let rect = CGRect(x: notch.x - notch.r, y: notch.y - notch.r, width: notch.r * 2, height: notch.r * 2)
                    notchCtx.fill(Path(ellipseIn: rect), with: .color(.black))
                }
            }
            // Anchor the yawn and cheeks to the moving face, not the canvas center.
            if let left = frame.eyes.first, let right = frame.eyes.last {
                let x = (left.x + right.x) / 2, y = (left.y + right.y) / 2
                var face = layer
                if pose.yawn > 0.01 {
                    let h = 16 * pose.yawn
                    let mouth = CGRect(x: x - 6 * pose.yawn, y: y + 15 - h / 2, width: 12 * pose.yawn, height: h)
                    face.fill(Path(ellipseIn: mouth), with: .color(style == .flat ? .black : Color(white: 0.12)))
                }
                if pose.cheeks > 0.01 {
                    face.opacity *= pose.cheeks * 0.58
                    for eye in [left, right] {
                        let side: Double = eye.x < x ? -1 : 1
                        var strokes = Path()
                        for delta in [0.0, 5.0] {
                            let px = eye.x + (10 + delta) * side
                            strokes.move(to: CGPoint(x: px, y: eye.y + 15))
                            strokes.addLine(to: CGPoint(x: px + 2, y: eye.y + 10))
                        }
                        face.stroke(strokes, with: .color(style == .flat ? .black : .pink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }
            }
        }
    }

    private func drawAccents(in base: GraphicsContext, pose: MascotChoreography.Pose, at time: Double) {
        if pose.sleepInk > 0.001 {
            // Two floating, hand-drawn z's rise just above the upper-right cheek.
            for i in 0..<2 {
                let f = (time / 2.8 + Double(i) / 2).truncatingRemainder(dividingBy: 1)
                let x = 69 + 38 * f, y = -75 - 51 * f, r = 5 + 5 * f
                var ink = base, z = Path()
                ink.opacity *= pose.sleepInk * pow(sin(.pi * f), 2)
                z.move(to: CGPoint(x: x - r, y: y - 0.7 * r))
                z.addLine(to: CGPoint(x: x + r, y: y - 0.7 * r))
                z.addLine(to: CGPoint(x: x - r, y: y + 0.7 * r))
                z.addLine(to: CGPoint(x: x + r, y: y + 0.7 * r))
                ink.stroke(z, with: .color(.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
        if pose.sparkle > 0.001 {
            var ink = base
            ink.opacity *= pose.sparkle
            for side in [-1.0, 1.0] {
                let x = side * (80 + 20 * pose.sparkle), y = -62 - 40 * pose.sparkle
                let r = (side > 0 ? 10.0 : 7) * pose.sparkle
                var star = Path()
                star.move(to: CGPoint(x: x, y: y - r))
                for (dx, dy) in [(0.24, -0.24), (0.8, 0), (0.24, 0.24), (0, 1), (-0.24, 0.24), (-0.8, 0), (-0.24, -0.24)] {
                    star.addLine(to: CGPoint(x: x + dx * r, y: y + dy * r))
                }
                star.closeSubpath()
                ink.fill(star, with: .color(color))
            }
        }
    }

    private func drawDots(
        in context: inout GraphicsContext,
        dots: [BloubDotRender],
        tearPoly: [CGPoint],
        ink: Color
    ) {
        for dot in dots {
            var dotCtx = context
            dotCtx.opacity = dot.opacity
            let fillColor: Color
            if let depth = dot.depth {
                // Blend between subtle paper tint and ink based on depth
                fillColor = depth > 0.5 ? ink : ink.opacity(0.35 + depth * 0.65)
            } else {
                fillColor = ink
            }

            if dot.isTear {
                dotCtx.translateBy(x: CGFloat(dot.x), y: CGFloat(dot.y))
                dotCtx.rotate(by: .degrees(dot.rotDeg))
                dotCtx.scaleBy(x: CGFloat(BloubGeometry.bodyRadius), y: CGFloat(BloubGeometry.bodyRadius))
                var p = Path()
                if let first = tearPoly.first {
                    p.move(to: first)
                    for pt in tearPoly.dropFirst() { p.addLine(to: pt) }
                    p.closeSubpath()
                }
                dotCtx.fill(p, with: .color(fillColor))
            } else {
                let rect = CGRect(x: dot.x - dot.r, y: dot.y - dot.r, width: dot.r * 2, height: dot.r * 2)
                dotCtx.fill(Path(ellipseIn: rect), with: .color(fillColor))
                if style == .plush && dot.r > 6 {
                    let hi = CGRect(x: dot.x - dot.r * 0.45, y: dot.y - dot.r * 0.55, width: dot.r * 0.5, height: dot.r * 0.38)
                    dotCtx.fill(Path(ellipseIn: hi), with: .color(.white.opacity(0.35)))
                }
            }
        }
    }

    private func drawArcs(in context: inout GraphicsContext, arcs: [BloubArcRender], back: Bool) {
        for arc in arcs {
            let matching = arc.segments.filter { $0.isBack == back }
            if matching.isEmpty { continue }

            var path = Path()
            for seg in matching {
                guard let first = seg.points.first, seg.points.count >= 2 else { continue }
                path.move(to: first)
                for pt in seg.points.dropFirst() {
                    path.addLine(to: pt)
                }
            }

            let stops = arc.stops.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
            var arcCtx = context
            arcCtx.opacity = arc.opacity
            arcCtx.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: stops),
                    startPoint: arc.gradStart,
                    endPoint: arc.gradEnd
                ),
                style: StrokeStyle(lineWidth: CGFloat(arc.width), lineCap: .round, lineJoin: .round)
            )
        }
    }

    // Bounded by the 14 catalog shapes. Cache geometry only, never theme,
    // expression, pose, view size, account data or a rendered animation frame.
    @MainActor private static var unitBodyPaths: [BloubShapeId: Path] = [:]

    @MainActor private static func bodyPath(for frame: BloubFrame) -> Path {
        guard let affine = frame.affineBody else { return smoothClosedPath(points: frame.bodyPoints) }
        let unit: Path
        if let existing = unitBodyPaths[affine.shape] {
            unit = existing
        } else {
            unit = smoothClosedPath(points: BloubAffineBody.unitPoints(for: affine.shape))
            unitBodyPaths[affine.shape] = unit
        }
        return unit.applying(affine.transform)
    }

    private static func smoothClosedPath(points pts: [CGPoint], tension: CGFloat = 1.0 / 6.0) -> Path {
        let n = pts.count
        var path = Path()
        guard n >= 3 else { return path }
        path.move(to: pts[0])
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n]
            let p1 = pts[i]
            let p2 = pts[(i + 1) % n]
            let p3 = pts[(i + 2) % n]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) * tension, y: p1.y + (p2.y - p0.y) * tension)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) * tension, y: p2.y - (p3.y - p1.y) * tension)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
        return path
    }

    private func capsulePath(w: Double, h: Double) -> Path {
        let hw = max(w, 0.01) / 2.0
        let hh = max(h, 0.01) / 2.0
        let r = min(hw, hh)
        let rect = CGRect(x: -hw, y: -hh, width: hw * 2, height: hh * 2)
        return Path(roundedRect: rect, cornerRadius: CGFloat(r))
    }
}

// MARK: - Shared Mascot Customization Card (macOS & iOS Settings)

public struct BloubMascotCustomizationCard: View {
    @Binding public var settings: AppSettings
    public var accentColor: Color
    public var isDark: Bool
    public var showSidebarToggle: Bool

    public init(
        settings: Binding<AppSettings>,
        accentColor: Color,
        isDark: Bool,
        showSidebarToggle: Bool = false
    ) {
        self._settings = settings
        self.accentColor = accentColor
        self.isDark = isDark
        self.showSidebarToggle = showSidebarToggle
    }

    public var body: some View {
        let reaction = RoweMascotReactionBus.shared.settingsReaction
        VStack(alignment: .leading, spacing: 14) {
            // Top Header: Live Mascot + Style Control
            HStack(spacing: 14) {
                BloubMascotView(
                    state: reaction.state,
                    expression: reaction.expression,
                    shape: settings.mascotShape,
                    style: settings.mascotStyle,
                    plushTransition: settings.mascotPlushTransition,
                    color: accentColor,
                    size: 74,
                    reducedMotion: settings.reduceAnimations,
                    interactive: true,
                    companionReaction: reaction
                ) {
                    let pick = RoweMascotReactionBus.shared.reactSidebarTap()
                    RoweMascotReactionBus.shared.triggerSettings(
                        state: pick.0,
                        expression: pick.1,
                        caption: pick.0.label,
                        duration: 2.2,
                        mirrorToSidebar: false
                    )
                }
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accentColor.opacity(isDark ? 0.14 : 0.10))
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Bloub Mascot")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 4)
                        // Flat / Plush pill switch
                        #if os(macOS)
                        RoweLiquidGlassLensSegmentedBar(
                            items: Array(BloubRenderStyle.allCases),
                            selection: Binding(
                                get: { settings.mascotStyle },
                                set: { styleOption in
                                    settings.mascotStyleRaw = styleOption.rawValue
                                    RoweMascotReactionBus.shared.reactSettingPicker("Style", value: styleOption.label)
                                }
                            ),
                            height: 28,
                            reduceMotion: settings.reduceAnimations,
                            descriptorForItem: { .title($0.label) },
                            labelBuilder: { styleOption, isSelected in
                                AnyView(
                                    Text(styleOption.label)
                                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? .primary : .secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                )
                            }
                        )
                        .frame(width: 112, height: 28)
                        #else
                        HStack(spacing: 2) {
                            ForEach(BloubRenderStyle.allCases) { styleOption in
                                Button {
                                    settings.mascotStyleRaw = styleOption.rawValue
                                    RoweMascotReactionBus.shared.reactSettingPicker("Style", value: styleOption.label)
                                } label: {
                                    Text(styleOption.label)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(settings.mascotStyle == styleOption ? .primary : .secondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule().fill(settings.mascotStyle == styleOption ? accentColor.opacity(0.22) : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        #endif
                    }

                    Text("Matches your accent color and reacts live to your activity.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if showSidebarToggle {
                Toggle(isOn: $settings.showSidebarMascot) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show live mascot in sidebar")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Compact Bloub companion at the bottom of the sidebar.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: settings.showSidebarMascot) { _, newValue in
                    RoweMascotReactionBus.shared.reactSettingToggle("Sidebar mascot", isOn: newValue)
                }
            }

            // Shape selector (all 14 shapes)
            VStack(alignment: .leading, spacing: 6) {
                Text("Shape")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(BloubShapeId.allCases) { shapeOption in
                            let selected = settings.mascotShape == shapeOption
                            Button {
                                settings.mascotShapeRaw = shapeOption.rawValue
                                RoweMascotReactionBus.shared.reactSettingPicker("Shape", value: shapeOption.label)
                            } label: {
                                VStack(spacing: 3) {
                                    BloubMascotView(
                                        state: .idle,
                                        expression: .neutral,
                                        shape: shapeOption,
                                        style: settings.mascotStyle,
                                        color: accentColor,
                                        size: 32,
                                        frozenAt: 1.0,
                                        interactive: false
                                    )
                                    Text(shapeOption.label)
                                        .font(.system(size: 9.5, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 54, height: 52)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(selected ? accentColor.opacity(0.18) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(selected ? accentColor.opacity(0.65) : Color.clear, lineWidth: 1.2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
