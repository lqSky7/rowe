import DistortionWavesKit
import Observation
import SwiftUI
import UIKit
import RoweCore

enum IOSDownsyncWavePhase {
    /// Phase 1: Converging distortion wave on manual sync.
    /// Sweeps into the top edge with DistortionWavesKit while subtle top-edge prism lights
    /// breathe until upsync completes.
    case converging(id: UUID, startTime: Date, fadeOutStartTime: Date?, isDarkMode: Bool, backdropSnapshot: UIImage?)
    /// Phase 2: Expanding distortion wave when tasks are added, updated, reordered, ticked, or deleted.
    /// Carries the screen through DistortionWavesKit's chromatic lens swell and staggered task reveals.
    case expanding(id: UUID, taskIds: Set<String>, startTime: Date, isDarkMode: Bool, backdropSnapshot: UIImage?)
}

/// Coordinates the 2-phase optical sync choreography across all views on iOS,
/// powered by `DistortionWavesKit` with `DistortionWavePressure` enabled.
@MainActor
@Observable
final class IOSDownsyncWaveCoordinator {
    var activePhase: IOSDownsyncWavePhase? = nil
    var pendingRevealTaskIds: Set<String> = []
    var highlightedTaskIds: Set<String> = []
    var shimmerTriggerId: UUID = UUID()

    /// Shared pressure sensor so pressing any sync trigger modulates wave anticipation & strength.
    let pressure = DistortionWavePressure()

    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var revealTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    static let minConvergeLightsDuration: TimeInterval = 1.25
    static let convergeFadeOutDuration: TimeInterval = 0.55
    static let expandSafetyTimeout: TimeInterval = 4.6

    func shouldHidePendingReveal(_ blockId: String) -> Bool {
        pendingRevealTaskIds.contains(blockId)
    }

    func reset() {
        launchTask?.cancel()
        revealTasks.forEach { $0.cancel() }
        revealTasks.removeAll()
        cleanupTask?.cancel()
        activePhase = nil
        pendingRevealTaskIds = []
        highlightedTaskIds = []
    }

    /// Phase 1: Manual-sync-only converging distortion wave + persistent top-edge lights until upsync succeeds.
    func beginConverging(isDarkMode: Bool, sourceView: UIView?) {
        if case .expanding = activePhase { return }
        cleanupTask?.cancel()
        let snap = Self.captureSnapshot(from: sourceView)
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

    /// Phase 2: Expanding distortion wave when tasks are added, updated, reordered, ticked, or deleted.
    /// Newly added tasks reveal in a staggered top-to-bottom wave as the crest passes their row.
    func trigger(
        taskIds: Set<String>,
        addedTaskIds: Set<String> = [],
        rowFrames: [String: CGRect] = [:],
        isDarkMode: Bool,
        sourceView: UIView?
    ) {
        launchTask?.cancel()
        revealTasks.forEach { $0.cancel() }
        revealTasks.removeAll()
        cleanupTask?.cancel()

        let revealIds = addedTaskIds.isEmpty ? [] : addedTaskIds
        pendingRevealTaskIds = revealIds
        highlightedTaskIds = []

        launchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard !Task.isCancelled, let self else { return }

            let snap = Self.captureSnapshot(from: sourceView)
            let screenHeight = max(sourceView?.bounds.height ?? 852, 400)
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

            if !revealIds.isEmpty {
                let orderedRevealIds = revealIds.sorted { a, b in
                    let ya = rowFrames[a]?.midY ?? .greatestFiniteMagnitude
                    let yb = rowFrames[b]?.midY ?? .greatestFiniteMagnitude
                    if abs(ya - yb) > 1.0 { return ya < yb }
                    return a < b
                }
                for (index, revealId) in orderedRevealIds.enumerated() {
                    let yNorm: Double
                    if let frame = rowFrames[revealId], frame.midY > 0 {
                        yNorm = min(max(Double(frame.midY / screenHeight), 0.05), 0.95)
                    } else {
                        yNorm = min(0.15 + Double(index) * 0.14, 0.90)
                    }
                    let delaySeconds = 0.95 + 0.55 * yNorm + Double(index) * 0.035
                    let task = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
                        guard !Task.isCancelled, let self else { return }
                        withAnimation(.spring(response: 0.48, dampingFraction: 0.78)) {
                            _ = self.pendingRevealTaskIds.remove(revealId)
                        }
                    }
                    self.revealTasks.append(task)
                }
            }

            self.cleanupTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.expandSafetyTimeout * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.completeExpand(id: id)
            }
        }
    }

    func completeExpand(id: UUID) {
        if case .expanding(let curId, _, _, _, _) = activePhase, curId == id {
            activePhase = nil
            highlightedTaskIds = []
            pendingRevealTaskIds = []
            revealTasks.removeAll()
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

/// Pure transparent additive top-edge rainbow lights that stay near the top while waiting for upsync.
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
                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: UnitPoint(x: -0.15 + drift, y: 0.5),
                    endPoint: UnitPoint(x: 1.15 + drift, y: 0.5)
                )
                .frame(height: 36)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white.opacity(0.65), location: 0.35),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .blur(radius: 14)
                .opacity(effectiveAlpha * (isDarkMode ? 0.68 : 0.48))

                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: UnitPoint(x: -0.10 - drift * 0.8, y: 0.5),
                    endPoint: UnitPoint(x: 1.10 - drift * 0.8, y: 0.5)
                )
                .frame(height: 6)
                .blur(radius: 4)
                .opacity(effectiveAlpha * (isDarkMode ? 0.82 : 0.56))
            }
            Spacer(minLength: 0)
        }
        .blendMode(isDarkMode ? .plusLighter : .normal)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Runs a single `DistortionWave` pass over the captured opaque backdrop snapshot,
