import SwiftUI

// MARK: - Bespoke GlassGlow Vector Shapes (Shared between Onboarding & Settings)

/// Layered editorial document cards with a floating star accent — represents "Documents That Feel Alive".
public struct RoweDocumentsMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100.0
        let ox = rect.midX - 50.0 * s
        let oy = rect.midY - 50.0 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

        var p = Path()
        // Back tilted card outline
        p.addRoundedRect(
            in: CGRect(x: ox + 26 * s, y: oy + 12 * s, width: 52 * s, height: 64 * s),
            cornerSize: CGSize(width: 10 * s, height: 10 * s)
        )
        // Front primary page card
        p.addRoundedRect(
            in: CGRect(x: ox + 16 * s, y: oy + 22 * s, width: 54 * s, height: 66 * s),
            cornerSize: CGSize(width: 11 * s, height: 11 * s)
        )
        // Editorial headline & ruled lines inside front card
        p.move(to: pt(26, 40))
        p.addLine(to: pt(52, 40))
        p.move(to: pt(26, 52))
        p.addLine(to: pt(58, 52))
        p.move(to: pt(26, 63))
        p.addLine(to: pt(48, 63))
        // Four-point editorial sparkle at top-right
        p.move(to: pt(80, 14))
        p.addQuadCurve(to: pt(90, 24), control: pt(81, 23))
        p.addQuadCurve(to: pt(80, 34), control: pt(81, 25))
        p.addQuadCurve(to: pt(70, 24), control: pt(79, 25))
        p.addQuadCurve(to: pt(80, 14), control: pt(79, 23))
        p.closeSubpath()
        return p
    }
}

/// Zero-knowledge cryptographic shield with clean keyhole — represents "Zero-Knowledge Locked Notes".
public struct RoweVaultLockMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100.0
        let ox = rect.midX - 50.0 * s
        let oy = rect.midY - 50.0 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

        var p = Path()
        // Sculpted shield silhouette
        p.move(to: pt(50, 10))
        p.addCurve(to: pt(84, 24), control1: pt(64, 10), control2: pt(76, 18))
        p.addLine(to: pt(84, 48))
        p.addCurve(to: pt(50, 90), control1: pt(84, 70), control2: pt(68, 84))
        p.addCurve(to: pt(16, 48), control1: pt(32, 84), control2: pt(16, 70))
        p.addLine(to: pt(16, 24))
        p.addCurve(to: pt(50, 10), control1: pt(24, 18), control2: pt(36, 10))
        p.closeSubpath()

        // Inner padlock shackle & keyhole
        p.addArc(
            center: pt(50, 44),
            radius: 10 * s,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addRoundedRect(
            in: CGRect(x: ox + 36 * s, y: oy + 44 * s, width: 28 * s, height: 22 * s),
            cornerSize: CGSize(width: 6 * s, height: 6 * s)
        )
        p.addEllipse(in: CGRect(x: ox + 46.5 * s, y: oy + 50.5 * s, width: 7 * s, height: 7 * s))
        p.move(to: pt(50, 57.5))
        p.addLine(to: pt(50, 62))
        return p
    }
}

/// Concentric calm focus radar rings + rhythmic pulse arc — represents "Permissions & Adaptive Focus".
public struct RoweFocusPermissionsMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100.0
        let ox = rect.midX - 50.0 * s
        let oy = rect.midY - 50.0 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

        var p = Path()
        // Outer open circadian halo
        p.addArc(
            center: pt(50, 50),
            radius: 38 * s,
            startAngle: .degrees(-65),
            endAngle: .degrees(215),
            clockwise: false
        )
        // Secondary calm rhythm arc
        p.move(to: pt(50 + 26 * cos(-20 * .pi / 180), 50 + 26 * sin(-20 * .pi / 180)))
        p.addArc(
            center: pt(50, 50),
            radius: 26 * s,
            startAngle: .degrees(-20),
            endAngle: .degrees(260),
            clockwise: false
        )
        // Inner focus core ring
        p.addEllipse(in: CGRect(x: ox + 39 * s, y: oy + 39 * s, width: 22 * s, height: 22 * s))
        // Subtle chime/beacon dot on outer orbit
        p.addEllipse(in: CGRect(x: ox + 66 * s, y: oy + 14 * s, width: 10 * s, height: 10 * s))
        // Gentle checkmark inside core
        p.move(to: pt(45, 50.5))
        p.addLine(to: pt(49, 54.5))
        p.addLine(to: pt(56, 46.5))
        return p
    }
}

