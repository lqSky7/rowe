import SwiftUI

/// In-memory GPU texture cache for deterministic die-cut achievement badges.
/// Rendering each badge once into a crisp 2x `CGImage` eliminates per-frame vector
/// `BloubMascotView` Canvas draws and offscreen shadow passes during sheet drags and scrolls.
@MainActor
private final class RoweAchievementArtworkCache {
    static let shared = RoweAchievementArtworkCache()

    private final class Box: NSObject {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 64
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()

    static let compactCanonicalSize: CGFloat = 60
    static let compactPadding: CGFloat = 4
    static let detailedCanonicalSize: CGFloat = 180
    static let detailedPadding: CGFloat = 10

    func image(badgeID: String, isUnlocked: Bool, compact: Bool) -> CGImage? {
        let key = "\(badgeID)|\(isUnlocked ? 1 : 0)|\(compact ? 0 : 1)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.image
        }
        let canonical = compact ? Self.compactCanonicalSize : Self.detailedCanonicalSize
        let pad = compact ? Self.compactPadding : Self.detailedPadding
        let view = RoweAchievementVectorArtwork(badgeID: badgeID, size: canonical, isUnlocked: isUnlocked)
            .padding(pad)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cg = renderer.cgImage else { return nil }
        cache.setObject(Box(cg), forKey: key, cost: cg.bytesPerRow * cg.height)
        return cg
    }
}

/// A die-cut Rowe collectible: cached as a crisp 2x texture so dragging the badge
/// cabinet, swiping the carousel, and scrolling the sticker book reuse the same raster.
struct RoweAchievementArtwork: View {
    let badgeID: String
    let size: CGFloat
    let isUnlocked: Bool

    var body: some View {
        let compact = size <= RoweAchievementArtworkCache.compactCanonicalSize
        if let cg = RoweAchievementArtworkCache.shared.image(
            badgeID: badgeID,
            isUnlocked: isUnlocked,
            compact: compact
        ) {
            let canonical = compact
                ? RoweAchievementArtworkCache.compactCanonicalSize
                : RoweAchievementArtworkCache.detailedCanonicalSize
            let pad = compact
                ? RoweAchievementArtworkCache.compactPadding
                : RoweAchievementArtworkCache.detailedPadding
            let ratio = (canonical + pad * 2) / canonical
            Image(decorative: cg, scale: 2.0)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size * ratio, height: size * ratio)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            RoweAchievementVectorArtwork(badgeID: badgeID, size: size, isUnlocked: isUnlocked)
        }
    }
}

private struct RoweAchievementVectorArtwork: View {
    let badgeID: String
    let size: CGFloat
    let isUnlocked: Bool

    private var finish: RoweBadgeFinish { RoweBadgeFinish(id: badgeID) }

