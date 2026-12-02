import Observation
import SwiftUI
import UIKit
import RoweCore

enum IOSTaskFlightTarget: Equatable {
    case rowCheckbox(CGPoint)
    case calendarTab(CGPoint)

    var point: CGPoint {
        switch self {
        case .rowCheckbox(let pt), .calendarTab(let pt):
            return pt
        }
    }

    var isCalendarFallback: Bool {
        if case .calendarTab = self { return true }
        return false
    }
}

struct TaskBubbleFlightPayload: Identifiable {
    let id: UUID = UUID()
    let blockId: String
    let title: String
    let scheduleDate: Date
    let accentColor: Color
    let isDarkMode: Bool
    let composerCardFrame: CGRect
    let startTime: Date
    var backdropSnapshot: UIImage?
    var lockedTarget: IOSTaskFlightTarget?
}

/// Coordinates the reworked iOS Liquid Glass Bubble task-creation animation:
/// - Composer smoothly condenses into a single pure Liquid Glass droplet (zero detached floating text).
/// - A soft app-accent shade rides underneath the lower (+y) edge of the bubble (in z-order under the lens)
///   so the spherical barrel shader refracts and disperses it into a rich bottom crescent, paired with a ~15% under-glow.
/// - Follows one silky quintic-eased quadratic Bezier arc with zero overshoot into a locked target:
///   either the visible task row's checkbox (unfurling the real row rightward on landing) or the Calendar tab icon if off-screen.
@MainActor
@Observable
final class IOSTaskFlightCoordinator {
    var rowFrames: [String: CGRect] = [:]
    var daySectionFrames: [Date: CGRect] = [:]
    var calendarTabCenter: CGPoint = .zero
    var hiddenCheckboxBlockId: String? = nil
    var unfurlingBlockId: String? = nil
    var activeEditingBlockId: String? = nil
    var activeFlight: TaskBubbleFlightPayload? = nil

    @ObservationIgnored weak var snapshotSourceView: UIView?
    @ObservationIgnored private var snapshotLockTask: Task<Void, Never>?
    @ObservationIgnored private var unfurlTask: Task<Void, Never>?
    @ObservationIgnored private var checkboxRevealTask: Task<Void, Never>?
    @ObservationIgnored private var completionTask: Task<Void, Never>?

    nonisolated static let forwardTotalDuration: TimeInterval = 0.54
    nonisolated static let checkboxSize: CGFloat = 19
    nonisolated static let checkboxCorner: CGFloat = 5.5

    func shouldHideRow(_ blockId: String) -> Bool {
        false
    }

    func shouldHideCheckbox(_ blockId: String) -> Bool {
        hiddenCheckboxBlockId == blockId
    }

    func shouldHoldRowForUnfurl(_ blockId: String) -> Bool {
        unfurlingBlockId == blockId
    }

    func isEditingRow(_ blockId: String) -> Bool {
        activeEditingBlockId == blockId
    }

    func reportRowFrame(_ frame: CGRect, for blockId: String) {
        guard frame.width > 10, frame.height > 10 else { return }
        if rowFrames[blockId] != frame {
            rowFrames[blockId] = frame
        }
        // If flight is still in the initial condense window (< 95ms) and hasn't locked onto a row yet, lock smoothly now.
        if var flight = activeFlight,
           flight.blockId == blockId,
           Date().timeIntervalSince(flight.startTime) < 0.095 {
            let screenBounds = UIScreen.main.bounds
            if Self.isRowVisible(frame, in: screenBounds.size) {
                let pt = CGPoint(x: frame.minX + 18 + Self.checkboxSize * 0.5, y: frame.midY)
                flight.lockedTarget = .rowCheckbox(pt)
                activeFlight = flight
            }
        }
    }

    func reportDaySectionFrame(_ frame: CGRect, for day: Date) {
        let key = Calendar.current.startOfDay(for: day)
        guard frame.width > 10 else { return }
        if daySectionFrames[key] != frame {
            daySectionFrames[key] = frame
        }
    }