/// Twin orbiting sync arcs around a central node — represents "Your Space, Everywhere" & Account Sync.
public struct RoweSyncOrbitMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100.0
        let ox = rect.midX - 50.0 * s
        let oy = rect.midY - 50.0 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }

        var p = Path()
        // Upper sweeping sync arc
        p.addArc(
            center: pt(50, 50),
            radius: 34 * s,
            startAngle: .degrees(195),
            endAngle: .degrees(345),
            clockwise: false
        )
        // Arrowhead on upper arc
        p.move(to: pt(77, 36))
        p.addLine(to: pt(84, 42))
        p.addLine(to: pt(88, 33))

        // Lower sweeping sync arc
        p.move(to: pt(50 + 34 * cos(15 * .pi / 180), 50 + 34 * sin(15 * .pi / 180)))
        p.addArc(
            center: pt(50, 50),
            radius: 34 * s,
            startAngle: .degrees(15),
            endAngle: .degrees(165),
            clockwise: false
        )
        // Arrowhead on lower arc
        p.move(to: pt(23, 64))
        p.addLine(to: pt(16, 58))
        p.addLine(to: pt(12, 67))

        // Paired device nodes inside
        p.addRoundedRect(
            in: CGRect(x: ox + 30 * s, y: oy + 40 * s, width: 22 * s, height: 16 * s),
            cornerSize: CGSize(width: 4 * s, height: 4 * s)
        )
        p.addRoundedRect(
            in: CGRect(x: ox + 57 * s, y: oy + 37 * s, width: 13 * s, height: 22 * s),
            cornerSize: CGSize(width: 3.5 * s, height: 3.5 * s)
        )
        return p
    }
}

// MARK: - Unified GlassGlow Artwork Component (Onboarding & Settings)

public enum RoweArtworkKind: Hashable, Sendable {
    case welcome
    case documents
    case vaultLock
    case focusPermissions
    case syncOrbit

    @MainActor
    public var palette: GlassGlowPalette {
        switch self {
        case .welcome:
            return RoweOnboardingView.monochromePalette
        case .documents:
            return RoweOnboardingView.paleGreyPeachPalette
        case .vaultLock:
            return RoweOnboardingView.paleGreySkyBluePalette
        case .focusPermissions:
            return GlassGlowPalette(
                Color(red: 0.78, green: 0.84, blue: 0.96),
                Color(red: 0.80, green: 0.90, blue: 0.86),
                Color(red: 0.86, green: 0.80, blue: 0.94)
            )
        case .syncOrbit:
            return RoweOnboardingView.paleSageMistPalette
        }
    }
}

/// Renders any Rowe onboarding or Settings artwork using the pure monochrome isometric vector engine
/// (replacing the former GlassGlow Metal shader artwork everywhere across iOS and macOS).
public struct RoweGlassGlowArtworkView: View {
    public let kind: RoweArtworkKind
    public var size: CGFloat
    public var speed: Double
    public var glow: Double

    public init(
        kind: RoweArtworkKind,
        size: CGFloat = 128,
        speed: Double = 0.72,
        glow: Double = 1.15
    ) {
        self.kind = kind
        self.size = size
        self.speed = speed
        self.glow = glow
    }

    private var isometricKind: RoweIsometricKind {
        switch kind {
        case .welcome: .welcome
        case .documents: .documents
        case .vaultLock: .vaultLock
        case .focusPermissions: .focusPatterns
        case .syncOrbit: .syncOrbit
        }
    }

    public var body: some View {
        RoweIsometricArtwork(kind: isometricKind, size: size)
    }
}

// MARK: - Curated Work & Study Allowlist Presets (Visual Selector)

public struct RoweAllowlistPreset: Identifiable, Hashable, Sendable {
    public var id: String { domain }
    public let name: String
    public let domain: String
    public let icon: String
    public let category: String

    public init(name: String, domain: String, icon: String, category: String) {
        self.name = name
        self.domain = domain
        self.icon = icon
        self.category = category
    }

