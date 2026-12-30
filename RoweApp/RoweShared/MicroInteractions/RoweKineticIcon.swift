import SwiftUI
import RoweCore

/// Carry an activation from the native Button action to *that button's* label.
/// No observation of pointer-down, competing gesture, timer or global event bus.
/// Keyboard and accessibility activation enter the same action exactly once.
struct RoweIconActionButton<Label: View>: View {
    @Environment(\.roweIconPack) private var pack
    private let role: ButtonRole?
    private let action: () -> Void
    private let label: (Int) -> Label
    @State private var activation = 0

    init(role: ButtonRole? = nil, action: @escaping () -> Void,
         @ViewBuilder label: @escaping (Int) -> Label) {
        self.role = role
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(role: role) {
            if pack == .iconSe { activation &+= 1 }
            action()
        } label: {
            label(activation)
        }
    }
}

// MARK: - RoweKineticIcon

/// Plays the iconSe author's timeline on an actual interaction, never on mount.
public struct RoweKineticIcon: View {
    @Environment(\.roweIconPack) private var pack
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.roweReduceAnimations) private var appReduceMotion
    @Environment(\.roweArtworkSuspended) private var suspended
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isEnabled) private var isEnabled
    @State private var started: ContinuousClock.Instant?

    public let systemName: String
    public var size: CGFloat
    public var weight: Font.Weight
    public var trigger: Int
    public var isActive: Bool
    public var reduceMotion: Bool
    /// New interaction hooks should not invent motion for other packs.
    public var authoredOnly: Bool

    @State private var phase: CGFloat = 0 // -0.35 (anticipation) -> +1.0 (overshoot) -> 0.0 (settle)
    @State private var animTask: Task<Void, Never>?

    public init(
        _ systemName: String,
        size: CGFloat = 16,
        weight: Font.Weight = .medium,
        trigger: Int = 0,
        isActive: Bool = false,
        reduceMotion: Bool = false,
        authoredOnly: Bool = false
    ) {
        self.systemName = systemName
        self.size = size
        self.weight = weight
        self.trigger = trigger
        self.isActive = isActive
        self.reduceMotion = reduceMotion
        self.authoredOnly = authoredOnly
    }

    private var motionAllowed: Bool {
        isEnabled && (!authoredOnly || pack == .iconSe) &&
            !reduceMotion && !systemReduceMotion && !appReduceMotion && !suspended && scenePhase == .active
    }
    private var opticalSize: CGFloat { RoweIcon.iconSeSize(size) }
    @ViewBuilder private var artwork: some View {
        if pack == .iconSe {
            if let started, motionAllowed,
               let entry = RoweIconSe.resolve(systemName, size: opticalSize), entry.frames > 1 {
                TimelineView(.animation(minimumInterval: 1.0 / Double(RoweIconSe.playbackFramesPerSecond), paused: false)) { _ in
                    let elapsed = started.duration(to:ContinuousClock().now).components
                    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds)/1e18
                    let frame = RoweIconSe.playbackFrame(elapsed: seconds, frames: entry.frames) ?? 0
                    RoweIconSeArtwork(entry:entry,size:opticalSize,frame:frame,fallback:systemName)
                }
            } else {
                RoweIcon(systemName,size:size,weight:weight)
            }
        } else {
            let motion = motionTransform(for:systemName,phase:motionAllowed ? phase : 0)
            RoweIcon(systemName,size:size,weight:weight)
                .scaleEffect(x:motion.scaleX,y:motion.scaleY,anchor:motion.anchor)
                .rotationEffect(.degrees(motion.rotationDegrees),anchor:motion.anchor)
                .offset(x:motion.offsetX,y:motion.offsetY)
        }
    }
    private var inputs: RoweIconInteraction<IconPackChoice> {
        RoweIconInteraction(pack: pack, symbol: systemName, trigger: trigger, active: isActive, allowed: motionAllowed)
    }
    public var body: some View {
        artwork.accessibilityHidden(true)
            .onChange(of: inputs) { before, after in
                switch after.response(to: before) {
                case .play: firePulse()
                case .rest: rest()
                case .unchanged: break
                }
            }
            .onDisappear { rest() }
    }
    private func rest() {
        animTask?.cancel(); animTask = nil
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { phase = 0; started = nil }
    }

    private struct IconMotionTransform {
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
        var rotationDegrees: Double = 0
        var offsetX: CGFloat = 0
        var offsetY: CGFloat = 0
        var anchor: UnitPoint = .center
    }

    private func motionTransform(for symbol: String, phase p: CGFloat) -> IconMotionTransform {
        guard p != 0 else { return IconMotionTransform() }
        let dip = max(0, -p)
        let pop = max(0, p)

        switch symbol {
        case "gearshape", "gearshape.fill":
            return IconMotionTransform(
                scaleX: 1.0 + pop * 0.08,
                scaleY: 1.0 + pop * 0.08,
                rotationDegrees: Double(p) * 42.0
            )

        case "bell", "bell.fill":
            return IconMotionTransform(
                scaleX: 1.0 + pop * 0.08,
                scaleY: 1.0 + pop * 0.08,
                rotationDegrees: Double(p) * 16.0,
                anchor: .top
            )

        case "trash", "trash.fill":
            return IconMotionTransform(
                scaleX: 1.0 - dip * 0.06 + pop * 0.08,
                scaleY: 1.0 + dip * 0.06 - pop * 0.04,
                rotationDegrees: Double(p) * -12.0,
                offsetY: -pop * 1.2
            )

        case "star", "star.fill":
            return IconMotionTransform(
                scaleX: 1.0 - dip * 0.08 + pop * 0.18,
                scaleY: 1.0 - dip * 0.08 + pop * 0.18,
                rotationDegrees: Double(p) * 16.0
            )

        case "pin", "pin.fill":
            return IconMotionTransform(
                scaleX: 1.0 + pop * 0.08,
                scaleY: 1.0 - dip * 0.06 + pop * 0.08,
                rotationDegrees: Double(p) * -10.0,
                offsetY: p * 1.8
            )

        case "arrow.down.to.line", "square.and.arrow.down":
            return IconMotionTransform(
                scaleX: 1.0 + pop * 0.06,
                scaleY: 1.0 - dip * 0.06 + pop * 0.06,
                offsetY: p * 2.0
            )

        case "magnifyingglass":
            return IconMotionTransform(
                scaleX: 1.0 + pop * 0.12,
                scaleY: 1.0 + pop * 0.12,
                rotationDegrees: Double(p) * 10.0
            )

        case "speaker.wave.2", "speaker.wave.2.fill":
            return IconMotionTransform(
                scaleX: 1.0 - dip * 0.06 + pop * 0.14,
                scaleY: 1.0 + dip * 0.04 + pop * 0.04,
                offsetX: pop * 1.0
            )

        default:
            return IconMotionTransform(
                scaleX: 1.0 - 0.08 * dip + 0.12 * pop,
                scaleY: 1.0 + 0.08 * dip - 0.06 * pop,
                rotationDegrees: Double(p) * 4.5
            )
        }
    }

    private func firePulse() {
        rest()
        guard motionAllowed else { return }
        if pack == .iconSe {
            guard let entry = RoweIconSe.resolve(systemName,size:opticalSize), entry.frames > 1 else { return }
            // This is the source's own motion, not a crossfade between two
            // layers inherited from a parent selection animation.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { started = ContinuousClock().now }
            animTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int64(RoweIconSe.playbackMilliseconds)))
                guard !Task.isCancelled else { return }
                started = nil; animTask = nil
            }
            return
        }
        withAnimation(.easeOut(duration: 0.065)) {
            phase = -0.35
        }
        animTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 65_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.54)) {
                phase = 1.0
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.64)) {
                phase = 0.0
            }
        }
    }
}