    private static func isRowVisible(_ frame: CGRect, in screenSize: CGSize) -> Bool {
        frame.width > 20 &&
        frame.height > 10 &&
        frame.minY >= 54 &&
        frame.maxY <= max(200, screenSize.height - 62)
    }

    private func captureBackdropSnapshot() -> UIImage? {
        guard let view = snapshotSourceView, view.bounds.width > 10, view.bounds.height > 10 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(UIScreen.main.scale, 2.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        return renderer.image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    func resolveTarget(for payload: TaskBubbleFlightPayload, in screenSize: CGSize) -> IOSTaskFlightTarget {
        if let locked = payload.lockedTarget {
            return locked
        }
        if let exact = rowFrames[payload.blockId], Self.isRowVisible(exact, in: screenSize) {
            return .rowCheckbox(CGPoint(x: exact.minX + 18 + Self.checkboxSize * 0.5, y: exact.midY))
        }
        let fallbackTab = calendarTabCenter != .zero
            ? calendarTabCenter
            : CGPoint(x: screenSize.width * 0.72, y: screenSize.height - 46)
        return .calendarTab(fallbackTab)
    }

    func launchSettleToRow(
        blockId: String,
        title: String,
        scheduleDate: Date,
        hasRepeat: Bool,
        imageCount: Int,
        isInbox: Bool,
        accentColor: Color,
        isDarkMode: Bool,
        textFieldFrame: CGRect,
        composerCardFrame: CGRect
    ) {
        cancelTasks()
        hiddenCheckboxBlockId = blockId
        unfurlingBlockId = blockId

        let initialSnap = captureBackdropSnapshot()
        let payload = TaskBubbleFlightPayload(
            blockId: blockId,
            title: title,
            scheduleDate: Calendar.current.startOfDay(for: scheduleDate),
            accentColor: accentColor,
            isDarkMode: isDarkMode,
            composerCardFrame: composerCardFrame,
            startTime: Date(),
            backdropSnapshot: initialSnap,
            lockedTarget: nil
        )
        activeFlight = payload
        IOSHaptics.shared.tap()

        // Wait ~28ms (2 display ticks after composer closes & SwiftUI lays out the new row)
        // to capture a clean composer-free backdrop and lock the destination coordinate so it never jumps mid-flight.
        snapshotLockTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 28_000_000)
            guard !Task.isCancelled, let self, var current = self.activeFlight, current.id == payload.id else { return }
            if let cleanSnap = self.captureBackdropSnapshot() {
                current.backdropSnapshot = cleanSnap
            }
            let screenSize = self.snapshotSourceView?.bounds.size ?? UIScreen.main.bounds.size
            current.lockedTarget = self.resolveTarget(for: current, in: screenSize)
            self.activeFlight = current
        }

        // Unfurl the real row smoothly rightward right as the glass droplet eases onto the checkbox (~68% of 0.54s = 365ms)
        unfurlTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 365_000_000)
            guard !Task.isCancelled, let self, let current = self.activeFlight, current.id == payload.id else { return }
            let screenSize = self.snapshotSourceView?.bounds.size ?? UIScreen.main.bounds.size
            let target = self.resolveTarget(for: current, in: screenSize)
            if target.isCalendarFallback {
                IOSHaptics.shared.tap()
                self.unfurlingBlockId = nil
                self.hiddenCheckboxBlockId = nil
            } else {
                IOSHaptics.shared.snap()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    self.unfurlingBlockId = nil
                }
            }
        }

        // Reveal the real row's checkbox underneath while the matching glass checkbox rim softly dissolves
        checkboxRevealTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 455_000_000)
            guard !Task.isCancelled, let self, self.activeFlight?.id == payload.id else { return }
            withAnimation(.easeOut(duration: 0.09)) {
                self.hiddenCheckboxBlockId = nil
            }
        }

        completionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.forwardTotalDuration * 1_000_000_000))
            guard !Task.isCancelled, let self, self.activeFlight?.id == payload.id else { return }
            self.activeFlight = nil
            self.hiddenCheckboxBlockId = nil
            self.unfurlingBlockId = nil
        }
    }

    private func cancelTasks() {
        snapshotLockTask?.cancel()
        unfurlTask?.cancel()
        checkboxRevealTask?.cancel()
        completionTask?.cancel()
    }
}