    public static let all: [RoweAllowlistPreset] = [
        // Engineering & Docs
        RoweAllowlistPreset(name: "GitHub", domain: "github.com", icon: "chevron.left.forwardslash.chevron.right", category: "Engineering"),
        RoweAllowlistPreset(name: "Stack Overflow", domain: "stackoverflow.com", icon: "square.stack.3d.up", category: "Engineering"),
        RoweAllowlistPreset(name: "Swift Docs", domain: "docs.swift.org", icon: "swift", category: "Engineering"),
        RoweAllowlistPreset(name: "Apple Developer", domain: "developer.apple.com", icon: "hammer", category: "Engineering"),
        RoweAllowlistPreset(name: "MDN Web Docs", domain: "developer.mozilla.org", icon: "globe", category: "Engineering"),
        RoweAllowlistPreset(name: "LeetCode", domain: "leetcode.com", icon: "terminal", category: "Engineering"),

        // Study & Research
        RoweAllowlistPreset(name: "arXiv", domain: "arxiv.org", icon: "doc.text.magnifyingglass", category: "Study & Research"),
        RoweAllowlistPreset(name: "Google Scholar", domain: "scholar.google.com", icon: "graduationcap", category: "Study & Research"),
        RoweAllowlistPreset(name: "Overleaf", domain: "overleaf.com", icon: "doc.richtext", category: "Study & Research"),
        RoweAllowlistPreset(name: "Wikipedia", domain: "wikipedia.org", icon: "book.closed", category: "Study & Research"),
        RoweAllowlistPreset(name: "Coursera", domain: "coursera.org", icon: "play.square.stack", category: "Study & Research"),
        RoweAllowlistPreset(name: "Khan Academy", domain: "khanacademy.org", icon: "lightbulb", category: "Study & Research"),

        // Workspace & AI
        RoweAllowlistPreset(name: "Google Docs", domain: "docs.google.com", icon: "doc.text", category: "Workspace & AI"),
        RoweAllowlistPreset(name: "Notion", domain: "notion.so", icon: "square.grid.2x2", category: "Workspace & AI"),
        RoweAllowlistPreset(name: "Figma", domain: "figma.com", icon: "paintbrush", category: "Workspace & AI"),
        RoweAllowlistPreset(name: "Linear", domain: "linear.app", icon: "checklist", category: "Workspace & AI"),
        RoweAllowlistPreset(name: "ChatGPT", domain: "chatgpt.com", icon: "sparkles", category: "Workspace & AI"),
        RoweAllowlistPreset(name: "Claude", domain: "claude.ai", icon: "brain.head.profile", category: "Workspace & AI"),

        // Video (if user wants to always allowlist)
        RoweAllowlistPreset(name: "YouTube (Always Allow)", domain: "youtube.com", icon: "play.rectangle", category: "Media Exceptions"),

        // Popular iOS & Mac Apps
        RoweAllowlistPreset(name: "Discord", domain: "discord", icon: "bubble.left.and.bubble.right", category: "Apps"),
        RoweAllowlistPreset(name: "Slack", domain: "slack", icon: "number", category: "Apps"),
        RoweAllowlistPreset(name: "GoodNotes", domain: "goodnotes", icon: "pencil.and.outline", category: "Apps"),
        RoweAllowlistPreset(name: "Obsidian", domain: "obsidian", icon: "diamond", category: "Apps"),
        RoweAllowlistPreset(name: "Xcode", domain: "xcode", icon: "hammer.fill", category: "Apps"),
        RoweAllowlistPreset(name: "Cursor", domain: "cursor", icon: "chevron.left.forwardslash.chevron.right", category: "Apps")
    ]

    public static func displayName(for domain: String) -> String {
        all.first(where: { $0.domain.caseInsensitiveCompare(domain) == .orderedSame })?.name ?? domain
    }

    public static func icon(for domain: String) -> String {
        all.first(where: { $0.domain.caseInsensitiveCompare(domain) == .orderedSame })?.icon ?? "globe"
    }
}

// MARK: - Editorial Vector Empty-State Illustrations (Bespoke SVG-Style Line Art)

public enum RoweEmptyArtworkKind: Hashable, Sendable {
    case documents
    case tasksClear
    case trashEmpty
    case sharedSpace
}

/// Pure black-and-white animated isometric empty-state artwork shared across macOS & iOS.
public struct RoweEmptyStateArtwork: View {
    public let kind: RoweEmptyArtworkKind
    public var accent: Color
    public var size: CGFloat

    public init(kind: RoweEmptyArtworkKind, accent: Color = .accentColor, size: CGFloat = 112) {
        self.kind = kind
        self.accent = accent
        self.size = size
    }

    private var isometricKind: RoweIsometricKind {
        switch kind {
        case .documents: .documents
        case .tasksClear: .tasksClear
        case .trashEmpty: .trashEmpty
        case .sharedSpace: .sharedSpace
        }
    }

    public var body: some View {
        RoweIsometricArtwork(kind: isometricKind, size: size)
    }
}

