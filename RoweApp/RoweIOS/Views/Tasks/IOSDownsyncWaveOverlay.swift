import Observation
import SwiftUI
import UIKit
import RoweCore

enum IOSDownsyncWavePhase {
    /// Phase 1: Converging rainbow wave on manual sync.
    /// The screen stretch/blur snapshot leaves early (~0.66s) so the screen stays immediately usable,
    /// while pure additive top-edge rainbow lights stay glowing until upsync completes.
    case converging(id: UUID, startTime: Date, fadeOutStartTime: Date?, isDarkMode: Bool, backdropSnapshot: UIImage?)
    /// Phase 2: Expanding rainbow wave when tasks are added, updated, reordered, ticked, or deleted.
    /// The snapshot clears early so live SwiftUI row animations (bloom-in, tick/strikethrough, collapse) play visibly.
    case expanding(id: UUID, taskIds: Set<String>, startTime: Date, isDarkMode: Bool, backdropSnapshot: UIImage?)
}

/// Coordinates the 2-phase optical sync choreography on iOS (Calendar page only):
/// - Phase 1 (manual sync): Converging stretch wave exits early (~0.66s) while pure top-edge rainbow lights
///   breathe gently until upsync completes — keeping the rest of the screen live and interactive.
/// - Phase 2 (task downsync): Expanding wave clears the snapshot early so every live change
///   (new task bloom, tickmark/strikethrough, deletion collapse) animates smoothly under the rainbow tail.
@MainActor
@Observable
final class IOSDownsyncWaveCoordinator {
    var activePhase: IOSDownsyncWavePhase? = nil
    var pendingRevealTaskIds: Set<String> = []
    var highlightedTaskIds: Set<String> = []
    var shimmerTriggerId: UUID = UUID()

    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    static let convergeStretchDuration: TimeInterval = 0.50
    static let minConvergeLightsDuration: TimeInterval = 0.56
    static let convergeFadeOutDuration: TimeInterval = 0.42
    static let expandStretchDuration: TimeInterval = 0.46
    static let waveDuration: TimeInterval = 0.92
    static let expandTotalDuration: TimeInterval = 1.00

    func shouldHidePendingReveal(_ blockId: String) -> Bool {
        pendingRevealTaskIds.contains(blockId)
    }

    func reset() {
        launchTask?.cancel()
        revealTask?.cancel()
        cleanupTask?.cancel()
        activePhase = nil
        pendingRevealTaskIds = []
        highlightedTaskIds = []
    }