    var body: some View {
        let finish = finish
        let medallion = RoweStickerContour(motif: finish.motif, tier: finish.tier)
        ZStack {
            // A real contour, rather than a square icon tile. The white edge reads as a sticker.
            medallion.fill(.white)
            medallion.inset(by: size * 0.027).fill(
                LinearGradient(colors: [finish.light, finish.body, finish.ink], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            medallion.inset(by: size * 0.069).strokeBorder(.white.opacity(0.82), lineWidth: max(1, size * 0.009))
            if finish.tier == 3 {
                medallion.inset(by: size * 0.047)
                    .strokeBorder(AngularGradient(colors: [.yellow, .white, .orange, .white, .yellow], center: .center),
                                  lineWidth: size * 0.032)
            }
            // Etched costume detail follows the silhouette, not a common circle.
            medallion.inset(by: size * 0.105)
                .strokeBorder(finish.ink.opacity(0.26), lineWidth: max(0.7, size * 0.009))
            if size >= 64 {
                ArtSeam(motif: finish.motif).stroke(finish.ink.opacity(0.48),
                    style: StrokeStyle(lineWidth: size * 0.019, lineCap: .round, lineJoin: .round))
            }
            // Actual app mascot geometry, not an emoji or a raster copy of the reference.
            BloubMascotView(state: finish.pose, expression: finish.expression, shape: finish.shape, style: .plush,
                            color: finish.mascot, size: size * 0.78, frozenAt: finish.pose.previewPoseTime,
                            reducedMotion: true, interactive: false)
                .rotationEffect(.degrees(finish.tilt))
                .offset(x: finish.faceX * size, y: finish.faceY * size)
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
                Image(systemName: finish.prop)
                    .font(.system(size: size * 0.145, weight: .black, design: .rounded))
                    .foregroundStyle(finish.ink)
                    .frame(width: size * 0.25, height: size * 0.23)
                    .background(.white.opacity(0.96), in: Capsule())
                    .overlay(Capsule().strokeBorder(finish.ink.opacity(0.24), lineWidth: 0.9))
                    .rotationEffect(.degrees(-9))
                    .offset(x: size * 0.23, y: size * 0.25)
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
    let mascot: Color
    let motif: RoweStickerMotif
    let prop: String
    let faceX: CGFloat
    let faceY: CGFloat
    let shape: BloubShapeId
    let pose: BloubStateId
    let expression: BloubExpressionId
    let tilt: Double
    let tier: Int

    init(id: String) {
        let bits = id.split(separator: ".")
        let amount = Int(bits.last ?? "") ?? 1
        tier = amount >= 30 ? 3 : (amount >= 15 ? 2 : (amount >= 5 ? 1 : 0))
        // Stable keys; do not use Swift's process-randomized hashValue for artwork.
        let category = String(bits.first ?? "").lowercased()
        let colors: (String, String, String)
        switch category {
        case "notes", "writing":
            colors = ("FFF2A8", "FFBC55", "A54B0C"); motif = .paper; shape = .pebble
            prop = ["pencil", "bookmark.fill", "text.book.closed.fill", "pencil.tip"][tier]; faceX = -0.015; faceY = 0.018
            pose = [.idle, .wink, .wide, .notify][tier]
        case "tasks":
            colors = ("E7FF9D", "AAE975", "397B46"); motif = .task; shape = .squircle
            prop = ["checkmark", "checkmark.shield.fill", "crown.fill", "trophy.fill"][tier]; faceX = 0; faceY = 0.01
            pose = [.wide, .idle, .wink, .wide][tier]
        case "pins", "pinboard":
            colors = ("FFE1F1", "FF80B7", "9C306F"); motif = .pin; shape = .droplet
            prop = ["pin.fill", "flag.fill", "camera.fill", "archivebox.fill"][tier]; faceX = 0; faceY = -0.038
            pose = [.wink, .notify, .idle, .wide][tier]
        case "habits":
            colors = ("C0FDFA", "79D9E6", "286B8A"); motif = .habit; shape = .cloud
            prop = ["leaf.fill", "flame.fill", "sun.max.fill", "moon.stars.fill"][tier]; faceX = 0; faceY = 0.035
            pose = [.idle, .wide, .notify, .wink][tier]
        case "classes":
            colors = ("E6DEFF", "B39DF9", "6247A8"); motif = .classroom; shape = .diamond
            prop = ["graduationcap.fill", "building.columns.fill", "book.fill", "rosette"][tier]; faceX = 0; faceY = 0.025
            pose = [.wide, .wink, .idle, .notify][tier]
        default:
            colors = ("FFE7AD", "F6B360", "A75C1F"); motif = .habit; shape = .circle
            prop = "star.fill"; faceX = 0; faceY = 0
            pose = .wink
        }
        // Contrast the character with its backing, especially in the small tray.
        let accents = ["FF884C", "56CB94", "FF567F", "52B4FF", "9366ED"]
        mascot = Color(roweMicroHex: tier == 3 ? "FFD456" : accents[motif.rawValue])
        light = Color(roweMicroHex: colors.0)
        body = Color(roweMicroHex: colors.1)
        ink = Color(roweMicroHex: colors.2)
        expression = [.curious, .happy, .excited, .surprised][tier]
        tilt = [-7, 6, -4, 8][tier]
    }
}

enum RoweStickerMotif: Int, CaseIterable, Sendable { case paper, task, pin, habit, classroom }

/// Original die-cut paths. The outline alone identifies the theme at thumbnail
/// scale; tiers change the object, not merely its tint. Coordinates are 0...100.
private struct RoweStickerContour: InsettableShape {
    let motif: RoweStickerMotif
    let tier: Int
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    private var outline: [(CGFloat, CGFloat)] {
        switch (motif, tier) {
        case (.paper, 3): return [(4,25),(19,7),(82,6),(96,22),(92,77),(51,99),(8,78)]
        case (.task, 3): return [(3,15),(20,17),(22,5),(78,5),(80,17),(97,15),(93,46),(76,58),(62,71),(64,82),(79,87),(78,97),(22,97),(21,87),(36,82),(38,71),(24,58),(7,46)]
        case (.pin, 3): return [(2,24),(31,22),(42,9),(84,10),(94,20),(99,78),(90,91),(16,95),(5,88)]
        case (.habit, 3): return [(2,50),(13,30),(31,18),(50,2),(69,18),(87,30),(98,50),(87,70),(69,82),(50,98),(31,82),(13,70)]
        case (.classroom, 3): return [(4,40),(12,16),(35,5),(65,5),(88,16),(96,40),(89,63),(77,70),(86,98),(50,86),(14,98),(23,70),(11,63)]
        case (.paper, 0): return [(12,7),(64,4),(92,31),(88,92),(9,97),(5,21)]
        case (.paper, 1): return [(15,8),(79,3),(89,13),(92,97),(60,83),(22,98),(9,23)]
        case (.paper, _): return [(9,6),(84,4),(95,14),(94,28),(85,32),(87,74),(96,80),(92,95),(18,96),(6,87),(6,74),(14,69),(13,27),(3,20)]
        case (.task, 0): return [(8,20),(87,9),(97,23),(92,40),(84,46),(93,54),(96,74),(86,84),(11,95),(3,79),(11,65),(4,59),(2,35)]
        case (.task, 1): return [(8,20),(45,4),(57,4),(94,18),(89,63),(76,82),(50,98),(27,86),(13,71),(6,43)]
        case (.task, _): return [(3,21),(28,38),(49,3),(68,36),(95,14),(88,85),(78,94),(21,94),(12,86)]
        case (.pin, 0): return [(8,23),(24,8),(45,3),(70,6),(87,19),(95,39),(91,60),(73,78),(47,99),(31,77),(13,61),(4,42)]
        case (.pin, 1): return [(12,8),(24,6),(31,14),(63,7),(93,20),(75,46),(94,62),(64,71),(34,65),(31,91),(24,97),(14,93),(7,21)]
        case (.pin, _): return [(7,24),(26,22),(34,8),(63,7),(73,20),(91,23),(97,35),(96,81),(85,93),(15,93),(4,83),(3,40)]
        case (.habit, 0): return [(7,62),(10,30),(34,18),(57,22),(76,6),(97,3),(92,39),(79,56),(81,73),(70,91),(51,98),(26,94),(11,81)]
        case (.habit, 1): return [(5,64),(12,42),(27,26),(28,43),(48,22),(60,2),(76,22),(79,39),(89,29),(96,55),(94,76),(80,92),(58,98),(31,96),(14,84)]
        case (.habit, _): return [(51,1),(62,14),(80,7),(84,25),(98,31),(90,46),(99,60),(82,70),(82,89),(63,88),(51,99),(39,88),(20,94),(18,76),(2,67),(10,50),(2,37),(18,28),(19,10),(39,15)]
        case (.classroom, 0): return [(1,34),(48,8),(57,8),(97,32),(94,66),(88,75),(80,67),(84,49),(78,51),(77,76),(53,92),(27,83),(18,73),(17,49)]
        case (.classroom, 1): return [(5,30),(47,5),(55,5),(96,29),(91,38),(86,39),(84,77),(94,82),(92,93),(8,94),(5,84),(15,77),(15,40),(5,40)]
        case (.classroom, _): return [(4,14),(25,7),(49,18),(75,5),(95,12),(97,83),(75,86),(53,97),(30,89),(7,92)]
        }
    }

    // Build the twenty original contours once rather than allocating points and
    // rebuilding every curve for every border at every fractional drag size.
    private static let unitContours: [Path] = RoweStickerMotif.allCases.flatMap { motif in
        (0..<4).map { tier in RoweStickerContour(motif: motif, tier: tier).unitPath() }
    }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let transform = CGAffineTransform(a: max(0, box.width), b: 0, c: 0, d: max(0, box.height),
                                          tx: box.minX, ty: box.minY)
        return Self.unitContours[motif.rawValue * 4 + min(max(0, tier), 3)].applying(transform)
    }

    private func unitPath() -> Path {
        let p = outline.map { CGPoint(x: $0.0 / 100, y: $0.1 / 100) }
        guard !p.isEmpty else { return Path() }
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + t * (b.x-a.x), y: a.y + t * (b.y-a.y))
        }
        var path = Path()
        for i in p.indices {
            let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i+1) % p.count]
            let enter = mix(b, a, 0.23), exit = mix(b, c, 0.23)
            if i == 0 { path.move(to: enter) } else { path.addLine(to: enter) }
            path.addQuadCurve(to: exit, control: b)
        }
        path.closeSubpath()
        return path
    }
}

private struct ArtSeam: Shape {
    let motif: RoweStickerMotif
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)]
        switch motif {
        case .paper: points = [(0.63,0.12),(0.65,0.32),(0.85,0.31)]
        case .task: points = [(0.23,0.69),(0.31,0.76),(0.48,0.61)]
        case .pin: points = [(0.26,0.22),(0.39,0.16),(0.50,0.16)]
        case .habit: points = [(0.55,0.30),(0.66,0.23),(0.72,0.16)]
        case .classroom: points = [(0.18,0.37),(0.49,0.50),(0.83,0.36)]
        }
        var p = Path()
        for (i, pt) in points.enumerated() {
            let v = CGPoint(x: rect.minX + rect.width * pt.0, y: rect.minY + rect.height * pt.1)
            if i == 0 { p.move(to: v) } else { p.addLine(to: v) }
        }
        return p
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
