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

            RoweIsometricArtwork(kind: .connections, size: 78)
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
                size: size * 0.82
            )
        }
        .frame(width: size, height: size)
    }
}
