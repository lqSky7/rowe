import SwiftUI
import RoweCore

// MARK: - Reactive Mascot Bus (Settings, Tasks, Sidebar)

public struct BloubReactionPayload: Equatable, Sendable {
    public var state: BloubStateId
    public var expression: BloubExpressionId
    public var caption: String?
    public var token: UUID

    public init(state: BloubStateId, expression: BloubExpressionId, caption: String? = nil, token: UUID = UUID()) {
        self.state = state
        self.expression = expression
        self.caption = caption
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
        mirrorToSidebar: Bool = true
    ) {
        let payload = BloubReactionPayload(state: state, expression: expression, caption: caption)
        settingsReaction = payload
        settingsResetTask?.cancel()
        settingsResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.settingsReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
        if mirrorToSidebar {
            triggerSidebar(state: state, expression: expression, duration: min(duration, 2.2))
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
        mirrorToSidebar: Bool = true
    ) {
        let payload = BloubReactionPayload(state: state, expression: expression, caption: caption)
        tasksReaction = payload
        tasksResetTask?.cancel()
        tasksResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.tasksReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
        if mirrorToSidebar {
            triggerSidebar(state: state, expression: expression, duration: min(duration, 2.2))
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
            triggerTasks(state: pick.0, expression: pick.1, caption: pick.2, duration: 3.4)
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
        triggerTasks(state: choice.0, expression: choice.1, caption: choice.2, duration: 2.4)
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
        triggerTasks(state: pick.0, expression: pick.1, caption: "Rescheduled", duration: 2.2)
    }

    public func reactHabitCompleted() {
        let pick = pickRandom(from: [
            (.play, .proud),
            (.burst, .excited),
            (.comet, .happy),
            (.orbit, .laughing),
        ], avoiding: tasksReaction)
        triggerTasks(state: pick.0, expression: pick.1, caption: "Habit streak!", duration: 2.4)
    }

    // MARK: - Sidebar Reactions

    public func triggerSidebar(
        state: BloubStateId,
        expression: BloubExpressionId,
        duration: Double = 2.2
    ) {
        sidebarReaction = BloubReactionPayload(state: state, expression: expression)
        sidebarResetTask?.cancel()
        sidebarResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.sidebarReaction = BloubReactionPayload(state: .idle, expression: .neutral)
        }
    }

    public func reactSidebarTap() -> (BloubStateId, BloubExpressionId) {
        let pool: [(BloubStateId, BloubExpressionId)] = [
            (.wink, .happy),
            (.swirl, .excited),
            (.play, .laughing),
            (.orbit, .proud),
            (.burst, .excited),
            (.comet, .surprised),
            (.egg, .curious),
            (.hexagon, .attentive),
            (.notify, .surprised),
            (.thinking, .curious),
            (.wide, .excited),
            (.sleep, .sleepy),
        ]
        let pick = pickRandom(from: pool, avoiding: sidebarReaction)
        triggerSidebar(state: pick.0, expression: pick.1, duration: 2.4)
        return pick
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
    public var onTap: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var engine: BloubBotEngine
    @State private var originDate: Date = Date()
    @State private var transitionStartedAt: Double = -10
    @State private var tapBounceAt: Double = -10
    @State private var isHovered: Bool = false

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
        self.onTap = onTap
        self._engine = State(initialValue: BloubBotEngine(
            scale: BloubGeometry.bodyRadius,
            initial: state,
            shape: shape,
            expression: expression
        ))
    }

    public static func resolvedColor(for choice: BloubColorId, accent: Color, isDark: Bool) -> Color {
        accent
    }

    private static func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt32(cleaned, radix: 16) else { return .primary }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private var elapsedNow: Double {
        Date().timeIntervalSince(originDate)
    }

    private var effectiveFrameInterval: Double {
        if reducedMotion { return 0.25 }
        // Idle ambient mascots (sidebar, headers) run at 24fps to keep CPU/GPU near 0%,
        // stepping up to 48fps during active state animations or pointer hover.
        if state == .idle && !isHovered {
            return 1.0 / 24.0
        }
        return 1.0 / 48.0
    }

    public var body: some View {
        Group {
            if let frozenAt {
                canvasView(at: frozenAt)
            } else if reducedMotion && state == .idle {
                canvasView(at: 1.0)
            } else {
                TimelineView(.animation(minimumInterval: effectiveFrameInterval, paused: false)) { timeline in
                    let t = timeline.date.timeIntervalSince(originDate)
                    canvasView(at: t)
                }
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onChange(of: state) { _, newState in
            let now = elapsedNow
            engine.setState(newState, now: now, forceRestart: true)
            transitionStartedAt = now
        }
        .onChange(of: expression) { _, newExpr in
            engine.setExpression(newExpr, now: elapsedNow)
        }
        .onChange(of: shape) { _, newShape in
            engine.setShape(newShape, now: elapsedNow)
        }
        .onAppear {
            if let frozenAt {
                engine.reset(state, now: 0)
                engine.setShape(shape, now: 0)
                engine.setExpression(expression, now: 0)
                _ = engine.sample(now: frozenAt)
            }
        }
        #if os(macOS)
        .onContinuousHover { phase in
            guard interactive, frozenAt == nil else { return }
            switch phase {
            case .active(let pt):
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
        .onTapGesture {
            guard interactive else { return }
            let now = elapsedNow
            engine.triggerBlink(now: now)
            tapBounceAt = now
            onTap?()
        }
    }

    private func canvasView(at t: Double) -> some View {
        let frame = engine.sample(now: t)
        let transProgress = BloubGeometry.clamp((t - transitionStartedAt) / 0.42)
        let tapProgress = BloubGeometry.clamp((t - tapBounceAt) / 0.34)
        let tapScale: CGFloat = tapProgress < 1
            ? CGFloat(1.0 + 0.08 * sin(tapProgress * Double.pi))
            : 1.0

        return Canvas { context, canvasSize in
            let scaleFactor = min(canvasSize.width, canvasSize.height) / CGFloat(BloubGeometry.halfViewBox * 2)
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: scaleFactor * tapScale, y: scaleFactor * tapScale)

            // Apply Plush transition transform when switching states in Plush style
            if style == .plush && transProgress < 1 && frozenAt == nil {
                applyPlushTransition(&context, progress: transProgress, mode: plushTransition)
            }

            let baseInk = color
            let paperColor: Color = colorScheme == .dark
                ? Color(red: 0.10, green: 0.10, blue: 0.12)
                : Color(red: 0.97, green: 0.97, blue: 0.98)

            // 1. Back arcs
            drawArcs(in: &context, arcs: frame.arcs, back: true)

            // 2. Dots behind body
            if frame.dotsBehind {
                drawDots(in: &context, dots: frame.dots, tearPoly: frame.tearPolygon, ink: baseInk, paper: paperColor)
            }

            // 3. Body + Eyes + Notch
            if frame.bodyAlpha > 0.01 {
                let bodyPath = smoothClosedPath(points: frame.bodyPoints)
                drawBody(
                    in: &context,
                    bodyPath: bodyPath,
                    frame: frame,
                    ink: baseInk,
                    paper: paperColor
                )
            }

            // 4. Dots in front of body
            if !frame.dotsBehind {
                drawDots(in: &context, dots: frame.dots, tearPoly: frame.tearPolygon, ink: baseInk, paper: paperColor)
            }

            // 5. Notification badge
            if let notif = frame.notif, notif.r > 0.2 {
                let rect = CGRect(x: notif.x - notif.r, y: notif.y - notif.r, width: notif.r * 2, height: notif.r * 2)
                let notifBlue = Self.colorFromHex(BloubGeometry.notifBlueHex)
                context.fill(Path(ellipseIn: rect), with: .color(notifBlue))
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

    private func drawBody(
        in context: inout GraphicsContext,
        bodyPath: Path,
        frame: BloubFrame,
        ink: Color,
        paper: Color
    ) {
        context.drawLayer { layer in
            layer.opacity = frame.bodyAlpha

            if style == .plush {
                // Soft ambient drop shadow
                layer.drawLayer { shadowCtx in
                    shadowCtx.addFilter(.shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.16), radius: 14, x: 0, y: 10))
                    shadowCtx.fill(bodyPath, with: .color(ink))
                }

                // Volumetric plush gradient fill
                layer.fill(bodyPath, with: .color(ink))
                layer.clip(to: bodyPath)

                // Top-left plush dome highlight
                let topLight = Gradient(colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.34 : 0.42),
                    Color.white.opacity(0.08),
                    Color.clear
                ])
                layer.fill(
                    bodyPath,
                    with: .radialGradient(
                        topLight,
                        center: CGPoint(x: -36, y: -44),
                        startRadius: 6,
                        endRadius: 125
                    )
                )

                // Bottom-right plush ambient occlusion rim
                let bottomShade = Gradient(colors: [
                    Color.clear,
                    Color.black.opacity(0.08),
                    Color.black.opacity(colorScheme == .dark ? 0.32 : 0.22)
                ])
                layer.fill(
                    bodyPath,
                    with: .linearGradient(
                        bottomShade,
                        startPoint: CGPoint(x: -60, y: -70),
                        endPoint: CGPoint(x: 75, y: 95)
                    )
                )

                // Subtle specular rim stroke
                layer.stroke(
                    bodyPath,
                    with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.42), Color.clear, Color.black.opacity(0.14)]),
                        startPoint: CGPoint(x: -80, y: -90),
                        endPoint: CGPoint(x: 80, y: 90)
                    ),
                    lineWidth: 3.0
                )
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
        }
    }

    private func drawDots(
        in context: inout GraphicsContext,
        dots: [BloubDotRender],
        tearPoly: [CGPoint],
        ink: Color,
        paper: Color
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

    private func smoothClosedPath(points pts: [CGPoint], tension: CGFloat = 1.0 / 6.0) -> Path {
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
                    interactive: true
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
