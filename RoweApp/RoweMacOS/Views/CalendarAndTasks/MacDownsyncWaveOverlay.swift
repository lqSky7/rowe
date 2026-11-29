import AppKit
import Metal
import MetalKit
import Observation
import SwiftUI
import RoweCore

enum MacDownsyncWavePhase {
    /// Phase 1: Converging rainbow wave on manual sync (⌘R).
    /// Smoothly crossfades the Metal snapshot in and out early (~0.66s) so macOS Liquid Glass buttons
    /// never snap back in 1 frame, while pure additive top-edge rainbow lights stay glowing until sync finishes.
    case converging(id: UUID, startTime: Date, fadeOutStartTime: Date?, isDarkMode: Bool, backdropCGImage: CGImage?)
    /// Phase 2: Expanding rainbow wave when tasks are added/updated/reordered/deleted.
    /// Smoothly crossfades the Metal snapshot in and out via premultiplied alpha so Liquid Glass buttons dissolve cleanly.
    case expanding(id: UUID, taskIds: Set<String>, startTime: Date, isDarkMode: Bool, backdropCGImage: CGImage?)
}

/// Coordinates the 2-phase optical sync animation on macOS (Calendar page only):
/// - Phase 1 (manual sync ⌘R): Converging rainbow wave with smooth premultiplied alpha crossfade
///   leaving early (~0.66s) while pure top-edge rainbow lights glow until upsync completes.
/// - Phase 2 (task downsync): Expanding rainbow wave with smooth premultiplied alpha crossfade
///   so macOS Liquid Glass buttons never snap when returning to live compositing.
@MainActor
@Observable
final class MacDownsyncWaveCoordinator {
    var activePhase: MacDownsyncWavePhase? = nil
    var pendingRevealTaskIds: Set<String> = []
    var highlightedTaskIds: Set<String> = []
    var shimmerTriggerId: UUID = UUID()

    @ObservationIgnored weak var captureAnchorView: NSView?
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    static let convergeStretchDuration: TimeInterval = 0.50
    static let convergeSnapDissolveStart: TimeInterval = 0.50
    static let convergeSnapDissolveDuration: TimeInterval = 0.12
    static let minConvergeLightsDuration: TimeInterval = 0.56
    static let convergeFadeOutDuration: TimeInterval = 0.42
    static let expandStretchDuration: TimeInterval = 0.46
    static let expandSnapDissolveStart: TimeInterval = 0.46
    static let expandSnapDissolveDuration: TimeInterval = 0.10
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

