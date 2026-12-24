import SwiftUI

// MARK: - Rowe Pure Monochrome Isometric Vector Animation System
//
// Craft-grade 30° isometric monochrome line-art engine shared across iOS and macOS:
// - Pure black-and-white ink (adapts cleanly to Light and Dark mode, zero color fills/gradients/shaders)
// - Uniform rounded strokes with opaque surface fills on BOTH iOS and macOS so upper layers cleanly occlude lower ones
// - Exact de Casteljau midpoint side walls in drawSlab (zero vertical-wall overhang / "ears")
// - Signature solid-ink lower-left bevel/base slab giving tactile 3D weight
// - Seamless harmonic looping micro-motion driven by TimelineView (respects Reduce Motion)

public enum RoweIsometricKind: String, CaseIterable, Hashable, Sendable {
    case documents          // Stacked isometric sheets + floating dashed '+' sheet settling onto stack
    case tasksClear         // Isometric checklist slab + animated checkmark stamp & radial burst
    case sharedSpace        // Isometric envelope + popping '...' speech bubble & burst ticks
    case trashEmpty         // Isometric bin with hollow inner rim + gently lifting lid & rising sparkle diamonds
    case searchEmpty        // Isometric page + sweeping diagonal-handle isometric magnifying lens
    case foldersEmpty       // Isometric tabbed folder + peeking dashed document sheet tucked inside pocket
    case connections        // Isometric central hub + balanced 3-node satellites & pulsing signal dot
    case mcpNode            // Isometric MCP silicon die + 3 pins per side on solid base
    case apiNode            // Isometric REST </> badge tile on solid base (screen-aligned crisp glyphs)
    case vaultLock          // Isometric padlock + parallel-path U-shackle click-shut & front keyhole
    case syncOrbit          // Horizontally paired Mac & iPhone slabs + fading sync diamond arc
    case focusPatterns      // Concentric isometric radar ellipses + tall beacon & counter-orbit
    case outlineEmpty       // Isometric page + bulleted tiered outline bars in a staggered wave
    case attachmentsEmpty   // Isometric dashed drop-zone tray + hovering isometric paperclip
    case imageUnavailable   // Isometric picture frame + broken mountain/sun diagonal slash
    case documentMissing    // Portrait dashed document with dog-ear + floating '?' badge
    case welcome            // Isometric pedestal + floating Rowe ribbon mark & clear accent diamonds
    case loading            // 3 stacked isometric diamond plates lifting in a seamless wave
    case globalSearch       // Isometric layered index stack + harmonic sweeping lens & scan beam
    case spaceStats         // Isometric ascending 3-bar analytics pillars with synced burst & trendline dots
    case pinboardEmpty      // Isometric beveled pinboard slab + 2 pinned cards + synced diamond pushpin
    case craftMacImport     // Isometric MacBook -> floating doc arc -> iPhone sync for iOS Craft import onboarding
}

// MARK: - Isometric Projection & Drawing Primitives

private struct IsoProjector {
    let origin: CGPoint
    let scale: CGFloat
    static let cos30: CGFloat = 0.8660254037844386
    static let sin30: CGFloat = 0.5

    func pt(_ u: CGFloat, _ v: CGFloat, _ z: CGFloat = 0) -> CGPoint {
        CGPoint(
            x: origin.x + (u - v) * Self.cos30 * scale,
            y: origin.y + (u + v) * Self.sin30 * scale - z * scale
        )
    }

    /// Creates a crisp rounded isometric parallelogram (top plate) in the (u, v) plane at height `z`.
    func roundedPlate(u0: CGFloat, v0: CGFloat, u1: CGFloat, v1: CGFloat, z: CGFloat, r: CGFloat = 3.5) -> Path {
        let cr = min(r, abs(u1 - u0) * 0.42, abs(v1 - v0) * 0.42)
        let p00 = pt(u0, v0, z)
        let p10 = pt(u1, v0, z)
        let p11 = pt(u1, v1, z)
        let p01 = pt(u0, v1, z)

        var p = Path()
        p.move(to: pt(u0 + cr, v0, z))
        p.addLine(to: pt(u1 - cr, v0, z))
        p.addQuadCurve(to: pt(u1, v0 + cr, z), control: p10)
        p.addLine(to: pt(u1, v1 - cr, z))
        p.addQuadCurve(to: pt(u1 - cr, v1, z), control: p11)
        p.addLine(to: pt(u0 + cr, v1, z))
        p.addQuadCurve(to: pt(u0, v1 - cr, z), control: p01)
        p.addLine(to: pt(u0, v0 + cr, z))
        p.addQuadCurve(to: pt(u0 + cr, v0, z), control: p00)
        p.closeSubpath()
        return p
    }

    /// Exact de Casteljau midpoint for a quadratic Bézier curve (A, C, B) at t = 0.5.
    /// Splits the left/right rounded corner curves right at their X-extrema so vertical walls drop cleanly with zero overhang.
    private func quadSplit(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint) -> (c1: CGPoint, mid: CGPoint, c2: CGPoint) {
        let c1 = CGPoint(x: (a.x + c.x) * 0.5, y: (a.y + c.y) * 0.5)
        let c2 = CGPoint(x: (c.x + b.x) * 0.5, y: (c.y + b.y) * 0.5)
        let mid = CGPoint(x: (c1.x + c2.x) * 0.5, y: (c1.y + c2.y) * 0.5)
        return (c1, mid, c2)
    }

