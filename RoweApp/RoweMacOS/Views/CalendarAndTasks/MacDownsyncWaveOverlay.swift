import AppKit
import Metal
import MetalKit
import Observation
import QuartzCore
import SwiftUI
import RoweCore

enum MacDownsyncWavePhase {
    /// Phase 1: Converging rainbow wave on manual sync (⌘R).
    /// Runs natively on 120Hz CVDisplayLink in one unified Metal pass: the ~0.85s accelerating wave
    /// physically pools into the top-edge lingering lights as the snapshot dissolves cleanly to live UI.
    case converging(id: UUID, startMediaTime: CFTimeInterval, fadeOutStartMediaTime: CFTimeInterval?, isDarkMode: Bool, backdropCGImage: CGImage?)
    /// Phase 2: Expanding rainbow wave when tasks are added/updated/reordered/deleted.
    /// Runs natively on 120Hz CVDisplayLink with staggered wave-front reveal for new tasks.
    case expanding(id: UUID, taskIds: Set<String>, startMediaTime: CFTimeInterval, isDarkMode: Bool, backdropCGImage: CGImage?)
}

/// Coordinates the 2-phase optical sync animation on macOS (Calendar page only):
/// - Phase 1 (manual sync ⌘R): ~0.85s accelerating converging wave that pools directly into
///   persistent top-edge additive prism lights inside the same 120Hz Metal shader until server ack.
/// - Phase 2 (task downsync): ~0.82s expanding wave (~1.35s with gliding rainbow tail) with
///   staggered top-to-bottom wave-front reveal for newly added tasks.
@MainActor
@Observable
final class MacDownsyncWaveCoordinator {
    var activePhase: MacDownsyncWavePhase? = nil
    var pendingRevealTaskIds: Set<String> = []
    var highlightedTaskIds: Set<String> = []
    var shimmerTriggerId: UUID = UUID()

    @ObservationIgnored weak var captureAnchorView: NSView?
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var revealTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    static let convergeStretchDuration: TimeInterval = 0.85
    static let convergeSnapDissolveStart: TimeInterval = 0.80
    static let convergeSnapDissolveDuration: TimeInterval = 0.14
    static let minConvergeLightsDuration: TimeInterval = 0.90
    static let convergeFadeOutDuration: TimeInterval = 0.45

    static let expandStretchDuration: TimeInterval = 0.82
    static let expandSnapDissolveStart: TimeInterval = 0.70
    static let expandSnapDissolveDuration: TimeInterval = 0.12
    static let waveDuration: TimeInterval = 1.35
    static let expandTotalDuration: TimeInterval = 1.45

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

