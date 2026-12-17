import SwiftUI
import RoweCore

// MARK: - RoweKineticIcon (Pack-Respecting Spring-Snap Icon Motion)

/// Enhances Rowe's real `RoweIcon` (always honoring the user's chosen icon pack:
/// SF Symbols, MingCute Line/Duotone/Fill, or Pastel) with tailored, symbol-aware
/// 3-stage anticipation -> overshoot -> settle kinetic physics.
public struct RoweKineticIcon: View {
    public let systemName: String
    public var size: CGFloat
    public var weight: Font.Weight
    public var trigger: Int
    public var isActive: Bool
    public var reduceMotion: Bool

    @State private var phase: CGFloat = 0 // -0.35 (anticipation) -> +1.0 (overshoot) -> 0.0 (settle)
    @State private var animTask: Task<Void, Never>?

    public init(
        _ systemName: String,
        size: CGFloat = 16,
        weight: Font.Weight = .medium,
        trigger: Int = 0,
        isActive: Bool = false,
        reduceMotion: Bool = false
    ) {
        self.systemName = systemName
        self.size = size
        self.weight = weight
        self.trigger = trigger
        self.isActive = isActive
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        let motion = motionTransform(for: systemName, phase: phase)
        RoweIcon(systemName, size: size, weight: weight)
            .scaleEffect(x: motion.scaleX, y: motion.scaleY, anchor: motion.anchor)
            .rotationEffect(.degrees(motion.rotationDegrees), anchor: motion.anchor)
            .offset(x: motion.offsetX, y: motion.offsetY)
            .accessibilityHidden(true)
            .onChange(of: trigger) { _, _ in
                firePulse()
            }
            .onChange(of: isActive) { _, active in
                if active { firePulse() }
            }
            .onDisappear {
                animTask?.cancel()
            }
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
        animTask?.cancel()
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.10)) { phase = 0.25 }
            animTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) { phase = 0 }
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
