import SwiftUI

// MARK: - Rowe Pure Monochrome Isometric Vector Animation System
//
// Craft-grade 30° isometric monochrome line-art engine shared across iOS and macOS:
// - Pure black-and-white ink (adapts cleanly to Light and Dark mode, zero color fills/gradients/shaders)
// - Uniform rounded strokes with opaque surface fills so upper layers cleanly occlude lower ones
// - Signature solid-ink lower-left bevel/base slab giving tactile 3D weight
// - Floating micro-accents (hollow diamonds, isometric capsule pills, radial burst ticks)
// - Smooth, calm looping micro-motion driven by TimelineView (respects Reduce Motion)

public enum RoweIsometricKind: String, CaseIterable, Hashable, Sendable {
    case documents          // Stacked isometric sheets + floating dashed '+' sheet settling onto stack
    case tasksClear         // Isometric checklist slab + animated checkmark stamp & radial burst
    case sharedSpace        // Isometric envelope + popping '...' speech bubble & burst ticks
    case trashEmpty         // Isometric bin + gently tilting lid & rising hollow sparkle diamonds
    case searchEmpty        // Isometric page + sweeping isometric magnifying lens
    case foldersEmpty       // Isometric tabbed folder + peeking dashed document sheet
    case connections        // Isometric central hub + orbiting nodes & traveling signal diamond
    case mcpNode            // Isometric MCP silicon die + pins on solid base
    case apiNode            // Isometric REST chevrons tile on solid base
    case vaultLock          // Isometric padlock + shackle click-shut & lock burst ticks
    case syncOrbit          // Paired isometric Mac & iPhone slabs + pulsing sync arc
    case focusPatterns      // Concentric isometric radar ellipses + orbiting beacon diamond
    case outlineEmpty       // Isometric page + tiered indented outline bars descending into place
    case attachmentsEmpty   // Isometric media frame + floating paperclip & diamond accent
    case imageUnavailable   // Isometric photo frame with gentle floating horizon
    case documentMissing    // Isometric folded sheet with floating '?' diamond
    case welcome            // Isometric floating stage with Rowe ribbon mark
    case loading            // 3 stacked isometric diamond plates lifting in a continuous wave
    case globalSearch       // Isometric layered index stack + sweeping search lens & signal beam
    case spaceStats         // Isometric ascending 3-bar analytics pillars on bevelled slab
    case pinboardEmpty      // Isometric beveled pinboard slab + 2 pinned cards + hovering diamond pushpin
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

    /// Draws an extruded isometric slab with an opaque occluding surface fill, crisp outline,
    /// and optional signature thick solid-ink lower-left base bevel.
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

        // Combined outer side wall (lower-left edge + lower-right edge)
        var skirt = Path()
        skirt.move(to: pt(u0, v1 - cr, zTop))
        skirt.addQuadCurve(to: pt(u0 + cr, v1, zTop), control: pt(u0, v1, zTop))
        skirt.addLine(to: pt(u1 - cr, v1, zTop))
        skirt.addQuadCurve(to: pt(u1, v1 - cr, zTop), control: pt(u1, v1, zTop))
        skirt.addLine(to: pt(u1, v0 + cr, zTop))
        skirt.addLine(to: pt(u1, v0 + cr, zBottom))
        skirt.addLine(to: pt(u1, v1 - cr, zBottom))
        skirt.addQuadCurve(to: pt(u1 - cr, v1, zBottom), control: pt(u1, v1, zBottom))
        skirt.addLine(to: pt(u0 + cr, v1, zBottom))
        skirt.addQuadCurve(to: pt(u0, v1 - cr, zBottom), control: pt(u0, v1, zBottom))
        skirt.closeSubpath()

        ctx.fill(skirt, with: .color(surface))
        ctx.stroke(skirt, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Signature solid-ink lower-left bevel (matches the bold black base shadow in the reference videos)
        if solidLowerLeftBase {
            var leftFace = Path()
            leftFace.move(to: pt(u0, v0 + cr, zTop))
            leftFace.addLine(to: pt(u0, v1 - cr, zTop))
            leftFace.addQuadCurve(to: pt(u0 + cr, v1, zTop), control: pt(u0, v1, zTop))
            leftFace.addLine(to: pt(u0 + cr, v1, zBottom))
            leftFace.addQuadCurve(to: pt(u0, v1 - cr, zBottom), control: pt(u0, v1, zBottom))
            leftFace.addLine(to: pt(u0, v0 + cr, zBottom))
            leftFace.closeSubpath()
            ctx.fill(leftFace, with: .color(ink))
            ctx.stroke(leftFace, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth * 0.9, lineCap: .round, lineJoin: .round))
        }

        // Top face (opaque occluding fill + crisp stroke)
        let top = roundedPlate(u0: u0, v0: v0, u1: u1, v1: v1, z: zTop, r: r)
        ctx.fill(top, with: .color(surface))
        ctx.stroke(top, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    /// Draws an isometric cylinder (coin / disc / drum) with optional solid-ink lower-left rim.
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
        let botRect = CGRect(x: botCenter.x - rx, y: botCenter.y - ry, width: rx * 2, height: ry * 2)

        // Body cylinder shell
        var wall = Path()
        wall.move(to: CGPoint(x: topCenter.x - rx, y: topCenter.y))
        wall.addLine(to: CGPoint(x: botCenter.x - rx, y: botCenter.y))
        wall.addCurve(
            to: CGPoint(x: botCenter.x + rx, y: botCenter.y),
            control1: CGPoint(x: botCenter.x - rx, y: botCenter.y + ry * 1.33),
            control2: CGPoint(x: botCenter.x + rx, y: botCenter.y + ry * 1.33)
        )
        wall.addLine(to: CGPoint(x: topCenter.x + rx, y: topCenter.y))
        wall.closeSubpath()

        ctx.fill(wall, with: .color(solidBase ? ink : surface))
        ctx.stroke(wall, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Top ellipse
        let topEllipse = Path(ellipseIn: topRect)
        ctx.fill(topEllipse, with: .color(surface))
        ctx.stroke(topEllipse, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

        // Subtle bottom-left thick bevel highlight when solidBase is true
        if solidBase {
            var baseLip = Path()
            baseLip.addEllipse(in: botRect.offsetBy(dx: -lineWidth * 0.35, dy: lineWidth * 0.55))
            ctx.stroke(baseLip, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth * 0.85, lineCap: .round))
        }
    }

    /// Small hollow 4-point diamond accent (matches reference videos).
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

    /// Small angled isometric rounded capsule pill accent (bottom-right of Projects / Payments videos).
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
        // Outer ink capsule
        ctx.stroke(line, with: .color(ink.opacity(opacity)), style: StrokeStyle(lineWidth: thickness * scale + lineWidth * 1.4, lineCap: .round))
        // Inner surface hollow pill
        ctx.stroke(line, with: .color(surface.opacity(opacity)), style: StrokeStyle(lineWidth: max(1.0, thickness * scale - lineWidth * 0.6), lineCap: .round))
    }