    /// Phase 1: Manual-sync-only converging wave + persistent top-edge lights until upsync succeeds.
    func beginConverging(isDarkMode: Bool, sourceView: UIView?) {
        if case .expanding = activePhase { return }
        cleanupTask?.cancel()
        let snap = Self.captureSnapshot(from: sourceView)
        // Stamp startTime AFTER snapshot capture so frame 1 always starts cleanly at elapsed = 0
        let now = Date()
        let id = UUID()
        activePhase = .converging(
            id: id,
            startTime: now,
            fadeOutStartTime: nil,
            isDarkMode: isDarkMode,
            backdropSnapshot: snap
        )

        // Safety fallback in case a network call hangs; normal completion calls finishConvergingIfIdle() right away.
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.finishConvergingIfIdle()
        }
    }

    /// Gracefully fades out the top-edge lights once upsync completes.
    func finishConvergingIfIdle() {
        guard pendingRevealTaskIds.isEmpty else { return }
        guard case .converging(let id, let startTime, let existingFade, let isDarkMode, let snap) = activePhase,
              existingFade == nil else { return }
        cleanupTask?.cancel()
        let now = Date()
        let earliestFadeStart = startTime.addingTimeInterval(Self.minConvergeLightsDuration)
        let fadeStart = max(now, earliestFadeStart)
        activePhase = .converging(
            id: id,
            startTime: startTime,
            fadeOutStartTime: fadeStart,
            isDarkMode: isDarkMode,
            backdropSnapshot: snap
        )
        let totalWait = max(0.05, fadeStart.timeIntervalSince(now) + Self.convergeFadeOutDuration + 0.08)
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(totalWait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if case .converging(let curId, _, _, _, _) = self.activePhase, curId == id {
                self.activePhase = nil
            }
        }
    }

    /// Phase 2: Expanding rainbow wave when tasks are added, updated, reordered, ticked, or deleted.
    func trigger(
        taskIds: Set<String>,
        addedTaskIds: Set<String> = [],
        isDarkMode: Bool,
        sourceView: UIView?
    ) {
        launchTask?.cancel()
        revealTask?.cancel()
        cleanupTask?.cancel()

        // Only hold brand-new tasks hidden for bloom-in; state-changed tasks stay visible so their checkboxes animate.
        let revealIds = addedTaskIds.isEmpty ? [] : addedTaskIds
        pendingRevealTaskIds = revealIds
        highlightedTaskIds = []

        launchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard !Task.isCancelled, let self else { return }

            let snap = Self.captureSnapshot(from: sourceView)
            let id = UUID()
            self.highlightedTaskIds = taskIds
            self.shimmerTriggerId = id
            self.activePhase = .expanding(
                id: id,
                taskIds: taskIds,
                startTime: Date(),
                isDarkMode: isDarkMode,
                backdropSnapshot: snap
            )
            IOSHaptics.shared.playDownsyncWaveHaptic()

            if !revealIds.isEmpty {
                self.revealTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled, let self else { return }
                    withAnimation(.spring(response: 0.48, dampingFraction: 0.80)) {
                        self.pendingRevealTaskIds.subtract(revealIds)
                    }
                }
            }

            self.cleanupTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.expandTotalDuration * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                if case .expanding(let curId, _, _, _, _) = self.activePhase, curId == id {
                    self.activePhase = nil
                    self.highlightedTaskIds = []
                    self.pendingRevealTaskIds = []
                }
            }
        }
    }

    private static func captureSnapshot(from view: UIView?) -> UIImage? {
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(UIScreen.main.scale, 2.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        return renderer.image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }
}

/// Pure transparent additive top-edge rainbow lights that stay near the top while waiting for upsync,
/// without freezing or blocking interaction with the rest of the screen.
private struct IOSTopSyncLightsBand: View {
    let elapsed: Double
    let intensity: Double
    let isDarkMode: Bool

    private static let prismColors: [Color] = [
        Color(red: 1.00, green: 0.36, blue: 0.42),
        Color(red: 1.00, green: 0.66, blue: 0.30),
        Color(red: 1.00, green: 0.90, blue: 0.36),
        Color(red: 0.38, green: 0.92, blue: 0.60),
        Color(red: 0.32, green: 0.86, blue: 1.00),
        Color(red: 0.46, green: 0.60, blue: 1.00),
        Color(red: 0.80, green: 0.48, blue: 1.00),
        Color(red: 1.00, green: 0.36, blue: 0.42)
    ]

    var body: some View {
        let breathe = 0.86 + 0.14 * sin(elapsed * 4.2)
        let drift = CGFloat(sin(elapsed * 1.9) * 0.18)
        let effectiveAlpha = intensity * breathe

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Soft prism spectrum ribbon hugging the top edge
                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: UnitPoint(x: -0.25 + drift, y: 0.5),
                    endPoint: UnitPoint(x: 1.25 + drift, y: 0.5)
                )
                .frame(height: 92)
                .blur(radius: 26)
                .opacity((isDarkMode ? 0.58 : 0.42) * effectiveAlpha)

