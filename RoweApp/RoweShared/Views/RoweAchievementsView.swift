import SwiftUI
import RoweCore
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO

// MARK: - Shared Liquid Glass Primitives for Achievements

struct RoweAchievementGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            if let tint {
                content
                    .glassEffect(interactive ? .regular.tint(tint).interactive() : .regular.tint(tint), in: shape)
            } else {
                content
                    .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            }
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        content
            .background {
                if let tint {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.30 : 0.24))
                    }
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.55),
                            Color.white.opacity(colorScheme == .dark ? 0.06 : 0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.08), radius: 8, y: 3)
    }
}

extension View {
    func roweAchievementGlass<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(RoweAchievementGlassModifier(shape: shape, interactive: interactive, tint: tint))
    }

    func roweAchievementGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        roweAchievementGlass(in: Capsule(), interactive: interactive, tint: tint)
    }

    func roweAchievementGlassRoundedRect(
        radius: CGFloat = 18,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        roweAchievementGlass(
            in: RoundedRectangle(cornerRadius: radius, style: .continuous),
            interactive: interactive,
            tint: tint
        )
    }

    /// Consistent interactive Liquid Glass field styling for text inputs on the Achievements page.
    func roweAchievementGlassInput(cornerRadius: CGFloat = 14) -> some View {
        self
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .roweAchievementGlassRoundedRect(radius: cornerRadius, interactive: true)
    }
}

private struct RoweAchievementMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var roweAchievementReducedMotion: Bool {
        get { self[RoweAchievementMotionKey.self] }
        set { self[RoweAchievementMotionKey.self] = newValue }
    }
}

enum RoweAchievementPillRole {
    case primary
    case secondary
    case destructive
}

struct RoweAchievementGlassPillStyle: ButtonStyle {
    let role: RoweAchievementPillRole
    var compact: Bool = false
    var fullWidth: Bool = false

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.roweAchievementReducedMotion) private var appReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }

    func makeBody(configuration: Configuration) -> some View {
        let minHeight: CGFloat = compact ? 36 : (fullWidth ? 47 : 40)
        let hPad: CGFloat = compact ? 14 : 18
        let vPad: CGFloat = compact ? 7 : 10
        let tint: Color? = switch role {
        case .primary: Color.accentColor
        case .secondary: nil
        case .destructive: Color.red.opacity(0.22)
        }
        let foreground: Color = switch role {
        case .primary: .white
        case .secondary: .primary
        case .destructive: .red
        }

        return configuration.label
            .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .contentShape(Capsule())
            .roweAchievementGlassCapsule(interactive: true, tint: tint)
            .opacity(isEnabled ? (configuration.isPressed ? 0.86 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

struct RoweAchievementGlassCircleButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 15
    var tint: Color = .primary
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.roweAchievementReducedMotion) private var appReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }

    var body: some View {
        RoweIconActionButton(action: {
            RoweMicroFeedback.tap(enabled: !reduceMotion)
            action()
        }) { activation in
            RoweKineticIcon(systemImage, size: iconSize, weight: .semibold,
                            trigger: activation, reduceMotion: reduceMotion, authoredOnly: true)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(RoweAchievementCirclePressStyle())
        .roweAchievementGlass(in: Circle(), interactive: true)
        .opacity(isEnabled ? 1.0 : 0.38)
        .accessibilityLabel(label)
    }
}

private struct RoweAchievementCirclePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.roweAchievementReducedMotion) private var appReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.76), value: configuration.isPressed)
    }
}

// MARK: - Main Achievements View

