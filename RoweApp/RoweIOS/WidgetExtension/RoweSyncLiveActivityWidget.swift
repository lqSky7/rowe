import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RoweWidgetBundle: WidgetBundle {
    var body: some Widget {
        RoweSyncLiveActivityWidget()
    }
}

// MARK: - Live Activity Pure-Color Theme Palette

private struct RoweLiveActivityPalette {
    let background: Color      // Pure, saturated opaque card/tile background
    let badgeSurface: Color    // Slightly deeper pure-colored bevel surface for the isometric tile
    let keyline: Color         // Bright keyline / compact tint on dark Dynamic Island chrome
    let ink: Color             // Crisp pure-white vector ink
    let solidBevel: Color      // Thick opaque dark-tinted bevel for 3D isometric weight

    static func forPhase(_ phase: RoweSyncActivityAttributes.SyncPhase) -> RoweLiveActivityPalette {
        switch phase {
        case .syncing:
            return RoweLiveActivityPalette(
                background: Color(red: 0.11, green: 0.35, blue: 0.94),    // Pure Cobalt Blue
                badgeSurface: Color(red: 0.07, green: 0.25, blue: 0.78),
                keyline: Color(red: 0.42, green: 0.67, blue: 1.0),
                ink: .white,
                solidBevel: Color(red: 0.04, green: 0.14, blue: 0.50)
            )
        case .synced:
            return RoweLiveActivityPalette(
                background: Color(red: 0.05, green: 0.58, blue: 0.36),    // Pure Emerald Green
                badgeSurface: Color(red: 0.03, green: 0.45, blue: 0.27),
                keyline: Color(red: 0.32, green: 0.90, blue: 0.62),
                ink: .white,
                solidBevel: Color(red: 0.02, green: 0.27, blue: 0.16)
            )
        case .offline:
            return RoweLiveActivityPalette(
                background: Color(red: 0.86, green: 0.45, blue: 0.06),    // Pure Warm Amber
                badgeSurface: Color(red: 0.72, green: 0.35, blue: 0.03),
                keyline: Color(red: 1.0, green: 0.70, blue: 0.28),
                ink: .white,
                solidBevel: Color(red: 0.45, green: 0.20, blue: 0.02)
            )
        }
    }
}

// MARK: - Custom 30° Animated Isometric Artwork for Rowe Sync Live Activity

/// Custom 30° isometric vector artwork built specifically for Rowe's Sync Live Activity:
/// - Sits on a thick, pure-colored opaque rounded tile with a crisp highlight border
/// - `.syncing`: Paired isometric Mac & iPhone slabs with an arched dashed sync bridge & traveling diamond packet
/// - `.synced`: Layered isometric workspace slab with a raised 3D check seal & radial burst ticks
/// - `.offline`: Isometric local device vault slab with a hovering dashed cloud plate & queued mark
/// - Animates smoothly on every Live Activity content-state transition (elevation, packet travel, burst ticks)
struct RoweLiveActivityIsometricArt: View {
    let phase: RoweSyncActivityAttributes.SyncPhase
    var size: CGFloat = 48
    var isCompact: Bool = false
    var animationSeed: Double = 0

    private var palette: RoweLiveActivityPalette {
        .forPhase(phase)
    }

    /// Animatable phase progress driven by state updates in WidgetKit's Live Activity compositor.
    private var motionProgress: Double {
        switch phase {
        case .syncing:
            let step = animationSeed.truncatingRemainder(dividingBy: 3.0)
            return 0.22 + (step / 3.0) * 0.56
        case .synced:
            return 1.0
        case .offline:
            return 0.5
        }
    }

    var body: some View {
        let cornerRadius = isCompact ? size * 0.30 : size * 0.26
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isCompact ? palette.background : palette.badgeSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(isCompact ? 0.26 : 0.22), lineWidth: isCompact ? 1.0 : 1.5)
                )

            RoweLiveActivityIsoCanvas(
                phase: phase,
                palette: palette,
                isCompact: isCompact,
                progress: motionProgress
            )
            .padding(isCompact ? 2.5 : 4)
        }
        .frame(width: size, height: size)
        .contentTransition(.interpolate)
        .animation(.spring(response: 0.48, dampingFraction: 0.80), value: phase)
        .animation(.easeInOut(duration: 0.55), value: motionProgress)
        .accessibilityHidden(true)
    }
}