    /// Phase 1: Manual-sync-only (⌘R) converging rainbow wave + unified top-edge lingering lights until sync completes.
    func beginConverging(isDarkMode: Bool) {
        if case .expanding = activePhase { return }
        cleanupTask?.cancel()
        let snap = capturePaneSnapshot()
        // Stamp startMediaTime AFTER snapshot capture so frame 1 always begins cleanly at elapsed = 0.
        let now = CACurrentMediaTime()
        let id = UUID()
        activePhase = .converging(
            id: id,
            startMediaTime: now,
            fadeOutStartMediaTime: nil,
            isDarkMode: isDarkMode,
            backdropCGImage: snap
        )

        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.finishConvergingIfIdle()
        }
    }

    func finishConvergingIfIdle() {
        guard pendingRevealTaskIds.isEmpty else { return }
        guard case .converging(let id, let startTime, let existingFade, let isDarkMode, let snap) = activePhase,
              existingFade == nil else { return }
        cleanupTask?.cancel()
        let now = CACurrentMediaTime()
        let earliestFadeStart = startTime + Self.minConvergeLightsDuration
        let fadeStart = max(now, earliestFadeStart)
        activePhase = .converging(
            id: id,
            startMediaTime: startTime,
            fadeOutStartMediaTime: fadeStart,
            isDarkMode: isDarkMode,
            backdropCGImage: snap
        )
        let totalWait = max(0.05, (fadeStart - now) + Self.convergeFadeOutDuration + 0.08)
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(totalWait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if case .converging(let curId, _, _, _, _) = self.activePhase, curId == id {
                self.activePhase = nil
            }
        }
    }

    /// Phase 2: Expanding rainbow wave when tasks are added, updated, reordered, or deleted.
    /// Newly added tasks reveal in a staggered top-to-bottom wave as the crest passes their row.
    func trigger(
        taskIds: Set<String>,
        addedTaskIds: Set<String> = [],
        rowFrames: [String: CGRect] = [:],
        isDarkMode: Bool
    ) {
        launchTask?.cancel()
        revealTasks.forEach { $0.cancel() }
        revealTasks.removeAll()
        cleanupTask?.cancel()

        // Only hold brand-new tasks hidden for staggered wave-front bloom; edited/state-changed tasks animate live.
        let revealIds = addedTaskIds.isEmpty ? [] : addedTaskIds
        pendingRevealTaskIds = revealIds
        highlightedTaskIds = []

        launchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard !Task.isCancelled, let self else { return }

            let snap = self.capturePaneSnapshot()
            let paneHeight = max(self.captureAnchorView?.bounds.height ?? 780, 400)
            let id = UUID()
            self.highlightedTaskIds = taskIds
            self.shimmerTriggerId = id
            self.activePhase = .expanding(
                id: id,
                taskIds: taskIds,
                startMediaTime: CACurrentMediaTime(),
                isDarkMode: isDarkMode,
                backdropCGImage: snap
            )
            HapticsManager.shared.boundarySnap()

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
                        yNorm = min(max(Double(frame.midY / paneHeight), 0.05), 0.95)
                    } else {
                        yNorm = min(0.15 + Double(index) * 0.14, 0.90)
                    }
                    let delaySeconds = 0.68 + 0.34 * yNorm + Double(index) * 0.025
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
                try? await Task.sleep(nanoseconds: UInt64(Self.expandTotalDuration * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                if case .expanding(let curId, _, _, _, _) = self.activePhase, curId == id {
                    self.activePhase = nil
                    self.highlightedTaskIds = []
                    self.pendingRevealTaskIds = []
                    self.revealTasks.removeAll()
                }
            }
        }
    }

    /// Captures ONLY the main content pane (never the NSVisualEffectView sidebar) without disturbing window focus.
    private func capturePaneSnapshot() -> CGImage? {
        guard let contentView = captureAnchorView?.window?.contentView
                ?? NSApp.keyWindow?.contentView
                ?? NSApp.mainWindow?.contentView else {
            return nil
        }
        let captureRect: NSRect
        if let anchor = captureAnchorView, anchor.bounds.width > 20, anchor.bounds.height > 20 {
            captureRect = anchor.convert(anchor.bounds, to: contentView).intersection(contentView.bounds)
        } else {
            captureRect = contentView.bounds
        }
        guard captureRect.width > 20, captureRect.height > 20,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: captureRect) else {
            return nil
        }
        contentView.cacheDisplay(in: captureRect, to: rep)
        return rep.cgImage
    }
}