    /// Crisp radial motion burst ticks (matches Inbox video).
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
        guard progress > 0.02 else { return }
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

private func smoothCycle(_ t: Double, period: Double) -> Double {
    let phase = (t.truncatingRemainder(dividingBy: period)) / period
    return 0.5 - 0.5 * cos(phase * 2.0 * .pi)
}

private func easeInOutCubic(_ x: Double) -> Double {
    let c = max(0.0, min(1.0, x))
    return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
}

/// Looping envelope: 0 -> 1 (rise), hold at 1, 1 -> 0 (fall), hold at 0.
private func holdEnvelope(_ phase: Double, riseEnd: Double, holdEnd: Double, fallEnd: Double) -> Double {
    let p = phase.truncatingRemainder(dividingBy: 1.0)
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

    private var surfaceFill: Color {
        #if os(macOS)
        return .clear
        #else
        return colorScheme == .dark ? Color(red: 0.09, green: 0.092, blue: 0.10) : Color.white
        #endif
    }

    private var shouldPause: Bool {
        isPaused || systemReduceMotion
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: shouldPause)) { timeline in
            let elapsed = shouldPause ? 0.85 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in
                let dim = min(sz.width, sz.height)
                let scale = dim / 100.0
                let lineW = max(1.15, min(2.2, dim * 0.0175))
                let thinW = max(0.95, lineW * 0.78)
                let iso = IsoProjector(
                    origin: CGPoint(x: sz.width * 0.5, y: sz.height * 0.54),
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
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    // MARK: - 1. Documents ("No projects yet" stacked isometric sheets + descending dashed '+' layer)

    private func drawDocumentsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        // 0 = expanded floating stack, 1 = settled compact stack
        let settle = holdEnvelope(phase, riseEnd: 0.34, holdEnd: 0.56, fallEnd: 0.88)
        let spread = CGFloat(1.0 - settle)

        // Base solid-ink shadow slab + 3 stacked isometric sheets
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -12, zTop: -6.5, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -5.5 + spread * 3.5, zTop: -1.0 + spread * 3.5, r: 4.5, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: 0.0 + spread * 8.0, zTop: 4.5 + spread * 8.0, r: 4.5, ink: ink, surface: surface, lineWidth: lw)

        // Subtle ruled editorial lines on the top solid sheet
        let topZ = 4.5 + spread * 8.0
        var ruled = Path()
        ruled.move(to: iso.pt(-12, -8, topZ)); ruled.addLine(to: iso.pt(6, -8, topZ))
        ruled.move(to: iso.pt(-12, 0, topZ)); ruled.addLine(to: iso.pt(11, 0, topZ))
        ruled.move(to: iso.pt(-12, 8, topZ)); ruled.addLine(to: iso.pt(2, 8, topZ))
        ctx.stroke(ruled, with: .color(ink.opacity(0.28 + 0.22 * settle)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Floating dashed top sheet with centered '+' that descends onto the stack
        let dashZ = 4.5 + spread * 21.0
        let dashPlate = iso.roundedPlate(u0: -22, v0: -18, u1: 22, v1: 18, z: dashZ, r: 4.5)
        if spread > 0.04 {
            ctx.fill(dashPlate, with: .color(surface.opacity(Double(spread) * 0.65)))
            ctx.stroke(
                dashPlate,
                with: .color(ink.opacity(0.35 + 0.55 * Double(spread))),
                style: StrokeStyle(lineWidth: thinW * 1.05, lineCap: .round, lineJoin: .round, dash: [3.2 * iso.scale, 3.0 * iso.scale])
            )
        }

        // Crisp isometric '+' in center of top/dashed layer
        let plusZ = spread > 0.08 ? dashZ : topZ
        var plus = Path()
        plus.move(to: iso.pt(-6, 0, plusZ)); plus.addLine(to: iso.pt(6, 0, plusZ))
        plus.move(to: iso.pt(0, -6, plusZ)); plus.addLine(to: iso.pt(0, 6, plusZ))
        ctx.stroke(plus, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round))

        // Signature micro isometric pills & floating diamond
        iso.drawIsoPill(in: &ctx, u: 16, v: 26, z: -10 + spread * 2, length: 9, alongV: false, thickness: 2.8, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: -28, v: 20, z: -6 - spread * 1.5, length: 6, alongV: true, thickness: 2.4, ink: ink, surface: surface, lineWidth: thinW, opacity: 0.78)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(26, -16, 14 + spread * 4), radius: 2.8 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 2. Tasks Clear (Isometric checklist slab + floating check badge & burst ticks)

    private func drawTasksClearScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.2)) / 3.2
        let lift = CGFloat(holdEnvelope(phase, riseEnd: 0.30, holdEnd: 0.58, fallEnd: 0.86))
        let burst = phase > 0.25 && phase < 0.62 ? CGFloat((phase - 0.25) / 0.37) : 0

        // Main checklist isometric board on solid-ink base
        iso.drawSlab(in: &ctx, u0: -20, v0: -22, u1: 20, v1: 22, zBottom: -10, zTop: -3, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Three mini checkboxes + lines on the board
        for i in 0..<3 {
            let vPos: CGFloat = -11 + CGFloat(i) * 10.5
            let box = iso.roundedPlate(u0: -13, v0: vPos - 2.6, u1: -7.5, v1: vPos + 2.6, z: -3, r: 1.2)
            ctx.stroke(box, with: .color(ink), style: StrokeStyle(lineWidth: thinW, lineJoin: .round))
            var line = Path()
            line.move(to: iso.pt(-3, vPos, -3))
            line.addLine(to: iso.pt(i == 1 ? 10 : 14, vPos, -3))
            ctx.stroke(line, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))
        }

