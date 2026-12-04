import SwiftUI
import RoweCore

/// Pure monochrome isometric vector hero artwork for the Connections hub (macOS & iOS).
public struct ConnectionsHeroArtwork: View {
    public var accentColor: Color
    @Environment(\.colorScheme) private var colorScheme

    public init(accentColor: Color = .primary) {
        self.accentColor = accentColor
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
                )

            RoweIsometricArtwork(kind: .connections, size: 88)
        }
    }
}

/// Pure monochrome isometric badge for MCP vs API connections (macOS & iOS).
public struct ConnectionKindVectorBadge: View {
    public let kind: ConnectionKind
    public var accentColor: Color
    public var size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    public init(kind: ConnectionKind, accentColor: Color = .primary, size: CGFloat = 42) {
        self.kind = kind
        self.accentColor = accentColor
        self.size = size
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
                size: size * 0.92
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

    public var body: some View {
        if pattern != .none {
            Canvas { ctx, size in
                let step = max(8, spacing)
                let baseAlpha = min(0.32, 0.11 * opacityBoost)
                let strokeStyle = StrokeStyle(lineWidth: 0.55)

                switch pattern {
                case .none:
                    break
                case .dots:
                    let dotR: CGFloat = max(0.7, min(1.05, step * 0.042))
                    let dotColor = inkColor.opacity(min(0.40, 0.18 * opacityBoost))
                    var y = step * 0.6
                    while y < size.height {
                        var x = step * 0.6
                        while x < size.width {
                            let rect = CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2)
                            ctx.fill(Path(ellipseIn: rect), with: .color(dotColor))
                            x += step
                        }
                        y += step
                    }
                case .lines:
                    var path = Path()
                    var y = step
                    while y < size.height {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        y += step
                    }
                    ctx.stroke(path, with: .color(inkColor.opacity(baseAlpha)), style: strokeStyle)
                case .grid:
                    var path = Path()
                    var x = step
                    while x < size.width {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                        x += step
                    }
                    var y = step
                    while y < size.height {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        y += step
                    }
                    ctx.stroke(path, with: .color(inkColor.opacity(baseAlpha * 0.9)), style: strokeStyle)
                case .crosshair:
                    let arm: CGFloat = max(1.6, min(2.6, step * 0.10))
                    var path = Path()
                    var y = step * 0.6
                    while y < size.height {
                        var x = step * 0.6
                        while x < size.width {
                            path.move(to: CGPoint(x: x - arm, y: y))
                            path.addLine(to: CGPoint(x: x + arm, y: y))
                            path.move(to: CGPoint(x: x, y: y - arm))
                            path.addLine(to: CGPoint(x: x, y: y + arm))
                            x += step
                        }
                        y += step
                    }
                    ctx.stroke(path, with: .color(inkColor.opacity(baseAlpha * 1.25)), style: StrokeStyle(lineWidth: 0.6, lineCap: .round))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