/// Non-interactive anchor view used to locate the main content pane bounds for snapshot capture.
struct MacSyncCaptureAnchor: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> AnchorNSView {
        let v = AnchorNSView()
        DispatchQueue.main.async { onResolve(v) }
        return v
    }

    func updateNSView(_ nsView: AnchorNSView, context: Context) {
        onResolve(nsView)
    }

    final class AnchorNSView: NSView {
        override var acceptsFirstResponder: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - Prewarmed Unified 120Hz Metal Pipeline (Wave + Connected Top Lingering Lights + Gliding Tail)

private struct MacDownsyncUniforms {
    var resolution: SIMD2<Float>
    var progress: Float
    var intensity: Float
    var isDarkMode: Float
    var phaseMode: Float
    var overlayAlpha: Float
    var elapsed: Float
    var topLightsIntensity: Float
    var tailProgress: Float
    var tailIntensity: Float
    var _pad: Float = 0
}

@MainActor
final class MacDownsyncMetalCache {
    static let shared = MacDownsyncMetalCache()

    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private(set) var commandQueue: MTLCommandQueue?
    private(set) var pipelineState: MTLRenderPipelineState?
    private var didStartPrewarm = false

    static let metalSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 resolution;
        float progress;
        float intensity;
        float isDarkMode;
        float phaseMode;
        float overlayAlpha;
        float elapsed;
        float topLightsIntensity;
        float tailProgress;
        float tailIntensity;
        float _pad;
    };

    struct VSOut {
        float4 pos [[position]];
        float2 uv;
    };

    vertex VSOut downsync_vs(uint vid [[vertex_id]]) {
        const float2 verts[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        VSOut out;
        out.pos = float4(verts[vid], 0.0, 1.0);
        out.uv = float2(verts[vid].x * 0.5 + 0.5, 0.5 - verts[vid].y * 0.5);
        return out;
    }

    static float3 prismRainbow(float x) {
        float t = fract(x) * 7.0f;
        float3 c0 = float3(1.00f, 0.36f, 0.42f);
        float3 c1 = float3(1.00f, 0.66f, 0.30f);
        float3 c2 = float3(1.00f, 0.90f, 0.36f);
        float3 c3 = float3(0.38f, 0.92f, 0.60f);
        float3 c4 = float3(0.32f, 0.86f, 1.00f);
        float3 c5 = float3(0.46f, 0.60f, 1.00f);
        float3 c6 = float3(0.80f, 0.48f, 1.00f);

        if (t < 1.0f) return mix(c0, c1, smoothstep(0.0f, 1.0f, t));
        if (t < 2.0f) return mix(c1, c2, smoothstep(0.0f, 1.0f, t - 1.0f));
        if (t < 3.0f) return mix(c2, c3, smoothstep(0.0f, 1.0f, t - 2.0f));
        if (t < 4.0f) return mix(c3, c4, smoothstep(0.0f, 1.0f, t - 3.0f));
        if (t < 5.0f) return mix(c4, c5, smoothstep(0.0f, 1.0f, t - 4.0f));
        if (t < 6.0f) return mix(c5, c6, smoothstep(0.0f, 1.0f, t - 5.0f));
        return mix(c6, c0, smoothstep(0.0f, 1.0f, t - 6.0f));
    }

    // Interleaved Gradient Noise (Jorge Jimenez) breaks up any residual Vogel disk structure
    static float ign(float2 px) {
        return fract(52.9829189f * fract(dot(px, float2(0.06711056f, 0.00583715f))));
    }

    fragment float4 downsync_fs(
        VSOut in [[stage_in]],
        texture2d<float> backdrop [[texture(0)]],
        constant Uniforms& u [[buffer(0)]]
    ) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
        if (u.resolution.x < 1.0f || u.resolution.y < 1.0f) {
            return float4(0.0f);
        }

        float2 uv = in.uv;
        float aspect = u.resolution.x / max(u.resolution.y, 1.0f);
        bool isExpanding = (u.phaseMode >= 0.5f);

        float a = clamp(u.overlayAlpha, 0.0f, 1.0f);
        float env = clamp(u.intensity, 0.0f, 1.0f);
        float topLights = clamp(u.topLightsIntensity, 0.0f, 1.0f);
        float tailAmt = clamp(u.tailIntensity, 0.0f, 1.0f);

        // 1. Unified top-edge lingering aura (converging phase) — uses the exact same prism palette
        // and radial top-center geometry so the arriving wave physically pools into the top lights.
        float3 additiveLight = float3(0.0f);
        if (!isExpanding && topLights > 0.001f) {
            float breathe = 0.86f + 0.14f * sin(u.elapsed * 3.8f);
            float drift = sin(u.elapsed * 1.55f) * 0.14f;
            float2 topDelta = float2((uv.x - (0.5f + drift * 0.30f)) * aspect * 0.42f, max(uv.y, 0.0f));
            float topRadial = length(topDelta);
            float verticalFalloff = exp(-max(uv.y, 0.0f) * 9.5f);
            float wideRibbon = exp(-max(uv.y, 0.0f) * 14.0f) * (0.65f + 0.35f * exp(-pow((uv.x - 0.5f) / 0.55f, 2.0f)));
            float corePool = exp(-pow(topRadial / 0.24f, 2.0f)) * exp(-max(uv.y, 0.0f) * 7.5f);

            float3 topPrism = mix(prismRainbow(uv.x * 1.05f - 0.34f + drift * 0.55f), float3(1.0f, 0.99f, 0.98f), 0.18f);
            float prismGain = mix(0.32f, 0.48f, u.isDarkMode);
            float whiteGain = mix(0.38f, 0.56f, u.isDarkMode);

            additiveLight += topPrism * (wideRibbon * prismGain + verticalFalloff * 0.16f) * topLights * breathe;
            additiveLight += float3(1.0f, 0.995f, 0.99f) * (corePool * whiteGain) * topLights * breathe;
        }

        // 2. Unified gliding rainbow tail (expanding phase) — continues smoothly over live UI once snapshot dissolves.
        if (isExpanding && tailAmt > 0.001f) {
            float bandY = -0.04f + 0.78f * u.tailProgress;
            float dy = (uv.y - bandY) / 0.14f;
            float dx = (uv.x - 0.5f) / 0.52f;
            float tailBell = exp(-(dy * dy + dx * dx * 0.65f));
            float3 tailPrism = mix(prismRainbow(uv.x * 1.05f + u.tailProgress * 0.30f), float3(1.0f, 0.99f, 0.98f), 0.16f);
            float tailGain = mix(0.22f, 0.34f, u.isDarkMode);
            additiveLight += tailPrism * tailBell * tailAmt * tailGain;
        }

        // Fast path: once snapshot has dissolved to transparent (a <= 0.001), output pure hardware additive light
        // (alpha = 0 with premultiplied .one / .oneMinusSourceAlpha adds pure light with zero darkening).
        if (a <= 0.001f) {
            return float4(clamp(additiveLight, 0.0f, 0.85f), 0.0f);
        }

        if (env <= 0.001f) {
            float3 baseRGB = backdrop.sample(s, uv, level(0.0f)).rgb;
            float3 outRGB = clamp(baseRGB * a + additiveLight, 0.0f, 1.0f);
            return float4(outRGB, a);
        }

        float2 origin = float2(0.5f, -0.07f);
        float2 delta = uv - origin;
        float2 scaledDelta = float2(delta.x * aspect * 0.36f, delta.y);
        float radialDist = length(scaledDelta);

        float verticalFade = 1.0f - smoothstep(0.50f, 0.92f, uv.y);

        float crestRadius;
        float coreWidth;
        float trailWidth;
        if (!isExpanding) {
            crestRadius = mix(0.98f, -0.22f, u.progress);
            coreWidth = mix(0.22f, 0.16f, u.progress);
            trailWidth = mix(0.42f, 0.34f, u.progress);
        } else {
            crestRadius = mix(-0.04f, 0.82f, u.progress);
            coreWidth = mix(0.18f, 0.28f, u.progress);
            trailWidth = mix(0.38f, 0.56f, u.progress);
        }

        float signedDist = radialDist - crestRadius;
        float normCore = signedDist / max(coreWidth, 0.02f);
        float whiteCore = exp(-normCore * normCore) * env * verticalFade;

        float stretchBell = exp(-pow(signedDist / max(coreWidth * 1.45f, 0.12f), 2.0f));
        float stretchEnv = stretchBell * env * verticalFade;
        float lensScale = isExpanding ? (1.0f - 0.22f * stretchEnv) : (1.0f + 0.19f * stretchEnv);

        float2 p = clamp(origin + delta * lensScale, 0.001f, 0.999f);

        // Hardware trilinear mipmap pre-filtering + IGN-rotated 16-tap Vogel disk = silky Gaussian blur
        float blurWidth = max(coreWidth * 2.15f, 0.28f);
        float blurBell = exp(-pow(signedDist / blurWidth, 2.0f));
        float topBlur = exp(-max(uv.y, 0.0f) * 2.4f)
            * (isExpanding ? exp(-u.progress * 2.2f) : (smoothstep(0.08f, 0.72f, u.progress) * (1.0f - smoothstep(0.78f, 1.0f, u.progress) * 0.55f)));
        float progBlurAmt = clamp(max(blurBell, topBlur * 0.85f) * env * verticalFade, 0.0f, 1.0f);
        float mipLod = progBlurAmt * (isExpanding ? 3.6f : 3.2f);
        float2 blurRadiusUV = float2(progBlurAmt * (isExpanding ? 0.022f : 0.018f) / max(aspect, 0.5f),
                                     progBlurAmt * (isExpanding ? 0.022f : 0.018f));

        float3 acc = float3(0.0f);
        float wSum = 0.0f;
        const float goldenAngle = 2.39996323f;
        float rot = ign(in.pos.xy) * 6.2831853f;
        for (int i = 0; i < 16; i++) {
            float fi = float(i) + 0.5f;
            float rNorm = sqrt(fi / 16.0f);
            float theta = fi * goldenAngle + rot;
            float2 off = float2(cos(theta), sin(theta)) * blurRadiusUV * rNorm;
            float w = exp(-1.6f * rNorm * rNorm);
            acc += backdrop.sample(s, clamp(p + off, 0.001f, 0.999f), level(mipLod)).rgb * w;
            wSum += w;
        }

        float3 refracted = acc / max(wSum, 1e-4f);

        float horizontalSpectrum = uv.x * 1.05f;
        float radialSpectrum = (signedDist / max(coreWidth * 2.2f, 0.14f)) * 0.30f;
        float timeDrift = isExpanding ? (u.progress * 0.28f) : (-u.progress * 0.34f);
        float3 softPrism = mix(prismRainbow(horizontalSpectrum + radialSpectrum + timeDrift), float3(1.0f, 0.99f, 0.98f), 0.20f);

        float edgeOffset = coreWidth * 0.90f;
        float edgeSigma = max(coreWidth * 0.54f, 0.045f);
        float outerEdgeHalo = exp(-pow((signedDist - edgeOffset) / edgeSigma, 2.0f)) * env * verticalFade;
        float innerEdgeHalo = exp(-pow((signedDist + edgeOffset) / edgeSigma, 2.0f)) * env * verticalFade;
        float brightEdgeHalo = clamp(outerEdgeHalo * 0.95f + innerEdgeHalo * 0.85f, 0.0f, 1.0f);

        float wakeDist = isExpanding ? (-signedDist) : signedDist;
        float wakeMask = smoothstep(coreWidth * 0.30f, coreWidth * 1.40f, wakeDist);
        float wakeDecay = exp(-pow(max(wakeDist - coreWidth * 0.85f, 0.0f) / max(trailWidth, 0.12f), 1.5f));
        float softTrailHalo = wakeMask * wakeDecay * env * verticalFade;

        float topAccent = isExpanding
            ? (exp(-u.progress * 3.8f) * exp(-max(uv.y, 0.0f) * 3.8f) * env)
            : (exp(-max(uv.y, 0.0f) * 5.2f) * smoothstep(0.32f, 0.88f, u.progress) * env);

        float whiteGain = mix(0.48f, 0.62f, u.isDarkMode);
        float edgeGain  = mix(0.26f, 0.36f, u.isDarkMode);
        float trailGain = mix(0.10f, 0.16f, u.isDarkMode);

        float3 glowRGB = float3(1.0f, 0.995f, 0.99f) * (whiteCore * whiteGain + topAccent * 0.34f)
                       + softPrism * (brightEdgeHalo * edgeGain + topAccent * 0.18f)
                       + softPrism * (softTrailHalo * trailGain);

        float blendAmt = clamp(whiteCore * 1.05f + brightEdgeHalo * 0.82f + softTrailHalo * 0.45f + topAccent * 0.85f, 0.0f, 0.92f);
        float3 screened = 1.0f - (1.0f - clamp(refracted, 0.0f, 1.0f)) * (1.0f - clamp(glowRGB, 0.0f, 0.80f));
        float3 outRGB = mix(refracted, screened, blendAmt);

        // Combine premultiplied snapshot crossfade with continuous additive top/tail lights
        float3 finalRGB = clamp(outRGB * a + additiveLight * (1.0f - a * 0.25f), 0.0f, 1.0f);
        return float4(finalRGB, a);
    }
    """

    func prewarm() {
        guard !didStartPrewarm, let device else { return }
        didStartPrewarm = true
        commandQueue = device.makeCommandQueue()
        let src = Self.metalSource
        device.makeLibrary(source: src, options: nil) { library, _ in
            guard let library,
                  let vs = library.makeFunction(name: "downsync_vs"),
                  let fs = library.makeFunction(name: "downsync_fs") else { return }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vs
            desc.fragmentFunction = fs
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = true
            desc.colorAttachments[0].rgbBlendOperation = .add
            desc.colorAttachments[0].alphaBlendOperation = .add
            desc.colorAttachments[0].sourceRGBBlendFactor = .one
            desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let state = try? device.makeRenderPipelineState(descriptor: desc)
            Task { @MainActor in
                self.pipelineState = state
            }
        }
    }
}

private final class NonFocusableSyncMTKView: MTKView {
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Native 120Hz CVDisplayLink-driven Metal overlay (zero SwiftUI TimelineView per-frame diffing).
private struct MacDownsyncWaveMetalView: NSViewRepresentable {
    let phase: MacDownsyncWavePhase

    func makeCoordinator() -> Renderer { Renderer() }

    func makeNSView(context: Context) -> MTKView {
        let mtk = NonFocusableSyncMTKView()
        mtk.device = MacDownsyncMetalCache.shared.device
        mtk.delegate = context.coordinator
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtk.layer?.isOpaque = false
        mtk.preferredFramesPerSecond = 120
        mtk.enableSetNeedsDisplay = false
        mtk.isPaused = false
        MacDownsyncMetalCache.shared.prewarm()
        context.coordinator.applyPhase(phase, device: mtk.device)
        return mtk
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.applyPhase(phase, device: nsView.device)
    }

    static func dismantleNSView(_ nsView: MTKView, coordinator: Renderer) {
        nsView.isPaused = true
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate {
        private var backdropTexture: MTLTexture?
        private var lastPhaseId: UUID?
        private var currentPhase: MacDownsyncWavePhase?
        private var adjustedStartMediaTime: CFTimeInterval = 0

        func applyPhase(_ phase: MacDownsyncWavePhase, device: MTLDevice?) {
            currentPhase = phase
            let phaseId: UUID
            let image: CGImage?
            let startTime: CFTimeInterval
            switch phase {
            case .converging(let id, let start, _, _, let snap):
                phaseId = id
                image = snap
                startTime = start
            case .expanding(let id, _, let start, _, let snap):
                phaseId = id
                image = snap
                startTime = start
            }

            if phaseId != lastPhaseId {
                lastPhaseId = phaseId
                if let image, let device {
                    let loader = MTKTextureLoader(device: device)
                    backdropTexture = try? loader.newTexture(cgImage: image, options: [
                        .SRGB: false,
                        .generateMipmaps: true,
                        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
                    ])
                } else {
                    backdropTexture = nil
                }
                // Stamp start time AFTER texture + mipmap upload finishes so frame 1 always begins at elapsed = 0.
                adjustedStartMediaTime = max(startTime, CACurrentMediaTime())
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        private static func smoothstep(_ t: Double) -> Double {
            let c = min(max(t, 0), 1)
            return c * c * (3.0 - 2.0 * c)
        }

        private static func acceleratingEaseIn(_ t: Double) -> Double {
            let c = min(max(t, 0), 1)
            return 0.16 * c + 0.84 * pow(c, 2.15)
        }

        func draw(in view: MTKView) {
            guard let phase = currentPhase,
                  let pipelineState = MacDownsyncMetalCache.shared.pipelineState,
                  let commandQueue = MacDownsyncMetalCache.shared.commandQueue,
                  let texture = backdropTexture,
                  let passDesc = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = commandQueue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }

            let now = CACurrentMediaTime()
            let elapsed = max(0, now - adjustedStartMediaTime)
            let w = Float(max(view.bounds.width, 1))
            let h = Float(max(view.bounds.height, 1))

            var u: MacDownsyncUniforms
            switch phase {
            case .converging(_, _, let fadeOutStart, let isDarkMode, _):
                let fadeOut: Double = {
                    guard let fStart = fadeOutStart else { return 1.0 }
                    let fe = now - fStart
                    guard fe > 0 else { return 1.0 }
                    let t = min(max(fe / MacDownsyncWaveCoordinator.convergeFadeOutDuration, 0), 1)
                    return pow(1.0 - t, 2.2)
                }()

                let stretchRawP = min(max(elapsed / MacDownsyncWaveCoordinator.convergeStretchDuration, 0), 1)
                let easedProgress = Self.acceleratingEaseIn(stretchRawP)
                let stretchIn = Self.smoothstep(elapsed / 0.22)
                let stretchOut = 1.0 - Self.smoothstep((elapsed - 0.56) / 0.29)
                let stretchIntensity = stretchIn * stretchOut * fadeOut
                let alphaOut = 1.0 - Self.smoothstep((elapsed - MacDownsyncWaveCoordinator.convergeSnapDissolveStart) / MacDownsyncWaveCoordinator.convergeSnapDissolveDuration)
                let overlayAlpha = alphaOut * fadeOut

                // Top lights bloom seamlessly right as the accelerating wave crest arrives at the top edge
                let lightsIn = Self.smoothstep((elapsed - 0.50) / 0.30)
                let lightsIntensity = lightsIn * fadeOut

                u = MacDownsyncUniforms(
                    resolution: SIMD2(w, h),
                    progress: Float(easedProgress),
                    intensity: Float(stretchIntensity),
                    isDarkMode: isDarkMode ? 1.0 : 0.0,
                    phaseMode: 0.0,
                    overlayAlpha: Float(overlayAlpha),
                    elapsed: Float(elapsed),
                    topLightsIntensity: Float(lightsIntensity),
                    tailProgress: 0.0,
                    tailIntensity: 0.0
                )

            case .expanding(_, _, _, let isDarkMode, _):
                let stretchRawP = min(max(elapsed / MacDownsyncWaveCoordinator.expandStretchDuration, 0), 1)
                let stretchProgress = 1.0 - pow(1.0 - stretchRawP, 1.65)
                let tailRawP = min(max(elapsed / MacDownsyncWaveCoordinator.waveDuration, 0), 1)
                let tailProgress = 1.0 - pow(1.0 - tailRawP, 1.85)

                let stretchIn = Self.smoothstep(elapsed / 0.16)
                let stretchOut = 1.0 - Self.smoothstep((elapsed - 0.42) / 0.32)
                let stretchIntensity = stretchIn * stretchOut
                let overlayAlpha = 1.0 - Self.smoothstep((elapsed - MacDownsyncWaveCoordinator.expandSnapDissolveStart) / MacDownsyncWaveCoordinator.expandSnapDissolveDuration)

                let tailOut = 1.0 - Self.smoothstep((elapsed - 0.72) / 0.63)
                let tailIntensity = Self.smoothstep((elapsed - 0.34) / 0.24) * tailOut

                u = MacDownsyncUniforms(
                    resolution: SIMD2(w, h),
                    progress: Float(stretchProgress),
                    intensity: Float(stretchIntensity),
                    isDarkMode: isDarkMode ? 1.0 : 0.0,
                    phaseMode: 1.0,
                    overlayAlpha: Float(overlayAlpha),
                    elapsed: Float(elapsed),
                    topLightsIntensity: 0.0,
                    tailProgress: Float(tailProgress),
                    tailIntensity: Float(tailIntensity)
                )
            }

            enc.setRenderPipelineState(pipelineState)
            enc.setFragmentTexture(texture, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<MacDownsyncUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}

/// Calendar-page-only macOS overlay running natively at 120Hz via MTKView CVDisplayLink.
struct MacDownsyncWaveOverlay: View {
    @Bindable var waveCoordinator: MacDownsyncWaveCoordinator
    @Bindable var flightCoordinator: MacTaskFlightCoordinator

    var body: some View {
        if let phase = waveCoordinator.activePhase {
            MacDownsyncWaveMetalView(phase: phase)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}
