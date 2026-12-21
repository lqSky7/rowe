import SwiftUI

/// A die-cut Rowe collectible: baked poses keep a full shelf of mascots inexpensive.
/// All geometry is drawn at the requested size, including the tiny "worn" avatar.
struct RoweAchievementArtwork: View {
    let badgeID: String
    let size: CGFloat
    let isUnlocked: Bool

    private var finish: RoweBadgeFinish { RoweBadgeFinish(id: badgeID) }

    var body: some View {
        let finish = finish
        let medallion = RoweSealShape(lobes: finish.lobes, depth: finish.depth, phase: finish.phase)
        ZStack {
            // A real contour, rather than a square icon tile. The white edge reads as a sticker.
            medallion.fill(.white)
            medallion.inset(by: size * 0.027).fill(
                LinearGradient(colors: [finish.light, finish.body, finish.ink], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            medallion.inset(by: size * 0.069).strokeBorder(.white.opacity(0.82), lineWidth: max(1, size * 0.009))
            Circle()
                .fill(RadialGradient(colors: [finish.light, finish.body], center: .topLeading, startRadius: 0, endRadius: size * 0.82))
                .frame(width: size * 0.73, height: size * 0.73)
            if size > 42 {
                Circle().strokeBorder(finish.ink.opacity(0.39), style: StrokeStyle(lineWidth: size * 0.012, lineCap: .round, dash: [size * 0.021, size * 0.036]))
                    .frame(width: size * 0.78, height: size * 0.78)
            }
            // Actual app mascot geometry, not an emoji or a raster copy of the reference.
            BloubMascotView(state: finish.pose, expression: finish.expression, shape: finish.shape, style: .plush,
                            color: finish.ink, size: size * 0.68, frozenAt: finish.pose.previewPoseTime,
                            reducedMotion: true, interactive: false)
                .rotationEffect(.degrees(finish.tilt))
                .offset(y: -size * 0.015)
                .allowsHitTesting(false)
            if size >= 52 {
                // Little enamel tabs make later milestones recognisable even without colour.
                if finish.tier > 0 {
                    HStack(spacing: size * 0.017) {
                        ForEach(0..<finish.tier, id: \.self) { _ in
                            Capsule().fill(finish.ink)
                                .overlay(Capsule().strokeBorder(.white, lineWidth: max(1, size * 0.008)))
                                .frame(width: size * 0.052, height: size * 0.115)
                        }
                    }
                    .rotationEffect(.degrees(12)).offset(x: -size * 0.20, y: size * 0.33)
                }
                Image(systemName: finish.symbol)
                    .font(.system(size: size * 0.104, weight: .black, design: .rounded))
                    .foregroundStyle(finish.ink)
                    .frame(width: size * 0.235, height: size * 0.19)
                    .background(.white.opacity(0.96), in: Capsule())
                    .overlay(Capsule().strokeBorder(finish.ink.opacity(0.24), lineWidth: 0.9))
                    .rotationEffect(.degrees(-9))
                    .offset(x: size * 0.25, y: size * 0.27)
                FourPointGlint().fill(.white)
                    .frame(width: size * 0.09, height: size * 0.13)
                    .offset(x: -size * 0.27, y: -size * 0.26)
                if finish.tier > 0 {
                    FourPointGlint().fill(.white.opacity(0.88))
                        .frame(width: size * 0.045, height: size * 0.068)
                        .offset(x: -size * 0.19, y: -size * 0.31)
                }
            }
        }
        .frame(width: size, height: size)
        .saturation(isUnlocked ? 1 : 0)
        .opacity(isUnlocked ? 1 : 0.43)
        .shadow(color: .black.opacity(isUnlocked ? 0.12 : 0.035), radius: max(1, size * 0.016), x: 0, y: max(1, size * 0.018))
        .accessibilityHidden(true)
    }
}

struct RoweBadgeFinish {
    let light: Color
    let body: Color
    let ink: Color
    let symbol: String
    let shape: BloubShapeId
    let pose: BloubStateId
    let expression: BloubExpressionId
    let lobes: Int
    let depth: CGFloat
    let phase: CGFloat
    let tilt: Double
    let tier: Int

    init(id: String) {
        let bits = id.split(separator: ".")
        let amount = Int(bits.last ?? "") ?? 1
        tier = amount >= 15 ? 2 : (amount >= 5 ? 1 : 0)
        // Stable keys; do not use Swift's process-randomized hashValue for artwork.
        let category = String(bits.first ?? "").lowercased()
        let colors: (String, String, String)
        switch category {
        case "notes", "writing":
            colors = ("FFF2A8", "FFBC55", "A54B0C"); symbol = "pencil"; shape = .pebble
            pose = [.thinking, .wink, .orbit][tier]; lobes = 11
        case "tasks":
            colors = ("E7FF9D", "AAE975", "397B46"); symbol = "checkmark"; shape = .squircle
            pose = [.wide, .play, .burst][tier]; lobes = 7
        case "pins", "pinboard":
            colors = ("FFE1F1", "FF80B7", "9C306F"); symbol = "pin.fill"; shape = .droplet
            pose = [.wink, .notify, .swirl][tier]; lobes = 9
        case "habits":
            colors = ("C0FDFA", "79D9E6", "286B8A"); symbol = "flame.fill"; shape = .cloud
            pose = [.idle, .wide, .comet][tier]; lobes = 6
        case "classes":
            colors = ("E6DEFF", "B39DF9", "6247A8"); symbol = "graduationcap.fill"; shape = .diamond
            pose = [.thinking, .orbit, .burst][tier]; lobes = 8
        default:
            colors = ("FFE7AD", "F6B360", "A75C1F"); symbol = "star.fill"; shape = .circle
            pose = .wink; lobes = 10
        }
        light = Color(roweMicroHex: colors.0)
        body = Color(roweMicroHex: colors.1)
        ink = Color(roweMicroHex: colors.2)
        expression = [.curious, .happy, .proud][tier]
        depth = [0.055, 0.085, 0.11][tier]
        phase = [.pi / 2, .pi / 4, .pi][tier]
        tilt = [-7, 6, -4][tier]
    }
}

private struct RoweSealShape: InsettableShape {
    let lobes: Int
    let depth: CGFloat
    let phase: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = max(0, min(rect.width, rect.height) / 2 - insetAmount)
        var path = Path()
        for i in 0...168 {
            let theta = 2 * CGFloat.pi * CGFloat(i) / 168
            let wave = 0.5 + 0.5 * cos(CGFloat(lobes) * theta + phase)
            let radius = r * (1 - depth + depth * wave)
            let point = CGPoint(x: rect.midX + cos(theta) * radius, y: rect.midY + sin(theta) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct FourPointGlint: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: CGPoint(x: rect.midX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY), control: CGPoint(x: rect.midX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.midY))
        return path
    }
}
