import SwiftUI
import RoweCore
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO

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
    @State private var gallery = false
    // The handle remains mounted in both detents. Its global drag stays continuous
    // as the surface moves under the finger; a cancelled gesture settles back.
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.88)))
    private var cabinetPull: CGFloat = 0
    @Namespace private var cabinet

    private var earned: Int { achievements.filter(\.isUnlocked).count }
    private var selected: RoweAchievementProgress? {
        achievements.first { $0.id == selectedID }
            ?? achievements.first { $0.id == equippedBadgeID && $0.isUnlocked }
            ?? achievements.first
    }
    private var paper: Color { scheme == .dark ? Color(white: 0.095) : .white }
    private var canvas: Color { scheme == .dark ? Color(white: 0.065) : Color(white: 0.975) }
    private var spring: Animation? { reduceMotion ? nil : RoweMotion.elasticBouncy(reduceMotion: false) }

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
                                    Text("YOUR WORKSPACE").font(.caption2.bold()).tracking(1.65).foregroundStyle(.secondary)
                                    Text("Achievements").font(.system(.largeTitle, design: .rounded, weight: .bold))
                                    Text("Your work, in little milestones.").font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 6)
                                if let id = equippedBadgeID, let badge = achievements.first(where: { $0.id == id && $0.isUnlocked }) {
                                    Button { present(badge.id) } label: {
                                        RoweAchievementArtwork(badgeID: id, size: 48, isUnlocked: true)
                                            .frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityLabel("Wearing \(badge.title). View badge.")
                                }
                            }
                            }
                            if let store = communityStore, store.isSignedIn, let session = store.authSession {
                                RoweCommunityBoardSection(store: store, scope: RoweBoardScope(session), participationChanged: { showingCommunity = $0 }) {
                                    RoweActivityShelf(activityByPeriod: activityByPeriod, reduceMotion: reduceMotion)
                                }
                            } else if !achievements.isEmpty {
                                RoweActivityShelf(activityByPeriod: activityByPeriod, reduceMotion: reduceMotion)
                            } else {
                                VStack(spacing: 12) {
                                    RoweIsometricArtwork(kind: .welcome, size: 108, isPaused: reduceMotion)
                                    Text("No badges to show yet").font(.headline)
                                    Text("Your achievement collection will appear here.").font(.subheadline).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(.vertical, 30)
                            }
                        }
                        .padding(.horizontal, width > 600 ? 32 : 20)
                        .padding(.vertical, width > 600 ? 28 : 20)
                    }
                    if !achievements.isEmpty { Color.clear.frame(height: min(146, geo.size.height * 0.67)) }
                }
                .frame(maxWidth: width)
                .allowsHitTesting(!studioOpen)
                .accessibilityHidden(studioOpen)
                if let selected {
                    cabinetPanel(selected: selected, width: width, height: geo.size.height)
                }
            }
        }
        .onChange(of: achievements.map(\.id)) { _, ids in
            if ids.isEmpty { studioOpen = false; selectedID = nil }
            else if let selectedID, !ids.contains(selectedID) { self.selectedID = ids.first }
        }
    }

    private func cabinetPanel(selected: RoweAchievementProgress, width: CGFloat, height: CGFloat) -> some View {
        let rest = min(146, height * 0.67)
        let full = max(rest, min(height - 10, 820))
        let travel = max(1, full - rest)
        let compact = max(1, width - (width > 600 ? 44 : 16))
        let expanded = min(width, 660)
        let phase = BadgeCabinetGeometry.phase(open: studioOpen, drag: cabinetPull, travel: travel, reduced: reduceMotion)
        let panelWidth = compact + (expanded - compact) * phase
        let panelHeight = rest + travel * phase
        let shape = RoundedRectangle(cornerRadius: 24 + 6 * phase, style: .continuous)
        let tracking = BadgeCabinetGeometry.projectsDrag(open: studioOpen, gallery: gallery,
                                                        pull: cabinetPull, reduced: reduceMotion)
        let reveal = tracking ? BadgeCabinetGeometry.detailsFraction(phase) : (studioOpen ? 1 : 0)
        return ZStack(alignment: .bottom) {
            Color.black.opacity(Double(phase) * (scheme == .dark ? 0.45 : 0.21))
                .ignoresSafeArea().onTapGesture { dismiss() }
                .allowsHitTesting(studioOpen).accessibilityHidden(true)

            VStack(spacing: 0) {
                // A persistent handle with keyboard, switch-control, and pointer equivalents.
                Button {
                    if studioOpen { dismiss() } else { present(selected.id) }
                } label: {
                    Capsule().fill(.secondary.opacity(0.36)).frame(width: 37, height: 4)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(studioOpen ? "Close badges" : "Open badges")
                .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($cabinetPull) { value, pull, transaction in
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        transaction.animation = nil
                        pull = value.translation.height
                    }
                    .onEnded { value in
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        let next = BadgeCabinetGeometry.settledOpen(open: studioOpen, dy: value.translation.height,
                                                                  projected: value.predictedEndTranslation.height, travel: travel)
                        if next && !studioOpen { present(selected.id) }
                        else if !next && studioOpen { dismiss() }
                    })

                ZStack(alignment: .top) {
                    if !studioOpen || tracking {
                        shelfTray(selected: selected)
                            .opacity(Double(1 - reveal))
                            .accessibilityHidden(studioOpen).allowsHitTesting(!studioOpen && !tracking)
                    }
                    if studioOpen || tracking {
                        RoweBadgeStudio(badges: achievements, selected: selected, equippedBadgeID: equippedBadgeID,
                                        gallery: $gallery, namespace: cabinet,
                                        select: { selectedID = $0 }, equip: onEquip, close: dismiss, reduceMotion: reduceMotion)
                            // Preserve the expanded composition throughout the crossfade.
                            // The outer surface clips it instead of squeezing its contents.
                            .frame(width: max(1, panelWidth), height: max(1, full - 44), alignment: .top)
                            .opacity(Double(reveal))
                            .accessibilityAddTraits(.isModal)
                            .accessibilityHidden(!studioOpen).allowsHitTesting(studioOpen && !tracking)
                    }
                }
                .frame(width: max(1, panelWidth), height: max(1, panelHeight - 44), alignment: .top)
                .overlayPreferenceValue(CabinetAnchors.self) { anchors in
                    if !studioOpen || tracking {
                        projectedStickers(anchors, phase: phase, selected: selected)
                            .opacity(Double(1 - reveal))
                    }
                }
                // Both presentations briefly exist during a drag: the live projection
                // is authoritative then, never two matched-geometry sources per badge.
                .environment(\.roweBadgeTracking, tracking)
            }
            .frame(width: max(1, panelWidth), height: max(1, panelHeight), alignment: .top)
            .background(shape.fill(paper))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.07 + Double(phase) * 0.08), radius: 13 + phase * 8, y: 3)
            .padding(.bottom, 6 + max(0, (height - full) / 2 - 6) * (width > 600 ? phase : 0))
        }
    }

    /// One projection layer follows the scroll view's real thumb anchors. While
    /// dragging, each visible sticker moves on its own square path into the hero
    /// arc. The store and the destination never have to invent scroll offsets.
    private func shelfTray(selected: RoweAchievementProgress) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { present(selected.id) } label: {
                HStack {
                    Text("Badges").font(.system(.title3, design: .rounded, weight: .bold))
                    Spacer()
                    Text("\(earned) of \(achievements.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(.horizontal, 17).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(achievements) { badge in
                        Button { present(badge.id) } label: {
                            Color.clear.frame(width: 52, height: 52).contentShape(Rectangle())
                                .anchorPreference(key: CabinetAnchors.self, value: .bounds) { [.thumb(badge.id): $0] }
                        }.buttonStyle(.plain).accessibilityLabel(badge.title)
                            .accessibilityValue(badge.isUnlocked ? "Earned" : "Locked")
                    }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }.scrollIndicators(.hidden)
            Spacer(minLength: 0)
        }
    }

    /// Resolve both endpoints in the very same SwiftUI layout pass. Measuring
    /// the live filmstrip also accounts for accessibility fonts, header wrapping,
    /// the current scroll offset and a Mac window resizing during a gesture.
    private func projectedStickers(_ anchors: [CabinetAnchor: Anchor<CGRect>], phase: CGFloat,
                                   selected: RoweAchievementProgress) -> some View {
        let chosen = achievements.firstIndex { $0.id == selected.id } ?? 0
        return GeometryReader { geo in
            let film = anchors[.filmstrip].map { geo[$0] }
            ZStack(alignment: .topLeading) {
                ForEach(Array(achievements.enumerated()), id: \.element.id) { index, badge in
                    if let anchor = anchors[.thumb(badge.id)] {
                        let source = geo[anchor]
                        let target = BadgeCabinetGeometry.flight(source: source, film: film, item: index,
                                                                  selected: chosen, count: achievements.count,
                                                                  phase: phase, reduced: reduceMotion)
                        if target.box.maxX >= 0 && target.box.minX <= geo.size.width {
                            FlightSticker(badge: badge, namespace: cabinet, reduceMotion: reduceMotion)
                                .frame(width: target.box.width, height: target.box.height)
                                .rotationEffect(.degrees(Double(target.angle)))
                                .overlay(alignment: .bottomTrailing) {
                                    if badge.id == equippedBadgeID {
                                        Image(systemName: "checkmark.circle.fill").font(.caption)
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black)
                                    }
                                }
                                .position(x: target.box.midX, y: target.box.midY)
                                .zIndex(Double(target.box.width))
                        }
                    }
                }
            }.frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private func present(_ id: String?) {
        guard let id, achievements.contains(where: { $0.id == id }) else { return }
        withAnimation(spring) { selectedID = id; gallery = false; studioOpen = true }
    }
    private func dismiss() { withAnimation(spring) { studioOpen = false; gallery = false } }
}

