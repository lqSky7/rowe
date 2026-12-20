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

/// Isolated observable cursor state so 30Hz mouse tracking only redraws the mascot,
/// never the surrounding onboarding slides or Craft import gallery.
@MainActor
@Observable
public final class OnboardingCursorState {
    public var normalized: CGPoint = .zero
    public init() {}
}

/// Native SwiftUI Bloub onboarding mascot (powered by @meowsora/bloub) replacing the legacy dots orb.
/// Supports all 15 Bloub states and 16 expressions, interactive taps, hover tracking, and password privacy mode.
public struct RoweOnboardingMascotView: View {
    @Environment(\.colorScheme) private var colorScheme
    public var mood: RoweMascotMood
    public var cursorNormalized: CGPoint
    public var cursorState: OnboardingCursorState?
    public var size: CGFloat
    public var reduceAnimations: Bool
    public var stateOverride: BloubStateId?
    public var expressionOverride: BloubExpressionId?
    public var shape: BloubShapeId
    public var style: BloubRenderStyle
    public var accentColor: Color?

    @State private var tapOverrideState: BloubStateId?
    @State private var tapOverrideExpression: BloubExpressionId?
    @State private var tapResetTask: Task<Void, Never>?
    @State private var tapIndex: Int = 0

    public init(
        mood: RoweMascotMood = .curious,
        cursorNormalized: CGPoint = .zero,
        cursorState: OnboardingCursorState? = nil,
        size: CGFloat = 86,
        reduceAnimations: Bool = false,
        stateOverride: BloubStateId? = nil,
        expressionOverride: BloubExpressionId? = nil,
        shape: BloubShapeId = .circle,
        style: BloubRenderStyle = .plush,
        accentColor: Color? = nil
    ) {
        self.mood = mood
        self.cursorNormalized = cursorNormalized
        self.cursorState = cursorState
        self.size = size
        self.reduceAnimations = reduceAnimations
        self.stateOverride = stateOverride
        self.expressionOverride = expressionOverride
        self.shape = shape
        self.style = style
        self.accentColor = accentColor
    }

    private var mappedStateAndExpression: (BloubStateId, BloubExpressionId) {
        if let s = tapOverrideState, let e = tapOverrideExpression {
            return (s, e)
        }
        if let s = stateOverride {
            return (s, expressionOverride ?? defaultExpression(for: mood))
        }
        switch mood {
        case .curious:
            return (.idle, expressionOverride ?? .curious)
        case .excited:
            return (.wide, expressionOverride ?? .excited)
        case .secretive:
            return (.wink, expressionOverride ?? .wary)
        case .hopeful:
            return (.swirl, expressionOverride ?? .attentive)
        case .helper:
            return (.play, expressionOverride ?? .happy)
        case .celebrating:
            return (.orbit, expressionOverride ?? .proud)
        case .shyPassword:
            return (.idle, .shy)
        }
    }

    private func defaultExpression(for mood: RoweMascotMood) -> BloubExpressionId {
        switch mood {
        case .curious: return .curious
        case .excited: return .excited
        case .secretive: return .wary
        case .hopeful: return .attentive
        case .helper: return .happy
        case .celebrating: return .proud
        case .shyPassword: return .shy
        }
    }

    private var resolvedColor: Color {
        if let accentColor { return accentColor }
        return colorScheme == .dark
            ? Color(red: 0.62, green: 0.56, blue: 0.96)
            : Color(red: 0.48, green: 0.40, blue: 0.92)
    }

    public var body: some View {
        let pair = mappedStateAndExpression
        BloubMascotView(
            state: pair.0,
            expression: pair.1,
            shape: shape,
            style: style,
            plushTransition: .pop,
            color: resolvedColor,
            size: size * 1.28,
            reducedMotion: reduceAnimations,
            interactive: true
        ) {
            triggerPlayfulTap()
        }
    }

    private func triggerPlayfulTap() {
        let reactions: [(BloubStateId, BloubExpressionId)] = [
            (.wink, .laughing),
            (.burst, .excited),
            (.swirl, .happy),
            (.comet, .proud),
            (.play, .excited),
            (.egg, .curious),
            (.hexagon, .attentive),
            (.notify, .surprised),
            (.orbit, .proud),
        ]
        let pick = reactions[tapIndex % reactions.count]
        tapIndex += 1
        tapOverrideState = pick.0
        tapOverrideExpression = pick.1
        tapResetTask?.cancel()
        tapResetTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            tapOverrideState = nil
            tapOverrideExpression = nil
        }
    }
}