private struct TaskBubbleFrameMetrics {
    let center: CGPoint
    let halfSize: CGSize
    let cornerRadius: CGFloat
    let power: Double
    let dispersion: Double
    let wobblePhase: Double
    let wobbleAmp: Double
    let lensOpacity: Double
    let glassRimOpacity: Double
    let accentEnvelope: Double
    let checkboxBorderOpacity: Double
    let checkboxAccentKiss: Double
    let calendarPulseProgress: Double
    let calendarPulseOpacity: Double
    let target: IOSTaskFlightTarget

    static func evaluate(
        elapsed t: TimeInterval,
        payload: TaskBubbleFlightPayload,
        target: IOSTaskFlightTarget,
        screenSize: CGSize
    ) -> TaskBubbleFrameMetrics {
        let total = IOSTaskFlightCoordinator.forwardTotalDuration
        let u = clamp(t / total)

        let cardRect = payload.composerCardFrame.width > 40
            ? payload.composerCardFrame
            : CGRect(x: 14, y: screenSize.height * 0.44, width: screenSize.width - 28, height: 146)

        let startCenter = CGPoint(x: cardRect.midX, y: cardRect.midY)
        let endCenter = target.point

        // 1. Silky quintic-eased quadratic Bezier glide (zero overshoot, zero abrupt corners)
        let travelU = clamp((u - 0.04) / 0.77)
        let p = quinticEaseInOut(travelU)

        let dx = endCenter.x - startCenter.x
        let dy = endCenter.y - startCenter.y
        let dist = hypot(dx, dy)
        let bow = min(max(dist * 0.17, 22), 68)
        // Gentle outward bow toward upper-left so both upward row flights and downward tab flights arc gracefully
        let controlPoint = CGPoint(
            x: (startCenter.x + endCenter.x) * 0.5 - bow * 0.85,
            y: (startCenter.y + endCenter.y) * 0.5 - bow * 0.35
        )
        let currentCenter = quadBezier(p0: startCenter, p1: controlPoint, p2: endCenter, t: CGFloat(p))

        // 2. Generous refracting glass bubble across mid-flight, only tucking into the checkbox on final approach
        let bubbleW: CGFloat = 88
        let bubbleH: CGFloat = 72
        let condense = smoothstep(clamp(u / 0.28))
        let settle = smoothstep(clamp((u - 0.62) / 0.24))

        let finalSize: CGFloat = target.isCalendarFallback ? 15 : IOSTaskFlightCoordinator.checkboxSize
        let finalCorner: CGFloat = target.isCalendarFallback ? 7.5 : IOSTaskFlightCoordinator.checkboxCorner

        let midW = lerp(cardRect.width, bubbleW, condense)
        let midH = lerp(cardRect.height, bubbleH, condense)
        let currentW = lerp(midW, finalSize, settle)
        let currentH = lerp(midH, finalSize, settle)

        let midCorner = lerp(24.0, bubbleH * 0.5, condense)
        let cornerRadius = lerp(midCorner, finalCorner, settle)

        // 3. Full optical refraction while cruising + refracted bottom accent shade envelope
        let dissolveAtEnd = smoothstep(clamp((u - 0.78) / 0.20))
        let opticalEnv = (0.45 + 0.55 * condense) * (1.0 - dissolveAtEnd)
        let power = 0.94 * opticalEnv
        let dispersion = 0.74 * opticalEnv
        let wobbleAmp = 0.42 * sin(clamp(u / 0.86) * .pi) * condense
        let wobblePhase = t * 5.6

        let accentIn = smoothstep(clamp((u - 0.02) / 0.16))
        let accentOut = 1.0 - smoothstep(clamp((u - 0.72) / 0.20))
        let accentEnvelope = accentIn * accentOut

        let lensOpacity = 1.0 - dissolveAtEnd
        let glassRimOpacity = (1.0 - dissolveAtEnd) * (0.42 + 0.50 * power)

        // Checkbox landing outline & gentle accent kiss (only when landing on a visible row checkbox)
        let boxIn = smoothstep(clamp((u - 0.70) / 0.12))
        let boxOut = 1.0 - smoothstep(clamp((u - 0.86) / 0.14))
        let checkboxBorderOpacity = target.isCalendarFallback ? 0 : (boxIn * boxOut)
        let checkboxAccentKiss = target.isCalendarFallback ? 0 : sin(clamp((u - 0.70) / 0.24) * .pi)

        // Calendar icon absorption pulse (only when landing on the off-screen Calendar tab icon)
        let pulseU = clamp((u - 0.72) / 0.28)
        let calendarPulseProgress = smoothstep(pulseU)
        let calendarPulseOpacity = target.isCalendarFallback ? sin(pulseU * .pi) * 0.65 : 0

        return TaskBubbleFrameMetrics(
            center: currentCenter,
            halfSize: CGSize(width: currentW * 0.5, height: currentH * 0.5),
            cornerRadius: cornerRadius,
            power: power,
            dispersion: dispersion,
            wobblePhase: wobblePhase,
            wobbleAmp: wobbleAmp,
            lensOpacity: lensOpacity,
            glassRimOpacity: glassRimOpacity,
            accentEnvelope: accentEnvelope,
            checkboxBorderOpacity: checkboxBorderOpacity,
            checkboxAccentKiss: checkboxAccentKiss,
            calendarPulseProgress: calendarPulseProgress,
            calendarPulseOpacity: calendarPulseOpacity,
            target: target
        )
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    private static func smoothstep(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    private static func quinticOut(_ t: Double) -> Double { 1.0 - pow(1.0 - t, 4.2) }
    private static func quinticEaseInOut(_ t: Double) -> Double {
        t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }
    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(t)
    }
    private static func quadBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, t: CGFloat) -> CGPoint {
        let mt = 1.0 - t
        return CGPoint(
            x: mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
            y: mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y
        )
    }
}