private struct RoweLiveActivityIsoCanvas: View {
    let phase: RoweSyncActivityAttributes.SyncPhase
    let palette: RoweLiveActivityPalette
    let isCompact: Bool
    let progress: Double

    private nonisolated static let cos30: CGFloat = 0.8660254037844386
    private nonisolated static let sin30: CGFloat = 0.5

    var body: some View {
        Canvas { ctx, sz in
            let dim = min(sz.width, sz.height)
            let scale = dim / 100.0
            let origin = CGPoint(x: sz.width * 0.5, y: sz.height * 0.55)
            let lw = isCompact ? max(1.35, dim * 0.085) : max(1.5, dim * 0.044)
            let thinW = max(1.0, lw * 0.72)

            func pt(_ u: CGFloat, _ v: CGFloat, _ z: CGFloat = 0) -> CGPoint {
                CGPoint(
                    x: origin.x + (u - v) * Self.cos30 * scale,
                    y: origin.y + (u + v) * Self.sin30 * scale - z * scale
                )
            }

            func roundedPlate(u0: CGFloat, v0: CGFloat, u1: CGFloat, v1: CGFloat, z: CGFloat, r: CGFloat = 4.0) -> Path {
                let cr = min(r, abs(u1 - u0) * 0.4, abs(v1 - v0) * 0.4)
                var p = Path()
                p.move(to: pt(u0 + cr, v0, z))
                p.addLine(to: pt(u1 - cr, v0, z))
                p.addQuadCurve(to: pt(u1, v0 + cr, z), control: pt(u1, v0, z))
                p.addLine(to: pt(u1, v1 - cr, z))
                p.addQuadCurve(to: pt(u1 - cr, v1, z), control: pt(u1, v1, z))
                p.addLine(to: pt(u0 + cr, v1, z))
                p.addQuadCurve(to: pt(u0, v1 - cr, z), control: pt(u0, v1, z))
                p.addLine(to: pt(u0, v0 + cr, z))
                p.addQuadCurve(to: pt(u0 + cr, v0, z), control: pt(u0, v0, z))
                p.closeSubpath()
                return p
            }

            func drawSlab(
                u0: CGFloat, v0: CGFloat, u1: CGFloat, v1: CGFloat,
                zBottom: CGFloat, zTop: CGFloat,
                r: CGFloat = 4.0,
                solidBevel: Bool = true
            ) {
                let cr = min(r, abs(u1 - u0) * 0.4, abs(v1 - v0) * 0.4)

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

                ctx.fill(skirt, with: .color(palette.badgeSurface))
                ctx.stroke(skirt, with: .color(palette.ink), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))

                if solidBevel {
                    var leftFace = Path()
                    leftFace.move(to: pt(u0, v0 + cr, zTop))
                    leftFace.addLine(to: pt(u0, v1 - cr, zTop))
                    leftFace.addQuadCurve(to: pt(u0 + cr, v1, zTop), control: pt(u0, v1, zTop))
                    leftFace.addLine(to: pt(u0 + cr, v1, zBottom))
                    leftFace.addQuadCurve(to: pt(u0, v1 - cr, zBottom), control: pt(u0, v1, zBottom))
                    leftFace.addLine(to: pt(u0, v0 + cr, zBottom))
                    leftFace.closeSubpath()
                    ctx.fill(leftFace, with: .color(palette.solidBevel))
                    ctx.stroke(leftFace, with: .color(palette.ink), style: StrokeStyle(lineWidth: lw * 0.9, lineCap: .round, lineJoin: .round))
                }

                let top = roundedPlate(u0: u0, v0: v0, u1: u1, v1: v1, z: zTop, r: r)
                ctx.fill(top, with: .color(palette.background))
                ctx.stroke(top, with: .color(palette.ink), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
            }

            func drawDiamond(at p: CGPoint, radius: CGFloat, filled: Bool = false) {
                var d = Path()
                d.move(to: CGPoint(x: p.x, y: p.y - radius))
                d.addLine(to: CGPoint(x: p.x + radius, y: p.y))
                d.addLine(to: CGPoint(x: p.x, y: p.y + radius))
                d.addLine(to: CGPoint(x: p.x - radius, y: p.y))
                d.closeSubpath()
                ctx.fill(d, with: .color(filled ? palette.ink : palette.background))
                ctx.stroke(d, with: .color(palette.ink), style: StrokeStyle(lineWidth: thinW, lineCap: .round, lineJoin: .round))
            }

            let t = CGFloat(max(0, min(1, progress)))

            switch phase {
            case .syncing:
                // Paired 30° isometric Mac (back-left) & iPhone (front-right) slabs + arched sync bridge
                let macLift = 2.0 + t * 3.5
                let phoneLift = 2.0 + (1.0 - t) * 3.5
                drawSlab(u0: -32, v0: -22, u1: -4, v1: 2, zBottom: -14, zTop: -6 + macLift, r: 4.5, solidBevel: true)
                drawSlab(u0: 6, v0: 4, u1: 30, v1: 26, zBottom: -14, zTop: -6 + phoneLift, r: 4.5, solidBevel: true)

                if !isCompact {
                    // Subtle ruled screen lines on Mac slab
                    var lines = Path()
                    lines.move(to: pt(-24, -14, -6 + macLift))
                    lines.addLine(to: pt(-11, -14, -6 + macLift))
                    lines.move(to: pt(-24, -7, -6 + macLift))
                    lines.addLine(to: pt(-14, -7, -6 + macLift))
                    ctx.stroke(lines, with: .color(palette.ink.opacity(0.55)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))
                }

                // Overhead isometric sync bridge arc
                let pA = pt(-16, -10, -2 + macLift)
                let pB = pt(18, 15, -2 + phoneLift)
                let ctrl = CGPoint(x: (pA.x + pB.x) * 0.5 + 5 * scale, y: min(pA.y, pB.y) - 24 * scale)

                var arc = Path()
                arc.move(to: pA)
                arc.addQuadCurve(to: pB, control: ctrl)
                ctx.stroke(
                    arc,
                    with: .color(palette.ink.opacity(0.88)),
                    style: StrokeStyle(lineWidth: lw * 0.95, lineCap: .round, dash: [4.2 * scale, 3.4 * scale])
                )

                // Traveling sync diamond packet along quadratic bezier
                let inv = 1.0 - t
                let px = inv * inv * pA.x + 2 * inv * t * ctrl.x + t * t * pB.x
                let py = inv * inv * pA.y + 2 * inv * t * ctrl.y + t * t * pB.y
                drawDiamond(at: CGPoint(x: px, y: py), radius: (isCompact ? 6.2 : 5.2) * scale, filled: true)

                if !isCompact {
                    drawDiamond(at: pt(-28, -18, 16), radius: 3.4 * scale, filled: false)
                }

            case .synced:
                // Stacked 30° isometric synced workspace slabs + raised bold checkmark & radial burst ticks
                drawSlab(u0: -28, v0: -24, u1: 28, v1: 24, zBottom: -18, zTop: -9, r: 5.5, solidBevel: true)
                drawSlab(u0: -22, v0: -18, u1: 22, v1: 18, zBottom: -5, zTop: 4 + t * 2.5, r: 5.0, solidBevel: true)

                let topZ: CGFloat = 4 + t * 2.5
                var check = Path()
                check.move(to: pt(-10, 1, topZ))
                check.addLine(to: pt(-2, 9, topZ))
                check.addLine(to: pt(12, -8, topZ))
                ctx.stroke(check, with: .color(palette.ink), style: StrokeStyle(lineWidth: lw * 1.45, lineCap: .round, lineJoin: .round))

                if !isCompact {
                    // Radial celebratory burst ticks at upper crest
                    let crest = pt(0, -14, topZ + 12)
                    var ticks = Path()
                    for deg in [-135.0, -90.0, -45.0] {
                        let rad = deg * .pi / 180.0
                        let dx = CGFloat(cos(rad))
                        let dy = CGFloat(sin(rad))
                        ticks.move(to: CGPoint(x: crest.x + dx * 6 * scale, y: crest.y + dy * 6 * scale))
                        ticks.addLine(to: CGPoint(x: crest.x + dx * 13 * scale, y: crest.y + dy * 13 * scale))
                    }
                    ctx.stroke(ticks, with: .color(palette.ink.opacity(0.85)), style: StrokeStyle(lineWidth: thinW, lineCap: .round))
                    drawDiamond(at: pt(26, -16, 12), radius: 3.4 * scale, filled: false)
                }

            case .offline:
                // Local vault slab on bottom + hovering detached dashed cloud plate above
                drawSlab(u0: -28, v0: -22, u1: 28, v1: 22, zBottom: -18, zTop: -8, r: 5.5, solidBevel: true)

                // Detached dashed cloud plate hovering above
                let cloudZ: CGFloat = 10 + t * 4.0
                let cloudPlate = roundedPlate(u0: -22, v0: -16, u1: 22, v1: 16, z: cloudZ, r: 5.0)
                ctx.fill(cloudPlate, with: .color(palette.background.opacity(0.65)))
                ctx.stroke(
                    cloudPlate,
                    with: .color(palette.ink),
                    style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round, dash: [4.5 * scale, 3.8 * scale])
                )

                // Crisp queued slash / offline mark on top plate
                var slash = Path()
                slash.move(to: pt(-8, -6, cloudZ))
                slash.addLine(to: pt(8, 6, cloudZ))
                slash.move(to: pt(8, -6, cloudZ))
                slash.addLine(to: pt(-8, 6, cloudZ))
                ctx.stroke(slash, with: .color(palette.ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round))

                if !isCompact {
                    drawDiamond(at: pt(-28, -14, 14), radius: 3.2 * scale, filled: false)
                }
            }
        }
    }
}