    /// Draws an extruded isometric slab with an opaque occluding surface fill, crisp outline,
    /// tangent side walls (no rounded-corner "ears"), and optional signature solid-ink lower-left bevel.
    func drawSlab(
        in ctx: inout GraphicsContext,
        u0: CGFloat, v0: CGFloat, u1: CGFloat, v1: CGFloat,
        zBottom: CGFloat, zTop: CGFloat,
        r: CGFloat = 3.5,
        ink: Color,
        surface: Color,
        lineWidth: CGFloat,
        solidLowerLeftBase: Bool = false
    ) {
        let cr = min(r, abs(u1 - u0) * 0.42, abs(v1 - v0) * 0.42)

        // Leftmost rounded corner (u0, v1) split at t = 0.5
        let ltA = pt(u0, v1 - cr, zTop), ltC = pt(u0, v1, zTop), ltB = pt(u0 + cr, v1, zTop)
        let lt = quadSplit(ltA, ltC, ltB)
        let lbA = pt(u0, v1 - cr, zBottom), lbC = pt(u0, v1, zBottom), lbB = pt(u0 + cr, v1, zBottom)
        let lb = quadSplit(lbA, lbC, lbB)

        // Front rounded corner (u1, v1)
        let ftA = pt(u1 - cr, v1, zTop), ftC = pt(u1, v1, zTop), ftB = pt(u1, v1 - cr, zTop)
        let fbA = pt(u1 - cr, v1, zBottom), fbC = pt(u1, v1, zBottom), fbB = pt(u1, v1 - cr, zBottom)

        // Rightmost rounded corner (u1, v0) split at t = 0.5
        let rtA = pt(u1, v0 + cr, zTop), rtC = pt(u1, v0, zTop), rtB = pt(u1 - cr, v0, zTop)
        let rt = quadSplit(rtA, rtC, rtB)
        let rbA = pt(u1, v0 + cr, zBottom), rbC = pt(u1, v0, zBottom), rbB = pt(u1 - cr, v0, zBottom)
        let rb = quadSplit(rbA, rbC, rbB)

        // Combined outer skirt from left tangent midpoint -> front -> right tangent midpoint
        var skirt = Path()
        skirt.move(to: lt.mid)
        skirt.addQuadCurve(to: ltB, control: lt.c2)
        skirt.addLine(to: ftA)
        skirt.addQuadCurve(to: ftB, control: ftC)
        skirt.addLine(to: rtA)
        skirt.addQuadCurve(to: rt.mid, control: rt.c1)
        skirt.addLine(to: rb.mid)
        skirt.addQuadCurve(to: rbA, control: rb.c1)
        skirt.addLine(to: fbB)
        skirt.addQuadCurve(to: fbA, control: fbC)
        skirt.addLine(to: lbB)
        skirt.addQuadCurve(to: lb.mid, control: lb.c2)
        skirt.closeSubpath()

        ctx.fill(skirt, with: .color(surface))
        ctx.stroke(skirt, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Signature solid-ink lower-left bevel (matches bold black base shadow)
        if solidLowerLeftBase {
            var leftFace = Path()
            leftFace.move(to: lt.mid)
            leftFace.addQuadCurve(to: ltB, control: lt.c2)
            leftFace.addLine(to: ftA)
            leftFace.addLine(to: fbA)
            leftFace.addLine(to: lbB)
            leftFace.addQuadCurve(to: lb.mid, control: lb.c2)
            leftFace.closeSubpath()
            ctx.fill(leftFace, with: .color(ink))
            ctx.stroke(leftFace, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }

        // Top face (opaque occluding fill + crisp stroke)
        let top = roundedPlate(u0: u0, v0: v0, u1: u1, v1: v1, z: zTop, r: r)
        ctx.fill(top, with: .color(surface))
        ctx.stroke(top, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    /// Draws an isometric cylinder (coin / disc / drum) with clean open top wall (no bleeding chord)
    /// and front-half lower base lip.
    func drawCylinder(
        in ctx: inout GraphicsContext,
        cu: CGFloat, cv: CGFloat,
        radius: CGFloat,
        zBottom: CGFloat, zTop: CGFloat,
        ink: Color,
        surface: Color,
        lineWidth: CGFloat,
        solidBase: Bool = false
    ) {
        let topCenter = pt(cu, cv, zTop)
        let botCenter = pt(cu, cv, zBottom)
        let rx = radius * Self.cos30 * 1.4142 * scale
        let ry = radius * Self.sin30 * 1.4142 * scale

        let topRect = CGRect(x: topCenter.x - rx, y: topCenter.y - ry, width: rx * 2, height: ry * 2)

        // Cylinder wall fill (closed internally for fill only)
        var wallFill = Path()
        wallFill.move(to: CGPoint(x: topCenter.x - rx, y: topCenter.y))
        wallFill.addLine(to: CGPoint(x: botCenter.x - rx, y: botCenter.y))
        wallFill.addCurve(
            to: CGPoint(x: botCenter.x + rx, y: botCenter.y),
            control1: CGPoint(x: botCenter.x - rx, y: botCenter.y + ry * 1.33),
            control2: CGPoint(x: botCenter.x + rx, y: botCenter.y + ry * 1.33)
        )
        wallFill.addLine(to: CGPoint(x: topCenter.x + rx, y: topCenter.y))
        wallFill.closeSubpath()
        ctx.fill(wallFill, with: .color(solidBase ? ink : surface))

        // Open outer contour (sides + bottom arc ONLY — never strokes the hidden top horizontal chord)
        var wallStroke = Path()
        wallStroke.move(to: CGPoint(x: topCenter.x - rx, y: topCenter.y))
        wallStroke.addLine(to: CGPoint(x: botCenter.x - rx, y: botCenter.y))
        wallStroke.addCurve(
            to: CGPoint(x: botCenter.x + rx, y: botCenter.y),
            control1: CGPoint(x: botCenter.x - rx, y: botCenter.y + ry * 1.33),
            control2: CGPoint(x: botCenter.x + rx, y: botCenter.y + ry * 1.33)
        )
        wallStroke.addLine(to: CGPoint(x: topCenter.x + rx, y: topCenter.y))
        ctx.stroke(wallStroke, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Top ellipse (opaque occluding fill + crisp stroke)
        let topEllipse = Path(ellipseIn: topRect)
        ctx.fill(topEllipse, with: .color(surface))
        ctx.stroke(topEllipse, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Front-lower accent lip only (no muddled back ellipse arc)
        if solidBase {
            let offsetY = lineWidth * 0.50
            let offsetX = -lineWidth * 0.25
            var lip = Path()
            lip.move(to: CGPoint(x: botCenter.x - rx + offsetX, y: botCenter.y + offsetY))
            lip.addCurve(
                to: CGPoint(x: botCenter.x + rx + offsetX, y: botCenter.y + offsetY),
                control1: CGPoint(x: botCenter.x - rx + offsetX, y: botCenter.y + ry * 1.33 + offsetY),
                control2: CGPoint(x: botCenter.x + rx + offsetX, y: botCenter.y + ry * 1.33 + offsetY)
            )
            ctx.stroke(lip, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth * 0.85, lineCap: .round))
        }
    }

    /// Small hollow 4-point diamond accent.
    func drawHollowDiamond(
        in ctx: inout GraphicsContext,
        at point: CGPoint,
        radius: CGFloat,
        ink: Color,
        surface: Color,
        lineWidth: CGFloat,
        opacity: Double = 1.0
    ) {
        guard opacity > 0.01, radius > 0.5 else { return }
        var d = Path()
        d.move(to: CGPoint(x: point.x, y: point.y - radius))
        d.addLine(to: CGPoint(x: point.x + radius, y: point.y))
        d.addLine(to: CGPoint(x: point.x, y: point.y + radius))
        d.addLine(to: CGPoint(x: point.x - radius, y: point.y))
        d.closeSubpath()
        ctx.fill(d, with: .color(surface.opacity(opacity)))
        ctx.stroke(d, with: .color(ink.opacity(opacity)), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    /// Small angled isometric rounded capsule pill accent.
    func drawIsoPill(
        in ctx: inout GraphicsContext,
        u: CGFloat, v: CGFloat, z: CGFloat,
        length: CGFloat,
        alongV: Bool = false,
        thickness: CGFloat = 3.2,
        ink: Color,
        surface: Color,
        lineWidth: CGFloat,
        opacity: Double = 1.0
    ) {
        guard opacity > 0.01 else { return }
        let a = pt(u, v, z)
        let b = alongV ? pt(u, v + length, z) : pt(u + length, v, z)
        var line = Path()
        line.move(to: a)
        line.addLine(to: b)
        ctx.stroke(line, with: .color(ink.opacity(opacity)), style: StrokeStyle(lineWidth: thickness * scale + lineWidth * 1.4, lineCap: .round))
        ctx.stroke(line, with: .color(surface.opacity(opacity)), style: StrokeStyle(lineWidth: max(1.0, thickness * scale - lineWidth * 0.6), lineCap: .round))
    }

    /// Crisp radial motion burst ticks.
    func drawBurstTicks(
        in ctx: inout GraphicsContext,
        origin: CGPoint,
        anglesDeg: [Double],
        innerR: CGFloat,
        outerR: CGFloat,
        progress: CGFloat,
        ink: Color,
        lineWidth: CGFloat
    ) {
        guard progress > 0.02, progress < 0.98 else { return }
        let alpha = sin(Double(progress) * .pi)
        guard alpha > 0.02 else { return }
        let travel = innerR + (outerR - innerR) * progress
        let tail = max(innerR, travel - (outerR - innerR) * 0.45)
        var p = Path()
        for deg in anglesDeg {
            let rad = deg * .pi / 180.0
            let dx = CGFloat(cos(rad))
            let dy = CGFloat(sin(rad))
            p.move(to: CGPoint(x: origin.x + dx * tail, y: origin.y + dy * tail))
            p.addLine(to: CGPoint(x: origin.x + dx * travel, y: origin.y + dy * travel))
        }
        ctx.stroke(p, with: .color(ink.opacity(alpha)), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
    }
}

// MARK: - Smooth Easing Helpers

private func posMod(_ x: Double, _ m: Double) -> Double {
    let r = x.truncatingRemainder(dividingBy: m)
    return r < 0 ? r + m : r
}

private func smoothCycle(_ t: Double, period: Double) -> Double {
    let phase = posMod(t, period) / period
    return 0.5 - 0.5 * cos(phase * 2.0 * .pi)
}

private func easeInOutCubic(_ x: Double) -> Double {
    let c = max(0.0, min(1.0, x))
    return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
}

/// Looping envelope: 0 -> 1 (rise), hold at 1, 1 -> 0 (fall), hold at 0.
private func holdEnvelope(_ phase: Double, riseEnd: Double, holdEnd: Double, fallEnd: Double) -> Double {
    let p = posMod(phase, 1.0)
    if p < riseEnd {
        return easeInOutCubic(p / max(0.001, riseEnd))
    } else if p < holdEnd {
        return 1.0
    } else if p < fallEnd {
        return 1.0 - easeInOutCubic((p - holdEnd) / max(0.001, fallEnd - holdEnd))
    } else {
        return 0.0
    }
}

// MARK: - Primary Animated Isometric Artwork View

public struct RoweIsometricArtwork: View {
    public let kind: RoweIsometricKind
    public var size: CGFloat
    public var isPaused: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.roweReduceAnimations) private var appReduceAnimations
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roweArtworkSuspended) private var artworkSuspended
    @State private var appeared = false

    public init(
        kind: RoweIsometricKind,
        size: CGFloat = 112,
        isPaused: Bool = false
    ) {
        self.kind = kind
        self.size = size
        self.isPaused = isPaused
    }

    private var inkColor: Color {
        colorScheme == .dark ? Color(white: 0.95) : Color(white: 0.08)
    }

    /// Always opaque adaptive surface fill on BOTH iOS and macOS so lower slabs,
    /// pins, wall chords, and ruled lines are cleanly occluded.
    private var surfaceFill: Color {
        colorScheme == .dark ? Color(red: 0.11, green: 0.112, blue: 0.122) : Color.white
    }

    private var shouldPause: Bool {
        isPaused || systemReduceMotion || appReduceAnimations
    }

    public var body: some View {
        Group {
            if shouldPause || artworkSuspended || !appeared || scenePhase != .active {
                isometricCanvas(elapsed: 0.85)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    isometricCanvas(elapsed: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(width: size, height: size)
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
        .accessibilityHidden(true)
    }

    private func isometricCanvas(elapsed: Double) -> some View {
        Canvas { ctx, sz in
                let dim = min(sz.width, sz.height)
                let scale = dim / 100.0
                let lineW = max(1.1, min(2.15, dim * 0.0175))
                let thinW = max(0.9, lineW * 0.78)
                let iso = IsoProjector(
                    origin: CGPoint(x: sz.width * 0.5, y: sz.height * 0.52),
                    scale: scale
                )
                let ink = inkColor
                let surface = surfaceFill

                switch kind {
                case .documents:
                    drawDocumentsScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .tasksClear:
                    drawTasksClearScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .sharedSpace:
                    drawSharedInboxScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .trashEmpty:
                    drawTrashEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .searchEmpty:
                    drawSearchEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .foldersEmpty:
                    drawFoldersEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .connections:
                    drawConnectionsScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .mcpNode:
                    drawMCPNodeScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .apiNode:
                    drawAPINodeScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .vaultLock:
                    drawVaultLockScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .syncOrbit:
                    drawSyncOrbitScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .focusPatterns:
                    drawFocusPatternsScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .outlineEmpty:
                    drawOutlineEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .attachmentsEmpty:
                    drawAttachmentsEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .imageUnavailable:
                    drawImageUnavailableScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .documentMissing:
                    drawDocumentMissingScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .welcome:
                    drawWelcomeStageScene(in: &ctx, iso: iso, size: sz, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .loading:
                    drawLoadingScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW)
                case .globalSearch:
                    drawGlobalSearchScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .spaceStats:
                    drawSpaceStatsScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .pinboardEmpty:
                    drawPinboardEmptyScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                case .craftMacImport:
                    drawCraftMacImportScene(in: &ctx, iso: iso, t: elapsed, ink: ink, surface: surface, lw: lineW, thinW: thinW)
                }
            }
    }

    // MARK: - 1. Documents (Stacked isometric sheets + smoothly descending dashed '+' layer)

    private func drawDocumentsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = posMod(t, 3.4) / 3.4
        let settle = holdEnvelope(phase, riseEnd: 0.34, holdEnd: 0.56, fallEnd: 0.88)
        let spread = CGFloat(1.0 - settle)

        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -14, zTop: -8.5, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -7.5 + spread * 3.0, zTop: -3.0 + spread * 3.0, r: 4.5, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -2.0 + spread * 7.0, zTop: 2.5 + spread * 7.0, r: 4.5, ink: ink, surface: surface, lineWidth: lw)

        let topZ = 2.5 + spread * 7.0
        var ruled = Path()
        ruled.move(to: iso.pt(-12, -8, topZ)); ruled.addLine(to: iso.pt(6, -8, topZ))
        ruled.move(to: iso.pt(-12, 0, topZ)); ruled.addLine(to: iso.pt(11, 0, topZ))
        ruled.move(to: iso.pt(-12, 8, topZ)); ruled.addLine(to: iso.pt(2, 8, topZ))
        ctx.stroke(ruled, with: .color(ink.opacity(0.28 + 0.22 * settle)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Floating dashed sheet capped at +14.5 (prevents vertical snap and excessive height swing)
        let dashZ = topZ + spread * 14.5
        if spread > 0.01 {
            let dashPlate = iso.roundedPlate(u0: -22, v0: -18, u1: 22, v1: 18, z: dashZ, r: 4.5)
            ctx.fill(dashPlate, with: .color(surface.opacity(Double(spread) * 0.72)))
            ctx.stroke(
                dashPlate,
                with: .color(ink.opacity(0.30 + 0.60 * Double(spread))),
                style: StrokeStyle(lineWidth: thinW * 1.05, lineCap: .round, lineJoin: .round, dash: [3.2 * iso.scale, 3.0 * iso.scale])
            )
        }

        // Continuous Z interpolation — zero jump at spread == 0.08
        var plus = Path()
        plus.move(to: iso.pt(-6, 0, dashZ)); plus.addLine(to: iso.pt(6, 0, dashZ))
        plus.move(to: iso.pt(0, -6, dashZ)); plus.addLine(to: iso.pt(0, 6, dashZ))
        ctx.stroke(plus, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round))

        // Centered accent pills & diamond safely inside margins
        iso.drawIsoPill(in: &ctx, u: 14, v: 24, z: -12 + spread * 1.5, length: 8, alongV: false, thickness: 2.6, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: -24, v: 18, z: -8 - spread * 1.2, length: 6, alongV: true, thickness: 2.4, ink: ink, surface: surface, lineWidth: thinW, opacity: 0.78)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(24, -15, 11 + spread * 3.5), radius: 2.7 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 2. Tasks Clear (Isometric checklist slab + front-right check seal & burst ticks)

    private func drawTasksClearScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = posMod(t, 3.2) / 3.2
        let lift = CGFloat(holdEnvelope(phase, riseEnd: 0.30, holdEnd: 0.58, fallEnd: 0.86))
        let burst = phase > 0.25 && phase < 0.62 ? CGFloat((phase - 0.25) / 0.37) : 0

        iso.drawSlab(in: &ctx, u0: -20, v0: -22, u1: 20, v1: 22, zBottom: -8, zTop: -1, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        for i in 0..<3 {
            let vPos: CGFloat = -11 + CGFloat(i) * 10.5
            let box = iso.roundedPlate(u0: -13, v0: vPos - 2.6, u1: -7.5, v1: vPos + 2.6, z: -1, r: 1.2)
            ctx.stroke(box, with: .color(ink), style: StrokeStyle(lineWidth: thinW, lineJoin: .round))
            var line = Path()
            line.move(to: iso.pt(-3, vPos, -1))
            line.addLine(to: iso.pt(i == 1 ? 8 : 11, vPos, -1))
            ctx.stroke(line, with: .color(ink.opacity(0.62)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))
        }

        // Seal nudged slightly forward-right so checklist rows stay legible
        let badgeZ: CGFloat = 6 + lift * 8
        iso.drawCylinder(in: &ctx, cu: 6, cv: 5, radius: 10.5, zBottom: badgeZ - 4.0, zTop: badgeZ, ink: ink, surface: surface, lineWidth: lw, solidBase: true)

        var check = Path()
        check.move(to: iso.pt(1.0, 5.5, badgeZ))
        check.addLine(to: iso.pt(5.0, 9.0, badgeZ))
        check.addLine(to: iso.pt(11.0, 0.5, badgeZ))
        ctx.stroke(check, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))

        let badgeCenter = iso.pt(6, 5, badgeZ)
        iso.drawBurstTicks(in: &ctx, origin: badgeCenter, anglesDeg: [-135, -90, -45], innerR: 13 * iso.scale, outerR: 21 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-23, -14, 11 + lift * 3.5), radius: 2.6 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 24, z: -6, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 3. Shared Space / Inbox (Envelope + smoothly fading speech bubble with tail)

    private func drawSharedInboxScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = posMod(t, 3.4) / 3.4
        let pop = CGFloat(holdEnvelope(phase, riseEnd: 0.26, holdEnd: 0.56, fallEnd: 0.82))
        let burst = phase > 0.22 && phase < 0.58 ? CGFloat((phase - 0.22) / 0.36) : 0

        iso.drawSlab(in: &ctx, u0: -23, v0: -16, u1: 23, v1: 16, zBottom: -8, zTop: -1.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        var flap = Path()
        flap.move(to: iso.pt(-21, -14, -1.5))
        flap.addLine(to: iso.pt(0, 3, -1.5))
        flap.addLine(to: iso.pt(21, -14, -1.5))
        ctx.stroke(flap, with: .color(ink), style: StrokeStyle(lineWidth: lw * 0.95, lineCap: .round, lineJoin: .round))

        var lowerFold = Path()
        lowerFold.move(to: iso.pt(-20, 14, -1.5))
        lowerFold.addLine(to: iso.pt(-6, -1.5, -1.5))
        lowerFold.move(to: iso.pt(20, 14, -1.5))
        lowerFold.addLine(to: iso.pt(6, -1.5, -1.5))
        ctx.stroke(lowerFold, with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Speech bubble with smooth alpha fade (no hard snap at pop == 0.04) and tail pointing to envelope
        let bubbleCenter = iso.pt(-2, -6, 17 + pop * 8)
        let alpha = min(1.0, Double(pop) / 0.28)
        if alpha > 0.01 {
            let s = 0.58 + 0.42 * pop
            let bw = 28 * iso.scale * s
            let bh = 15 * iso.scale * s
            let rect = CGRect(x: bubbleCenter.x - bw * 0.5, y: bubbleCenter.y - bh * 0.5, width: bw, height: bh)
            let bubblePath = Path(roundedRect: rect, cornerRadius: bh * 0.48)

            // Tail triangle connecting bubble to envelope apex
            var tail = Path()
            tail.move(to: CGPoint(x: bubbleCenter.x - 3 * iso.scale * s, y: rect.maxY - 1.5 * iso.scale))
            tail.addLine(to: CGPoint(x: bubbleCenter.x, y: rect.maxY + 4.5 * iso.scale * s))
            tail.addLine(to: CGPoint(x: bubbleCenter.x + 3.5 * iso.scale * s, y: rect.maxY - 1.5 * iso.scale))
            tail.closeSubpath()

            ctx.fill(tail, with: .color(surface.opacity(alpha)))
            ctx.stroke(tail, with: .color(ink.opacity(alpha)), style: StrokeStyle(lineWidth: lw * 0.9, lineJoin: .round))
            ctx.fill(bubblePath, with: .color(surface.opacity(alpha)))
            ctx.stroke(bubblePath, with: .color(ink.opacity(alpha)), style: StrokeStyle(lineWidth: lw * 0.95))

            let dotR = 1.35 * iso.scale * s
            for i in -1...1 {
                let dotBounce = sin(t * 5.2 - Double(i) * 0.7) * 1.1 * iso.scale * s
                let dotPt = CGPoint(x: bubbleCenter.x + CGFloat(i) * 5.5 * iso.scale * s, y: bubbleCenter.y + dotBounce)
                ctx.fill(Path(ellipseIn: CGRect(x: dotPt.x - dotR, y: dotPt.y - dotR, width: dotR * 2, height: dotR * 2)), with: .color(ink.opacity(alpha)))
            }
        }

        // Radial burst centered on bubble so ticks never pierce inside it
        iso.drawBurstTicks(in: &ctx, origin: bubbleCenter, anglesDeg: [-160, -135, -45, -20], innerR: 16 * iso.scale, outerR: 24 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -12, 9 + pop * 3), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(25, -10, 7 + pop * 3.5), radius: 2.2 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 4. Trash Empty (Bin with recessed hollow cavity + lifting lid & fading sparkle diamonds)

    private func drawTrashEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = posMod(t, 3.4) / 3.4
        let openAmt = CGFloat(holdEnvelope(phase, riseEnd: 0.30, holdEnd: 0.56, fallEnd: 0.84))

        // Shifted +4 in Z so composition sits dead-center vertically
        iso.drawSlab(in: &ctx, u0: -17, v0: -17, u1: 17, v1: 17, zBottom: -14, zTop: -10.5, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -15, v0: -15, u1: 15, v1: 15, zBottom: -10.5, zTop: 11, r: 3.0, ink: ink, surface: surface, lineWidth: lw)

        // Recessed inner cavity rim so lifting lid reveals a genuine empty bin interior
        let cavity = iso.roundedPlate(u0: -11.5, v0: -11.5, u1: 11.5, v1: 11.5, z: 11, r: 2.0)
        ctx.fill(cavity, with: .color(ink.opacity(0.14)))
        ctx.stroke(cavity, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thinW, lineJoin: .round))

        var ribs = Path()
        for offset: CGFloat in [-6, 0, 6] {
            ribs.move(to: iso.pt(offset, 15, 7))
            ribs.addLine(to: iso.pt(offset, 15, -7))
            ribs.move(to: iso.pt(15, offset, 7))
            ribs.addLine(to: iso.pt(15, offset, -7))
        }
        ctx.stroke(ribs, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Smoothly faded & scaled rising sparkle diamonds (no hard gate pop-in)
        let dAlpha = min(1.0, Double(openAmt) / 0.25)
        if dAlpha > 0.01 {
            iso.drawHollowDiamond(in: &ctx, at: iso.pt(-3, -3, 13 + openAmt * 12), radius: (1.5 + 1.3 * openAmt) * iso.scale, ink: ink, surface: surface, lineWidth: thinW, opacity: dAlpha)
            iso.drawHollowDiamond(in: &ctx, at: iso.pt(7, -6, 11 + openAmt * 8.5), radius: (1.2 + 0.9 * openAmt) * iso.scale, ink: ink, surface: surface, lineWidth: thinW, opacity: dAlpha * 0.85)
        }

        let lidZ: CGFloat = 12 + openAmt * 10
        iso.drawSlab(in: &ctx, u0: -17.5, v0: -17.5, u1: 17.5, v1: 17.5, zBottom: lidZ, zTop: lidZ + 3.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -6, v0: -3, u1: 6, v1: 3, zBottom: lidZ + 3.5, zTop: lidZ + 6.5, r: 1.5, ink: ink, surface: surface, lineWidth: thinW)

        iso.drawIsoPill(in: &ctx, u: 16, v: 22, z: -11, length: 7, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 5. Search Empty (Isometric page + sweeping magnifying lens with diagonal seated handle)

    private func drawSearchEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let angle = t * 1.75
        let lensU = CGFloat(cos(angle)) * 8.0
        let lensV = CGFloat(sin(angle * 2.0)) * 5.0
        let lensZ: CGFloat = 11.0 + CGFloat(sin(angle)) * 2.0

        iso.drawSlab(in: &ctx, u0: -22, v0: -17, u1: 22, v1: 17, zBottom: -10, zTop: -4, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        var lines = Path()
        lines.move(to: iso.pt(-13, -7, -4)); lines.addLine(to: iso.pt(12, -7, -4))
        lines.move(to: iso.pt(-13, 0, -4)); lines.addLine(to: iso.pt(14, 0, -4))
        lines.move(to: iso.pt(-13, 7, -4)); lines.addLine(to: iso.pt(6, 7, -4))
        ctx.stroke(lines, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Handle angled diagonally down-right (+u dominant) and drawn BEFORE lens so rim cleanly overlaps seam
        var handle = Path()
        handle.move(to: iso.pt(lensU + 9.0, lensV + 1.0, lensZ - 1.5))
        handle.addLine(to: iso.pt(lensU + 21.0, lensV + 2.5, lensZ - 4.5))
        ctx.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.3, lineCap: .round))
        ctx.stroke(handle, with: .color(surface), style: StrokeStyle(lineWidth: max(0.85, lw * 0.75), lineCap: .round))

        iso.drawCylinder(in: &ctx, cu: lensU, cv: lensV, radius: 11.5, zBottom: lensZ - 3.2, zTop: lensZ, ink: ink, surface: surface, lineWidth: lw, solidBase: false)

        // Elliptical glint matching isometric lens proportions
        let center = iso.pt(lensU, lensV, lensZ)
        let grx = 11.5 * IsoProjector.cos30 * 1.4142 * iso.scale * 0.62
        let gry = 11.5 * IsoProjector.sin30 * 1.4142 * iso.scale * 0.62
        var glint = Path()
        for step in 0...12 {
            let a = (195.0 + Double(step) * (55.0 / 12.0)) * .pi / 180.0
            let p = CGPoint(x: center.x + CGFloat(cos(a)) * grx, y: center.y + CGFloat(sin(a)) * gry)
            if step == 0 { glint.move(to: p) } else { glint.addLine(to: p) }
        }
        ctx.stroke(glint, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -14, 11), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 6. Folders Empty (Flush-tab folder + dashed sheet tucked inside pocket)

    private func drawFoldersEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let lift = CGFloat(smoothCycle(t, period: 3.0))

        // Shifted +5 in Z; flush tab avoids overlapping seam
        iso.drawSlab(in: &ctx, u0: -22, v0: -24, u1: -4, v1: -18, zBottom: -5, zTop: -1, r: 2.5, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 16, zBottom: -7, zTop: -1, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Peeking dashed sheet drawn BETWEEN back folder and front flap so it tucks inside the pocket
        let sheetZ: CGFloat = -0.5 + lift * 12.5
        let sheet = iso.roundedPlate(u0: -16, v0: -13, u1: 16, v1: 11, z: sheetZ, r: 3.5)
        ctx.fill(sheet, with: .color(surface.opacity(0.92)))
        ctx.stroke(sheet, with: .color(ink.opacity(0.78)), style: StrokeStyle(lineWidth: thinW, dash: [3.2 * iso.scale, 2.8 * iso.scale]))

        iso.drawSlab(in: &ctx, u0: -22, v0: -10, u1: 22, v1: 16, zBottom: -0.5, zTop: 3.5, r: 4, ink: ink, surface: surface, lineWidth: lw)

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(21, -16, 15 + lift * 3), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 14, v: 24, z: -5, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 7. Connections Hub (Balanced 3-node satellites + bridges attached to bobbing hub)

    private func drawConnectionsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let pulse = CGFloat(posMod(t, 2.6) / 2.6)
        let bob = CGFloat(smoothCycle(t, period: 3.4))
        let topZ = 3 + bob * 3.0

        let hubTop = iso.pt(0, 0, topZ)
        let satA = iso.pt(-28, 4, -2)
        let satB = iso.pt(28, -4, -2)
        let satC = iso.pt(0, -28, -2)

        var bridges = Path()
        bridges.move(to: satA); bridges.addLine(to: hubTop)
        bridges.move(to: satB); bridges.addLine(to: hubTop)
        bridges.move(to: satC); bridges.addLine(to: hubTop)
        ctx.stroke(bridges, with: .color(ink.opacity(0.40)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [3.2 * iso.scale, 3.0 * iso.scale]))

        iso.drawHollowDiamond(in: &ctx, at: satA, radius: 5.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)
        iso.drawHollowDiamond(in: &ctx, at: satB, radius: 5.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)
        iso.drawHollowDiamond(in: &ctx, at: satC, radius: 5.0 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)

        let basePlate = iso.roundedPlate(u0: -15, v0: -15, u1: 15, v1: 15, z: -7, r: 3.5)
        ctx.stroke(basePlate, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: thinW, lineJoin: .round))

        iso.drawSlab(in: &ctx, u0: -15, v0: -15, u1: 15, v1: 15, zBottom: topZ - 5.0, zTop: topZ, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawHollowDiamond(in: &ctx, at: hubTop, radius: 4.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)

        // Smoothly faded traveling signal pulse dot
        let sx = satA.x + (hubTop.x - satA.x) * pulse
        let sy = satA.y + (hubTop.y - satA.y) * pulse
        let dotAlpha = sin(Double(pulse) * .pi)
        let r = 2.4 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2)), with: .color(ink.opacity(dotAlpha)))
    }

    // MARK: - 8a. MCP Node (Rigid-bobbing silicon die with 3 pins per side & pin-1 dot)

    private func drawMCPNodeScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let centeredIso = IsoProjector(origin: CGPoint(x: iso.origin.x, y: iso.origin.y - 1.5 * iso.scale), scale: iso.scale * 1.24)
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        let zB = -5.5 + bob * 2.2
        let zT = 2.0 + bob * 2.2

        var pins = Path()
        for off: CGFloat in [-10, 0, 10] {
            pins.move(to: centeredIso.pt(off, -25, zB + 2)); pins.addLine(to: centeredIso.pt(off, -18, zB + 2))
            pins.move(to: centeredIso.pt(off, 18, zB + 2)); pins.addLine(to: centeredIso.pt(off, 25, zB + 2))
            pins.move(to: centeredIso.pt(-25, off, zB + 2)); pins.addLine(to: centeredIso.pt(-18, off, zB + 2))
            pins.move(to: centeredIso.pt(18, off, zB + 2)); pins.addLine(to: centeredIso.pt(25, off, zB + 2))
        }
        ctx.stroke(pins, with: .color(ink.opacity(0.68)), style: StrokeStyle(lineWidth: thinW * 1.15, lineCap: .round))

        centeredIso.drawSlab(in: &ctx, u0: -18, v0: -18, u1: 18, v1: 18, zBottom: zB, zTop: zT, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        let inner = centeredIso.roundedPlate(u0: -7.5, v0: -7.5, u1: 7.5, v1: 7.5, z: zT, r: 1.8)
        ctx.fill(inner, with: .color(ink))

        let p1 = centeredIso.pt(-12.5, -12.5, zT)
        let dr = 1.45 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: p1.x - dr, y: p1.y - dr, width: dr * 2, height: dr * 2)), with: .color(ink.opacity(0.75)))
    }

    // MARK: - 8b. API Node (Screen-space crisp '</>' centered on bobbing slab)

    private func drawAPINodeScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let centeredIso = IsoProjector(origin: CGPoint(x: iso.origin.x, y: iso.origin.y - 1.5 * iso.scale), scale: iso.scale * 1.24)
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        let zB = -5.5 + bob * 2.2
        let zT = 2.0 + bob * 2.2

        centeredIso.drawSlab(in: &ctx, u0: -18, v0: -18, u1: 18, v1: 18, zBottom: zB, zTop: zT, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Screen-space aligned '</>' so it reads unmistakably crisp at 42–54pt (no isometric chevron distortion)
        let c = centeredIso.pt(0, 0, zT)
        let s = iso.scale * 1.05
        let pulse = posMod(t, 2.4) / 2.4
        let gStyle = StrokeStyle(lineWidth: lw * 1.2, lineCap: .round, lineJoin: .round)

        var leftChev = Path()
        leftChev.move(to: CGPoint(x: c.x - 6.5 * s, y: c.y - 5.2 * s))
        leftChev.addLine(to: CGPoint(x: c.x - 11.8 * s, y: c.y))
        leftChev.addLine(to: CGPoint(x: c.x - 6.5 * s, y: c.y + 5.2 * s))
        ctx.stroke(leftChev, with: .color(ink.opacity(0.68 + 0.32 * sin(pulse * 2 * .pi))), style: gStyle)

        var slash = Path()
        slash.move(to: CGPoint(x: c.x - 2.2 * s, y: c.y + 6.0 * s))
        slash.addLine(to: CGPoint(x: c.x + 2.2 * s, y: c.y - 6.0 * s))
        ctx.stroke(slash, with: .color(ink), style: gStyle)

        var rightChev = Path()
        rightChev.move(to: CGPoint(x: c.x + 6.5 * s, y: c.y - 5.2 * s))
        rightChev.addLine(to: CGPoint(x: c.x + 11.8 * s, y: c.y))
        rightChev.addLine(to: CGPoint(x: c.x + 6.5 * s, y: c.y + 5.2 * s))
        ctx.stroke(rightChev, with: .color(ink.opacity(0.68 + 0.32 * sin((pulse - 0.25) * 2 * .pi))), style: gStyle)
    }

    // MARK: - 9. Vault Lock (Parallel-path U-shackle, front-face keyhole & apex burst ticks)

    private func drawVaultLockScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = posMod(t, 3.4) / 3.4
        let lift = CGFloat(holdEnvelope(phase, riseEnd: 0.25, holdEnd: 0.45, fallEnd: 0.65))
        let lockBurst = phase > 0.64 && phase < 0.88 ? CGFloat((phase - 0.64) / 0.24) : 0

        iso.drawSlab(in: &ctx, u0: -17, v0: -14, u1: 17, v1: 14, zBottom: -12, zTop: 4, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Latch socket visible when unlocked
        if lift > 0.08 {
            let sock = iso.pt(7, -3, 4)
            let sr = 2.0 * iso.scale
            ctx.fill(Path(ellipseIn: CGRect(x: sock.x - sr, y: sock.y - sr * 0.6, width: sr * 2, height: sr * 1.2)), with: .color(ink.opacity(Double(lift) * 0.6)))
        }

        // Parallel U-shackle paths (no double-stroke surface bleed)
        let shackleLift = lift * 5.5
        let baseL = iso.pt(-7, -3, 4)
        let topL = iso.pt(-7, -3, 14 + shackleLift)
        let topR = iso.pt(7, -3, 14 + shackleLift)
        let apex = iso.pt(0, -3, 22 + shackleLift)
        let baseR = iso.pt(7, -3, 4 + shackleLift * 0.72)

        var shackle = Path()
        shackle.move(to: baseL)
        shackle.addLine(to: topL)
        shackle.addQuadCurve(to: topR, control: apex)
        shackle.addLine(to: baseR)
        ctx.stroke(shackle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.15, lineCap: .round, lineJoin: .round))
        ctx.stroke(shackle, with: .color(surface), style: StrokeStyle(lineWidth: max(0.9, lw * 0.72), lineCap: .round, lineJoin: .round))

        // Keyhole cleanly centered on the front lower-right vertical face (u = 17, v = 0)
        let khCenter = iso.pt(17, 0, -2.5)
        let kr = 2.4 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: khCenter.x - kr, y: khCenter.y - kr, width: kr * 2, height: kr * 2)), with: .color(ink))
        var stem = Path()
        stem.move(to: khCenter)
        stem.addLine(to: iso.pt(17, 0, -7.0))
        ctx.stroke(stem, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.1, lineCap: .round))

        // Burst centered cleanly above the shackle apex
        iso.drawBurstTicks(in: &ctx, origin: iso.pt(0, -3, 21), anglesDeg: [-140, -90, -40], innerR: 7 * iso.scale, outerR: 13.5 * iso.scale, progress: lockBurst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(23, -10, 10), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 10. Sync Orbit (Horizontally separated Mac + iPhone + fading transfer diamond)

    private func drawSyncOrbitScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        let travel = CGFloat(posMod(t, 2.2) / 2.2)

        // Spread horizontally along (u - v) axis so ΔX >= 34 units
        // Mac slab (left)
        let macZ = -2.0 + bob * 1.4
        iso.drawSlab(in: &ctx, u0: -25, v0: 4, u1: -5, v1: 20, zBottom: macZ - 4.0, zTop: macZ, r: 3.0, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        var macLine = Path()
        macLine.move(to: iso.pt(-21, 12, macZ)); macLine.addLine(to: iso.pt(-9, 12, macZ))
        ctx.stroke(macLine, with: .color(ink.opacity(0.42)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // iPhone slab (right, slim portrait)
        let phoneZ = -2.0 + (1.0 - bob) * 1.4
        iso.drawSlab(in: &ctx, u0: 10, v0: -20, u1: 22, v1: -2, zBottom: phoneZ - 4.0, zTop: phoneZ, r: 3.0, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        var notch = Path()
        notch.move(to: iso.pt(14, -17, phoneZ)); notch.addLine(to: iso.pt(18, -17, phoneZ))
        ctx.stroke(notch, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Wide overhead sync bridge arc
        let pA = iso.pt(-15, 10, macZ + 2.0)
        let pB = iso.pt(16, -11, phoneZ + 2.0)
        let ctrl = CGPoint(x: (pA.x + pB.x) * 0.5, y: min(pA.y, pB.y) - 22 * iso.scale)

        var arc = Path()
        arc.move(to: pA)
        arc.addQuadCurve(to: pB, control: ctrl)
        ctx.stroke(arc, with: .color(ink.opacity(0.58)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [3.2 * iso.scale, 2.8 * iso.scale]))

        // Traveling hollow diamond smoothly fades in/out at endpoints (no teleport pop)
        let u = 1.0 - travel
        let px = u * u * pA.x + 2 * u * travel * ctrl.x + travel * travel * pB.x
        let py = u * u * pA.y + 2 * u * travel * ctrl.y + travel * travel * pB.y
        let dAlpha = sin(Double(travel) * .pi)
        iso.drawHollowDiamond(in: &ctx, at: CGPoint(x: px, y: py), radius: 3.1 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9, opacity: dAlpha)
    }

    // MARK: - 11. Focus Patterns (Centered concentric radar + tall beacon & counter-orbit)

    private func drawFocusPatternsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let orbit = t * 1.35
        let ripple = CGFloat(posMod(t, 2.8) / 2.8)
        let center = iso.pt(0, 0, 1)

        for (idx, r) in [28.0, 20.0, 12.0].enumerated() {
            let rx = CGFloat(r) * IsoProjector.cos30 * 1.32 * iso.scale
            let ry = CGFloat(r) * IsoProjector.sin30 * 1.32 * iso.scale
            let rect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
            let style = idx == 0
                ? StrokeStyle(lineWidth: thinW, dash: [3.2 * iso.scale, 3.0 * iso.scale])
                : StrokeStyle(lineWidth: lw * 0.9)
            ctx.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(idx == 0 ? 0.45 : 0.80)), style: style)
        }

        let ripR = 12.0 + ripple * 19.0
        let ripRx = ripR * IsoProjector.cos30 * 1.32 * iso.scale
        let ripRy = ripR * IsoProjector.sin30 * 1.32 * iso.scale
        let ripAlpha = pow(max(0.0, 1.0 - Double(ripple)), 1.5) * 0.50
        ctx.stroke(
            Path(ellipseIn: CGRect(x: center.x - ripRx, y: center.y - ripRy, width: ripRx * 2, height: ripRy * 2)),
            with: .color(ink.opacity(ripAlpha)),
            style: StrokeStyle(lineWidth: thinW)
        )

        // Taller central beacon cylinder for stronger silhouette height
        iso.drawCylinder(in: &ctx, cu: 0, cv: 0, radius: 8.2, zBottom: -4, zTop: 6.5, ink: ink, surface: surface, lineWidth: lw, solidBase: true)

        // Primary orbiting diamond
        let bx = center.x + CGFloat(cos(orbit)) * 20 * IsoProjector.cos30 * 1.32 * iso.scale
        let by = center.y + CGFloat(sin(orbit)) * 20 * IsoProjector.sin30 * 1.32 * iso.scale
        iso.drawHollowDiamond(in: &ctx, at: CGPoint(x: bx, y: by), radius: 3.0 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9)

        // Secondary subtle counter-orbiting dot on outer ring
        let bx2 = center.x + CGFloat(cos(-orbit * 0.65)) * 28 * IsoProjector.cos30 * 1.32 * iso.scale
        let by2 = center.y + CGFloat(sin(-orbit * 0.65)) * 28 * IsoProjector.sin30 * 1.32 * iso.scale
        let dr = 1.9 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: bx2 - dr, y: by2 - dr, width: dr * 2, height: dr * 2)), with: .color(ink.opacity(0.60)))
    }

    // MARK: - 12. Outline Empty (Centered bulleted outline hierarchy with staggered wave)

    private func drawOutlineEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        iso.drawSlab(in: &ctx, u0: -20, v0: -20, u1: 20, v1: 20, zBottom: -3, zTop: 4, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        let bars: [(uBullet: CGFloat, u0: CGFloat, u1: CGFloat, v: CGFloat, lag: Double)] = [
            (-14, -9.5, 13, -10, 0.0),
            (-8, -3.5, 13, -1, 0.45),
            (-2, 2.5, 13, 8, 0.90)
        ]
        for (idx, b) in bars.enumerated() {
            let wave = CGFloat(smoothCycle(t - b.lag, period: 3.0))
            let z = 4.0 + wave * 3.8
            let bp = iso.pt(b.uBullet, b.v, z)
            let br = (idx == 0 ? 1.8 : 1.45) * iso.scale
            ctx.fill(Path(ellipseIn: CGRect(x: bp.x - br, y: bp.y - br, width: br * 2, height: br * 2)), with: .color(ink.opacity(idx == 0 ? 1.0 : 0.7)))

            var line = Path()
            line.move(to: iso.pt(b.u0, b.v, z))
            line.addLine(to: iso.pt(b.u1, b.v, z))
            ctx.stroke(line, with: .color(ink.opacity(idx == 0 ? 1.0 : 0.65)), style: StrokeStyle(lineWidth: idx == 0 ? lw * 1.3 : lw, lineCap: .round))
        }
    }

    // MARK: - 13. Attachments Empty (Dashed drop-zone tray + hovering isometric paperclip)

    private func drawAttachmentsEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.2))

        // Base attachment tray with dashed drop-zone inset
        iso.drawSlab(in: &ctx, u0: -20, v0: -16, u1: 20, v1: 16, zBottom: -6, zTop: 0, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        let zone = iso.roundedPlate(u0: -14, v0: -10, u1: 14, v1: 10, z: 0, r: 2.5)
        ctx.stroke(zone, with: .color(ink.opacity(0.38)), style: StrokeStyle(lineWidth: thinW, dash: [3.0 * iso.scale, 2.8 * iso.scale]))

        // Crisp screen-aligned paperclip hovering cleanly above the tray
        let pc = iso.pt(0, 0, 12 + bob * 5.0)
        let s = iso.scale * 1.05
        var clip = Path()
        clip.move(to: CGPoint(x: pc.x - 4.5 * s, y: pc.y + 8 * s))
        clip.addLine(to: CGPoint(x: pc.x + 5.0 * s, y: pc.y - 1.5 * s))
        clip.addCurve(
            to: CGPoint(x: pc.x - 2.0 * s, y: pc.y - 8.5 * s),
            control1: CGPoint(x: pc.x + 8.5 * s, y: pc.y - 5.0 * s),
            control2: CGPoint(x: pc.x + 1.5 * s, y: pc.y - 12.0 * s)
        )
        clip.addLine(to: CGPoint(x: pc.x - 10.5 * s, y: pc.y))
        clip.addCurve(
            to: CGPoint(x: pc.x - 5.0 * s, y: pc.y + 5.5 * s),
            control1: CGPoint(x: pc.x - 13.5 * s, y: pc.y + 3.0 * s),
            control2: CGPoint(x: pc.x - 8.0 * s, y: pc.y + 8.5 * s)
        )
        clip.addLine(to: CGPoint(x: pc.x + 2.5 * s, y: pc.y - 2.0 * s))
        ctx.stroke(clip, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-23, -13, 14 + bob * 2.5), radius: 2.3 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 14a. Image Unavailable (Inset picture frame + mountain/sun split by diagonal slash)

    private func drawImageUnavailableScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.2))
        let zT = 3 + bob * 2.0
        iso.drawSlab(in: &ctx, u0: -21, v0: -16, u1: 21, v1: 16, zBottom: -4, zTop: zT, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Inset photo border
        let inner = iso.roundedPlate(u0: -15, v0: -10.5, u1: 15, v1: 10.5, z: zT, r: 2.0)
        ctx.stroke(inner, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: thinW))

        // Mountain silhouette + sun circle inside frame
        var art = Path()
        art.move(to: iso.pt(-12, 7.5, zT))
        art.addLine(to: iso.pt(-4.5, -3.0, zT))
        art.addLine(to: iso.pt(2.0, 3.0, zT))
        art.addLine(to: iso.pt(7.5, -3.5, zT))
        art.addLine(to: iso.pt(12.5, 7.5, zT))
        ctx.stroke(art, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        let sun = iso.pt(7.5, -6.5, zT)
        let sr = 1.9 * iso.scale
        ctx.stroke(Path(ellipseIn: CGRect(x: sun.x - sr, y: sun.y - sr, width: sr * 2, height: sr * 2)), with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW))

        // Crisp diagonal slash with halo gap so it reads unmistakably as "image unavailable"
        var slash = Path()
        slash.move(to: iso.pt(-13, 10, zT))
        slash.addLine(to: iso.pt(13, -10, zT))
        ctx.stroke(slash, with: .color(surface), style: StrokeStyle(lineWidth: lw * 2.5, lineCap: .round))
        ctx.stroke(slash, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.1, lineCap: .round))
    }

    // MARK: - 14b. Document Missing (Portrait dashed dog-ear outline + real hovering '?' glyph)

    private func drawDocumentMissingScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        let sway = CGFloat(sin(t * 1.8)) * 1.5 * iso.scale

        // Portrait dashed document silhouette with dog-ear corner
        let z: CGFloat = -1
        var doc = Path()
        doc.move(to: iso.pt(-15, -19, z))
        doc.addLine(to: iso.pt(7, -19, z))
        doc.addLine(to: iso.pt(15, -11, z))
        doc.addLine(to: iso.pt(15, 19, z))
        doc.addLine(to: iso.pt(-15, 19, z))
        doc.closeSubpath()
        ctx.stroke(doc, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round, dash: [3.6 * iso.scale, 3.0 * iso.scale]))

        // Dog-ear crease
        var fold = Path()
        fold.move(to: iso.pt(7, -19, z))
        fold.addLine(to: iso.pt(7, -11, z))
        fold.addLine(to: iso.pt(15, -11, z))
        ctx.stroke(fold, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        // Hovering circular badge with actual bold '?' glyph
        let qCenter = CGPoint(x: iso.pt(0, 0, 10 + bob * 4.0).x + sway, y: iso.pt(0, 0, 10 + bob * 4.0).y)
        let s = iso.scale * 1.0
        var q = Path()
        q.move(to: CGPoint(x: qCenter.x - 4.0 * s, y: qCenter.y - 4.8 * s))
        q.addCurve(
            to: CGPoint(x: qCenter.x + 4.4 * s, y: qCenter.y - 4.8 * s),
            control1: CGPoint(x: qCenter.x - 3.6 * s, y: qCenter.y - 9.8 * s),
            control2: CGPoint(x: qCenter.x + 4.2 * s, y: qCenter.y - 9.8 * s)
        )
        q.addCurve(
            to: CGPoint(x: qCenter.x, y: qCenter.y + 1.5 * s),
            control1: CGPoint(x: qCenter.x + 4.5 * s, y: qCenter.y - 1.2 * s),
            control2: CGPoint(x: qCenter.x, y: qCenter.y - 1.0 * s)
        )
        ctx.stroke(q, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.35, lineCap: .round, lineJoin: .round))

        let dr = 1.65 * s
        ctx.fill(Path(ellipseIn: CGRect(x: qCenter.x - dr, y: qCenter.y + 4.6 * s - dr, width: dr * 2, height: dr * 2)), with: .color(ink))
    }

    // MARK: - 15. Welcome Stage (Elevated pedestal + crisp Rowe ribbon + clear accent diamonds)

    private func drawWelcomeStageScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, size: CGSize, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.6))
        let dLag = CGFloat(smoothCycle(t - 0.55, period: 3.6))

        // Raised pedestal slab so bottom pill clears safe margin comfortably
        iso.drawSlab(in: &ctx, u0: -24, v0: -16, u1: 24, v1: 16, zBottom: -18.5, zTop: -13.5, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        let ribbonW = size.width * 0.64
        let ribbonH = ribbonW * 0.74
        let ribbonRect = CGRect(
            x: (size.width - ribbonW) * 0.5,
            y: size.height * 0.16 - bob * 4.0 * iso.scale,
            width: ribbonW,
            height: ribbonH
        )
        let ribbonPath = RoweRibbonMark().path(in: ribbonRect)
        ctx.stroke(ribbonPath, with: .color(ink), style: StrokeStyle(lineWidth: max(2.2, lw * 1.45), lineCap: .round, lineJoin: .round))

        // Diamonds pushed cleanly outside the ribbon silhouette
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-33, -15, 16 + dLag * 3), radius: 2.7 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(33, -9, 10 + (1 - dLag) * 3), radius: 2.2 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 12, v: 20, z: -16.5, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 16. Loading (3 scaled stacked plates with positive modulo & wide inter-slab gap)

    private func drawLoadingScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat
    ) {
        let period = 1.65
        for idx in 0..<3 {
            let p = posMod((t / period) - Double(idx) * 0.18, 1.0)
            let wave = CGFloat(0.5 - 0.5 * cos(p * 2.0 * .pi))
            let baseZ = CGFloat(idx) * 10.5 - 13.0
            let zLift = wave * 7.5
            iso.drawSlab(
                in: &ctx,
                u0: -20, v0: -20, u1: 20, v1: 20,
                zBottom: baseZ + zLift,
                zTop: baseZ + zLift + 4.2,
                r: 4.0,
                ink: ink,
                surface: surface,
                lineWidth: lw,
                solidLowerLeftBase: idx == 0
            )
        }
    }

    // MARK: - 17. Global Search (Seamless integer-harmonic Lissajous lens scan)

    private func drawGlobalSearchScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let period = 3.6
        let phase = posMod(t, period) / period
        let scan = CGFloat(smoothCycle(t, period: period))
        let burst = phase > 0.35 && phase < 0.70 ? CGFloat((phase - 0.35) / 0.35) : 0

        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -14, zTop: -9, r: 4.0, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -20, v0: -16, u1: 20, v1: 16, zBottom: -7.5, zTop: -3.5, r: 3.8, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -18, v0: -14, u1: 18, v1: 14, zBottom: -2.0, zTop: 2.0, r: 3.5, ink: ink, surface: surface, lineWidth: lw)

        var rows = Path()
        rows.move(to: iso.pt(-11, -6, 2)); rows.addLine(to: iso.pt(8, -6, 2))
        rows.move(to: iso.pt(-11, 0, 2)); rows.addLine(to: iso.pt(12, 0, 2))
        rows.move(to: iso.pt(-11, 6, 2)); rows.addLine(to: iso.pt(4, 6, 2))
        ctx.stroke(rows, with: .color(ink.opacity(0.38)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Locked integer harmonics of period = 3.6 so loop is 100% seamless
        let theta = phase * 2.0 * .pi
        let lensU: CGFloat = -6.5 + scan * 13.0
        let lensV: CGFloat = -3.5 + CGFloat(sin(theta * 2.0)) * 3.5
        let lensZ: CGFloat = 14.5 + CGFloat(cos(theta)) * 2.0

        var beam = Path()
        beam.move(to: iso.pt(lensU, lensV, lensZ - 3.5))
        beam.addLine(to: iso.pt(lensU, lensV, 2.5))
        ctx.stroke(beam, with: .color(ink.opacity(0.36)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.4 * iso.scale, 2.4 * iso.scale]))

        // Diagonal seated handle drawn before lens
        var handle = Path()
        handle.move(to: iso.pt(lensU + 8.5, lensV + 1.0, lensZ - 1.5))
        handle.addLine(to: iso.pt(lensU + 19.5, lensV + 2.5, lensZ - 4.5))
        ctx.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.2, lineCap: .round))
        ctx.stroke(handle, with: .color(surface), style: StrokeStyle(lineWidth: max(0.8, lw * 0.72), lineCap: .round))

        iso.drawCylinder(in: &ctx, cu: lensU, cv: lensV, radius: 10.5, zBottom: lensZ - 3.2, zTop: lensZ, ink: ink, surface: surface, lineWidth: lw, solidBase: true)
        let lc = iso.pt(lensU, lensV, lensZ)
        iso.drawBurstTicks(in: &ctx, origin: lc, anglesDeg: [-140, -90, -40], innerR: 12 * iso.scale, outerR: 19 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)

        // Side diamond pushed clear of -140° burst tick
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-28, -10, 12 + scan * 3.5), radius: 2.6 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 24, z: -11, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 18. Space Stats (Unified 3.4s period + cohesive pillars & trendline node dots)

    private func drawSpaceStatsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let period = 3.4
        let phase = posMod(t, period) / period
        let wave0 = CGFloat(smoothCycle(t, period: period))
        let wave1 = CGFloat(smoothCycle(t + 0.55, period: period))
        let wave2 = CGFloat(smoothCycle(t + 1.10, period: period))
        // Sync burst right as pillar 2 peaks
        let burst = phase > 0.16 && phase < 0.52 ? CGFloat((phase - 0.16) / 0.36) : 0

        iso.drawSlab(in: &ctx, u0: -24, v0: -18, u1: 24, v1: 18, zBottom: -14, zTop: -8, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        var grid = Path()
        grid.move(to: iso.pt(-18, 10, -8)); grid.addLine(to: iso.pt(18, 10, -8))
        grid.move(to: iso.pt(-18, -10, -8)); grid.addLine(to: iso.pt(18, -10, -8))
        ctx.stroke(grid, with: .color(ink.opacity(0.22)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        let h0: CGFloat = 10 + wave0 * 4.5
        let h1: CGFloat = 18 + wave1 * 5.0
        let h2: CGFloat = 26 + wave2 * 5.5

        iso.drawSlab(in: &ctx, u0: -18, v0: -6, u1: -8, v1: 6, zBottom: -8, zTop: -8 + h0, r: 2.2, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -5, v0: -6, u1: 5, v1: 6, zBottom: -8, zTop: -8 + h1, r: 2.2, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: 8, v0: -6, u1: 18, v1: 6, zBottom: -8, zTop: -8 + h2, r: 2.2, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        let p0 = iso.pt(-13, 0, -5.5 + h0)
        let p1 = iso.pt(0, 0, -5.5 + h1)
        let p2 = iso.pt(13, 0, -5.5 + h2)

        var trend = Path()
        trend.move(to: p0); trend.addLine(to: p1); trend.addLine(to: p2)
        ctx.stroke(trend, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.8 * iso.scale, 2.6 * iso.scale]))

        let dr = 1.6 * iso.scale
        for pt in [p0, p1] {
            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - dr, y: pt.y - dr, width: dr * 2, height: dr * 2)), with: .color(ink))
        }

        iso.drawHollowDiamond(in: &ctx, at: p2, radius: 3.2 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9)
        iso.drawBurstTicks(in: &ctx, origin: p2, anglesDeg: [-135, -90, -45], innerR: 6 * iso.scale, outerR: 13 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -12, 10 + wave0 * 3), radius: 2.4 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 24, z: -11, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 19. Pinboard Empty (Synced 3.4s hover & burst)

    private func drawPinboardEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let period = 3.4
        let phase = posMod(t, period) / period
        let hover = CGFloat(smoothCycle(t, period: period))
        let burst = phase > 0.34 && phase < 0.68 ? CGFloat((phase - 0.34) / 0.34) : 0

        iso.drawSlab(in: &ctx, u0: -26, v0: -20, u1: 26, v1: 20, zBottom: -12, zTop: -6, r: 4.8, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        iso.drawSlab(in: &ctx, u0: -20, v0: -14, u1: -2, v1: 12, zBottom: -5.5, zTop: -1.5, r: 2.8, ink: ink, surface: surface, lineWidth: lw)
        var mountain = Path()
        mountain.move(to: iso.pt(-17, 6, -1.5))
        mountain.addLine(to: iso.pt(-12, -3, -1.5))
        mountain.addLine(to: iso.pt(-8, 2, -1.5))
        mountain.addLine(to: iso.pt(-5, -4, -1.5))
        ctx.stroke(mountain, with: .color(ink.opacity(0.6)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        let cardZ = -1.5 + hover * 2.5
        iso.drawSlab(in: &ctx, u0: 3, v0: -12, u1: 20, v1: 14, zBottom: -5.5, zTop: cardZ, r: 2.8, ink: ink, surface: surface, lineWidth: lw)
        var lines = Path()
        lines.move(to: iso.pt(7, -5, cardZ)); lines.addLine(to: iso.pt(16, -5, cardZ))
        lines.move(to: iso.pt(7, 1, cardZ)); lines.addLine(to: iso.pt(15, 1, cardZ))
        lines.move(to: iso.pt(7, 7, cardZ)); lines.addLine(to: iso.pt(13, 7, cardZ))
        ctx.stroke(lines, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        let pinZ: CGFloat = 12 + hover * 6.5
        var stem = Path()
        stem.move(to: iso.pt(11, -1, pinZ - 2.5))
        stem.addLine(to: iso.pt(11, -1, cardZ + 1.2))
        ctx.stroke(stem, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.2 * iso.scale, 2.2 * iso.scale]))

        let pinPt = iso.pt(11, -1, pinZ)
        iso.drawHollowDiamond(in: &ctx, at: pinPt, radius: 4.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw)
        iso.drawBurstTicks(in: &ctx, origin: pinPt, anglesDeg: [-140, -90, -40], innerR: 7 * iso.scale, outerR: 13.5 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 25, z: -10, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 20. Craft Mac Import -> iPhone Sync (iOS Onboarding Step 5)

    private func drawCraftMacImportScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let period = 3.4
        let phase = posMod(t, period) / period
        let bob = CGFloat(smoothCycle(t, period: period))
        let travel = CGFloat(easeInOutCubic(min(1.0, phase / 0.78)))
        let arrivalBurst = phase > 0.70 && phase < 0.96 ? CGFloat((phase - 0.70) / 0.26) : 0
        let receiveGlow = phase > 0.70 && phase < 0.96 ? sin(((phase - 0.70) / 0.26) * .pi) : 0

        // 1. Left: Isometric MacBook workstation (base deck + hinged upright display)
        let macZ = -11.5 + bob * 1.6
        iso.drawSlab(
            in: &ctx,
            u0: -30, v0: -2, u1: -8, v1: 16,
            zBottom: macZ - 3.6, zTop: macZ,
            r: 2.6, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true
        )

        // Subtle keyboard deck & trackpad lines on MacBook base
        var deck = Path()
        deck.move(to: iso.pt(-26, 2.5, macZ)); deck.addLine(to: iso.pt(-12, 2.5, macZ))
        deck.move(to: iso.pt(-26, 6.0, macZ)); deck.addLine(to: iso.pt(-12, 6.0, macZ))
        deck.move(to: iso.pt(-21, 11.5, macZ)); deck.addLine(to: iso.pt(-17, 11.5, macZ))
        ctx.stroke(deck, with: .color(ink.opacity(0.38)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Upright hinged MacBook lid rising cleanly from back edge (v = -2)
        let lidBL = iso.pt(-30, -2, macZ)
        let lidBR = iso.pt(-8, -2, macZ)
        let lidTR = iso.pt(-8, -5.5, macZ + 17.5)
        let lidTL = iso.pt(-30, -5.5, macZ + 17.5)

        // Thin back shell rim for 3D lid thickness
        let shellBL = iso.pt(-30, -3.6, macZ)
        let shellTL = iso.pt(-30, -7.1, macZ + 17.5)
        let shellTR = iso.pt(-8, -7.1, macZ + 17.5)
        var lidBack = Path()
        lidBack.move(to: lidBL); lidBack.addLine(to: shellBL)
        lidBack.addLine(to: shellTL); lidBack.addLine(to: shellTR)
        lidBack.addLine(to: lidTR); lidBack.addLine(to: lidTL)
        lidBack.closeSubpath()
        ctx.fill(lidBack, with: .color(ink))
        ctx.stroke(lidBack, with: .color(ink), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        // Front display panel (opaque occluding fill)
        var lidFront = Path()
        lidFront.move(to: lidBL); lidFront.addLine(to: lidBR)
        lidFront.addLine(to: lidTR); lidFront.addLine(to: lidTL)
        lidFront.closeSubpath()
        ctx.fill(lidFront, with: .color(surface))
        ctx.stroke(lidFront, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

        // Tiny Craft doc lines inside MacBook display
        var screenRows = Path()
        screenRows.move(to: iso.pt(-25.5, -4.4, macZ + 12.2)); screenRows.addLine(to: iso.pt(-13.5, -4.4, macZ + 12.2))
        screenRows.move(to: iso.pt(-25.5, -3.7, macZ + 8.4)); screenRows.addLine(to: iso.pt(-16.0, -3.7, macZ + 8.4))
        screenRows.move(to: iso.pt(-25.5, -3.0, macZ + 4.6)); screenRows.addLine(to: iso.pt(-18.5, -3.0, macZ + 4.6))
        ctx.stroke(screenRows, with: .color(ink.opacity(0.42)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // 2. Right: Slim portrait iPhone slab separated cleanly along (u - v)
        let phoneZ = -7.5 + (1.0 - bob) * 1.6
        iso.drawSlab(
            in: &ctx,
            u0: 12, v0: -18, u1: 26, v1: 2,
            zBottom: phoneZ - 4.0, zTop: phoneZ,
            r: 3.0, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true
        )

        // iPhone dynamic-island pill + synced document lines
        var phoneDetails = Path()
        phoneDetails.move(to: iso.pt(17.2, -14.8, phoneZ)); phoneDetails.addLine(to: iso.pt(20.8, -14.8, phoneZ))
        ctx.stroke(phoneDetails, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: lw * 0.9, lineCap: .round))

        var phoneRows = Path()
        phoneRows.move(to: iso.pt(15.5, -9.5, phoneZ)); phoneRows.addLine(to: iso.pt(22.5, -9.5, phoneZ))
        phoneRows.move(to: iso.pt(15.5, -5.0, phoneZ)); phoneRows.addLine(to: iso.pt(21.0, -5.0, phoneZ))
        phoneRows.move(to: iso.pt(15.5, -0.5, phoneZ)); phoneRows.addLine(to: iso.pt(19.5, -0.5, phoneZ))
        ctx.stroke(phoneRows, with: .color(ink.opacity(0.36 + 0.50 * receiveGlow)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // 3. Overhead dashed sync arc from MacBook to iPhone
        let pA = iso.pt(-16, -2, macZ + 18.5)
        let pB = iso.pt(19, -8, phoneZ + 3.0)
        let ctrl = CGPoint(x: (pA.x + pB.x) * 0.5 + 2.0 * iso.scale, y: min(pA.y, pB.y) - 21.0 * iso.scale)

        var arc = Path()
        arc.move(to: pA)
        arc.addQuadCurve(to: pB, control: ctrl)
        ctx.stroke(arc, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [3.2 * iso.scale, 2.8 * iso.scale]))

        // 4. Floating isometric document card gliding smoothly from Mac -> iPhone
        if phase < 0.80 {
            let u = 1.0 - travel
            let fx = u * u * pA.x + 2 * u * travel * ctrl.x + travel * travel * pB.x
            let fy = u * u * pA.y + 2 * u * travel * ctrl.y + travel * travel * pB.y
            let docAlpha = sin(Double(travel) * .pi)
            if docAlpha > 0.02 {
                let cardScale = 0.72 + 0.28 * sin(Double(travel) * .pi)
                let cardIso = IsoProjector(origin: CGPoint(x: fx, y: fy), scale: iso.scale * CGFloat(cardScale))
                let docPlate = cardIso.roundedPlate(u0: -7.5, v0: -9.5, u1: 7.5, v1: 9.5, z: 0, r: 2.0)
                ctx.fill(docPlate, with: .color(surface.opacity(docAlpha)))
                ctx.stroke(docPlate, with: .color(ink.opacity(docAlpha)), style: StrokeStyle(lineWidth: lw * 0.95, lineCap: .round, lineJoin: .round))

                var cardLines = Path()
                cardLines.move(to: cardIso.pt(-4.0, -3.5, 0)); cardLines.addLine(to: cardIso.pt(4.0, -3.5, 0))
                cardLines.move(to: cardIso.pt(-4.0, 1.5, 0)); cardLines.addLine(to: cardIso.pt(2.5, 1.5, 0))
                ctx.stroke(cardLines, with: .color(ink.opacity(docAlpha * 0.65)), style: StrokeStyle(lineWidth: thinW * 0.9, lineCap: .round))
            }
        }

        // 5. Crisp arrival burst ticks at iPhone upper shoulder + balanced ambient accents
        iso.drawBurstTicks(
            in: &ctx,
            origin: iso.pt(22, -14, phoneZ + 2.5),
            anglesDeg: [-110, -65, -25],
            innerR: 5.5 * iso.scale,
            outerR: 11.5 * iso.scale,
            progress: arrivalBurst,
            ink: ink,
            lineWidth: thinW
        )
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-33, -9, macZ + 25 + bob * 2.5), radius: 2.4 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 12, v: 13, z: -15, length: 8, alongV: false, thickness: 2.4, ink: ink, surface: surface, lineWidth: thinW)
    }
}

// MARK: - Compact Isometric Loading Indicator (Zero Clipping at 18pt + Opaque macOS Surface)

public struct RoweIsometricLoader: View {
    public var size: CGFloat
    public var tint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roweReduceAnimations) private var appReduceAnimations
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roweArtworkSuspended) private var artworkSuspended
    @State private var appeared = false

    public init(size: CGFloat = 18, tint: Color? = nil) {
        self.size = size
        self.tint = tint
    }

    private var paused: Bool {
        reduceMotion || appReduceAnimations || artworkSuspended || !appeared || scenePhase != .active
    }

    public var body: some View {
        Group {
            if paused {
                loaderCanvas(t: 0.35)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    loaderCanvas(t: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(width: size, height: size)
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
        .accessibilityLabel("Loading")
    }

    private func loaderCanvas(t: Double) -> some View {
        Canvas { ctx, sz in
                let dim = min(sz.width, sz.height)
                let scale = dim / 100.0
                let lw = dim <= 22 ? max(0.95, dim * 0.06) : max(1.15, dim * 0.07)
                let iso = IsoProjector(
                    origin: CGPoint(x: sz.width * 0.5, y: sz.height * 0.51),
                    scale: scale
                )
                let ink = tint ?? (colorScheme == .dark ? Color.white : Color.black)
                let surface = colorScheme == .dark ? Color(red: 0.11, green: 0.112, blue: 0.122) : Color.white
                let period = 1.45

                for idx in 0..<3 {
                    let p = posMod((t / period) - Double(idx) * 0.20, 1.0)
                    let lift = CGFloat(0.5 - 0.5 * cos(p * 2.0 * .pi)) * 8.0
                    let z = CGFloat(idx) * 12.0 - 14.0 + lift
                    let plate = iso.roundedPlate(u0: -22, v0: -22, u1: 22, v1: 22, z: z, r: 4.5)
                    ctx.fill(plate, with: .color(idx == 0 ? ink : surface))
                    ctx.stroke(plate, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                }
            }
    }
}

// MARK: - Editorial Empty State Component

public enum RoweEmptyStateDensity: Sendable {
    case full
    case compact
}

public struct RoweIsometricEmptyStateView: View {
    public let kind: RoweIsometricKind
    public let title: String
    public let subtitleHeadline: String?
    public let message: String?
    public let actionTitle: String?
    public let density: RoweEmptyStateDensity
    public let isPaused: Bool
    public let action: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    public init(
        kind: RoweIsometricKind,
        title: String,
        subtitleHeadline: String? = nil,
        message: String? = nil,
        actionTitle: String? = nil,
        density: RoweEmptyStateDensity = .full,
        isPaused: Bool = false,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        self.subtitleHeadline = subtitleHeadline
        self.message = message
        self.actionTitle = actionTitle
        self.density = density
        self.isPaused = isPaused
        self.action = action
    }

    public var body: some View {
        switch density {
        case .full:
            VStack(spacing: 18) {
                RoweIsometricArtwork(kind: kind, size: 124, isPaused: isPaused)

                VStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: 21, weight: .semibold, design: .default))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)

                    if let subtitleHeadline, !subtitleHeadline.isEmpty {
                        Text(subtitleHeadline)
                            .font(.system(size: 21, weight: .regular, design: .default))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .multilineTextAlignment(.center)
                    }
                }

                if let message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .frame(maxWidth: 300)
                }

                if let actionTitle, let action {
                    Button(action: action) {
                        HStack(spacing: 7) {
                            Text(actionTitle)
                                .font(.system(size: 13.5, weight: .medium))
                            RoweIcon("arrow.right", size: 11.5, weight: .semibold)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09), lineWidth: 0.75)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 28)

        case .compact:
            HStack(spacing: 14) {
                RoweIsometricArtwork(kind: kind, size: 54, isPaused: isPaused)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let message, !message.isEmpty {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let actionTitle, let action {
                        Button(action: action) {
                            HStack(spacing: 5) {
                                Text(actionTitle)
                                    .font(.system(size: 12, weight: .medium))
                                RoweIcon("arrow.right", size: 10, weight: .semibold)
                            }
                            .foregroundStyle(.primary)
                            .padding(.top, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
