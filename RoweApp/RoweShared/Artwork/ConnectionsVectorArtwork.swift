import SwiftUI
import RoweCore

/// Pure monochrome isometric vector hero artwork for the Connections hub (macOS & iOS).
public struct ConnectionsHeroArtwork: View {
    public var accentColor: Color
    public var isPaused: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(accentColor: Color = .primary, isPaused: Bool = false) {
        self.accentColor = accentColor
        self.isPaused = isPaused
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )

            RoweIsometricArtwork(kind: .connections, size: 88, isPaused: isPaused)
        }
    }
}

/// Pure monochrome isometric badge for MCP vs API connections (macOS & iOS).
public struct ConnectionKindVectorBadge: View {
    public let kind: ConnectionKind
    public var accentColor: Color
    public var size: CGFloat
    public var isPaused: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(kind: ConnectionKind, accentColor: Color = .primary, size: CGFloat = 42, isPaused: Bool = true) {
        self.kind = kind
        self.accentColor = accentColor
        self.size = size
        self.isPaused = isPaused
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )

            RoweIsometricArtwork(
                kind: kind == .mcp ? .mcpNode : .apiNode,
                size: size * 0.92,
                isPaused: isPaused
            )
        }
        .frame(width: size, height: size)
    }
}

/// Ultra-thin, minimal vector stationery pattern overlay (Dots, Lines, Grid, Cross) for document paper surfaces.
public struct RowePaperPatternOverlay: View {
    public let pattern: PaperPattern
    public var inkColor: Color
    public var spacing: CGFloat
    public var opacityBoost: Double

    public init(
        pattern: PaperPattern,
        inkColor: Color = .primary,
        spacing: CGFloat = 24,
        opacityBoost: Double = 1.0
    ) {
        self.pattern = pattern
        self.inkColor = inkColor
        self.spacing = spacing
        self.opacityBoost = opacityBoost
    }

    private static let tileCache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 64
        return c
    }()

    public var body: some View {
        if pattern != .none, let tile = Self.cachedTile(pattern: pattern, spacing: spacing, opacityBoost: opacityBoost) {
            Rectangle()
                .fill(ImagePaint(image: Image(decorative: tile, scale: 1.0).renderingMode(.template), scale: 1.0))
                .foregroundStyle(inkColor)
                .allowsHitTesting(false)
        }
    }

    private static func cachedTile(pattern: PaperPattern, spacing: CGFloat, opacityBoost: Double) -> CGImage? {
        let step = max(8, Int(round(spacing)))
        let key = "\(pattern.rawValue)-\(step)-\(Int(round(opacityBoost * 100)))" as NSString
        if let hit = tileCache.object(forKey: key) {
            return hit
        }

        let size = CGSize(width: step, height: step)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: step,
            height: step,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let baseAlpha = min(0.32, 0.11 * opacityBoost)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: min(0.40, 0.18 * opacityBoost)))
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: baseAlpha))

        switch pattern {
        case .none:
            break
        case .dots:
            let dotR = max(0.7, min(1.05, CGFloat(step) * 0.042))
            let cx = CGFloat(step) * 0.5
            let cy = CGFloat(step) * 0.5
            ctx.fillEllipse(in: CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2))
        case .lines:
            ctx.setLineWidth(0.55)
            ctx.move(to: CGPoint(x: 0, y: CGFloat(step) - 0.5))
            ctx.addLine(to: CGPoint(x: size.width, y: CGFloat(step) - 0.5))
            ctx.strokePath()
        case .grid:
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: baseAlpha * 0.9))
            ctx.setLineWidth(0.55)
            ctx.move(to: CGPoint(x: CGFloat(step) - 0.5, y: 0))
            ctx.addLine(to: CGPoint(x: CGFloat(step) - 0.5, y: size.height))
            ctx.move(to: CGPoint(x: 0, y: CGFloat(step) - 0.5))
            ctx.addLine(to: CGPoint(x: size.width, y: CGFloat(step) - 0.5))
            ctx.strokePath()
        case .crosshair:
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: baseAlpha * 1.25))
            ctx.setLineWidth(0.6)
            ctx.setLineCap(.round)
            let arm = max(1.6, min(2.6, CGFloat(step) * 0.10))
            let cx = CGFloat(step) * 0.5
            let cy = CGFloat(step) * 0.5
            ctx.move(to: CGPoint(x: cx - arm, y: cy))
            ctx.addLine(to: CGPoint(x: cx + arm, y: cy))
            ctx.move(to: CGPoint(x: cx, y: cy - arm))
            ctx.addLine(to: CGPoint(x: cx, y: cy + arm))
            ctx.strokePath()
        }

        guard let img = ctx.makeImage() else { return nil }
        tileCache.setObject(img, forKey: key)
        return img
    }
}