/// Read-only presentation of the real ledger. The caller owns persistence and sync.
/// No unlocked state is inferred from drawings, positions or sample data.
struct RoweAchievementsView: View {
    let achievements: [RoweAchievementProgress]
    let equippedBadgeID: String?
    var activityByPeriod: [String: [RowePodiumEntry]] = [:]
    /// Rowe’s in-app preference is additive: it can never override the system preference.
    var reduceAnimations = false
    var communityStore: WorkspaceStore? = nil
    let onEquip: (String?) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || reduceAnimations }
    @State private var showingCommunity = false
    @State private var studioOpen = false
    @State private var selectedID: String?

    private var nextBadge: RoweAchievementProgress? {
        achievements.filter { !$0.isUnlocked }.min {
            ($0.target - $0.current, -$0.current) < ($1.target - $1.current, -$1.current)
        }
    }

    private var selected: RoweAchievementProgress? {
        achievements.first { $0.id == selectedID }
            ?? achievements.first { $0.id == equippedBadgeID && $0.isUnlocked }
            ?? nextBadge
            ?? achievements.first
    }
    private func nextMilestone(_ badge: RoweAchievementProgress) -> some View {
        let finish = RoweBadgeFinish(id: badge.id)
        return Button {
            RoweMicroFeedback.tap(enabled: !reduceMotion)
            withAnimation(sheetSpring) {
                selectedID = badge.id
                studioOpen = true
            }
        } label: {
            HStack(spacing: 14) {
                RoweAchievementArtwork(badgeID: badge.id, size: 58, isUnlocked: false)
                    .background(Circle().fill(finish.light.opacity(0.46)))
                VStack(alignment: .leading, spacing: 5) {
                    Text("Next up · \(badge.current) of \(badge.target)")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(badge.title).font(.system(.headline, design: .rounded, weight: .bold))
                    Text(badge.detail).font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(badge.current), total: Double(badge.target))
                        .tint(scheme == .dark ? finish.light : finish.ink)
                        .padding(.top, 4)
                }
                RoweInlineGlyph("chevron.right", size: 12, relativeTo: .caption, weight: .bold).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .roweAchievementGlassRoundedRect(radius: 24, interactive: true)
    }

    private var canvas: Color { scheme == .dark ? Color(white: 0.065) : Color(white: 0.975) }
    private var sheetSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88)
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width, 880)
            ZStack {
                canvas.ignoresSafeArea()
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 25) {
                            if !showingCommunity {
                                HStack(alignment: .top, spacing: 14) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("YOUR WORKSPACE")
                                            .font(.caption2.bold())
                                            .tracking(1.65)
                                            .foregroundStyle(.secondary)
                                        Text("Achievements")
                                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                                        Text("\(achievements.filter(\.isUnlocked).count) of \(achievements.count) badges earned")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 6)
                                    if let id = equippedBadgeID,
                                       let badge = achievements.first(where: { $0.id == id && $0.isUnlocked }) {
                                        Button {
                                            RoweMicroFeedback.tap(enabled: !reduceMotion)
                                            withAnimation(sheetSpring) {
                                                selectedID = badge.id
                                                studioOpen = true
                                            }
                                        } label: {
                                            RoweAchievementArtwork(badgeID: id, size: 44, isUnlocked: true)
                                                .frame(width: 54, height: 54)
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(RoweAchievementCirclePressStyle())
                                        .roweAchievementGlass(in: Circle(), interactive: true)
                                        .accessibilityLabel("Wearing \(badge.title). View badge.")
                                    }
                                }
                            }
                            if !showingCommunity, let nextBadge {
                                nextMilestone(nextBadge)
                            }
                            if let store = communityStore, store.isSignedIn, let session = store.authSession {
                                RoweCommunityBoardSection(
                                    store: store,
                                    scope: RoweBoardScope(session),
                                    participationChanged: { showingCommunity = $0 }
                                ) {
                                    RoweActivityShelf(activityByPeriod: activityByPeriod, reduceMotion: reduceMotion)
                                }
                            } else if !achievements.isEmpty {
                                RoweActivityShelf(activityByPeriod: activityByPeriod, reduceMotion: reduceMotion)
                            } else {
                                VStack(spacing: 12) {
                                    RoweIsometricArtwork(kind: .welcome, size: 108, isPaused: reduceMotion)
                                    Text("No badges to show yet").font(.headline)
                                    Text("Your achievement collection will appear here.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 30)
                            }
                        }
                        .padding(.horizontal, width > 600 ? 32 : 20)
                        .padding(.vertical, width > 600 ? 28 : 20)
                    }
                    if !achievements.isEmpty {
                        Color.clear.frame(height: min(146, geo.size.height * 0.67))
                    }
                }
                .frame(maxWidth: width)
                .blur(radius: studioOpen && !reduceMotion ? 5 : 0)
                .allowsHitTesting(!studioOpen)
                .accessibilityHidden(studioOpen)

                if let selected {
                    RoweBadgeCabinetPanel(
                        achievements: achievements,
                        selected: selected,
                        equippedBadgeID: equippedBadgeID,
                        studioOpen: $studioOpen,
                        selectedID: $selectedID,
                        containerWidth: width,
                        containerHeight: geo.size.height,
                        reduceMotion: reduceMotion,
                        onEquip: onEquip
                    )
                }
            }
        }
        .environment(\.roweAchievementReducedMotion, reduceMotion)
        .onChange(of: achievements.map(\.id)) { _, ids in
            if ids.isEmpty {
                studioOpen = false
                selectedID = nil
            } else if let selectedID, !ids.contains(selectedID) {
                self.selectedID = ids.first
            }
        }
    }
}

// MARK: - Fixed-layout, connected pull-up badge cabinet