// MARK: - Rowe Sync Live Activity Widget

struct RoweSyncLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RoweSyncActivityAttributes.self) { context in
            let palette = RoweLiveActivityPalette.forPhase(context.state.phase)
            let seed = context.state.updatedAt.timeIntervalSinceReferenceDate

            // Lock Screen / Notification Banner / StandBy — Pure Thick Colored Background
            HStack(spacing: 14) {
                RoweLiveActivityIsometricArt(
                    phase: context.state.phase,
                    size: 52,
                    isCompact: false,
                    animationSeed: seed
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(statusHeadline(context.state.phase))
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("· \(context.attributes.spaceName)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.76))
                            .lineLimit(1)
                    }

                    Text(context.state.taskTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                statusBadge(context.state.phase, onPureColor: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(palette.background)
            .activityBackgroundTint(palette.background)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let palette = RoweLiveActivityPalette.forPhase(context.state.phase)
            let seed = context.state.updatedAt.timeIntervalSinceReferenceDate

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RoweLiveActivityIsometricArt(
                        phase: context.state.phase,
                        size: 42,
                        isCompact: false,
                        animationSeed: seed
                    )
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    statusBadge(context.state.phase, onPureColor: false)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(statusHeadline(context.state.phase))
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("· \(context.attributes.spaceName)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        Text(context.state.taskTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(palette.background)
                    )
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                RoweLiveActivityIsometricArt(
                    phase: context.state.phase,
                    size: 24,
                    isCompact: true,
                    animationSeed: seed
                )
            } compactTrailing: {
                Image(systemName: compactSymbol(context.state.phase))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(palette.background))
            } minimal: {
                RoweLiveActivityIsometricArt(
                    phase: context.state.phase,
                    size: 24,
                    isCompact: true,
                    animationSeed: seed
                )
            }
            .keylineTint(palette.keyline)
        }
    }

    private func statusHeadline(_ phase: RoweSyncActivityAttributes.SyncPhase) -> String {
        switch phase {
        case .syncing: "Syncing to Mac"
        case .synced: "Synced across devices"
        case .offline: "Saved locally"
        }
    }

    private func compactSymbol(_ phase: RoweSyncActivityAttributes.SyncPhase) -> String {
        switch phase {
        case .syncing: "arrow.triangle.2.circlepath"
        case .synced: "checkmark"
        case .offline: "icloud.slash"
        }
    }

    private func statusBadge(_ phase: RoweSyncActivityAttributes.SyncPhase, onPureColor: Bool) -> some View {
        let palette = RoweLiveActivityPalette.forPhase(phase)
        return HStack(spacing: 4) {
            Image(systemName: compactSymbol(phase))
                .font(.system(size: 11, weight: .bold))
            Text(phase == .syncing ? "Sync" : (phase == .synced ? "Done" : "Queued"))
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(onPureColor ? palette.badgeSurface : palette.background)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                )
        )
    }
}