private struct BadgeTrackingKey: EnvironmentKey {
    static let defaultValue = false
}
private extension EnvironmentValues {
    var roweBadgeTracking: Bool {
        get { self[BadgeTrackingKey.self] }
        set { self[BadgeTrackingKey.self] = newValue }
    }
}

private enum CabinetAnchor: Hashable, Sendable { case thumb(String), filmstrip }
private struct CabinetAnchors: PreferenceKey {
    static var defaultValue: [CabinetAnchor: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [CabinetAnchor: Anchor<CGRect>], nextValue: () -> [CabinetAnchor: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Both endpoints propose a square to a single, resizable sticker, so a
/// transfer between filmstrip, tray, and stamp book never stretches its face.
private struct FlightSticker: View {
    let badge: RoweAchievementProgress
    let namespace: Namespace.ID
    let reduceMotion: Bool
    @Environment(\.roweBadgeTracking) private var tracking
    private var square: some View {
        GeometryReader { geo in
            let side = BadgeCabinetGeometry.squareSide(geo.size.width, geo.size.height)
            RoweAchievementArtwork(badgeID: badge.id, size: side, isUnlocked: badge.isUnlocked)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    @ViewBuilder var body: some View {
        if reduceMotion || tracking { square }
        else { square.matchedGeometryEffect(id: "sticker." + badge.id, in: namespace) }
    }
}

private struct RoweBadgeStudio: View {
    let badges: [RoweAchievementProgress]
    let selected: RoweAchievementProgress
    let equippedBadgeID: String?
    @Binding var gallery: Bool
    let namespace: Namespace.ID
    let select: (String) -> Void
    let equip: (String?) -> Void
    let close: () -> Void
    let reduceMotion: Bool

    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.colorScheme) private var scheme
    @State private var showHow = false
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
                    RoweAchievementArtwork(badgeID: worn.id, size: 45, isUnlocked: true)
                } else {
                    BloubMascotView(state: .wink, expression: .happy, color: .accentColor,
                                    size: 45, frozenAt: 0.8, reducedMotion: true, interactive: false)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Badges").font(.system(.title3, design: .rounded, weight: .bold))
                    Text("\(earned) of \(badges.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 3)
                iconButton(gallery ? "rectangle.stack" : "square.grid.2x2", label: gallery ? "Show badge carousel" : "Show all badges") {
                    withAnimation(spring) { gallery.toggle(); showHow = false }
                }
                iconButton("chevron.down", label: "Close badges", action: close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.bottom, 5)
            .contentShape(Rectangle())
            if gallery {
                album
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        BadgeFilmstrip(badges: badges, index: index, reduceMotion: reduceMotion, namespace: namespace, select: change)
                            .frame(height: dynamicType.isAccessibilitySize ? 178 : 218)
                            .anchorPreference(key: CabinetAnchors.self, value: .bounds) { [.filmstrip: $0] }
                        HStack(spacing: 8) {
                            iconButton("chevron.left", label: "Previous badge") { change(index - 1) }.disabled(index == 0)
                            Text("\(index + 1) / \(badges.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            iconButton("chevron.right", label: "Next badge") { change(index + 1) }.disabled(index + 1 >= badges.count)
                        }
                        ZStack {
                            VStack(spacing: 8) {
                                Text(selected.title)
                                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                                    .multilineTextAlignment(.center)
                                Text(selected.detail)
                                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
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
                            Label("\(remaining) more to earn this badge", systemImage: "flag.checkered")
                                .font(.subheadline).multilineTextAlignment(.center)
                                .padding(12).frame(maxWidth: 360)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 12).frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
                actions.padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .onChange(of: selected.id) { _, _ in showHow = false }
        .accessibilityAction(.escape, close)
    }

    private var ghostProgress: some View {
        let current = min(max(0, selected.current), max(0, selected.target))
        let fraction = CGFloat(current) / CGFloat(max(1, selected.target))
        let tone = RoweBadgeFinish(id: selected.id).ink
        return VStack(spacing: 5) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.13))
                    Capsule().fill(tone).frame(width: max(0, g.size.width * fraction))
                }
            }.frame(width: 108, height: 4)
            Text("\(current) of \(selected.target)").font(.caption.monospacedDigit())
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("Progress").accessibilityValue("\(current) of \(selected.target)")
    }

    private var actions: some View {
        VStack(spacing: 6) {
            if selected.isUnlocked {
                let wearing = equippedBadgeID == selected.id
                Button { withAnimation(spring) { equip(wearing ? nil : selected.id) } } label: {
                    HStack(spacing: 8) {
                        let icon = Image(systemName: wearing ? "checkmark.seal.fill" : "medal.fill")
                        if reduceMotion { icon } else {
                            icon.contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: wearing)
                        }
                        Text(wearing ? "Take it off" : "Wear it").contentTransition(.opacity)
                    }.frame(maxWidth: .infinity, minHeight: 47).contentShape(Capsule())
                }.buttonStyle(AchievementPillStyle(primary: true))
                    .accessibilityValue(wearing ? "Wearing this badge" : "Not worn")
                ShareLink(item: EarnedBadgeShare(id: selected.id, title: selected.title, detail: selected.detail),
                          preview: SharePreview(selected.title, image: Image(systemName: "medal.fill"))) {
                    Label("Show a friend", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Capsule())
                }.buttonStyle(AchievementPillStyle(primary: false))
            } else {
                Button { withAnimation(spring) { showHow.toggle() } } label: {
                    Label(showHow ? "Hide progress" : "How far?", systemImage: "flag.checkered")
                        .frame(maxWidth: .infinity, minHeight: 47).contentShape(Capsule())
                }.buttonStyle(AchievementPillStyle(primary: true))
                Text("Locked · \(selected.category)").font(.caption).foregroundStyle(.secondary).frame(minHeight: 32)
            }
        }.frame(maxWidth: 440)
    }

    private var album: some View {
        ScrollView {
            if dynamicType.isAccessibilitySize {
                LazyVStack(spacing: 6) {
                    ForEach(badges) { badge in
                        Button { pickFromAlbum(badge) } label: {
                            HStack(spacing: 12) {
                                FlightSticker(badge: badge, namespace: namespace, reduceMotion: reduceMotion)
                                    .frame(width: 55, height: 55)
                                VStack(alignment: .leading) {
                                    Text(badge.title).font(.headline)
                                    Text(status(badge)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            } else {
                StickerBookLayout {
                    ForEach(Array(badges.enumerated()), id: \.element.id) { index, badge in
                        Button { pickFromAlbum(badge) } label: {
                            FlightSticker(badge: badge, namespace: namespace, reduceMotion: reduceMotion)
                                .padding(4)
                                .rotationEffect(.degrees(reduceMotion ? 0 : StickerBookLayout.tilt(index)))
                                .overlay(alignment: .bottomTrailing) {
                                    if equippedBadgeID == badge.id {
                                        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black)
                                    }
                                }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(badge.title).accessibilityValue(status(badge))
                    }
                }.padding(.horizontal, 8).padding(.vertical, 9)
            }
        }
    }

    private func status(_ badge: RoweAchievementProgress) -> String {
        if badge.id == equippedBadgeID { return "Wearing" }
        return badge.isUnlocked ? "Earned" : "Locked"
    }
    private func pickFromAlbum(_ badge: RoweAchievementProgress) {
        withAnimation(spring) { select(badge.id); gallery = false }
    }

    private func change(_ next: Int) {
        guard badges.indices.contains(next), next != index else { return }
        withAnimation(spring) { select(badges[next].id) }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).background(.secondary.opacity(0.075), in: Circle()).accessibilityLabel(label)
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
            subviews[i].place(at: CGPoint(x: bounds.minX + box.point.x, y: bounds.minY + box.point.y),
                              anchor: .center, proposal: ProposedViewSize(width: box.side, height: box.side))
        }
    }
}

private struct AchievementPillStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let ink: Color = scheme == .dark ? .white : .black
        let paper: Color = scheme == .dark ? .black : .white
        return configuration.label.font(.subheadline.weight(.bold))
            .foregroundStyle(primary ? paper : ink)
            .background(primary ? ink : Color.secondary.opacity(0.09), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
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
            let size = metrics.side, pitch = metrics.pitch
            ZStack {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    if abs(i - index) <= 2 {
                        let pose = BadgeCabinetGeometry.pose(item: i, selected: index, count: badges.count, drag: drag,
                                                            pitch: pitch, height: geo.size.height, reduced: reduceMotion)
                        Button { select(i) } label: {
                            FlightSticker(badge: badge, namespace: namespace, reduceMotion: reduceMotion)
                                .frame(width: size, height: size)
                                .scaleEffect(pose.scale)
                                .rotationEffect(.degrees(Double(pose.angle)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityHidden(true)
                        .offset(x: pose.x, y: pose.y)
                        .zIndex(Double(pose.scale))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle()).clipped()
            .simultaneousGesture(DragGesture(minimumDistance: 9)
                .updating($drag) { v, state, _ in
                    if abs(v.translation.width) > abs(v.translation.height) { state = v.translation.width }
                }.onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    let travel = abs(v.predictedEndTranslation.width) > abs(v.translation.width) ? v.predictedEndTranslation.width : v.translation.width
                    if abs(travel) > pitch * 0.16 { select(index + (travel < 0 ? 1 : -1)) }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Badge carousel")
            .accessibilityValue(badges.indices.contains(index) ? badges[index].title : "")
            .accessibilityAdjustableAction { direction in
                switch direction { case .increment: select(index + 1); case .decrement: select(index - 1); @unknown default: break }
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
    @Environment(\.colorScheme) private var scheme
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
            Label("Badge podium", systemImage: "chart.bar.fill")
                .font(.system(.title3, design: .rounded, weight: .bold))
            Text("Badges you earned by category. Only visible to you.")
                .font(.subheadline).foregroundStyle(.secondary)
            Picker("Activity period", selection: $period.animation(selectionAnimation)) {
                Text("Week").tag("week")
                Text("Month").tag("month")
                Text("Year").tag("year")
            }
            .pickerStyle(.segmented).frame(maxWidth: 285)
            .onChange(of: period) { _, _ in focusedID = nil }

            if ranked.isEmpty {
                VStack(spacing: 11) {
                    RoweIsometricArtwork(kind: .spaceStats, size: 112, isPaused: reduceMotion)
                    Text("No badges earned this \(period)").font(.headline)
                    Text("Open a badge below to see how to earn it.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, minHeight: 235)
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
                                withAnimation(selectionAnimation) { focusedID = entry.id }
                            } label: {
                                VStack(spacing: -5) {
                                    BloubMascotView(state: finish.pose, expression: active ? .proud : .happy,
                                                    color: finish.ink, size: active ? 66 : 52,
                                                    frozenAt: finish.pose.previewPoseTime, reducedMotion: true,
                                                    interactive: false)
                                        .allowsHitTesting(false)
                                        .rotationEffect(.degrees(reduceMotion ? 0 : finish.tilt))
                                        .zIndex(1)
                                    VStack(spacing: 5) {
                                        Text(entry.title).font(.caption.weight(.bold)).multilineTextAlignment(.center)
                                            .lineLimit(3).padding(.horizontal, 6).padding(.vertical, 4)
                                            .foregroundStyle(active ? .white : .black)
                                            .background(active ? Color.black : .white.opacity(0.82), in: Capsule())
                                        Text("\(entry.count)").font(.system(.title, design: .rounded, weight: .heavy))
                                            .foregroundStyle(Color.black)
                                            .monospacedDigit()
                                        Text("#\(rank)").font(.caption.weight(.semibold)).foregroundStyle(.black.opacity(0.66))
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.top, 10)
                                    .frame(width: dynamicType.isAccessibilitySize ? 144 : 104,
                                           height: (dynamicType.isAccessibilitySize ? 174 : 114) + 105 * CGFloat(entry.count) / CGFloat(maxCount))
                                    .background {
                                        UnevenRoundedRectangle(topLeadingRadius: 23, topTrailingRadius: 23)
                                            .fill(LinearGradient(colors: [fill, fill.opacity(0.79), fill.opacity(0.05)],
                                                                 startPoint: .top, endPoint: .bottom))
                                    }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(entry.title), rank \(rank)")
                                .accessibilityValue("\(entry.count) badges earned this \(period)")
                                .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }.padding(.top, 5).padding(.bottom, 3)
                }.scrollIndicators(.hidden)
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
                .font(.system(size: 12, weight: .bold, design: .rounded)).tracking(2.3)
                .foregroundStyle(Color(white: 0.35))
            RoweAchievementArtwork(badgeID: id, size: 196, isUnlocked: true)
            Text(title).font(.system(size: 32, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.black).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 16)).foregroundStyle(Color(white: 0.27))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(32).frame(width: 420)
        .background(LinearGradient(colors: [.white, RoweBadgeFinish(id: id).light.opacity(0.45)],
                                   startPoint: .top, endPoint: .bottomTrailing))
        .background(.white).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: art)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