// MARK: - Playful Cursor-Following Onboarding Mascot ("Rowe Dots")

public enum RoweMascotMood: Equatable, Sendable {
    case curious
    case excited
    case secretive
    case hopeful
    case helper
    case celebrating
    case shyPassword
}

/// Cute ChatGPT-dots inspired monochrome Liquid Glass companion that smoothly follows the user's cursor,
/// blinks naturally, tilts with parallax, reacts to clicks/taps, and hides its eyes on password fields.
public struct RoweOnboardingMascotView: View {
    @Environment(\.colorScheme) private var colorScheme
    public var mood: RoweMascotMood
    public var cursorNormalized: CGPoint
    public var size: CGFloat
    public var reduceAnimations: Bool

    @State private var isBlinking = false
    @State private var isHovered = false
    @State private var bounceScale: CGFloat = 1.0
    @State private var winkToggle = false
    @State private var idleLook: CGPoint = .zero
    @State private var orbitPhase: Double = 0
    @State private var sparklePulse = false

    public init(
        mood: RoweMascotMood = .curious,
        cursorNormalized: CGPoint = .zero,
        size: CGFloat = 86,
        reduceAnimations: Bool = false
    ) {
        self.mood = mood
        self.cursorNormalized = cursorNormalized
        self.size = size
        self.reduceAnimations = reduceAnimations
    }

    private var effectiveLook: CGPoint {
        #if os(macOS)
        let x = max(-1, min(1, cursorNormalized.x))
        let y = max(-1, min(1, cursorNormalized.y))
        return CGPoint(x: x, y: y)
        #else
        return idleLook
        #endif
    }