        // Floating isometric circular check seal that stamps & lifts
        let badgeZ: CGFloat = 5 + lift * 9
        iso.drawCylinder(in: &ctx, cu: 4, cv: 4, radius: 11.5, zBottom: badgeZ - 4.0, zTop: badgeZ, ink: ink, surface: surface, lineWidth: lw, solidBase: true)

        // Animated checkmark inside seal
        var check = Path()
        check.move(to: iso.pt(-1.5, 4.5, badgeZ))
        check.addLine(to: iso.pt(3.5, 8.5, badgeZ))
        check.addLine(to: iso.pt(10.0, -1.5, badgeZ))
        ctx.stroke(check, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))

        // Radial burst ticks + hollow diamonds
        let badgeCenter = iso.pt(4, 4, badgeZ)
        iso.drawBurstTicks(in: &ctx, origin: badgeCenter, anglesDeg: [-135, -90, -45], innerR: 13 * iso.scale, outerR: 22 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -14, 10 + lift * 4), radius: 2.7 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 18, v: 24, z: -8, length: 8, alongV: false, thickness: 2.6, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 3. Shared Space / Inbox ("Inbox is quiet" envelope + popping '...' speech bubble)

    private func drawSharedInboxScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        let pop = CGFloat(holdEnvelope(phase, riseEnd: 0.26, holdEnd: 0.56, fallEnd: 0.82))
        let burst = phase > 0.18 && phase < 0.52 ? CGFloat((phase - 0.18) / 0.34) : 0

        // Isometric envelope slab with signature bold solid-ink lower-left base
        iso.drawSlab(in: &ctx, u0: -23, v0: -16, u1: 23, v1: 16, zBottom: -10, zTop: -3.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Envelope V-flap creases on top face
        var flap = Path()
        flap.move(to: iso.pt(-21, -14, -3.5))
        flap.addLine(to: iso.pt(0, 3, -3.5))
        flap.addLine(to: iso.pt(21, -14, -3.5))
        ctx.stroke(flap, with: .color(ink), style: StrokeStyle(lineWidth: lw * 0.95, lineCap: .round, lineJoin: .round))

        var lowerFold = Path()
        lowerFold.move(to: iso.pt(-20, 14, -3.5))
        lowerFold.addLine(to: iso.pt(-6, -1.5, -3.5))
        lowerFold.move(to: iso.pt(20, 14, -3.5))
        lowerFold.addLine(to: iso.pt(6, -1.5, -3.5))
        ctx.stroke(lowerFold, with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Popping speech bubble with '...' dots
        if pop > 0.04 {
            let bubbleCenter = iso.pt(-2, -6, 16 + pop * 10)
            let bw = 28 * iso.scale * (0.72 + 0.28 * pop)
            let bh = 15 * iso.scale * (0.72 + 0.28 * pop)
            let rect = CGRect(x: bubbleCenter.x - bw * 0.5, y: bubbleCenter.y - bh * 0.5, width: bw, height: bh)
            let bubblePath = Path(roundedRect: rect, cornerRadius: bh * 0.48)
            ctx.fill(bubblePath, with: .color(surface.opacity(Double(pop))))
            ctx.stroke(bubblePath, with: .color(ink.opacity(Double(pop))), style: StrokeStyle(lineWidth: lw * 0.95))

            // 3 typing dots inside speech bubble
            let dotR = 1.35 * iso.scale
            for i in -1...1 {
                let dotBounce = sin(t * 5.2 - Double(i) * 0.7) * 1.1 * iso.scale
                let dotPt = CGPoint(x: bubbleCenter.x + CGFloat(i) * 5.5 * iso.scale, y: bubbleCenter.y + dotBounce)
                ctx.fill(Path(ellipseIn: CGRect(x: dotPt.x - dotR, y: dotPt.y - dotR, width: dotR * 2, height: dotR * 2)), with: .color(ink.opacity(Double(pop))))
            }
        }

        // Radial burst lines + hollow diamonds
        let origin = iso.pt(4, -6, 8)
        iso.drawBurstTicks(in: &ctx, origin: origin, anglesDeg: [-150, -110, -40, -15], innerR: 12 * iso.scale, outerR: 22 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -12, 8 + pop * 3), radius: 2.6 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(26, -10, 6 + pop * 4), radius: 2.2 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 4. Trash Empty (Isometric tapered bin + gently lifting lid & rising hollow diamonds)

    private func drawTrashEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        let openAmt = CGFloat(holdEnvelope(phase, riseEnd: 0.30, holdEnd: 0.56, fallEnd: 0.84))

        // Base shadow pad
        iso.drawSlab(in: &ctx, u0: -17, v0: -17, u1: 17, v1: 17, zBottom: -18, zTop: -14.5, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Bin body (extruded isometric box)
        iso.drawSlab(in: &ctx, u0: -15, v0: -15, u1: 15, v1: 15, zBottom: -14.5, zTop: 7, r: 3.0, ink: ink, surface: surface, lineWidth: lw)

        // Vertical rib flutes on lower-right and lower-left faces
        var ribs = Path()
        for offset: CGFloat in [-6, 0, 6] {
            ribs.move(to: iso.pt(offset, 15, 3))
            ribs.addLine(to: iso.pt(offset, 15, -11))
            ribs.move(to: iso.pt(15, offset, 3))
            ribs.addLine(to: iso.pt(15, offset, -11))
        }
        ctx.stroke(ribs, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Rising hollow sparkle diamonds peeking out when lid lifts
        if openAmt > 0.08 {
            iso.drawHollowDiamond(in: &ctx, at: iso.pt(-3, -3, 10 + openAmt * 13), radius: 2.8 * iso.scale, ink: ink, surface: surface, lineWidth: thinW, opacity: Double(openAmt))
            iso.drawHollowDiamond(in: &ctx, at: iso.pt(7, -6, 8 + openAmt * 9), radius: 2.1 * iso.scale, ink: ink, surface: surface, lineWidth: thinW, opacity: Double(openAmt) * 0.85)
        }

        // Lid slab that floats up cleanly
        let lidZ: CGFloat = 8 + openAmt * 11
        iso.drawSlab(in: &ctx, u0: -17.5, v0: -17.5, u1: 17.5, v1: 17.5, zBottom: lidZ, zTop: lidZ + 3.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw)
        // Handle bar on lid
        iso.drawSlab(in: &ctx, u0: -6, v0: -3, u1: 6, v1: 3, zBottom: lidZ + 3.5, zTop: lidZ + 6.5, r: 1.5, ink: ink, surface: surface, lineWidth: thinW)

        iso.drawIsoPill(in: &ctx, u: 16, v: 22, z: -15, length: 7, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 5. Search Empty (Isometric page + sweeping isometric magnifying glass)

    private func drawSearchEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let angle = t * 1.75
        let lensU = CGFloat(cos(angle)) * 8.0
        let lensV = CGFloat(sin(angle * 2.0)) * 5.0
        let lensZ: CGFloat = 11.0 + CGFloat(sin(angle)) * 2.0

        // Document base slab
        iso.drawSlab(in: &ctx, u0: -22, v0: -17, u1: 22, v1: 17, zBottom: -12, zTop: -6, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Faint ruled lines on page
        var lines = Path()
        lines.move(to: iso.pt(-13, -7, -6)); lines.addLine(to: iso.pt(12, -7, -6))
        lines.move(to: iso.pt(-13, 0, -6)); lines.addLine(to: iso.pt(14, 0, -6))
        lines.move(to: iso.pt(-13, 7, -6)); lines.addLine(to: iso.pt(6, 7, -6))
        ctx.stroke(lines, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Magnifying glass handle (thick isometric pill)
        let handleStart = iso.pt(lensU + 8, lensV + 8, lensZ - 1.5)
        let handleEnd = iso.pt(lensU + 20, lensV + 20, lensZ - 5.5)
        var handle = Path()
        handle.move(to: handleStart)
        handle.addLine(to: handleEnd)
        ctx.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.4, lineCap: .round))
        ctx.stroke(handle, with: .color(surface), style: StrokeStyle(lineWidth: lw * 0.8, lineCap: .round))

        // Isometric magnifying lens cylinder
        iso.drawCylinder(in: &ctx, cu: lensU, cv: lensV, radius: 11.5, zBottom: lensZ - 3.2, zTop: lensZ, ink: ink, surface: surface, lineWidth: lw, solidBase: false)
        // Inner glass reflection arc
        let center = iso.pt(lensU, lensV, lensZ)
        var glint = Path()
        glint.addArc(center: center, radius: 7.2 * iso.scale, startAngle: .degrees(200), endAngle: .degrees(260), clockwise: false)
        ctx.stroke(glint, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -14, 10), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 6. Folders Empty (Isometric tabbed folder + peeking dashed sheet)

    private func drawFoldersEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let lift = CGFloat(smoothCycle(t, period: 3.0))

        // Back folder plate + tab
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 16, zBottom: -12, zTop: -6, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -22, v0: -24, u1: -4, v1: -14, zBottom: -10, zTop: -6, r: 3, ink: ink, surface: surface, lineWidth: lw)

        // Peeking dashed document sheet inside folder
        let sheetZ: CGFloat = 1 + lift * 12
        let sheet = iso.roundedPlate(u0: -16, v0: -13, u1: 16, v1: 11, z: sheetZ, r: 3.5)
        ctx.fill(sheet, with: .color(surface.opacity(0.85)))
        ctx.stroke(sheet, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: thinW, dash: [3.2 * iso.scale, 2.8 * iso.scale]))

        // Front flap
        iso.drawSlab(in: &ctx, u0: -22, v0: -10, u1: 22, v1: 16, zBottom: -5.5, zTop: -1.5, r: 4, ink: ink, surface: surface, lineWidth: lw)

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(24, -16, 12 + lift * 3), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 14, v: 24, z: -10, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 7. Connections Hub (Clean spacious isometric hub + 3 satellite nodes + signal pulse)

    private func drawConnectionsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let pulse = CGFloat((t.truncatingRemainder(dividingBy: 2.6)) / 2.6)
        let bob = CGFloat(smoothCycle(t, period: 3.4))

        let hubCenter = iso.pt(0, 0, 2)
        let satA = iso.pt(-28, -2, -2)
        let satB = iso.pt(28, 2, -2)
        let satC = iso.pt(0, -28, -2)

        var bridges = Path()
        bridges.move(to: satA); bridges.addLine(to: hubCenter)
        bridges.move(to: satB); bridges.addLine(to: hubCenter)
        bridges.move(to: satC); bridges.addLine(to: hubCenter)
        ctx.stroke(bridges, with: .color(ink.opacity(0.38)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [3.2 * iso.scale, 3.0 * iso.scale]))

        iso.drawHollowDiamond(in: &ctx, at: satA, radius: 5.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)
        iso.drawHollowDiamond(in: &ctx, at: satB, radius: 5.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)
        iso.drawHollowDiamond(in: &ctx, at: satC, radius: 5.0 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)

        let basePlate = iso.roundedPlate(u0: -14, v0: -14, u1: 14, v1: 14, z: -6, r: 3.5)
        ctx.stroke(basePlate, with: .color(ink.opacity(0.32)), style: StrokeStyle(lineWidth: thinW, lineJoin: .round))

        let topZ = 2 + bob * 3.0
        iso.drawSlab(in: &ctx, u0: -14, v0: -14, u1: 14, v1: 14, zBottom: topZ - 4.5, zTop: topZ, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: false)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(0, 0, topZ), radius: 4.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.95)

        let sx = satA.x + (hubCenter.x - satA.x) * pulse
        let sy = satA.y + (hubCenter.y - satA.y) * pulse
        let r = 2.3 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2)), with: .color(ink))
    }

    // MARK: - 8. MCP & API Compact Isometric Badges (Centered & Generously Scaled)

    private func drawMCPNodeScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let centeredIso = IsoProjector(origin: CGPoint(x: iso.origin.x, y: iso.origin.y - 2 * iso.scale), scale: iso.scale * 1.28)
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        var pins = Path()
        for off: CGFloat in [-8, 8] {
            pins.move(to: centeredIso.pt(off, -25, -2)); pins.addLine(to: centeredIso.pt(off, 25, -2))
            pins.move(to: centeredIso.pt(-25, off, -2)); pins.addLine(to: centeredIso.pt(25, off, -2))
        }
        ctx.stroke(pins, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thinW * 1.15, lineCap: .round))

        centeredIso.drawSlab(in: &ctx, u0: -18, v0: -18, u1: 18, v1: 18, zBottom: -6, zTop: 2 + bob * 2.2, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: false)
        let inner = centeredIso.roundedPlate(u0: -7.5, v0: -7.5, u1: 7.5, v1: 7.5, z: 2 + bob * 2.2, r: 1.8)
        ctx.fill(inner, with: .color(ink))
    }

    private func drawAPINodeScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let centeredIso = IsoProjector(origin: CGPoint(x: iso.origin.x, y: iso.origin.y - 2 * iso.scale), scale: iso.scale * 1.28)
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        centeredIso.drawSlab(in: &ctx, u0: -21, v0: -18, u1: 21, v1: 18, zBottom: -6, zTop: 2 + bob * 2.2, r: 4.2, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: false)
        let z = 2 + bob * 2.2
        var glyphs = Path()
        glyphs.move(to: centeredIso.pt(-5.5, -7, z)); glyphs.addLine(to: centeredIso.pt(-12.5, 0, z)); glyphs.addLine(to: centeredIso.pt(-5.5, 7, z))
        glyphs.move(to: centeredIso.pt(5.5, -7, z)); glyphs.addLine(to: centeredIso.pt(12.5, 0, z)); glyphs.addLine(to: centeredIso.pt(5.5, 7, z))
        glyphs.move(to: centeredIso.pt(-1.8, 7, z)); glyphs.addLine(to: centeredIso.pt(1.8, -7, z))
        ctx.stroke(glyphs, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))
    }

    // MARK: - 9. Vault Lock (Isometric padlock + shackle click-shut & burst ticks)

    private func drawVaultLockScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        let lift = CGFloat(holdEnvelope(phase, riseEnd: 0.25, holdEnd: 0.45, fallEnd: 0.65))
        let lockBurst = phase > 0.64 && phase < 0.88 ? CGFloat((phase - 0.64) / 0.24) : 0

        // Isometric padlock body on solid-ink base
        iso.drawSlab(in: &ctx, u0: -17, v0: -14, u1: 17, v1: 14, zBottom: -14, zTop: 2, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // U-shackle rising from top of lock body
        let shackleLift = lift * 5.5
        let leftBase = iso.pt(-7, -3, 2)
        let leftTop = iso.pt(-7, -3, 13 + shackleLift)
        let rightTop = iso.pt(7, -3, 13 + shackleLift)
        let apex = iso.pt(0, -3, 21 + shackleLift)

        var shackle = Path()
        shackle.move(to: leftBase)
        shackle.addLine(to: leftTop)
        shackle.addQuadCurve(to: rightTop, control: apex)
        shackle.addLine(to: iso.pt(7, -3, 2 + shackleLift * 0.7))
        ctx.stroke(shackle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.1, lineCap: .round, lineJoin: .round))
        ctx.stroke(shackle, with: .color(surface), style: StrokeStyle(lineWidth: max(0.9, lw * 0.65), lineCap: .round, lineJoin: .round))

        // Crisp keyhole on top face
        let khCenter = iso.pt(0, 1, 2)
        let kr = 2.6 * iso.scale
        ctx.fill(Path(ellipseIn: CGRect(x: khCenter.x - kr, y: khCenter.y - kr, width: kr * 2, height: kr * 2)), with: .color(ink))
        var stem = Path()
        stem.move(to: khCenter)
        stem.addLine(to: iso.pt(0, 7, 2))
        ctx.stroke(stem, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.1, lineCap: .round))

        iso.drawBurstTicks(in: &ctx, origin: iso.pt(0, -3, 10), anglesDeg: [-140, -90, -40], innerR: 15 * iso.scale, outerR: 23 * iso.scale, progress: lockBurst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(23, -10, 8), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 10. Sync Orbit (Paired isometric Mac + iPhone slabs + pulsing sync arc)

    private func drawSyncOrbitScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        let travel = CGFloat((t.truncatingRemainder(dividingBy: 2.2)) / 2.2)

        // Mac slab (left-back)
        iso.drawSlab(in: &ctx, u0: -25, v0: -18, u1: -2, v1: 2, zBottom: -10, zTop: -4.5 + bob * 2.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        // iPhone slab (right-front)
        iso.drawSlab(in: &ctx, u0: 6, v0: 4, u1: 22, v1: 22, zBottom: -10, zTop: -4.5 + (1 - bob) * 2.5, r: 3.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Curved isometric sync bridge arc overhead
        let pA = iso.pt(-10, -8, 1 + bob * 2.5)
        let pB = iso.pt(14, 13, 1 + (1 - bob) * 2.5)
        let ctrl = CGPoint(x: (pA.x + pB.x) * 0.5 + 4 * iso.scale, y: min(pA.y, pB.y) - 18 * iso.scale)

        var arc = Path()
        arc.move(to: pA)
        arc.addQuadCurve(to: pB, control: ctrl)
        ctx.stroke(arc, with: .color(ink.opacity(0.6)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [3.2 * iso.scale, 2.8 * iso.scale]))

        // Traveling hollow diamond along quadratic bezier
        let u = 1.0 - travel
        let px = u * u * pA.x + 2 * u * travel * ctrl.x + travel * travel * pB.x
        let py = u * u * pA.y + 2 * u * travel * ctrl.y + travel * travel * pB.y
        iso.drawHollowDiamond(in: &ctx, at: CGPoint(x: px, y: py), radius: 3.1 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9)
    }

    // MARK: - 11. Focus Patterns (Concentric isometric radar rings + orbiting beacon)

    private func drawFocusPatternsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let orbit = t * 1.35
        let ripple = CGFloat((t.truncatingRemainder(dividingBy: 2.8)) / 2.8)
        let center = iso.pt(0, 0, -4)

        // Concentric isometric ellipses
        for (idx, r) in [28.0, 20.0, 12.0].enumerated() {
            let rx = CGFloat(r) * IsoProjector.cos30 * 1.32 * iso.scale
            let ry = CGFloat(r) * IsoProjector.sin30 * 1.32 * iso.scale
            let rect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
            let style = idx == 0
                ? StrokeStyle(lineWidth: thinW, dash: [3.2 * iso.scale, 3.0 * iso.scale])
                : StrokeStyle(lineWidth: lw * 0.9)
            ctx.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(idx == 0 ? 0.45 : 0.8)), style: style)
        }

        // Expanding ripple ellipse
        let ripR = 12.0 + ripple * 20.0
        let ripRx = ripR * IsoProjector.cos30 * 1.32 * iso.scale
        let ripRy = ripR * IsoProjector.sin30 * 1.32 * iso.scale
        ctx.stroke(
            Path(ellipseIn: CGRect(x: center.x - ripRx, y: center.y - ripRy, width: ripRx * 2, height: ripRy * 2)),
            with: .color(ink.opacity(Double(1.0 - ripple) * 0.45)),
            style: StrokeStyle(lineWidth: thinW)
        )

        // Central isometric focus disc
        iso.drawCylinder(in: &ctx, cu: 0, cv: 0, radius: 7.5, zBottom: -7, zTop: -2, ink: ink, surface: surface, lineWidth: lw, solidBase: true)

        // Orbiting hollow diamond beacon
        let bx = center.x + CGFloat(cos(orbit)) * 20 * IsoProjector.cos30 * 1.32 * iso.scale
        let by = center.y + CGFloat(sin(orbit)) * 20 * IsoProjector.sin30 * 1.32 * iso.scale
        iso.drawHollowDiamond(in: &ctx, at: CGPoint(x: bx, y: by), radius: 3.0 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9)
    }

    // MARK: - 12. Outline Empty (Isometric page + descending tiered outline bars)

    private func drawOutlineEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let lift = CGFloat(smoothCycle(t, period: 3.0))
        iso.drawSlab(in: &ctx, u0: -20, v0: -20, u1: 20, v1: 20, zBottom: -12, zTop: -5, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Tiered outline bars (H1, H2, H3)
        let bars: [(u0: CGFloat, u1: CGFloat, v: CGFloat, z: CGFloat)] = [
            (-12, 12, -10, -5 + lift * 6),
            (-6, 12, -1, -5 + lift * 3),
            (0, 12, 8, -5)
        ]
        for (idx, b) in bars.enumerated() {
            var line = Path()
            line.move(to: iso.pt(b.u0, b.v, b.z))
            line.addLine(to: iso.pt(b.u1, b.v, b.z))
            ctx.stroke(line, with: .color(ink.opacity(idx == 0 ? 1.0 : 0.65)), style: StrokeStyle(lineWidth: idx == 0 ? lw * 1.35 : lw, lineCap: .round))
        }
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(23, -15, 8 + lift * 3), radius: 2.5 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 13. Attachments Empty (Isometric media frame + floating clip)

    private func drawAttachmentsEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.2))
        iso.drawSlab(in: &ctx, u0: -20, v0: -16, u1: 20, v1: 16, zBottom: -11, zTop: -5, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        // Mountain polyline inside media frame
        var art = Path()
        art.move(to: iso.pt(-13, 8, -5))
        art.addLine(to: iso.pt(-4, -4, -5))
        art.addLine(to: iso.pt(3, 3, -5))
        art.addLine(to: iso.pt(9, -6, -5))
        art.addLine(to: iso.pt(14, 8, -5))
        ctx.stroke(art, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        // Floating attachment tag slab
        iso.drawSlab(in: &ctx, u0: -10, v0: -8, u1: 10, v1: 8, zBottom: 4 + bob * 5, zTop: 7 + bob * 5, r: 2.5, ink: ink, surface: surface, lineWidth: lw)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-22, -14, 10 + bob * 3), radius: 2.4 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 14. Image Unavailable & Document Missing

    private func drawImageUnavailableScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.2))
        iso.drawSlab(in: &ctx, u0: -21, v0: -16, u1: 21, v1: 16, zBottom: -10, zTop: -3 + bob * 2.5, r: 4, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        let z = -3 + bob * 2.5
        var cross = Path()
        cross.move(to: iso.pt(-10, -8, z)); cross.addLine(to: iso.pt(10, 8, z))
        cross.move(to: iso.pt(10, -8, z)); cross.addLine(to: iso.pt(-10, 8, z))
        ctx.stroke(cross, with: .color(ink.opacity(0.5)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(24, -14, 10), radius: 2.4 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    private func drawDocumentMissingScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.0))
        // Dashed missing document outline on base
        let outline = iso.roundedPlate(u0: -20, v0: -18, u1: 20, v1: 18, z: -6, r: 4)
        ctx.stroke(outline, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: lw, dash: [3.5 * iso.scale, 3.0 * iso.scale]))
        // Floating isometric '?' badge
        iso.drawCylinder(in: &ctx, cu: 0, cv: 0, radius: 9.5, zBottom: 4 + bob * 5, zTop: 8 + bob * 5, ink: ink, surface: surface, lineWidth: lw, solidBase: true)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(0, 0, 8 + bob * 5), radius: 3.2 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 15. Welcome Stage (Pure Monochrome Rowe Ribbon floating over isometric pedestal)

    private func drawWelcomeStageScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, size: CGSize, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let bob = CGFloat(smoothCycle(t, period: 3.6))

        // Subtle isometric pedestal slab below
        iso.drawSlab(in: &ctx, u0: -24, v0: -16, u1: 24, v1: 16, zBottom: -22, zTop: -17, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Pure monochrome Rowe Ribbon mark floating cleanly above the pedestal
        let ribbonW = size.width * 0.72
        let ribbonH = ribbonW * 0.74
        let ribbonRect = CGRect(
            x: (size.width - ribbonW) * 0.5,
            y: size.height * 0.14 - bob * 4.5 * iso.scale,
            width: ribbonW,
            height: ribbonH
        )
        let ribbonPath = RoweRibbonMark().path(in: ribbonRect)
        ctx.stroke(ribbonPath, with: .color(ink), style: StrokeStyle(lineWidth: max(2.2, lw * 1.45), lineCap: .round, lineJoin: .round))

        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-26, -14, 14 + bob * 3), radius: 2.7 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(26, -12, 10 + (1 - bob) * 3), radius: 2.2 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 22, z: -20, length: 8, alongV: false, thickness: 2.6, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 16. Loading (3 stacked isometric plates lifting in a smooth wave)

    private func drawLoadingScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat
    ) {
        let period = 1.65
        for idx in 0..<3 {
            let phase = ((t / period) - Double(idx) * 0.18).truncatingRemainder(dividingBy: 1.0)
            let p = phase < 0 ? phase + 1.0 : phase
            let wave = CGFloat(0.5 - 0.5 * cos(p * 2.0 * .pi))
            let baseZ = CGFloat(idx) * 8.5 - 11.0
            let zLift = wave * 7.0
            iso.drawSlab(
                in: &ctx,
                u0: -17, v0: -17, u1: 17, v1: 17,
                zBottom: baseZ + zLift,
                zTop: baseZ + zLift + 4.2,
                r: 3.5,
                ink: ink,
                surface: surface,
                lineWidth: lw,
                solidLowerLeftBase: idx == 0
            )
        }
    }

    // MARK: - 17. Global Search & Index (Layered isometric index plates + orbiting magnifying lens & scan pulse)

    private func drawGlobalSearchScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.6)) / 3.6
        let scan = CGFloat(smoothCycle(t, period: 3.6))
        let burst = phase > 0.35 && phase < 0.70 ? CGFloat((phase - 0.35) / 0.35) : 0

        // Stacked isometric index slabs (3 tiers representing workspace index depth)
        iso.drawSlab(in: &ctx, u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -16, zTop: -11, r: 4.0, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)
        iso.drawSlab(in: &ctx, u0: -20, v0: -16, u1: 20, v1: 16, zBottom: -9.5, zTop: -5.5, r: 3.8, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -18, v0: -14, u1: 18, v1: 14, zBottom: -4.0, zTop: 0.0, r: 3.5, ink: ink, surface: surface, lineWidth: lw)

        // Indexed text rows on top plate
        var rows = Path()
        rows.move(to: iso.pt(-11, -6, 0)); rows.addLine(to: iso.pt(8, -6, 0))
        rows.move(to: iso.pt(-11, 0, 0)); rows.addLine(to: iso.pt(12, 0, 0))
        rows.move(to: iso.pt(-11, 6, 0)); rows.addLine(to: iso.pt(4, 6, 0))
        ctx.stroke(rows, with: .color(ink.opacity(0.38)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Sweeping isometric magnifying lens hovering above index stack
        let lensU: CGFloat = -7.0 + scan * 14.0
        let lensV: CGFloat = -4.0 + CGFloat(sin(t * 2.2)) * 4.0
        let lensZ: CGFloat = 13.5 + CGFloat(cos(t * 1.8)) * 2.0

        // Vertical dashed scan beam from lens down to index plate
        var beam = Path()
        beam.move(to: iso.pt(lensU, lensV, lensZ - 3.5))
        beam.addLine(to: iso.pt(lensU, lensV, 0.5))
        ctx.stroke(beam, with: .color(ink.opacity(0.36)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.4 * iso.scale, 2.4 * iso.scale]))

        // Magnifying handle
        var handle = Path()
        handle.move(to: iso.pt(lensU + 7.5, lensV + 7.5, lensZ - 1.2))
        handle.addLine(to: iso.pt(lensU + 19.0, lensV + 19.0, lensZ - 5.2))
        ctx.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: lw * 2.3, lineCap: .round))
        ctx.stroke(handle, with: .color(surface), style: StrokeStyle(lineWidth: lw * 0.75, lineCap: .round))

        // Lens disc
        iso.drawCylinder(in: &ctx, cu: lensU, cv: lensV, radius: 11.0, zBottom: lensZ - 3.2, zTop: lensZ, ink: ink, surface: surface, lineWidth: lw, solidBase: true)
        let lc = iso.pt(lensU, lensV, lensZ)
        var glint = Path()
        glint.addArc(center: lc, radius: 6.5 * iso.scale, startAngle: .degrees(205), endAngle: .degrees(265), clockwise: false)
        ctx.stroke(glint, with: .color(ink.opacity(0.5)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        iso.drawBurstTicks(in: &ctx, origin: lc, anglesDeg: [-140, -90, -40], innerR: 12 * iso.scale, outerR: 20 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -14, 12 + scan * 4), radius: 2.8 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 24, z: -13, length: 8, alongV: false, thickness: 2.6, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 18. Space Stats (Isometric 3-bar ascending metric pillars + orbiting metric diamond)

    private func drawSpaceStatsScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        let wave0 = CGFloat(smoothCycle(t, period: 3.0))
        let wave1 = CGFloat(smoothCycle(t + 0.55, period: 3.0))
        let wave2 = CGFloat(smoothCycle(t + 1.10, period: 3.0))
        let burst = phase > 0.25 && phase < 0.60 ? CGFloat((phase - 0.25) / 0.35) : 0

        // Base platform slab with signature solid-ink lower-left bevel
        iso.drawSlab(in: &ctx, u0: -24, v0: -18, u1: 24, v1: 18, zBottom: -16, zTop: -10, r: 4.5, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Subtle isometric grid lines on base
        var grid = Path()
        grid.move(to: iso.pt(-18, 10, -10)); grid.addLine(to: iso.pt(18, 10, -10))
        grid.move(to: iso.pt(-18, -10, -10)); grid.addLine(to: iso.pt(18, -10, -10))
        ctx.stroke(grid, with: .color(ink.opacity(0.22)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Three ascending isometric pillars (Local, Cloud, Content)
        let h0: CGFloat = 10 + wave0 * 4.5
        let h1: CGFloat = 18 + wave1 * 5.0
        let h2: CGFloat = 26 + wave2 * 5.5

        iso.drawSlab(in: &ctx, u0: -18, v0: -6, u1: -8, v1: 6, zBottom: -10, zTop: -10 + h0, r: 2.2, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: -5, v0: -6, u1: 5, v1: 6, zBottom: -10, zTop: -10 + h1, r: 2.2, ink: ink, surface: surface, lineWidth: lw)
        iso.drawSlab(in: &ctx, u0: 8, v0: -6, u1: 18, v1: 6, zBottom: -10, zTop: -10 + h2, r: 2.2, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Dashed rising trend line connecting pillar tops
        var trend = Path()
        trend.move(to: iso.pt(-13, 0, -6 + h0))
        trend.addLine(to: iso.pt(0, 0, -6 + h1))
        trend.addLine(to: iso.pt(13, 0, -6 + h2))
        ctx.stroke(trend, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.8 * iso.scale, 2.6 * iso.scale]))

        // Floating peak diamond + burst ticks
        let peakPt = iso.pt(13, 0, -2 + h2)
        iso.drawHollowDiamond(in: &ctx, at: peakPt, radius: 3.2 * iso.scale, ink: ink, surface: surface, lineWidth: lw * 0.9)
        iso.drawBurstTicks(in: &ctx, origin: peakPt, anglesDeg: [-135, -90, -45], innerR: 6 * iso.scale, outerR: 13 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawHollowDiamond(in: &ctx, at: iso.pt(-24, -12, 8 + wave0 * 3), radius: 2.4 * iso.scale, ink: ink, surface: surface, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 24, z: -13, length: 8, alongV: false, thickness: 2.6, ink: ink, surface: surface, lineWidth: thinW)
    }

    // MARK: - 19. Pinboard Empty (Isometric beveled board slab + 2 pinned monochrome cards + hovering diamond pushpin)

    private func drawPinboardEmptyScene(
        in ctx: inout GraphicsContext, iso: IsoProjector, t: Double,
        ink: Color, surface: Color, lw: CGFloat, thinW: CGFloat
    ) {
        let phase = (t.truncatingRemainder(dividingBy: 3.4)) / 3.4
        let hover = CGFloat(smoothCycle(t, period: 3.2))
        let burst = phase > 0.28 && phase < 0.60 ? CGFloat((phase - 0.28) / 0.32) : 0

        // Beveled isometric pinboard slab
        iso.drawSlab(in: &ctx, u0: -26, v0: -20, u1: 26, v1: 20, zBottom: -14, zTop: -8, r: 4.8, ink: ink, surface: surface, lineWidth: lw, solidLowerLeftBase: true)

        // Left pinned card (photo frame motif)
        iso.drawSlab(in: &ctx, u0: -20, v0: -14, u1: -2, v1: 12, zBottom: -7.5, zTop: -3.5, r: 2.8, ink: ink, surface: surface, lineWidth: lw)
        var mountain = Path()
        mountain.move(to: iso.pt(-17, 6, -3.5))
        mountain.addLine(to: iso.pt(-12, -3, -3.5))
        mountain.addLine(to: iso.pt(-8, 2, -3.5))
        mountain.addLine(to: iso.pt(-5, -4, -3.5))
        ctx.stroke(mountain, with: .color(ink.opacity(0.6)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))

        // Right pinned card (editorial note motif)
        iso.drawSlab(in: &ctx, u0: 3, v0: -12, u1: 20, v1: 14, zBottom: -7.5, zTop: -3.5 + hover * 2.5, r: 2.8, ink: ink, surface: surface, lineWidth: lw)
        let cardZ = -3.5 + hover * 2.5
        var lines = Path()
        lines.move(to: iso.pt(7, -5, cardZ)); lines.addLine(to: iso.pt(16, -5, cardZ))
        lines.move(to: iso.pt(7, 1, cardZ)); lines.addLine(to: iso.pt(15, 1, cardZ))
        lines.move(to: iso.pt(7, 7, cardZ)); lines.addLine(to: iso.pt(13, 7, cardZ))
        ctx.stroke(lines, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))

        // Hovering isometric diamond pushpin above board
        let pinZ: CGFloat = 10 + hover * 7.0
        var stem = Path()
        stem.move(to: iso.pt(11, -1, pinZ - 2.5))
        stem.addLine(to: iso.pt(11, -1, cardZ + 1.2))
        ctx.stroke(stem, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: thinW, lineCap: .round, dash: [2.2 * iso.scale, 2.2 * iso.scale]))

        let pinPt = iso.pt(11, -1, pinZ)
        iso.drawHollowDiamond(in: &ctx, at: pinPt, radius: 4.5 * iso.scale, ink: ink, surface: surface, lineWidth: lw)
        iso.drawBurstTicks(in: &ctx, origin: pinPt, anglesDeg: [-140, -90, -40], innerR: 7 * iso.scale, outerR: 14 * iso.scale, progress: burst, ink: ink, lineWidth: thinW)
        iso.drawIsoPill(in: &ctx, u: 16, v: 25, z: -12, length: 8, alongV: false, thickness: 2.5, ink: ink, surface: surface, lineWidth: thinW)
    }
}

// MARK: - Compact Isometric Loading Indicator (Replaces ProgressView)

public struct RoweIsometricLoader: View {
    public var size: CGFloat
    public var tint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(size: CGFloat = 18, tint: Color? = nil) {
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.35 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in
                let dim = min(sz.width, sz.height)
                let scale = dim / 100.0
                let lw = max(1.15, dim * 0.075)
                let iso = IsoProjector(
                    origin: CGPoint(x: sz.width * 0.5, y: sz.height * 0.54),
                    scale: scale
                )
                let ink = tint ?? (colorScheme == .dark ? Color.white : Color.black)
                #if os(macOS)
                let surface = Color.clear
                #else
                let surface = colorScheme == .dark ? Color(white: 0.10) : Color.white
                #endif
                let period = 1.45

                for idx in 0..<3 {
                    let raw = ((t / period) - Double(idx) * 0.20).truncatingRemainder(dividingBy: 1.0)
                    let p = raw < 0 ? raw + 1.0 : raw
                    let lift = CGFloat(0.5 - 0.5 * cos(p * 2.0 * .pi)) * 11.0
                    let z = CGFloat(idx) * 14.0 - 17.0 + lift
                    let plate = iso.roundedPlate(u0: -26, v0: -26, u1: 26, v1: 26, z: z, r: 5)
                    ctx.fill(plate, with: .color(idx == 0 ? ink : surface))
                    ctx.stroke(plate, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Loading")
    }
}

// MARK: - Editorial Empty State Component (Matching Reference Video Layout)

public enum RoweEmptyStateDensity: Sendable {
    case full
    case compact
}

/// Editorial empty-state layout modeled directly after the monochrome isometric reference videos:
/// - Two-tone headline (primary bold line + muted secondary line)
/// - Animated pure black-and-white isometric vector illustration
/// - Short muted description + clean monochrome pill CTA (`Action ->`)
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
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11.5, weight: .semibold))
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
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .semibold))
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
