import AppKit
import Metal
import MetalKit
import Observation
import SwiftUI
import RoweCore

/// Preferences disappear with the real view. Unlike cached global coordinates,
/// they have no lifetime outside the geometry/scroll viewport of this window.
enum MacFlightAnchorID: Hashable { case checkbox(String), navigation, tasksViewport, sidebarViewport }
struct MacFlightAnchors: PreferenceKey {
    static var defaultValue: [MacFlightAnchorID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [MacFlightAnchorID: Anchor<CGRect>], nextValue: () -> [MacFlightAnchorID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}
private struct MacCollectFlightAnchorsKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var macCollectFlightAnchors: Bool {
        get { self[MacCollectFlightAnchorsKey.self] }
        set { self[MacCollectFlightAnchorsKey.self] = newValue }
    }
}

private struct MacFlightAnchorSource: View {
    @Environment(\.macCollectFlightAnchors) private var collecting
    let id: MacFlightAnchorID?
    var body: some View {
        if collecting, let id {
            Color.clear.anchorPreference(key: MacFlightAnchors.self, value: .bounds) { [id: $0] }
                .allowsHitTesting(false)
        }
    }
}
extension View {
    func macFlightAnchor(_ id: MacFlightAnchorID?) -> some View {
        background { MacFlightAnchorSource(id: id) }
    }
}

enum MacTaskFlightTarget: Equatable {
    case rowCheckbox(CGPoint)
    case calendarNav(CGPoint)

    var point: CGPoint {
        switch self {
        case .rowCheckbox(let pt), .calendarNav(let pt):
            return pt
        }
    }

    var isCalendarFallback: Bool {
        if case .calendarNav = self { return true }
        return false
    }
}

struct MacTaskBubbleFlightPayload: Identifiable {
    let id: UUID = UUID()
    let blockId: String
    let title: String
    let scheduleDate: Date
    let accentColor: Color
    let accentRGB: SIMD3<Float>
    let isDarkMode: Bool
    let composerCardFrame: CGRect
    let startTime: Date
    var backdropCGImage: CGImage?
    let target: MacTaskFlightTarget
    let windowNumber: Int
}

/// Coordinates the reworked macOS Metal Liquid Glass Bubble flight:
/// - Composer smoothly condenses into one pure Liquid Glass droplet (zero detached floating text).
/// - A restrained app-accent tint sits near the lower (+y) edge underneath the lens in z-order so the
///   spherical barrel Metal shader refracts it into a subtle bottom caustic, paired with a ~6% soft under-glow.
/// - Follows a single silky quintic-eased quadratic Bezier arc with zero overshoot into a locked target:
///   either the visible task row's checkbox (unfurling the real row rightward on landing) or the Calendar nav item if off-screen.
@MainActor
@Observable
final class MacTaskFlightCoordinator {
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    private(set) var isPreparing = false
    var needsGeometry: Bool { isPreparing || activeFlight != nil }
    @ObservationIgnored weak var windowAnchor: NSView?
    @ObservationIgnored private var anchors: [MacFlightAnchorID: CGRect] = [:]
    @ObservationIgnored private var viewport: CGRect = .zero

    @ObservationIgnored var daySectionFrames: [Date: CGRect] = [:]
    var hiddenCheckboxBlockId: String? = nil
    var unfurlingBlockId: String? = nil
    var activeEditingBlockId: String? = nil
    var activeFlight: MacTaskBubbleFlightPayload? = nil

    @ObservationIgnored private var pendingLocalClose: (@MainActor (Bool) -> Bool)?
    @ObservationIgnored private var launchSnapTask: Task<Void, Never>?
    @ObservationIgnored private var unfurlTask: Task<Void, Never>?
    @ObservationIgnored private var checkboxRevealTask: Task<Void, Never>?
    @ObservationIgnored private var completionTask: Task<Void, Never>?

    nonisolated static let forwardTotalDuration: TimeInterval = 0.54
    nonisolated static let checkboxSize: CGFloat = 16
    nonisolated static let checkboxCorner: CGFloat = 4.5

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
        guard frame.width > 10, frame.height > 8 else { return }
        if rowFrames[blockId] != frame {
            rowFrames[blockId] = frame
        }
    }

