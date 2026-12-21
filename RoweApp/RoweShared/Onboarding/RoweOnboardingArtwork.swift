import SwiftUI
import RoweCore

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

// MARK: - A desk note from Bloub

/// One companion for the entire tour, outside the changing slides. Its voice
/// and interaction state are local so a boop doesn't redraw the import gallery.
struct BloubDeskNote: View {
    typealias Chapter = OnboardingCompanion.Scene
    let chapter: Chapter
    let settings: AppSettings
    let calm: Bool
    @State private var guide = OnboardingCompanion()
    @State private var press = 0
    @State private var reaction = BloubReactionPayload(state: .idle, expression: .neutral)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var privateMoment: Bool { chapter == .privacy }
    private var canGreet: Bool { !privateMoment && chapter != .farewell }
    private var copy: String { guide.scene == chapter ? guide.line : chapter.line }

    private var expression: BloubExpressionId {
        switch chapter {
        case .welcome, .register: return .happy
        case .documents, .importMac, .importPhone: return .curious
        case .vault: return .wary
        case .importDone, .farewell: return .proud
        case .importBusy: return .excited
        case .privacy: return .shy
        default: return .attentive
        }
    }

    private var seal: String {
        switch chapter {
        case .welcome: return "envelope.open"
        case .documents: return "doc.text"
        case .vault, .privacy: return "lock"
        case .permissions, .permissionsReady: return "switch.2"
        case .importMac, .importPhone, .importBusy, .importDone: return "shippingbox"
        case .signIn, .register: return "person.crop.circle"
        case .farewell: return "paperplane"
        }
    }

    private var ink: Color {
        switch chapter {
        case .documents: return .orange
        case .vault, .privacy: return .indigo
        case .permissions, .permissionsReady: return .teal
        case .importMac, .importPhone, .importBusy, .importDone: return .blue
        default: return .purple
        }
    }

    private var letter: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: seal)
                    .accessibilityHidden(true)
                Text("FROM BLOUB")
                    .tracking(1.1)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
            Text(copy)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if chapter == .welcome {
                #if os(macOS)
                Text("Click to say hello. Press and hold to pet.")
                    .font(.caption).foregroundStyle(.secondary)
                #else
                Text("Tap to say hello. Touch and hold to pet.")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var character: some View {
        let size: CGFloat = chapter == .welcome ? 78 : 52
        return ZStack {
            Circle().fill(ink.opacity(0.10))
            BloubMascotView(
                state: chapter == .farewell ? .play : .idle, expression: expression, shape: settings.mascotShape,
                style: settings.mascotStyle, plushTransition: settings.mascotPlushTransition,
                color: .accentColor, size: size, frozenAt: privateMoment ? 0.35 : nil,
                reducedMotion: calm, interactive: canGreet,
                companionReaction: canGreet ? reaction : nil,
                onTap: { greet(.tap) }
            )
            .onCompanionPet { greet(.pet) }
            if privateMoment {
                // Hide behind a book. Only the focused field is known, never its value.
                Image(systemName: "book.fill")
                    .font(.system(size: size * 0.54, weight: .bold))
                    .foregroundStyle(.primary, .background)
                    .rotationEffect(.degrees(-8))
                    .offset(y: size * 0.09)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) { postmark }
    }

    private func greet(_ greeting: OnboardingCompanion.Greeting) {
        guard canGreet else { return }
        guide.visit(chapter)
        guide.greet(greeting)
        press &+= 1
    }

    private struct InkPress {
        var scale = 1.0
        var angle = -9.0
    }

    /// A tiny rubber stamp prints into the paper. No looping effect, clock,
    /// delayed dismissal or second Canvas; it moves only on a deliberate greeting.
    @ViewBuilder private var postmark: some View {
        let mark = canGreet && guide.scene == chapter ? guide.mark : nil
        let symbol: String = switch mark {
        case .paw: "pawprint.fill"
        case .star: "star.fill"
        case .heart: "heart.fill"
        case nil: "pawprint.fill"
        }
        let stamp = Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.primary)
            .frame(width: 22, height: 22)
            .background(.background, in: Circle())
            .overlay { Circle().strokeBorder(ink, style: StrokeStyle(lineWidth: 1.5, dash: [2, 1])) }
            .opacity(mark == nil ? 0 : 1)
            .accessibilityHidden(true).allowsHitTesting(false)
        if calm {
            stamp.rotationEffect(.degrees(-9))
        } else {
            stamp.keyframeAnimator(initialValue: InkPress(), trigger: press) { view, pose in
                view.scaleEffect(CGFloat(pose.scale)).rotationEffect(.degrees(pose.angle))
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    LinearKeyframe(1.28, duration: 0.07)
                    CubicKeyframe(0.85, duration: 0.07)
                    CubicKeyframe(1.0, duration: 0.14)
                }
                KeyframeTrack(\.angle) {
                    LinearKeyframe(-19, duration: 0.07)
                    CubicKeyframe(-5, duration: 0.07)
                    CubicKeyframe(-9, duration: 0.14)
                }
            }
        }
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            character
            letter
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.055))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(differentiate ? 0.4 : 0.13),
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 22)
        .onChange(of: chapter, initial: true) { _, arrived in
            guide.visit(arrived)
            reaction = BloubReactionPayload(state: .idle, expression: expression, cue: arrived.cue)
        }
    }
}