/// Pure SwiftUI overlay rendering the continuous Liquid Glass droplet flight with a refracted
/// bottom app-accent caustic shade underneath the lens + soft ambient under-glow.
struct IOSTaskBubbleFlightOverlay: View {
    @Bindable var coordinator: IOSTaskFlightCoordinator
    var targetComposerBottomInset: CGFloat = 324
    var liveComposerFrame: CGRect = .zero

    var body: some View {
        if let payload = coordinator.activeFlight {
            TimelineView(.animation) { timeline in
                GeometryReader { geo in
                    let elapsed = max(0, timeline.date.timeIntervalSince(payload.startTime))
                    let target = coordinator.resolveTarget(for: payload, in: geo.size)
                    let m = TaskBubbleFrameMetrics.evaluate(
                        elapsed: elapsed,
                        payload: payload,
                        target: target,
                        screenSize: geo.size
                    )

                    ZStack {
                        // 1. Subtle ~15% soft ambient accent shadow/glow underneath the floating glass bubble
                        if m.accentEnvelope > 0.01 {
                            Ellipse()
                                .fill(payload.accentColor.opacity(0.16 * m.accentEnvelope))
                                .frame(
                                    width: max(22, m.halfSize.width * 1.9),
                                    height: max(16, m.halfSize.height * 1.35)
                                )
                                .blur(radius: 12)
                                .position(
                                    x: m.center.x,
                                    y: m.center.y + m.halfSize.height * 0.62
                                )
                                .allowsHitTesting(false)
                        }

                        // 2. Optical Liquid Glass lens refracting the backdrop + the bottom (+y) app-accent shade beneath it
                        if m.lensOpacity > 0.01 {
                            ZStack {
                                if let snap = payload.backdropSnapshot {
                                    Image(uiImage: snap)
                                        .resizable()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                } else {
                                    Color(payload.isDarkMode ? .black : .white)
                                        .frame(width: geo.size.width, height: geo.size.height)
                                }

                                // App-accent shade placed UNDER the lens near the lower (+y) rim so barrel refraction
                                // stretches and disperses it into a rich liquid bottom crescent inside the bubble
                                if m.accentEnvelope > 0.01 {
                                    Ellipse()
                                        .fill(
                                            RadialGradient(
                                                colors: [
                                                    payload.accentColor.opacity(0.92 * m.accentEnvelope),
                                                    payload.accentColor.opacity(0.42 * m.accentEnvelope),
                                                    payload.accentColor.opacity(0.0)
                                                ],
                                                center: .center,
                                                startRadius: 1,
                                                endRadius: max(10, m.halfSize.width * 0.85)
                                            )
                                        )
                                        .frame(
                                            width: max(16, m.halfSize.width * 1.65),
                                            height: max(12, m.halfSize.height * 1.10)
                                        )
                                        .blur(radius: max(3.5, m.halfSize.height * 0.22))
                                        .position(
                                            x: m.center.x,
                                            y: m.center.y + m.halfSize.height * 0.54
                                        )
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                            .compositingGroup()
                            .layerEffect(
                                ShaderLibrary.taskBubbleLens(
                                    .float2(m.center.x, m.center.y),
                                    .float2(m.halfSize.width, m.halfSize.height),
                                    .float(m.cornerRadius),
                                    .float(m.power),
                                    .float(m.dispersion),
                                    .float(m.wobblePhase),
                                    .float(m.wobbleAmp),
                                    .float(m.lensOpacity),
                                    .float(0)
                                ),
                                maxSampleOffset: CGSize(width: 140, height: 140)
                            )
                            .allowsHitTesting(false)
                        }

                        // 3. Crisp specular glass rim with subtle bottom accent reflection
                        if m.glassRimOpacity > 0.01 {
                            RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            .white.opacity(0.74),
                                            .white.opacity(0.12),
                                            payload.accentColor.opacity(0.48 * m.accentEnvelope + 0.14)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: m.halfSize.width < 14 ? 1.35 : 0.95
                                )
                                .frame(width: m.halfSize.width * 2, height: m.halfSize.height * 2)
                                .position(m.center)
                                .opacity(m.glassRimOpacity)
                                .allowsHitTesting(false)
                        }

                        // 4. Seamless checkbox handoff rim (crossfades smoothly onto the real row's checkbox)
                        if m.checkboxBorderOpacity > 0.01 {
                            RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                                .strokeBorder(
                                    payload.accentColor.opacity(0.55 * m.checkboxAccentKiss)
                                        .blendMode(.normal),
                                    lineWidth: 1.5
                                )
                                .background(
                                    RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.4)
                                )
                                .frame(width: m.halfSize.width * 2, height: m.halfSize.height * 2)
                                .position(m.center)
                                .opacity(m.checkboxBorderOpacity)
                                .allowsHitTesting(false)
                        }

                        // 5. Off-screen fallback: soft accent halo pulse on the Calendar tab icon
                        if m.calendarPulseOpacity > 0.01 {
                            Circle()
                                .stroke(payload.accentColor.opacity(m.calendarPulseOpacity), lineWidth: 2.0)
                                .frame(
                                    width: 18 + 26 * m.calendarPulseProgress,
                                    height: 18 + 26 * m.calendarPulseProgress
                                )
                                .position(m.target.point)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}