    func updateVisibleAnchors(_ frames: [MacFlightAnchorID: CGRect], viewport bounds: CGRect) {
        let resized = !viewport.isEmpty && bounds.size != viewport.size
        anchors = frames
        viewport = bounds
        if let flight = activeFlight {
            // Do not switch targets in mid-air or land in the old window after resize/scroll.
            if resized || !targetStillVisible(flight) { cancelFlight() }
        }
    }

    private func target(for id: String, allowNavigation: Bool = true) -> MacTaskFlightTarget? {
        guard let win = windowAnchor?.window, win.isVisible, !win.isMiniaturized else { return nil }
        if let box = anchors[.checkbox(id)], let list = anchors[.tasksViewport],
           RoweDesktopMotion.containsTarget(box, viewport: list.intersection(viewport)) {
            return .rowCheckbox(CGPoint(x: box.midX, y: box.midY))
        }
        guard allowNavigation, let cell = anchors[.navigation], let sidebar = anchors[.sidebarViewport] else { return nil }
        let icon = CGRect(x: cell.minX + min(20, cell.width / 2) - 8, y: cell.midY - 8, width: 16, height: 16)
        guard RoweDesktopMotion.containsTarget(icon, viewport: sidebar.intersection(viewport)) else { return nil }
        return .calendarNav(CGPoint(x: icon.midX, y: icon.midY))
    }

    private func targetStillVisible(_ flight: MacTaskBubbleFlightPayload) -> Bool {
        guard windowAnchor?.window?.windowNumber == flight.windowNumber else { return false }
        let current: MacTaskFlightTarget?
        if flight.target.isCalendarFallback, let nav = anchors[.navigation], let sidebar = anchors[.sidebarViewport] {
            let icon = CGRect(x: nav.minX + min(20, nav.width / 2) - 8, y: nav.midY - 8, width: 16, height: 16)
            current = RoweDesktopMotion.containsTarget(icon, viewport: sidebar.intersection(viewport))
                ? .calendarNav(CGPoint(x: icon.midX, y: icon.midY)) : nil
        } else { current = target(for: flight.blockId, allowNavigation: false) }
        guard let current, current.isCalendarFallback == flight.target.isCalendarFallback else { return false }
        return hypot(current.point.x - flight.target.point.x, current.point.y - flight.target.point.y) < 2
    }

    func reportDaySectionFrame(_ frame: CGRect, for day: Date) {
        let key = Calendar.current.startOfDay(for: day)
        guard frame.width > 10 else { return }
        if daySectionFrames[key] != frame {
            daySectionFrames[key] = frame
        }
    }

    private static func extractSRGB(_ color: Color) -> SIMD3<Float> {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return SIMD3<Float>(
            Float(ns.redComponent),
            Float(ns.greenComponent),
            Float(ns.blueComponent)
        )
    }

    private func captureWindowSnapshot() -> CGImage? {
        guard let view = windowAnchor?.window?.contentView,
              view.bounds.width > 20, view.bounds.height > 20,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }

    func launchSettleToRow(
        item: ResolvedTaskItem,
        accentColor: Color,
        isDarkMode: Bool,
        composerCardFrame: CGRect,
        dismissComposer: @escaping @MainActor (_ connected: Bool) -> Bool
    ) {
        cancelFlight()
        let blockId = item.block.id
        let title = item.block.content.isEmpty ? "Image Task" : item.block.content
        let initialWindow = windowAnchor?.window
        guard let initialWindow, initialWindow.isVisible, !composerCardFrame.isEmpty else {
            _ = dismissComposer(false); return
        }
        let windowNumber = initialWindow.windowNumber
        isPreparing = true
        pendingLocalClose = dismissComposer

        // Give the newly inserted checkbox one layout pass to publish its anchor.
        // Keep the real composer visible until we know whether there is a destination.
        launchSnapTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(18))
            guard !Task.isCancelled, let self else { return }
            self.pendingLocalClose = nil
            guard self.windowAnchor?.window?.windowNumber == windowNumber,
                  let destination = self.target(for: blockId),
                  self.viewport.intersects(composerCardFrame) else {
                self.isPreparing = false
                _ = dismissComposer(false); return
            }
            guard dismissComposer(true) else { self.isPreparing = false; return }
            self.hiddenCheckboxBlockId = destination.isCalendarFallback ? nil : blockId
            self.unfurlingBlockId = destination.isCalendarFallback ? nil : blockId
            self.activeEditingBlockId = nil
            MacBubbleMetalCache.shared.prewarm()
            await Task.yield()
            guard !Task.isCancelled else { return }
            let payload = MacTaskBubbleFlightPayload(
                blockId: blockId, title: title,
                scheduleDate: Calendar.current.startOfDay(for: item.block.task?.scheduleDate ?? Date()),
                accentColor: accentColor, accentRGB: Self.extractSRGB(accentColor), isDarkMode: isDarkMode,
                composerCardFrame: composerCardFrame, startTime: Date(), backdropCGImage: self.captureWindowSnapshot(),
                target: destination, windowNumber: windowNumber
            )
            guard self.targetStillVisible(payload) else { self.cancelFlight(); return }
            self.activeFlight = payload
            self.isPreparing = false
            HapticsManager.shared.tap()

            // Unfurl the real row smoothly rightward right as the glass droplet eases onto the checkbox (~68% of 0.54s = 365ms)
            self.unfurlTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 365_000_000)
                guard !Task.isCancelled, let self, let current = self.activeFlight, current.id == payload.id else { return }
                let target = current.target
                if target.isCalendarFallback {
                    HapticsManager.shared.tap()
                    self.unfurlingBlockId = nil
                    self.hiddenCheckboxBlockId = nil
                } else {
                    HapticsManager.shared.boundarySnap()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        self.unfurlingBlockId = nil
                    }
                }
            }

            self.checkboxRevealTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 455_000_000)
                guard !Task.isCancelled, let self, self.activeFlight?.id == payload.id else { return }
                withAnimation(.easeOut(duration: 0.09)) {
                    self.hiddenCheckboxBlockId = nil
                }
            }

            self.completionTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Self.forwardTotalDuration * 1_000_000_000))
                guard !Task.isCancelled, let self, self.activeFlight?.id == payload.id else { return }
                self.activeFlight = nil
                self.hiddenCheckboxBlockId = nil
                self.unfurlingBlockId = nil
            }
        }
    }

    func clearEditingState() {
        activeEditingBlockId = nil
    }

    func cancelFlight(finishPendingSave: Bool = false) {
        isPreparing = false
        let pending = pendingLocalClose
        pendingLocalClose = nil
        if finishPendingSave { _ = pending?(false) }
        activeFlight = nil
        hiddenCheckboxBlockId = nil
        unfurlingBlockId = nil
        launchSnapTask?.cancel()
        unfurlTask?.cancel()
        checkboxRevealTask?.cancel()
        completionTask?.cancel()
    }
}

// MARK: - 120fps Optical & Geometric State (Silky Bezier Arc + Refracted Bottom Accent Shade)

private struct MacBubbleUniforms {
    var resolution: SIMD2<Float>
    var center: SIMD2<Float>
    var halfSize: SIMD2<Float>
    var paramsA: SIMD4<Float>      // x: cornerRadius, y: power, z: dispersion, w: opacity
    var paramsB: SIMD4<Float>      // x: wobblePhase, y: wobbleAmp, z: unused, w: unused
    var accentRgba: SIMD4<Float>   // rgb: accent sRGB, w: accentEnvelope
}

private struct MacTaskBubbleFrameMetrics {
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
    let target: MacTaskFlightTarget