/// Isolated pull-up sheet view so interactive drags never invalidate the background
/// Achievements ScrollView or Community Leaderboard, and never resize layout frames
/// or recompute shadow/corner geometry per frame.
private struct RoweBadgeCabinetPanel: View {
    let achievements: [RoweAchievementProgress]
    let selected: RoweAchievementProgress
    let equippedBadgeID: String?
    @Binding var studioOpen: Bool
    @Binding var selectedID: String?
    let containerWidth: CGFloat
    let containerHeight: CGFloat
    let reduceMotion: Bool
    let onEquip: (String?) -> Void

    @Environment(\.colorScheme) private var scheme
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.48, dampingFraction: 0.88)))
    private var dragOffset: CGFloat = 0
    @State private var gallery: Bool = false
    @State private var closeRevision = 0
    @State private var hasPresentedStudio = false
    @State private var film: CGRect = .zero
    @State private var viewport: CGRect = .zero
    @State private var returnID: String?
    private var isDragging: Bool { dragOffset != 0 }

    private var earned: Int { achievements.filter(\.isUnlocked).count }
    private var paper: Color { scheme == .dark ? Color(white: 0.105) : Color(white: 0.995) }
    private var settleSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.88)
    }

    var body: some View {
        let rest = min(146, containerHeight * 0.67)
        let full = max(rest, min(containerHeight - 10, 820))
        let travel = max(1, full - rest)
        let panelWidth = max(1, min(containerWidth - (containerWidth > 600 ? 44 : 14), 660))
        let phase = BadgeCabinetGeometry.phase(
            open: studioOpen,
            drag: dragOffset,
            travel: travel,
            reduced: reduceMotion
        )
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let bottomInset: CGFloat = 6

        let dragGesture = DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($dragOffset) { value, offset, transaction in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                transaction.animation = nil
                offset = value.translation.height
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                let next = BadgeCabinetGeometry.settledOpen(
                    open: studioOpen,
                    dy: value.translation.height,
                    projected: value.predictedEndTranslation.height,
                    travel: travel
                )
                guard next != studioOpen else { return }
                RoweMicroFeedback.detent(enabled: !reduceMotion)
                settle(open: next, id: next ? selected.id : nil)
            }

        ZStack(alignment: .bottom) {
            Color.black
                .opacity(Double(phase) * (scheme == .dark ? 0.45 : 0.21))
                .ignoresSafeArea()
                .onTapGesture { dismiss() }
                .allowsHitTesting(studioOpen)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                // Persistent drag handle with keyboard, switch-control, and pointer equivalents.
                Button {
                    if studioOpen { dismiss() } else { present(selected.id) }
                } label: {
                    Capsule()
                        .fill(.secondary.opacity(0.38))
                        .frame(width: 38, height: 4.5)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(studioOpen ? "Close badges" : "Open badges")
                .highPriorityGesture(dragGesture)

                // Both endpoints retain their fixed layout and scroll offsets. Only
                // the surface offset, opacity, and cached sticker transforms depend
                // on the live drag. No panel/card frame is resized per gesture tick.
                ZStack(alignment: .top) {
                    ScrollViewReader { tray in
                        shelfTray(dragGesture: dragGesture, phase: phase)
                            .onChange(of: returnID) { _, id in
                                // Only reposition after browsing, never as a tapped sticker lifts.
                                guard studioOpen, let id else { return }
                                var transaction = Transaction()
                                transaction.disablesAnimations = true
                                withTransaction(transaction) { tray.scrollTo(id, anchor: .center) }
                            }
                    }
                    .allowsHitTesting(!studioOpen && !isDragging)
                    .accessibilityHidden(studioOpen)
                    // Avoid rendering the hidden carousel on the first visit.
                    // Keep it mounted after presentation to preserve its return animation.
                    if studioOpen || isDragging || hasPresentedStudio {
                        RoweBadgeStudio(
                            badges: achievements,
                            selected: selected,
                            equippedBadgeID: equippedBadgeID,
                            gallery: $gallery,
                            closeRevision: closeRevision,
                            film: $film,
                            viewport: $viewport,
                            select: { selectedID = $0; returnID = $0 },
                            equip: onEquip,
                            close: dismiss,
                            reduceMotion: reduceMotion
                        )
                        .modifier(CabinetReveal(phase: phase))
                        .allowsHitTesting(studioOpen && !isDragging)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityHidden(!studioOpen)
                        .onAppear { hasPresentedStudio = true }
                    }
                }
                .frame(width: panelWidth, height: max(1, full - 44), alignment: .top)
                .coordinateSpace(name: CabinetSpace.panel)
            }
            .frame(width: panelWidth, height: full, alignment: .top)
            .background {
                shape.fill(paper)
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(scheme == .dark ? 0.18 : 0.72),
                            Color.white.opacity(scheme == .dark ? 0.04 : 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
            )
            .clipShape(shape)
            .shadow(
                color: .black.opacity(scheme == .dark ? 0.34 : 0.13),
                radius: 18,
                y: 4
            )
            .padding(.bottom, bottomInset)
            // Pure GPU translation: sheet size, corner radius, and shadow stay constant during drag.
            .offset(y: (1 - phase) * travel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .clipped()
        .onChange(of: studioOpen) { _, open in
            if open { gallery = false }
        }
    }

    private func shelfTray<G: Gesture>(dragGesture: G, phase: CGFloat) -> some View {
        let chosen = achievements.firstIndex { $0.id == selected.id } ?? 0
        let target = !gallery && !reduceMotion && film.intersects(viewport) ? film : nil
        return VStack(alignment: .leading, spacing: 2) {
            Button { present(selected.id) } label: {
                HStack(spacing: 8) {
                    Text("Badges")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                    Spacer()
                    Text("\(earned) of \(achievements.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                    RoweInlineGlyph("chevron.up", size: 12, relativeTo: .caption, weight: .bold)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 17)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(dragGesture)
            .modifier(CabinetReveal(phase: phase, trayTitle: true))

            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(achievements.enumerated()), id: \.element.id) { index, badge in
                        Button { present(badge.id) } label: {
                            CabinetThumbnail(
                                badge: badge, worn: badge.id == equippedBadgeID,
                                index: index, selected: chosen, count: achievements.count,
                                film: target, phase: phase
                            )
                            .frame(width: 52, height: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RoweAchievementCirclePressStyle())
                        .accessibilityLabel(badge.title)
                        .accessibilityValue(badge.isUnlocked ? "Earned" : "Locked")
                        .id(badge.id)
                        .zIndex(index == chosen ? 1 : 0)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 52)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()

            Spacer(minLength: 0)
        }
    }

    private func present(_ id: String?) {
        guard let id, achievements.contains(where: { $0.id == id }) else { return }
        RoweMicroFeedback.tap(enabled: !reduceMotion)
        settle(open: true, id: id)
    }

    private func dismiss() {
        RoweMicroFeedback.tap(enabled: !reduceMotion)
        settle(open: false, id: nil)
    }

    private func settle(open: Bool, id: String?) {
        if open {
            withAnimation(settleSpring) {
                if let id { selectedID = id }
                gallery = false
                studioOpen = true
            }
        } else {
            // Keep a gallery alive through its actual dismissal instead of swapping
            // it to the carousel mid-flight. Clear it only if we're still closed.
            withAnimation(settleSpring, completionCriteria: .logicallyComplete) {
                studioOpen = false
            } completion: {
                if !studioOpen {
                    gallery = false
                    closeRevision &+= 1
                }
            }
        }
    }
}

private enum CabinetSpace: Hashable { case panel }

/// Interpolate the phase itself so a tap and a slow drag use the same handoff.
private struct CabinetReveal: ViewModifier, Animatable {
    nonisolated var phase: CGFloat
    var trayTitle = false
    nonisolated var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        let opacity = trayTitle
            ? 1 - BadgeCabinetGeometry.flightFraction(phase / 0.5)
            : BadgeCabinetGeometry.detailsFraction(phase)
        content.opacity(Double(opacity))
    }
}

private struct RoweCabinetWearMark: View {
    var size: CGFloat = 12

    var body: some View {
        RoweInlineGlyph("checkmark.circle.fill", size: size, relativeTo: .caption, weight: .semibold)
            .foregroundStyle(.white)
            .background(.black, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The actual button artwork travels outside the horizontal scroller. Its layout
/// stays fixed, so measurements never include the animated scale or translation.
private struct CabinetThumbnail: View, Animatable {
    let badge: RoweAchievementProgress
    let worn: Bool
    let index: Int
    let selected: Int
    let count: Int
    let film: CGRect?
    nonisolated var phase: CGFloat
    nonisolated var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let source = proxy.frame(in: .named(CabinetSpace.panel))
            let near = abs(index - selected) <= 2
            let pose = BadgeCabinetGeometry.flight(
                source: source, film: near ? film : nil, item: index, selected: selected,
                count: count, phase: phase, reduced: false
            )
            let opacity = BadgeCabinetGeometry.projectedStickerOpacity(
                phase: phase, reveal: BadgeCabinetGeometry.detailsFraction(phase),
                sourceVisible: true, hasHero: near && film != nil
            )
            RoweAchievementArtwork(badgeID: badge.id, size: 52, isUnlocked: badge.isUnlocked)
                .scaleEffect(pose.box.width / 52)
                .rotationEffect(.degrees(Double(pose.angle)))
                .overlay(alignment: .bottomTrailing) {
                    if worn {
                        RoweCabinetWearMark()
                            .opacity(Double(1 - BadgeCabinetGeometry.flightFraction(phase)))
                    }
                }
                .offset(x: pose.box.midX - source.midX, y: pose.box.midY - source.midY)
                .opacity(Double(opacity))
        }
    }
}

/// Gallery/filmstrip morphs share the selected sticker's identity, not its whole
/// layout. Fixed-size raster art is transformed uniformly inside a square frame.
private struct RoweCabinetHeroSticker: View {
    let badge: RoweAchievementProgress
    let size: CGFloat
    let namespace: Namespace.ID
    let reduceMotion: Bool

    private var image: some View {
        RoweAchievementArtwork(badgeID: badge.id, size: 180, isUnlocked: badge.isUnlocked)
            .scaleEffect(max(1, size) / 180)
            .frame(width: max(1, size), height: max(1, size))
    }

    @ViewBuilder var body: some View {
        if reduceMotion { image }
        else { image.matchedGeometryEffect(id: "badge-hero." + badge.id, in: namespace) }
    }
}

// MARK: - Expanded Badge Studio

private struct RoweBadgeStudio: View {
    @Environment(\.roweIconPack) private var iconPack
    let badges: [RoweAchievementProgress]
    let selected: RoweAchievementProgress
    let equippedBadgeID: String?
    @Binding var gallery: Bool
    let closeRevision: Int
    @Binding var film: CGRect
    @Binding var viewport: CGRect
    let select: (String) -> Void
    let equip: (String?) -> Void
    let close: () -> Void
    let reduceMotion: Bool

    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var showHow = false
    @Namespace private var galleryHero

    private var earned: Int { badges.filter(\.isUnlocked).count }
    private var worn: RoweAchievementProgress? {
        badges.first { $0.id == equippedBadgeID && $0.isUnlocked }
    }
    private var index: Int { badges.firstIndex { $0.id == selected.id } ?? 0 }
    private var spring: Animation? { reduceMotion ? nil : RoweMotion.elasticBouncy(reduceMotion: false) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let worn {
                    RoweAchievementArtwork(badgeID: worn.id, size: 44, isUnlocked: true)
                        .id(worn.id)
                        .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                } else {
                    BloubMascotView(
                        state: .wink,
                        expression: .happy,
                        color: .accentColor,
                        size: 44,
                        frozenAt: 0.8,
                        reducedMotion: true,
                        interactive: false
                    )
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Badges").font(.system(.title3, design: .rounded, weight: .bold))
                    Text("\(earned) of \(badges.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 3)
                RoweAchievementGlassCircleButton(
                    systemImage: gallery ? "rectangle.stack" : "square.grid.2x2",
                    label: gallery ? "Show badge carousel" : "Show all badges",
                    size: 44,
                    iconSize: 15
                ) {
                    withAnimation(spring) {
                        gallery.toggle()
                        showHow = false
                    }
                }
                RoweAchievementGlassCircleButton(
                    systemImage: "chevron.down",
                    label: "Close badges",
                    size: 44,
                    iconSize: 15,
                    action: close
                )
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .contentShape(Rectangle())

            if gallery {
                album
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            BadgeFilmstrip(
                                badges: badges,
                                index: index,
                                reduceMotion: reduceMotion,
                                namespace: galleryHero,
                                select: change
                            )
                            .frame(height: dynamicType.isAccessibilitySize ? 178 : 254)
                            .background {
                                if selected.isUnlocked {
                                    Circle()
                                        .fill(RadialGradient(colors: [RoweBadgeFinish(id: selected.id).body.opacity(0.24), .clear],
                                                             center: .center, startRadius: 12, endRadius: 124))
                                        .offset(y: -16)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CabinetSpace.panel)) } action: { film = $0 }
                            .id("rowe-badge-filmstrip")

                            #if os(macOS)
                            HStack(spacing: 12) {
                                RoweAchievementGlassCircleButton(
                                    systemImage: "chevron.left",
                                    label: "Previous badge",
                                    size: 44,
                                    iconSize: 14
                                ) {
                                    change(index - 1)
                                }
                                .disabled(index == 0)

                                Text("\(index + 1) / \(badges.count)")
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .roweAchievementGlassCapsule(interactive: false)

                                RoweAchievementGlassCircleButton(
                                    systemImage: "chevron.right",
                                    label: "Next badge",
                                    size: 44,
                                    iconSize: 14
                                ) {
                                    change(index + 1)
                                }
                                .disabled(index + 1 >= badges.count)
                            }
                            #endif

                            ZStack {
                                VStack(spacing: 8) {
                                    Text(selected.title)
                                        .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                                        .multilineTextAlignment(.center)
                                    Text(selected.detail)
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                    if selected.isUnlocked, let date = selected.unlockedAt {
                                        Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
                                            .font(.subheadline.weight(.semibold))
                                    } else if !selected.isUnlocked {
                                        ghostProgress
                                    }
                                }
                                .id(selected.id)
                                .transition(.opacity)
                            }
                            .frame(minHeight: dynamicType.isAccessibilitySize ? 0 : 122, alignment: .top)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected.id)

                            if showHow {
                                let remaining = max(0, selected.target - selected.current)
                                RoweFunctionalLabel(Text("\(remaining) more to earn this badge"), symbol: "flag.checkered")
                                    .font(.subheadline.weight(.medium))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .frame(maxWidth: 360)
                                    .roweAchievementGlassRoundedRect(radius: 16, interactive: false)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CabinetSpace.panel)) } action: { viewport = $0 }
                    .onChange(of: closeRevision) { _, _ in
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { proxy.scrollTo("rowe-badge-filmstrip", anchor: .top) }
                    }
                }

                actions
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .onChange(of: selected.id) { _, _ in showHow = false }
        .onChange(of: closeRevision) { _, _ in showHow = false }
        .accessibilityAction(.escape, close)
    }

    private var ghostProgress: some View {
        let current = min(max(0, selected.current), max(0, selected.target))
        let fraction = CGFloat(current) / CGFloat(max(1, selected.target))
        let tone = RoweBadgeFinish(id: selected.id).ink
        return VStack(spacing: 5) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.14))
                    Capsule().fill(tone).frame(width: max(0, g.size.width * fraction))
                }
            }
            .frame(width: 112, height: 4.5)
            Text("\(current) of \(selected.target)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(current) of \(selected.target)")
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if selected.isUnlocked {
                let wearing = equippedBadgeID == selected.id
                Button {
                    RoweMicroFeedback.snap(enabled: !reduceMotion)
                    withAnimation(spring) { equip(wearing ? nil : selected.id) }
                } label: {
                    HStack(spacing: 8) {
                        let symbol = wearing ? "checkmark.seal.fill" : "medal.fill"
                        if iconPack == .sfSymbols && !reduceMotion {
                            Image(systemName: symbol)
                                .contentTransition(.symbolEffect(.replace))
                                .symbolEffect(.bounce, value: wearing)
                        } else {
                            RoweKineticIcon(symbol, size: 16, weight: .semibold,
                                            trigger: wearing ? 1 : 0, reduceMotion: reduceMotion)
                        }
                        Text(wearing ? "Take it off" : "Wear it").contentTransition(.opacity)
                    }
                }
                .buttonStyle(RoweAchievementGlassPillStyle(role: .primary, fullWidth: true))
                .accessibilityValue(wearing ? "Wearing this badge" : "Not worn")

                ShareLink(
                    item: EarnedBadgeShare(id: selected.id, title: selected.title, detail: selected.detail),
                    preview: SharePreview(selected.title, image:
                        RoweIconRenderer.swiftUIImage(systemName: "medal.fill", size: 32, pack: iconPack)
                            ?? Image(systemName: "medal.fill"))
                ) {
                    RoweFunctionalLabel(Text("Show a friend"), symbol: "square.and.arrow.up")
                }
                .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, fullWidth: true))
            } else {
                Button {
                    RoweMicroFeedback.tap(enabled: !reduceMotion)
                    withAnimation(spring) { showHow.toggle() }
                } label: {
                    RoweFunctionalLabel(Text(showHow ? "Hide progress" : "How far?"), symbol: "flag.checkered")
                }
                .buttonStyle(RoweAchievementGlassPillStyle(role: .primary, fullWidth: true))

                Text("Locked · \(selected.category)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 28)
            }
        }
        .frame(maxWidth: 440)
    }

    private var album: some View {
        ScrollView {
            if dynamicType.isAccessibilitySize {
                LazyVStack(spacing: 8) {
                    ForEach(badges) { badge in
                        Button { pickFromAlbum(badge) } label: {
                            HStack(spacing: 12) {
                                RoweCabinetHeroSticker(badge: badge, size: 55, namespace: galleryHero, reduceMotion: reduceMotion)
                                VStack(alignment: .leading) {
                                    Text(badge.title).font(.headline)
                                    Text(status(badge)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .roweAchievementGlassRoundedRect(radius: 16, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            } else {
                StickerBookLayout {
                    ForEach(Array(badges.enumerated()), id: \.element.id) { index, badge in
                        Button { pickFromAlbum(badge) } label: {
                            GeometryReader { cell in
                                let side = BadgeCabinetGeometry.squareSide(cell.size.width, cell.size.height)
                                RoweCabinetHeroSticker(badge: badge, size: side, namespace: galleryHero, reduceMotion: reduceMotion)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .padding(4)
                            .rotationEffect(.degrees(reduceMotion ? 0 : StickerBookLayout.tilt(index)))
                            .overlay(alignment: .bottomTrailing) {
                                if equippedBadgeID == badge.id {
                                    RoweCabinetWearMark(size: 16)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RoweAchievementCirclePressStyle())
                        .accessibilityLabel(badge.title)
                        .accessibilityValue(status(badge))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 9)
            }
        }
    }

    private func status(_ badge: RoweAchievementProgress) -> String {
        if badge.id == equippedBadgeID { return "Wearing" }
        return badge.isUnlocked ? "Earned" : "Locked"
    }

    private func pickFromAlbum(_ badge: RoweAchievementProgress) {
        RoweMicroFeedback.tap(enabled: !reduceMotion)
        withAnimation(spring) {
            select(badge.id)
            gallery = false
        }
    }

    private func change(_ next: Int) {
        guard badges.indices.contains(next), next != index else { return }
        RoweMicroFeedback.detent(enabled: !reduceMotion)
        withAnimation(spring) { select(badges[next].id) }
    }
}

/// A deterministic stamp-book composition instead of a regular grid. Each
/// five-sticker spread has its own hero and margins; alternate spreads mirror.
/// Child sizes stay square, targets stay >=44pt, and reading order follows the ledger.
private struct StickerBookLayout: Layout {
    static func tilt(_ index: Int) -> Double { [-8.0, 6, -3, 10, -6][index % 5] }

    private func info(at index: Int, width: CGFloat) -> (point: CGPoint, side: CGFloat) {
        let box = BadgeCabinetGeometry.bookSlot(index: index, width: width)
        return (CGPoint(x: box.midX, y: box.midY), box.width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        let bottom = subviews.indices.reduce(CGFloat.zero) { previous, index in
            let box = info(at: index, width: width)
            return max(previous, box.point.y + box.side * 0.57)
        }
        return CGSize(width: width, height: bottom + 8)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for i in subviews.indices {
            let box = info(at: i, width: bounds.width)
            subviews[i].place(
                at: CGPoint(x: bounds.minX + box.point.x, y: bounds.minY + box.point.y),
                anchor: .center,
                proposal: ProposedViewSize(width: box.side, height: box.side)
            )
        }
    }
}

private struct BadgeFilmstrip: View {
    let badges: [RoweAchievementProgress]
    let index: Int
    let reduceMotion: Bool
    let namespace: Namespace.ID
    let select: (Int) -> Void

    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.31, dampingFraction: 0.86)))
    private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let metrics = BadgeCabinetGeometry.filmstripMetrics(geo.size)
            let size = metrics.side
            let pitch = metrics.pitch
            ZStack {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    if abs(i - index) <= 2 {
                        let pose = BadgeCabinetGeometry.pose(
                            item: i,
                            selected: index,
                            count: badges.count,
                            drag: drag,
                            pitch: pitch,
                            height: geo.size.height,
                            reduced: reduceMotion
                        )
                        Button { select(i) } label: {
                            RoweCabinetHeroSticker(badge: badge, size: size, namespace: namespace, reduceMotion: reduceMotion)
                                .scaleEffect(pose.scale)
                                .rotationEffect(.degrees(Double(pose.angle)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                        .offset(x: pose.x, y: pose.y)
                        .zIndex(Double(pose.scale))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 9)
                    .updating($drag) { v, state, transaction in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        transaction.animation = nil
                        state = v.translation.width
                    }
                    .onEnded { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        let travel = abs(v.predictedEndTranslation.width) > abs(v.translation.width)
                            ? v.predictedEndTranslation.width : v.translation.width
                        if abs(travel) > pitch * 0.16 {
                            select(index + (travel < 0 ? 1 : -1))
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Badge carousel")
            .accessibilityValue(badges.indices.contains(index) ? badges[index].title : "")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: select(index + 1)
                case .decrement: select(index - 1)
                @unknown default: break
                }
            }
        }
    }
}

/// Adapted from the footage's podium without inventing people or ranking private workspaces.
struct RowePodiumEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
}

private struct RoweActivityShelf: View {
    let activityByPeriod: [String: [RowePodiumEntry]]
    let reduceMotion: Bool

    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var period = "week"
    @State private var focusedID: String?

    private var ranked: [RowePodiumEntry] {
        (activityByPeriod[period] ?? []).filter { $0.count > 0 }.sorted {
            $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count
        }
    }
    private var focused: RowePodiumEntry? { ranked.first { $0.id == focusedID } ?? ranked.first }
    private var maxCount: Int { max(1, ranked.first?.count ?? 0) }
    private var selectionAnimation: Animation? { reduceMotion ? nil : RoweMotion.pillGlide(reduceMotion: false) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            RoweFunctionalLabel(Text("Badge podium"), symbol: "chart.bar.fill")
                .font(.system(.title3, design: .rounded, weight: .bold))
            Text("Your top categories · Only visible to you")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Picker("Activity period", selection: $period.animation(selectionAnimation)) {
                Text("Week").tag("week")
                Text("Month").tag("month")
                Text("Year").tag("year")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 285)
            .onChange(of: period) { _, _ in focusedID = nil }

            if ranked.isEmpty {
                VStack(spacing: 11) {
                    RoweIsometricArtwork(kind: .spaceStats, size: 112, isPaused: reduceMotion)
                    Text("No badges earned this \(period)").font(.headline)
                    Text("Open a badge below to see how to earn it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 235)
            } else {
                // Horizontal overflow is intentional on compact screens, as in the reference;
                // large type keeps the numbers and category names out of the art.
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 9) {
                        ForEach(ranked) { entry in
                            let active = entry.id == focused?.id
                            let rank = 1 + ranked.prefix { $0.count > entry.count }.count
                            let key = categoryArtKey(entry.id, title: entry.title)
                            let finish = RoweBadgeFinish(id: key)
                            let fill = active ? Color(roweMicroHex: "BDF45E") : finish.light
                            Button {
                                RoweMicroFeedback.tap(enabled: !reduceMotion)
                                withAnimation(selectionAnimation) { focusedID = entry.id }
                            } label: {
                                VStack(spacing: -5) {
                                    BloubMascotView(
                                        state: finish.pose,
                                        expression: active ? .proud : .happy,
                                        color: finish.ink,
                                        size: active ? 78 : 62,
                                        frozenAt: finish.pose.previewPoseTime,
                                        reducedMotion: true,
                                        interactive: false
                                    )
                                    .allowsHitTesting(false)
                                    .rotationEffect(.degrees(reduceMotion ? 0 : finish.tilt))
                                    .zIndex(1)
                                    VStack(spacing: 5) {
                                        Text(entry.title)
                                            .font(.caption.weight(.bold))
                                            .multilineTextAlignment(.center)
                                            .lineLimit(3)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                            .foregroundStyle(active ? .white : .black)
                                            .background(active ? Color.black : .white.opacity(0.82), in: Capsule())
                                        Text("\(entry.count)")
                                            .font(.system(.title, design: .rounded, weight: .heavy))
                                            .foregroundStyle(Color.black)
                                            .monospacedDigit()
                                        Text("#\(rank)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.black.opacity(0.66))
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.top, 10)
                                    .frame(
                                        width: dynamicType.isAccessibilitySize ? 144 : 104,
                                        height: (dynamicType.isAccessibilitySize ? 174 : 114)
                                            + 105 * CGFloat(entry.count) / CGFloat(maxCount)
                                    )
                                    .background {
                                        UnevenRoundedRectangle(topLeadingRadius: 23, topTrailingRadius: 23)
                                            .fill(
                                                LinearGradient(
                                                    colors: [fill, fill.opacity(0.79), fill.opacity(0.05)],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                            )
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(entry.title), rank \(rank)")
                            .accessibilityValue("\(entry.count) badges earned this \(period)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                    .padding(.top, 5)
                    .padding(.bottom, 3)
                }
                .scrollIndicators(.hidden)
                .background(RowePodiumLandscape())

                if let focused {
                    Text("\(focused.title) · \(focused.count) earned this \(period)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func categoryArtKey(_ id: String, title: String) -> String {
        let s = (id + " " + title).lowercased()
        if s.contains("writ") || s.contains("note") || s.contains("document") { return "notes.1" }
        if s.contains("task") { return "tasks.5" }
        if s.contains("pin") { return "pins.1" }
        if s.contains("habit") || s.contains("focus") { return "habits.5" }
        if s.contains("class") { return "classes.1" }
        return id
    }
}

/// Export only this earned medallion. No account identifier, workspace titles or ledger
/// leave the app, and rendering happens only after the user opens the native share flow.
private struct EarnedBadgeShare: Transferable, Sendable {
    let id: String
    let title: String
    let detail: String
    var caption: String { "I earned the " + title + " badge in Rowe! " + detail }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            try await item.renderPNG()
        }
        ProxyRepresentation(exporting: \.caption)
    }

    @MainActor
    private func renderPNG() throws -> Data {
        let art = VStack(spacing: 12) {
            Text("ROWE  /  ACHIEVEMENTS")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .tracking(2.3)
                .foregroundStyle(Color(white: 0.35))
            RoweAchievementArtwork(badgeID: id, size: 196, isUnlocked: true)
            Text(title)
                .font(.system(size: 32, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.black)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.system(size: 16))
                .foregroundStyle(Color(white: 0.27))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(32)
        .frame(width: 420)
        .background(
            LinearGradient(
                colors: [.white, RoweBadgeFinish(id: id).light.opacity(0.45)],
                startPoint: .top,
                endPoint: .bottomTrailing
            )
        )
        .background(.white)
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: art)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