    /// Phase 1: Manual-sync-only (⌘R) converging rainbow wave + persistent top lights until sync completes.
    func beginConverging(isDarkMode: Bool) {
        if case .expanding = activePhase { return }
        cleanupTask?.cancel()
        let snap = capturePaneSnapshot()
        // Stamp startTime AFTER snapshot capture so frame 1 always starts cleanly at elapsed = 0
        let now = Date()
        let id = UUID()
        activePhase = .converging(
            id: id,
            startTime: now,
            fadeOutStartTime: nil,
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
        let now = Date()
        let earliestFadeStart = startTime.addingTimeInterval(Self.minConvergeLightsDuration)
        let fadeStart = max(now, earliestFadeStart)
        activePhase = .converging(
            id: id,
            startTime: startTime,
            fadeOutStartTime: fadeStart,
            isDarkMode: isDarkMode,
            backdropCGImage: snap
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

    /// Phase 2: Expanding rainbow wave when tasks are added, updated, reordered, or deleted.
    func trigger(taskIds: Set<String>, isDarkMode: Bool) {
        launchTask?.cancel()
        revealTask?.cancel()
        cleanupTask?.cancel()

        pendingRevealTaskIds = taskIds
        highlightedTaskIds = []

        launchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 24_000_000)
            guard !Task.isCancelled, let self else { return }

            let snap = self.capturePaneSnapshot()
            let id = UUID()
            self.highlightedTaskIds = taskIds
            self.shimmerTriggerId = id
            self.activePhase = .expanding(
                id: id,
                taskIds: taskIds,
                startTime: Date(),
                isDarkMode: isDarkMode,
                backdropCGImage: snap
            )
            HapticsManager.shared.boundarySnap()

            self.revealTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, let self else { return }
                withAnimation(.spring(response: 0.46, dampingFraction: 0.82)) {
                    self.pendingRevealTaskIds.subtract(taskIds)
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

// MARK: - Prewarmed Runtime-Compiled Metal Pipeline for 2-Phase macOS Sync Wave

private struct MacDownsyncUniforms {
    var resolution: SIMD2<Float>
    var progress: Float
    var intensity: Float
    var isDarkMode: Float
    var phaseMode: Float
    var overlayAlpha: Float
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
        float a = clamp(u.overlayAlpha, 0.0f, 1.0f);
        if (a <= 0.001f || u.resolution.x < 1.0f || u.resolution.y < 1.0f) {
            return float4(0.0f);
        }

        float env = clamp(u.intensity, 0.0f, 1.0f);
        if (env <= 0.001f) {
            float3 baseRGB = backdrop.sample(s, in.uv, level(0.0f)).rgb;
            return float4(baseRGB * a, a);
        }

        float2 uv = in.uv;
        float aspect = u.resolution.x / max(u.resolution.y, 1.0f);

        float2 origin = float2(0.5f, -0.07f);
        float2 delta = uv - origin;
        float2 scaledDelta = float2(delta.x * aspect * 0.36f, delta.y);
        float radialDist = length(scaledDelta);

        float verticalFade = 1.0f - smoothstep(0.50f, 0.92f, uv.y);
        bool isExpanding = (u.phaseMode >= 0.5f);

        float crestRadius;
        float coreWidth;
        float trailWidth;
        if (!isExpanding) {
            // Emerge smoothly from below the visible horizon (0.98) and exit past the top edge (-0.26)
            crestRadius = mix(0.98f, -0.26f, u.progress);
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

        // Strong liquid-glass stretch that symmetrically stretches AND smoothly un-stretches back to 1:1
        float stretchBell = exp(-pow(signedDist / max(coreWidth * 1.45f, 0.12f), 2.0f));
        float stretchEnv = stretchBell * env * verticalFade;
        float lensScale = isExpanding ? (1.0f - 0.22f * stretchEnv) : (1.0f + 0.19f * stretchEnv);

        float2 p = clamp(origin + delta * lensScale, 0.001f, 0.999f);

        // Hardware trilinear mipmap pre-filtering + IGN-rotated 16-tap Vogel disk = silky Gaussian blur, zero pixelation!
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
            : (exp(-max(uv.y, 0.0f) * 3.8f) * smoothstep(0.18f, 0.72f, u.progress) * (1.0f - smoothstep(0.75f, 1.0f, u.progress) * 0.65f) * env);

        float whiteGain = mix(0.48f, 0.62f, u.isDarkMode);
        float edgeGain  = mix(0.26f, 0.36f, u.isDarkMode);
        float trailGain = mix(0.10f, 0.16f, u.isDarkMode);

        float3 glowRGB = float3(1.0f, 0.995f, 0.99f) * (whiteCore * whiteGain + topAccent * 0.30f)
                       + softPrism * (brightEdgeHalo * edgeGain + topAccent * 0.14f)
                       + softPrism * (softTrailHalo * trailGain);

        float blendAmt = clamp(whiteCore * 1.05f + brightEdgeHalo * 0.82f + softTrailHalo * 0.45f + topAccent * 0.80f, 0.0f, 0.92f);
        float3 screened = 1.0f - (1.0f - clamp(refracted, 0.0f, 1.0f)) * (1.0f - clamp(glowRGB, 0.0f, 0.80f));
        float3 outRGB = mix(refracted, screened, blendAmt);

        // Premultiplied alpha crossfade so macOS Liquid Glass buttons dissolve in/out with zero snap!
        return float4(clamp(outRGB, 0.0f, 1.0f) * a, a);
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

private struct MacDownsyncWaveMetalView: NSViewRepresentable {
    let backdropImage: CGImage?
    let uniforms: MacDownsyncUniforms

    func makeCoordinator() -> Renderer { Renderer() }

    func makeNSView(context: Context) -> MTKView {
        let mtk = NonFocusableSyncMTKView()
        mtk.device = MacDownsyncMetalCache.shared.device
        mtk.delegate = context.coordinator
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtk.layer?.isOpaque = false
        mtk.isPaused = true
        mtk.enableSetNeedsDisplay = true
        MacDownsyncMetalCache.shared.prewarm()
        return mtk
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.updateBackdropIfNeeded(image: backdropImage, device: nsView.device)
        context.coordinator.uniforms = uniforms
        nsView.setNeedsDisplay(nsView.bounds)
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate {
        private var backdropTexture: MTLTexture?
        private var lastBackdropId: ObjectIdentifier?
        var uniforms = MacDownsyncUniforms(resolution: .init(1, 1), progress: 0, intensity: 0, isDarkMode: 1, phaseMode: 1, overlayAlpha: 0)

        func updateBackdropIfNeeded(image: CGImage?, device: MTLDevice?) {
            guard let image, let device else { return }
            let id = ObjectIdentifier(image)
            guard id != lastBackdropId else { return }
            lastBackdropId = id
            let loader = MTKTextureLoader(device: device)
            backdropTexture = try? loader.newTexture(cgImage: image, options: [
                .SRGB: false,
                .generateMipmaps: true,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
            ])
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipelineState = MacDownsyncMetalCache.shared.pipelineState,
                  let commandQueue = MacDownsyncMetalCache.shared.commandQueue,
                  let texture = backdropTexture,
                  let passDesc = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = commandQueue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }

            var u = uniforms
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

/// Pure transparent additive top-edge rainbow lights on macOS that stay glowing until upsync finishes,
/// without covering live Liquid Glass buttons or blocking interaction.
private struct MacTopSyncLightsBand: View {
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
        let drift = CGFloat(sin(elapsed * 1.9) * 0.16)
        let effectiveAlpha = intensity * breathe

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: UnitPoint(x: -0.20 + drift, y: 0.5),
                    endPoint: UnitPoint(x: 1.20 + drift, y: 0.5)
                )
                .frame(height: 82)
                .blur(radius: 26)
                .opacity((isDarkMode ? 0.54 : 0.36) * effectiveAlpha)

                RadialGradient(
                    colors: [
                        Color.white.opacity((isDarkMode ? 0.66 : 0.48) * effectiveAlpha),
                        Color.white.opacity((isDarkMode ? 0.20 : 0.12) * effectiveAlpha),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5 + Double(drift) * 0.35, y: 0.0),
                    startRadius: 4,
                    endRadius: 170
                )
                .frame(height: 105)
            }
            .mask(
                LinearGradient(
                    colors: [.white, .white.opacity(0.60), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .blendMode(.screen)

            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }
}

/// Pure transparent additive rainbow light tail for macOS downsync once the snapshot dissolves back to live UI.
private struct MacDownsyncLightTail: View {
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
            let bandHeight = max(110, geo.size.height * 0.24)
            let fade = intensity * (1.0 - smoothstep(min(max((progress - 0.52) / 0.48, 0), 1)))

            if fade > 0.005 {
                LinearGradient(
                    colors: Self.prismColors,
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 1.12, height: bandHeight)
                .mask(
                    RadialGradient(
                        colors: [.white, .white.opacity(0.42), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: geo.size.width * 0.56
                    )
                )
                .blur(radius: 32)
                .opacity((isDarkMode ? 0.32 : 0.22) * fade)
                .position(x: geo.size.width * 0.5, y: bandY)
                .blendMode(.screen)
            }
        }
        .allowsHitTesting(false)
    }

    private func smoothstep(_ t: Double) -> Double {
        t * t * (3.0 - 2.0 * t)
    }
}

/// Calendar-page-only macOS overlay rendering the hardware-mipmapped sync wave with smooth premultiplied alpha
/// crossfade so macOS Liquid Glass buttons dissolve softly instead of snapping.
struct MacDownsyncWaveOverlay: View {
    @Bindable var waveCoordinator: MacDownsyncWaveCoordinator
    @Bindable var flightCoordinator: MacTaskFlightCoordinator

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
                            let t = min(max(fe / MacDownsyncWaveCoordinator.convergeFadeOutDuration, 0), 1)
                            return pow(1.0 - t, 2.2)
                        }()

                        // 1. Opaque (alpha = 1.0) throughout the entire stretch/blur phase (0->0.50s) so there is ZERO ghosting.
                        // Stretch decays to 0.0 cleanly at 0.50s, then a crisp 0.12s 1:1-aligned dissolve (0.50->0.62s) returns
                        // live macOS Liquid Glass buttons smoothly with zero snap and zero double-image ghosting.
                        let stretchRawP = min(max(elapsed / MacDownsyncWaveCoordinator.convergeStretchDuration, 0), 1)
                        let easedProgress = smoothstep(stretchRawP)
                        let stretchIn = smoothstep(min(max(elapsed / 0.14, 0), 1))
                        let stretchOut = 1.0 - smoothstep(min(max((elapsed - 0.28) / 0.22, 0), 1))
                        let stretchIntensity = stretchIn * stretchOut * fadeOut
                        let alphaOut = 1.0 - smoothstep(min(max((elapsed - MacDownsyncWaveCoordinator.convergeSnapDissolveStart) / MacDownsyncWaveCoordinator.convergeSnapDissolveDuration, 0), 1))
                        let overlayAlpha = alphaOut * fadeOut

                        // 2. Pure additive top-edge rainbow lights bloom as the wave arrives at the top (0.28->0.48s)
                        // so there is zero pause between the converging wave and persistent top lights.
                        let lightsIn = smoothstep(min(max((elapsed - 0.28) / 0.20, 0), 1))
                        let lightsIntensity = lightsIn * fadeOut

                        ZStack {
                            if let snap {
                                MacDownsyncWaveMetalView(
                                    backdropImage: snap,
                                    uniforms: MacDownsyncUniforms(
                                        resolution: SIMD2(Float(max(geo.size.width, 1)), Float(max(geo.size.height, 1))),
                                        progress: Float(easedProgress),
                                        intensity: Float(stretchIntensity),
                                        isDarkMode: isDarkMode ? 1.0 : 0.0,
                                        phaseMode: 0.0,
                                        overlayAlpha: Float(overlayAlpha)
                                    )
                                )
                                .frame(width: geo.size.width, height: geo.size.height)
                                .allowsHitTesting(false)
                            }

                            if lightsIntensity > 0.002 {
                                MacTopSyncLightsBand(
                                    elapsed: elapsed,
                                    intensity: lightsIntensity,
                                    isDarkMode: isDarkMode
                                )
                            }
                        }

                    case .expanding(_, _, let startTime, let isDarkMode, let snap):
                        let elapsed = max(0, timeline.date.timeIntervalSince(startTime))
                        let stretchRawP = min(max(elapsed / MacDownsyncWaveCoordinator.expandStretchDuration, 0), 1)
                        let stretchProgress = 1.0 - pow(1.0 - stretchRawP, 2.0)
                        let tailRawP = min(max(elapsed / MacDownsyncWaveCoordinator.waveDuration, 0), 1)
                        let tailProgress = 1.0 - pow(1.0 - tailRawP, 2.15)

                        // Opaque (alpha = 1.0) during the entire stretch/blur sweep (0->0.46s) -> ZERO ghosting.
                        // Stretch hits 0.0 at 0.46s, then a crisp 0.10s 1:1-aligned dissolve (0.46->0.56s) hands off to live UI.
                        let stretchIn = smoothstep(min(max(elapsed / 0.10, 0), 1))
                        let stretchOut = 1.0 - smoothstep(min(max((elapsed - 0.24) / 0.22, 0), 1))
                        let stretchIntensity = stretchIn * stretchOut
                        let overlayAlpha = 1.0 - smoothstep(min(max((elapsed - MacDownsyncWaveCoordinator.expandSnapDissolveStart) / MacDownsyncWaveCoordinator.expandSnapDissolveDuration, 0), 1))

                        let tailOut = 1.0 - smoothstep(min(max((elapsed - 0.42) / 0.50, 0), 1))
                        let tailIntensity = smoothstep(min(max((elapsed - 0.22) / 0.16, 0), 1)) * tailOut

                        ZStack {
                            if let snap {
                                MacDownsyncWaveMetalView(
                                    backdropImage: snap,
                                    uniforms: MacDownsyncUniforms(
                                        resolution: SIMD2(Float(max(geo.size.width, 1)), Float(max(geo.size.height, 1))),
                                        progress: Float(stretchProgress),
                                        intensity: Float(stretchIntensity),
                                        isDarkMode: isDarkMode ? 1.0 : 0.0,
                                        phaseMode: 1.0,
                                        overlayAlpha: Float(overlayAlpha)
                                    )
                                )
                                .frame(width: geo.size.width, height: geo.size.height)
                                .allowsHitTesting(false)
                            }

                            if tailIntensity > 0.002 {
                                MacDownsyncLightTail(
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