    static func evaluate(
        elapsed t: TimeInterval,
        payload: MacTaskBubbleFlightPayload,
        target: MacTaskFlightTarget,
        windowSize: CGSize
    ) -> MacTaskBubbleFrameMetrics {
        let total = MacTaskFlightCoordinator.forwardTotalDuration
        let u = clamp(t / total)

        let cardRect = payload.composerCardFrame.width > 40
            ? payload.composerCardFrame
            : CGRect(
                x: windowSize.width * 0.5 - 300 + 44,
                y: windowSize.height * 0.5 - 76 - 56,
                width: 600,
                height: 152
            )

        let startCenter = CGPoint(x: cardRect.midX, y: cardRect.midY)
        let endCenter = target.point

        // 1. Silky quintic-eased quadratic Bezier glide (zero overshoot, zero abrupt kinks)
        let travelU = clamp((u - 0.04) / 0.77)
        let p = quinticEaseInOut(travelU)

        let dx = endCenter.x - startCenter.x
        let dy = endCenter.y - startCenter.y
        let dist = hypot(dx, dy)
        let bow = min(max(dist * 0.16, 20), 64)
        let controlPoint = CGPoint(
            x: (startCenter.x + endCenter.x) * 0.5 - bow * 0.75,
            y: (startCenter.y + endCenter.y) * 0.5 - bow * 0.45
        )
        let currentCenter = quadBezier(p0: startCenter, p1: controlPoint, p2: endCenter, t: CGFloat(p))

        // 2. Generous refracting glass bubble across mid-flight, only tucking into the checkbox on final approach
        let bubbleW: CGFloat = 84
        let bubbleH: CGFloat = 68
        let condense = smoothstep(clamp(u / 0.28))
        let settle = smoothstep(clamp((u - 0.62) / 0.24))

        let finalSize: CGFloat = target.isCalendarFallback ? 14 : MacTaskFlightCoordinator.checkboxSize
        let finalCorner: CGFloat = target.isCalendarFallback ? 7 : MacTaskFlightCoordinator.checkboxCorner

        let midW = lerp(cardRect.width, bubbleW, condense)
        let midH = lerp(cardRect.height, bubbleH, condense)
        let currentW = lerp(midW, finalSize, settle)
        let currentH = lerp(midH, finalSize, settle)

        let midCorner = lerp(20.0, bubbleH * 0.5, condense)
        let cornerRadius = lerp(midCorner, finalCorner, settle)

        // 3. Full optical refraction while cruising + refracted bottom accent shade envelope
        let dissolveAtEnd = smoothstep(clamp((u - 0.78) / 0.20))
        let opticalEnv = (0.45 + 0.55 * condense) * (1.0 - dissolveAtEnd)
        let power = 0.94 * opticalEnv
        let dispersion = 0.74 * opticalEnv
        let wobbleAmp = 0.40 * sin(clamp(u / 0.86) * .pi) * condense
        let wobblePhase = t * 5.6

        let accentIn = smoothstep(clamp((u - 0.02) / 0.16))
        let accentOut = 1.0 - smoothstep(clamp((u - 0.72) / 0.20))
        let accentEnvelope = accentIn * accentOut

        let lensOpacity = 1.0 - dissolveAtEnd
        let glassRimOpacity = (1.0 - dissolveAtEnd) * (0.42 + 0.50 * power)

        let boxIn = smoothstep(clamp((u - 0.70) / 0.12))
        let boxOut = 1.0 - smoothstep(clamp((u - 0.86) / 0.14))
        let checkboxBorderOpacity = target.isCalendarFallback ? 0 : (boxIn * boxOut)
        let checkboxAccentKiss = target.isCalendarFallback ? 0 : sin(clamp((u - 0.70) / 0.24) * .pi)

        let pulseU = clamp((u - 0.72) / 0.28)
        let calendarPulseProgress = smoothstep(pulseU)
        let calendarPulseOpacity = target.isCalendarFallback ? sin(pulseU * .pi) * 0.40 : 0

        return MacTaskBubbleFrameMetrics(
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

// MARK: - Prewarmed Metal Pipeline Cache (Refracts Backdrop + Moving Bottom Accent Shade)

@MainActor
final class MacBubbleMetalCache {
    static let shared = MacBubbleMetalCache()

    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private(set) var commandQueue: MTLCommandQueue?
    private(set) var pipelineState: MTLRenderPipelineState?
    private var didStartPrewarm = false

    static let metalSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 resolution;
        float2 center;
        float2 halfSize;
        float4 paramsA;      // x: cornerRadius, y: power, z: dispersion, w: opacity
        float4 paramsB;      // x: wobblePhase, y: wobbleAmp
        float4 accentRgba;   // rgb: accent color, w: accentEnvelope
    };

    struct VSOut {
        float4 pos [[position]];
        float2 uv;
    };

    vertex VSOut bubble_vs(uint vid [[vertex_id]]) {
        const float2 verts[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
        VSOut out;
        out.pos = float4(verts[vid], 0.0, 1.0);
        out.uv = float2(verts[vid].x * 0.5 + 0.5, 0.5 - verts[vid].y * 0.5);
        return out;
    }

    static float sdRoundedBox(float2 p, float2 halfSize, float radius) {
        float2 q = abs(p) - halfSize + float2(radius);
        return min(max(q.x, q.y), 0.0f) + length(max(q, float2(0.0f))) - radius;
    }

    static float3 sampleSceneAt(
        float2 posPx,
        texture2d<float> backdrop,
        sampler s,
        constant Uniforms& u
    ) {
        float2 invRes = 1.0f / max(u.resolution, float2(1.0f));
        float3 bg = backdrop.sample(s, clamp(posPx * invRes, 0.0f, 1.0f)).rgb;
        if (u.accentRgba.w > 0.002f) {
            float2 glowCenter = u.center + float2(0.0f, u.halfSize.y * 0.56f);
            float2 gRadii = max(float2(u.halfSize.x * 0.72f, u.halfSize.y * 0.48f), float2(5.0f));
            float2 gd = (posPx - glowCenter) / gRadii;
            float falloff = exp(-dot(gd, gd) * 2.3f);
            float strength = clamp(falloff * u.accentRgba.w * 0.30f, 0.0f, 0.34f);
            bg = mix(bg, u.accentRgba.rgb, strength);
        }
        return bg;
    }

    fragment float4 bubble_fs(
        VSOut in [[stage_in]],
        texture2d<float> backdrop [[texture(0)]],
        constant Uniforms& u [[buffer(0)]]
    ) {
        float cornerRadius = u.paramsA.x;
        float power = u.paramsA.y;
        float dispersion = u.paramsA.z;
        float opacity = u.paramsA.w;
        float wobblePhase = u.paramsB.x;
        float wobbleAmp = u.paramsB.y;

        if (opacity <= 0.001f) {
            return float4(0.0f);
        }

        float2 position = in.uv * u.resolution;
        float2 safeHalf = max(u.halfSize, float2(1.0f));
        float2 delta = position - u.center;
        float2 n = delta / safeHalf;
        float rRaw = length(n);
        float angle = atan2(n.y, n.x);

        float wobble = wobbleAmp * (
            0.045f * sin(2.0f * angle + wobblePhase) +
            0.028f * cos(3.0f * angle - wobblePhase * 1.35f) +
            0.014f * sin(4.0f * angle + wobblePhase * 0.75f)
        );
        float2 wobbledHalf = safeHalf * (1.0f + wobble);
        float effRadius = min(cornerRadius, min(wobbledHalf.x, wobbledHalf.y));

        float sdf = sdRoundedBox(delta, wobbledHalf, effRadius);
        float minDim = max(min(wobbledHalf.x, wobbledHalf.y), 1.0f);
        float mask = 1.0f - smoothstep(-1.25f, 1.25f, sdf);
        if (mask <= 0.001f) {
            return float4(0.0f);
        }

        float edgeProx = clamp(1.0f + sdf / minDim, 0.0f, 1.0f);
        float r = clamp(mix(rRaw, edgeProx, 0.55f), 0.0f, 1.0f);

        float2 direction = rRaw > 0.0001f ? n / rRaw : float2(0.0f);
        float2 tangent = float2(-direction.y, direction.x);

        float zoom = mix(1.0f, 0.48f + pow(r, 3.0f) * 0.80f, power);
        float split = pow(r, 2.4f) * min(minDim * 0.28f, 18.0f) * dispersion;

        float2 base = delta * (zoom - 1.0f);
        float2 redOffset   = clamp(base - direction * split * 1.12f + tangent * split * 0.20f, -140.0f, 140.0f);
        float2 greenOffset = clamp(base, -140.0f, 140.0f);
        float2 blueOffset  = clamp(base + direction * split * 1.18f - tangent * split * 0.20f, -140.0f, 140.0f);

        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 sR = sampleSceneAt(position + redOffset, backdrop, s, u);
        float3 sG = sampleSceneAt(position + greenOffset, backdrop, s, u);
        float3 sB = sampleSceneAt(position + blueOffset, backdrop, s, u);

        float3 color = float3(sR.r, sG.g, sB.b);

        float z = sqrt(max(1.0f - min(r * r, 1.0f), 0.0f));
        float frost = mix(0.11f, 0.025f, power) * (0.42f + 0.58f * (1.0f - z));
        color = mix(color, float3(0.14f), frost * power);

        float topLight = pow(max(dot(n, normalize(float2(-0.32f, -0.88f))), 0.0f), 3.4f);
        float bottomBounce = pow(max(dot(n, normalize(float2(0.25f, 0.92f))), 0.0f), 3.8f);
        float specular = topLight * smoothstep(0.58f, 0.98f, r) * 0.44f * power;
        float bounce = bottomBounce * smoothstep(0.72f, 0.985f, r) * 0.16f * power;

        float rim = smoothstep(-2.4f, -0.35f, sdf) * (1.0f - smoothstep(-0.15f, 1.1f, sdf));
        float innerShade = smoothstep(0.76f, 0.96f, r) * (1.0f - rim) * 0.045f * power;

        color += float3(specular + bounce - innerShade) + float3(1.0f) * (rim * 0.36f * (0.32f + 0.68f * power));
        float outAlpha = mask * opacity;
        return float4(clamp(color, 0.0f, 1.0f) * outAlpha, outAlpha);
    }
    """

    func prewarm() {
        guard !didStartPrewarm, let device else { return }
        didStartPrewarm = true
        commandQueue = device.makeCommandQueue()
        let src = Self.metalSource
        device.makeLibrary(source: src, options: nil) { library, _ in
            guard let library,
                  let vs = library.makeFunction(name: "bubble_vs"),
                  let fs = library.makeFunction(name: "bubble_fs") else { return }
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

private final class NonFocusableBubbleMTKView: MTKView {
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct MacTaskBubbleMetalView: NSViewRepresentable {
    let backdropImage: CGImage?
    let uniforms: MacBubbleUniforms

    func makeCoordinator() -> Renderer { Renderer() }

    func makeNSView(context: Context) -> MTKView {
        let mtk = NonFocusableBubbleMTKView()
        mtk.device = MacBubbleMetalCache.shared.device
        mtk.delegate = context.coordinator
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtk.layer?.isOpaque = false
        mtk.framebufferOnly = true
        if let metalLayer = mtk.layer as? CAMetalLayer {
            metalLayer.presentsWithTransaction = true
        }
        mtk.isPaused = true
        mtk.enableSetNeedsDisplay = true
        MacBubbleMetalCache.shared.prewarm()
        return mtk
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.updateTextureIfNeeded(
            backdrop: backdropImage,
            device: nsView.device
        )
        context.coordinator.uniforms = uniforms
        nsView.setNeedsDisplay(nsView.bounds)
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate {
        private var backdropTexture: MTLTexture?
        private var lastBackdropId: ObjectIdentifier?
        var uniforms = MacBubbleUniforms(
            resolution: .init(1, 1),
            center: .zero,
            halfSize: .init(1, 1),
            paramsA: .init(20, 0, 0, 0),
            paramsB: .zero,
            accentRgba: .zero
        )

        func updateTextureIfNeeded(backdrop: CGImage?, device: MTLDevice?) {
            guard let device, let backdrop else { return }
            let id = ObjectIdentifier(backdrop)
            guard id != lastBackdropId else { return }
            lastBackdropId = id
            let loader = MTKTextureLoader(device: device)
            let opts: [MTKTextureLoader.Option: Any] = [
                .SRGB: false,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
            ]
            backdropTexture = try? loader.newTexture(cgImage: backdrop, options: opts)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipelineState = MacBubbleMetalCache.shared.pipelineState,
                  let commandQueue = MacBubbleMetalCache.shared.commandQueue,
                  let texture = backdropTexture,
                  let passDesc = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = commandQueue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }

            var u = uniforms
            enc.setRenderPipelineState(pipelineState)
            enc.setFragmentTexture(texture, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<MacBubbleUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}

// MARK: - macOS Flight Overlay

struct MacTaskBubbleFlightOverlay: View {
    @Bindable var coordinator: MacTaskFlightCoordinator

    var body: some View {
        if let payload = coordinator.activeFlight {
            TimelineView(.animation) { timeline in
                GeometryReader { geo in
                    let elapsed = max(0, timeline.date.timeIntervalSince(payload.startTime))
                    let target = payload.target
                    let m = MacTaskBubbleFrameMetrics.evaluate(
                        elapsed: elapsed,
                        payload: payload,
                        target: target,
                        windowSize: geo.size
                    )

                    ZStack {
                        // 1. Subtle ~6% soft ambient accent shadow/glow beneath the floating glass bubble
                        if m.accentEnvelope > 0.01 {
                            Ellipse()
                                .fill(payload.accentColor.opacity(0.06 * m.accentEnvelope))
                                .frame(
                                    width: max(16, m.halfSize.width * 1.55),
                                    height: max(11, m.halfSize.height * 1.05)
                                )
                                .blur(radius: 9)
                                .position(
                                    x: m.center.x,
                                    y: m.center.y + m.halfSize.height * 0.58
                                )
                                .allowsHitTesting(false)
                        }

                        // 2. True refracting Metal glass bubble passing OVER backdrop + restrained bottom (+y) app-accent tint
                        if m.lensOpacity > 0.01 {
                            MacTaskBubbleMetalView(
                                backdropImage: payload.backdropCGImage,
                                uniforms: MacBubbleUniforms(
                                    resolution: SIMD2(Float(max(geo.size.width, 1)), Float(max(geo.size.height, 1))),
                                    center: SIMD2(Float(m.center.x), Float(m.center.y)),
                                    halfSize: SIMD2(Float(m.halfSize.width), Float(m.halfSize.height)),
                                    paramsA: SIMD4(
                                        Float(m.cornerRadius),
                                        Float(m.power),
                                        Float(m.dispersion),
                                        Float(m.lensOpacity)
                                    ),
                                    paramsB: SIMD4(
                                        Float(m.wobblePhase),
                                        Float(m.wobbleAmp),
                                        0,
                                        0
                                    ),
                                    accentRgba: SIMD4(
                                        payload.accentRGB.x,
                                        payload.accentRGB.y,
                                        payload.accentRGB.z,
                                        Float(m.accentEnvelope)
                                    )
                                )
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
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
                                            payload.accentColor.opacity(0.18 * m.accentEnvelope + 0.05)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: m.halfSize.width < 12 ? 1.3 : 0.9
                                )
                                .frame(width: m.halfSize.width * 2, height: m.halfSize.height * 2)
                                .position(m.center)
                                .opacity(m.glassRimOpacity)
                                .allowsHitTesting(false)
                        }

                        // 4. Seamless checkbox handoff rim (crossfades cleanly onto the real row's checkbox)
                        if m.checkboxBorderOpacity > 0.01 {
                            RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                                .strokeBorder(payload.accentColor.opacity(0.28 * m.checkboxAccentKiss), lineWidth: 1.4)
                                .background(
                                    RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.32), lineWidth: 1.25)
                                )
                                .frame(width: m.halfSize.width * 2, height: m.halfSize.height * 2)
                                .position(m.center)
                                .opacity(m.checkboxBorderOpacity)
                                .allowsHitTesting(false)
                        }

                        // 5. Off-screen fallback: soft accent halo pulse on the Calendar sidebar item
                        if m.calendarPulseOpacity > 0.01 {
                            Circle()
                                .stroke(payload.accentColor.opacity(m.calendarPulseOpacity), lineWidth: 1.8)
                                .frame(
                                    width: 16 + 24 * m.calendarPulseProgress,
                                    height: 16 + 24 * m.calendarPulseProgress
                                )
                                .position(m.target.point)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .allowsHitTesting(false)
            }
        }
    }
}