                // Luminous white-prism core right along the top notch/status bar
                RadialGradient(
                    colors: [
                        Color.white.opacity((isDarkMode ? 0.72 : 0.56) * effectiveAlpha),
                        Color.white.opacity((isDarkMode ? 0.24 : 0.16) * effectiveAlpha),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5 + Double(drift) * 0.35, y: 0.0),
                    startRadius: 4,
                    endRadius: 150
                )
                .frame(height: 118)
            }
            .mask(
                LinearGradient(
                    colors: [.white, .white.opacity(0.65), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .blendMode(isDarkMode ? .screen : .plusLighter)

            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Pure transparent additive rainbow light tail that continues gliding over the live animated UI
/// once the downsync stretch snapshot fades out early.
private struct IOSDownsyncLightTail: View {
    let progress: Double
    let intensity: Double
    let isDarkMode: Bool

    private static let prismColors: [Color] = [
        Color(red: 1.00, green: 0.36, blue: 0.42),
        Color(red: 1.00, green: 0.66, blue: 0.30),
        Color(red: 1.00, green: 0.90, blue: 0.36),
        Color(red: 0.38, green: 0.92, blue: 0.60),
        Color(red: 0.32, green: 0.86, blue: 1.00),
        Color(red: 0.46, green: 0.60, blue: 1.00),
        Color(red: 0.80, green: 0.48, blue: 1.00)
    ]

    var body: some View {
        GeometryReader { geo in
            let bandY = geo.size.height * CGFloat(-0.04 + 0.78 * progress)
            let bandHeight = max(120, geo.size.height * 0.24)
            let fade = intensity * (1.0 - smoothstep(min(max((progress - 0.55) / 0.45, 0), 1)))

            if fade > 0.005 {
                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 1.15, height: bandHeight)
                .mask(
                    RadialGradient(
                        colors: [.white, .white.opacity(0.45), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: geo.size.width * 0.58
                    )
                )
                .blur(radius: 30)
                .opacity((isDarkMode ? 0.34 : 0.24) * fade)
                .position(x: geo.size.width * 0.5, y: bandY)
                .blendMode(.screen)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func smoothstep(_ t: Double) -> Double {
        t * t * (3.0 - 2.0 * t)
    }
}

/// Calendar-page-only iOS overlay rendering the 2-pass separable Gaussian sync wave with zero ghosting or pixelation.
struct IOSDownsyncWaveOverlay: View {
    @Bindable var waveCoordinator: IOSDownsyncWaveCoordinator
    @Bindable var flightCoordinator: IOSTaskFlightCoordinator

    var body: some View {
        if let phase = waveCoordinator.activePhase {
            TimelineView(.animation) { timeline in
                GeometryReader { geo in
                    switch phase {
                    case .converging(_, let startTime, let fadeOutStart, let isDarkMode, let snap):
                        let elapsed = max(0, timeline.date.timeIntervalSince(startTime))
                        let fadeOut: Double = {
                            guard let fStart = fadeOutStart else { return 1.0 }
                            let fe = timeline.date.timeIntervalSince(fStart)
                            guard fe > 0 else { return 1.0 }
                            let t = min(max(fe / IOSDownsyncWaveCoordinator.convergeFadeOutDuration, 0), 1)
                            return pow(1.0 - t, 2.2)
                        }()

                        // 1. Keep snapshot at 100% opacity throughout stretch/blur (0->0.50s) -> ZERO ghosting.
                        // At 0.50s stretchIntensity reaches 0.0 (1:1 pixel match with live UI), so snapshot removes cleanly
                        // with zero freeze and zero double-image ghosting while top lights keep breathing.
                        let stretchRawP = min(max(elapsed / IOSDownsyncWaveCoordinator.convergeStretchDuration, 0), 1)
                        let easedProgress = smoothstep(stretchRawP)
                        let stretchIn = smoothstep(min(max(elapsed / 0.14, 0), 1))
                        let stretchOut = 1.0 - smoothstep(min(max((elapsed - 0.28) / 0.22, 0), 1))
                        let stretchIntensity = stretchIn * stretchOut * fadeOut
                        let showSnapshot = elapsed < IOSDownsyncWaveCoordinator.convergeStretchDuration && fadeOut > 0.01

                        // 2. Pure top-edge rainbow lights bloom seamlessly as the wave arrives at the top edge
                        let lightsIn = smoothstep(min(max((elapsed - 0.28) / 0.20, 0), 1))
                        let lightsIntensity = lightsIn * fadeOut

                        ZStack {
                            if showSnapshot, let snap {
                                Image(uiImage: snap)
                                    .resizable()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .compositingGroup()
                                    .layerEffect(
                                        ShaderLibrary.downsyncWaveBlurH(
                                            .float2(geo.size.width, geo.size.height),
                                            .float(easedProgress),
                                            .float(stretchIntensity),
                                            .float(0.0)
                                        ),
                                        maxSampleOffset: CGSize(width: 160, height: 200)
                                    )
                                    .layerEffect(
                                        ShaderLibrary.downsyncWaveShader(
                                            .float2(geo.size.width, geo.size.height),
                                            .float(easedProgress),
                                            .float(stretchIntensity),
                                            .float(isDarkMode ? 1.0 : 0.0),
                                            .float(0.0)
                                        ),
                                        maxSampleOffset: CGSize(width: 0, height: 48)
                                    )
                                    .allowsHitTesting(false)
                            }

                            if lightsIntensity > 0.002 {
                                IOSTopSyncLightsBand(
                                    elapsed: elapsed,
                                    intensity: lightsIntensity,
                                    isDarkMode: isDarkMode
                                )
                            }
                        }

                    case .expanding(_, _, let startTime, let isDarkMode, let snap):
                        let elapsed = max(0, timeline.date.timeIntervalSince(startTime))
                        let stretchRawP = min(max(elapsed / IOSDownsyncWaveCoordinator.expandStretchDuration, 0), 1)
                        let stretchProgress = 1.0 - pow(1.0 - stretchRawP, 2.0)
                        let tailRawP = min(max(elapsed / IOSDownsyncWaveCoordinator.waveDuration, 0), 1)
                        let tailProgress = 1.0 - pow(1.0 - tailRawP, 2.15)

                        // Snapshot stays 100% opaque during stretch/blur (0->0.46s) -> ZERO ghosting.
                        // At 0.46s stretchIntensity hits 0.0 (1:1 alignment), snapshot removes cleanly, and live row
                        // animations (bloom-in, tickmark sweep, deletion collapse) play unobstructed under the rainbow tail.
                        let stretchIn = smoothstep(min(max(elapsed / 0.10, 0), 1))
                        let stretchOut = 1.0 - smoothstep(min(max((elapsed - 0.24) / 0.22, 0), 1))
                        let stretchIntensity = stretchIn * stretchOut
                        let showSnapshot = elapsed < IOSDownsyncWaveCoordinator.expandStretchDuration

                        let tailOut = 1.0 - smoothstep(min(max((elapsed - 0.42) / 0.50, 0), 1))
                        let tailIntensity = smoothstep(min(max((elapsed - 0.22) / 0.16, 0), 1)) * tailOut

                        ZStack {
                            if showSnapshot, let snap {
                                Image(uiImage: snap)
                                    .resizable()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .compositingGroup()
                                    .layerEffect(
                                        ShaderLibrary.downsyncWaveBlurH(
                                            .float2(geo.size.width, geo.size.height),
                                            .float(stretchProgress),
                                            .float(stretchIntensity),
                                            .float(1.0)
                                        ),
                                        maxSampleOffset: CGSize(width: 160, height: 200)
                                    )
                                    .layerEffect(
                                        ShaderLibrary.downsyncWaveShader(
                                            .float2(geo.size.width, geo.size.height),
                                            .float(stretchProgress),
                                            .float(stretchIntensity),
                                            .float(isDarkMode ? 1.0 : 0.0),
                                            .float(1.0)
                                        ),
                                        maxSampleOffset: CGSize(width: 0, height: 48)
                                    )
                                    .allowsHitTesting(false)
                            }

                            if tailIntensity > 0.002 {
                                IOSDownsyncLightTail(
                                    progress: tailProgress,
                                    intensity: tailIntensity,
                                    isDarkMode: isDarkMode
                                )
                            }
                        }
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }

    private func smoothstep(_ t: Double) -> Double {
        t * t * (3.0 - 2.0 * t)
    }
}