    private var orbFill: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color(white: 0.98), Color(white: 0.80)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color(white: 0.19), Color(white: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var eyeColor: Color {
        colorScheme == .dark ? Color(white: 0.10) : Color(white: 0.98)
    }

    private var satelliteColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.72) : Color.primary.opacity(0.62)
    }

    public var body: some View {
        let eyeOffsetX = effectiveLook.x * size * 0.095
        let eyeOffsetY = effectiveLook.y * size * 0.075
        let bodyShiftX = effectiveLook.x * size * 0.032
        let bodyShiftY = effectiveLook.y * size * 0.024
        let tiltDeg = Double(effectiveLook.x) * (mood == .secretive ? 9.0 : 5.5)

        ZStack {
            // Soft ambient halo
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.10),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: size * 0.1,
                        endRadius: size * 0.82
                    )
                )
                .frame(width: size * 1.55, height: size * 1.55)

            // 3 orbiting mini satellite dots
            if !reduceAnimations {
                satelliteDot(radius: size * 0.62, angle: orbitPhase, dotSize: size * 0.13)
                satelliteDot(radius: size * 0.70, angle: orbitPhase * 0.75 + 2.2, dotSize: size * 0.085)
                satelliteDot(radius: size * 0.56, angle: -orbitPhase * 0.6 + 4.3, dotSize: size * 0.105)
            } else {
                satelliteDot(radius: size * 0.62, angle: 0.6, dotSize: size * 0.12)
                satelliteDot(radius: size * 0.66, angle: 2.8, dotSize: size * 0.085)
            }

            // Celebration sparkle dots
            if mood == .celebrating || sparklePulse {
                ForEach(0..<4, id: \.self) { idx in
                    let angle = Double(idx) * (.pi / 2.0) + .pi / 4.0
                    let r = size * (sparklePulse ? 0.78 : 0.68)
                    Circle()
                        .fill(Color.primary.opacity(0.65))
                        .frame(width: size * 0.07, height: size * 0.07)
                        .offset(
                            x: CGFloat(cos(angle)) * r,
                            y: CGFloat(sin(angle)) * r - (sparklePulse ? 6 : 0)
                        )
                        .transition(.scale.combined(with: .opacity))
                }
            }

            // Main organic dot/orb body
            ZStack {
                Circle()
                    .fill(orbFill)
                    .frame(width: size, height: size)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.65 : 0.35),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: max(1.0, size * 0.025)
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.18),
                        radius: size * 0.18,
                        y: size * 0.09
                    )

                // Cute blush dots when hiding eyes on password field
                if mood == .shyPassword {
                    HStack(spacing: size * 0.42) {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.56, blue: 0.62).opacity(0.55))
                            .frame(width: size * 0.13, height: size * 0.10)
                        Circle()
                            .fill(Color(red: 1.0, green: 0.56, blue: 0.62).opacity(0.55))
                            .frame(width: size * 0.13, height: size * 0.10)
                    }
                    .offset(y: size * 0.12)
                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
                }

                // Expressive eyes
                HStack(spacing: size * 0.19) {
                    eyeView(isLeft: true)
                    eyeView(isLeft: false)
                }
                .offset(x: eyeOffsetX, y: eyeOffsetY - size * 0.02)
                .animation(.spring(response: 0.24, dampingFraction: 0.74), value: eyeOffsetX)
                .animation(.spring(response: 0.24, dampingFraction: 0.74), value: eyeOffsetY)
            }
            .offset(
                x: bodyShiftX,
                y: bodyShiftY + (mood == .celebrating ? -size * 0.04 : 0)
            )
            .rotationEffect(.degrees(tiltDeg))
            .scaleEffect(bounceScale * (isHovered ? 1.06 : 1.0))
            .animation(.spring(response: 0.30, dampingFraction: 0.66), value: bounceScale)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isHovered)
            .animation(.spring(response: 0.28, dampingFraction: 0.76), value: mood)
            .animation(.spring(response: 0.28, dampingFraction: 0.76), value: tiltDeg)
        }
        .frame(width: size * 1.4, height: size * 1.25)
        .contentShape(Circle())
        #if os(macOS)
        .onHover { hovering in
            isHovered = hovering
        }
        #endif
        .onTapGesture {
            triggerPlayfulTap()
        }
        .onAppear {
            if !reduceAnimations {
                withAnimation(.linear(duration: 9.0).repeatForever(autoreverses: false)) {
                    orbitPhase = .pi * 2.0
                }
            }
        }
        .task(id: reduceAnimations) {
            guard !reduceAnimations else { return }
            while !Task.isCancelled {
                let wait = Double.random(in: 3.1...4.9)
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { break }
                if mood != .shyPassword && mood != .celebrating {
                    withAnimation(.easeInOut(duration: 0.09)) { isBlinking = true }
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.spring(response: 0.18, dampingFraction: 0.75)) { isBlinking = false }
                }
                #if !os(macOS)
                withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                    idleLook = CGPoint(x: Double.random(in: -0.7...0.7), y: Double.random(in: -0.4...0.4))
                }
                #endif
            }
        }
    }

    @ViewBuilder
    private func satelliteDot(radius: CGFloat, angle: Double, dotSize: CGFloat) -> some View {
        Circle()
            .fill(satelliteColor)
            .frame(width: dotSize, height: dotSize)
            .offset(
                x: CGFloat(cos(angle)) * radius,
                y: CGFloat(sin(angle)) * radius * 0.78
            )
    }

    @ViewBuilder
    private func eyeView(isLeft: Bool) -> some View {
        let eyeW = size * 0.135
        let eyeH = size * 0.185

        if mood == .shyPassword {
            // Closed downward curved arc (not peeking!)
            Capsule()
                .fill(eyeColor)
                .frame(width: eyeW * 1.15, height: max(2.5, size * 0.04))
                .offset(y: size * 0.02)
        } else if mood == .celebrating {
            // Happy upward crescent
            ArcEyeShape()
                .stroke(eyeColor, style: StrokeStyle(lineWidth: max(2.6, size * 0.045), lineCap: .round))
                .frame(width: eyeW * 1.25, height: eyeH * 0.55)
        } else if (mood == .secretive || winkToggle) && !isLeft {
            // Playful wink
            Capsule()
                .fill(eyeColor)
                .frame(width: eyeW * 1.1, height: max(2.5, size * 0.04))
        } else {
            // Expressive glossy dot eye
            Capsule()
                .fill(eyeColor)
                .frame(
                    width: eyeW,
                    height: isBlinking ? max(2.5, size * 0.03) : (mood == .excited ? eyeH * 1.12 : eyeH)
                )
                .overlay(alignment: .topTrailing) {
                    if !isBlinking {
                        Circle()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.65) : Color.black.opacity(0.28))
                            .frame(width: eyeW * 0.34, height: eyeW * 0.34)
                            .offset(x: -eyeW * 0.16, y: eyeH * 0.18)
                    }
                }
        }
    }

    private func triggerPlayfulTap() {
        withAnimation(.spring(response: 0.18, dampingFraction: 0.45)) {
            bounceScale = 0.86
            winkToggle = true
            sparklePulse = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.52)) {
                bounceScale = 1.0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.52) {
            withAnimation(.easeOut(duration: 0.25)) {
                winkToggle = false
                sparklePulse = false
            }
        }
    }
}

private struct ArcEyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.35)
        )
        return p
    }
}