/// then dissolves seamlessly back to the live Calendar UI once the crest has passed.
private struct IOSDistortionSyncPass: View {
    let snapshot: UIImage
    let isDarkMode: Bool
    let isConverging: Bool
    let pressure: DistortionWavePressure
    var onLaunch: ((Double) -> Void)? = nil
    var onFinish: (() -> Void)? = nil

    @State private var isRevealed: Bool
    @State private var overlayOpacity: Double = 1.0

    init(
        snapshot: UIImage,
        isDarkMode: Bool,
        isConverging: Bool,
        pressure: DistortionWavePressure,
        onLaunch: ((Double) -> Void)? = nil,
        onFinish: (() -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.isDarkMode = isDarkMode
        self.isConverging = isConverging
        self.pressure = pressure
        self.onLaunch = onLaunch
        self.onFinish = onFinish
        // Both Upsync (bottom -> top) and Downsync (top -> bottom) play the exact same
        // lush forward DistortionWave — only the launch edge flips!
        _isRevealed = State(initialValue: false)
    }

    private var waveStyle: DistortionWaveStyle {
        var style = DistortionWaveStyle.vertical
        style.palette = .colorful
        style.cornerRadius = 54
        style.anticipation = 0.48
        style.travel = 2.28
        style.rimFade = 2.85
        style.hairlineFade = 2.95
        style.returnSpeed = 1.25
        style.pressureResponse = 1.0
        return style
    }

    var body: some View {
        GeometryReader { geo in
            let launchSource: CGRect = isConverging
                ? CGRect(
                    x: geo.size.width * 0.16,
                    y: max(geo.size.height - max(geo.safeAreaInsets.bottom, 24) - 44, geo.size.height * 0.85),
                    width: geo.size.width * 0.68,
                    height: 36
                )
                : CGRect(
                    x: geo.size.width * 0.16,
                    y: max(12, geo.safeAreaInsets.top * 0.5),
                    width: geo.size.width * 0.68,
                    height: 36
                )
            let snapshotView = Image(uiImage: snapshot)
                .resizable()
                .frame(width: geo.size.width, height: geo.size.height)
                .background(isDarkMode ? Color.black : Color.white)

            DistortionWave(
                isRevealed: isRevealed,
                source: launchSource,
                pressure: pressure,
                style: waveStyle,
                appearance: isDarkMode ? .dark : .light,
                onLaunch: { p in
                    onLaunch?(p)
                    // Dissolve snapshot out smoothly after the full lens swell has swept across the screen
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_850_000_000)
                        withAnimation(.easeOut(duration: 0.42)) {
                            overlayOpacity = 0.0
                        }
                    }
                },
                onFinish: {
                    onFinish?()
                }
            ) {
                snapshotView
            } revealed: {
                snapshotView
            }
            .opacity(overlayOpacity)
            .onAppear {
                DispatchQueue.main.async {
                    isRevealed = true
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Workspace-wide `DistortionWavesKit` sync overlay.
struct IOSDownsyncWaveOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var waveCoordinator: IOSDownsyncWaveCoordinator
    @Bindable var flightCoordinator: IOSTaskFlightCoordinator

    var body: some View {
        if let phase = waveCoordinator.activePhase, flightCoordinator.activeFlight == nil {
            ZStack {
                switch phase {
                case .converging(let id, let startTime, let fadeOutStartTime, let isDarkMode, let snap):
                    if let snap {
                        IOSDistortionSyncPass(
                            snapshot: snap,
                            isDarkMode: isDarkMode,
                            isConverging: true,
                            pressure: waveCoordinator.pressure,
                            onLaunch: { _ in
                                IOSHaptics.shared.playDownsyncWaveHaptic()
                            }
                        )
                        .id(id)
                    }

                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: systemReduceMotion || scenePhase != .active)) { timeline in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startTime))
                        let lightsIn = smoothstep(min(max(elapsed / 0.35, 0), 1))
                        let lightsOut: Double = {
                            guard let fadeStart = fadeOutStartTime else { return 1.0 }
                            let fe = max(0, timeline.date.timeIntervalSince(fadeStart))
                            return 1.0 - smoothstep(min(max(fe / IOSDownsyncWaveCoordinator.convergeFadeOutDuration, 0), 1))
                        }()
                        let lightsIntensity = lightsIn * lightsOut

                        if lightsIntensity > 0.002 {
                            IOSTopSyncLightsBand(
                                elapsed: elapsed,
                                intensity: lightsIntensity,
                                isDarkMode: isDarkMode
                            )
                        }
                    }

                case .expanding(let id, _, _, let isDarkMode, let snap):
                    if let snap {
                        IOSDistortionSyncPass(
                            snapshot: snap,
                            isDarkMode: isDarkMode,
                            isConverging: false,
                            pressure: waveCoordinator.pressure,
                            onLaunch: { _ in
                                IOSHaptics.shared.playDownsyncWaveHaptic()
                            },
                            onFinish: {
                                waveCoordinator.completeExpand(id: id)
                            }
                        )
                        .id(id)
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func smoothstep(_ t: Double) -> Double {
        t * t * (3.0 - 2.0 * t)
    }
}
