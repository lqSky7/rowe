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
    @GestureState private var trayLift: CGFloat = 0
    @Namespace private var cabinet

    private var earned: Int { achievements.filter(\.isUnlocked).count }
    private var selected: RoweAchievementProgress? {
        achievements.first { $0.id == selectedID } ?? achievements.first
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
                    if !achievements.isEmpty, !studioOpen {
                        shelfTray
                            .padding(.horizontal, width > 600 ? 24 : 10)
                            .padding(.bottom, 8)
                            .transition(reduceMotion ? .opacity : .identity)
                    }
                }
                .frame(maxWidth: width)
                .allowsHitTesting(!studioOpen)
                .accessibilityHidden(studioOpen)

                if studioOpen, let selected {
                    Color.black.opacity(scheme == .dark ? 0.45 : 0.21)
                        .ignoresSafeArea().onTapGesture { dismiss() }
                        .accessibilityHidden(true).transition(.opacity)
                    let studioWidth = min(width, 660)
                    let studioHeight = min(geo.size.height - min(20, geo.size.height * 0.035), 820)
                    RoweBadgeStudio(
                        badges: achievements, selected: selected, equippedBadgeID: equippedBadgeID,
                        gallery: $gallery, namespace: cabinet,
                        select: { selectedID = $0 }, equip: onEquip, close: dismiss, reduceMotion: reduceMotion
                    )
                    .frame(width: max(1, studioWidth), height: max(1, studioHeight))
                    .background {
                        RoundedRectangle(cornerRadius: 29, style: .continuous)
                            .fill(paper).modifier(CabinetSurface(namespace: cabinet, reduceMotion: reduceMotion))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 22, y: 7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: width > 600 ? .center : .bottom)
                    .accessibilityAddTraits(.isModal)
                    .transition(reduceMotion ? .opacity : .identity)
                }
            }
        }
        .onChange(of: achievements.map(\.id)) { _, ids in
            if ids.isEmpty { studioOpen = false; selectedID = nil }
            else if let selectedID, !ids.contains(selectedID) { self.selectedID = ids.first }
        }
    }

    private var shelfTray: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { present(equippedBadgeID ?? achievements.first?.id) } label: {
                VStack(spacing: 4) {
                    Capsule().fill(.secondary.opacity(0.32)).frame(width: 36, height: 4)
                    HStack {
                        Text("Badges").font(.system(.title3, design: .rounded, weight: .bold))
                        Spacer()
                        Text("\(earned) of \(achievements.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        Image(systemName: "chevron.up").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 17).frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .simultaneousGesture(DragGesture(minimumDistance: 12)
                    .updating($trayLift) { v, lift, _ in lift = min(0, v.translation.height) }
                    .onEnded { v in
                        if v.translation.height < -38 && abs(v.translation.height) > abs(v.translation.width) { present(equippedBadgeID ?? achievements.first?.id) }
                    })
                .accessibilityLabel("Open badges, \(earned) of \(achievements.count) earned")
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(achievements) { badge in
                        Button { present(badge.id) } label: {
                            RoweAchievementArtwork(badgeID: badge.id, size: 52, isUnlocked: badge.isUnlocked)
                                .modifier(StickerFlight(id: badge.id, namespace: cabinet, reduceMotion: reduceMotion))
                                .overlay(alignment: .bottomTrailing) {
                                    if badge.id == equippedBadgeID {
                                        Image(systemName: "checkmark.circle.fill").font(.caption)
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black)
                                    }
                                }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(badge.title)
                            .accessibilityValue(badge.isUnlocked ? "Earned" : "Locked")
                    }
                }.padding(.horizontal, 16).padding(.bottom, 12)
            }.scrollIndicators(.hidden)
        }
        .padding(.top, 5)
        .offset(y: reduceMotion ? 0 : max(-10, trayLift * 0.16))
        .background {
            RoundedRectangle(cornerRadius: 25, style: .continuous).fill(paper)
                .modifier(CabinetSurface(namespace: cabinet, reduceMotion: reduceMotion))
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.20 : 0.065), radius: 14, y: 3)
    }

    private func present(_ id: String?) {
        guard let id, achievements.contains(where: { $0.id == id }) else { return }
        withAnimation(spring) { selectedID = id; gallery = false; studioOpen = true }
    }
    private func dismiss() { withAnimation(spring) { studioOpen = false } }
}

/// Only the cabinet's surface interpolates its frame; the mascot always draws in a square.
/// No separate transition timers, snapshots, or stretched screenshots to get out of sync.
private struct CabinetSurface: ViewModifier {
    let namespace: Namespace.ID
    let reduceMotion: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if reduceMotion { content } else { content.matchedGeometryEffect(id: "badge-cabinet", in: namespace) }
    }
}

private struct StickerFlight: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let reduceMotion: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if reduceMotion { content } else { content.matchedGeometryEffect(id: "sticker." + id, in: namespace) }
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
    @GestureState private var pull: CGFloat = 0
    private var earned: Int { badges.filter(\.isUnlocked).count }
    private var worn: RoweAchievementProgress? {
        badges.first { $0.id == equippedBadgeID && $0.isUnlocked }
    }
    private var index: Int { badges.firstIndex { $0.id == selected.id } ?? 0 }
    private var spring: Animation? { reduceMotion ? nil : RoweMotion.elasticBouncy(reduceMotion: false) }

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.tertiary).frame(width: 38, height: 4)
                .padding(.top, 9).padding(.bottom, 4)
                .accessibilityHidden(true)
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
            .simultaneousGesture(DragGesture(minimumDistance: 15)
                .updating($pull) { value, s, _ in s = max(0, value.translation.height) }
                .onEnded { if $0.translation.height > 55 && abs($0.translation.width) < $0.translation.height { close() } })
            if gallery {
                album
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        BadgeFilmstrip(badges: badges, index: index, reduceMotion: reduceMotion, namespace: namespace, select: change)
                            .frame(height: dynamicType.isAccessibilitySize ? 178 : 218)
                        HStack(spacing: 8) {
                            iconButton("chevron.left", label: "Previous badge") { change(index - 1) }.disabled(index == 0)
                            Text("\(index + 1) / \(badges.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            iconButton("chevron.right", label: "Next badge") { change(index + 1) }.disabled(index + 1 >= badges.count)
                        }
                        Text(selected.title)
                            .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                            .multilineTextAlignment(.center)
                        Text(selected.detail)
                            .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if selected.isUnlocked {
                            if let date = selected.unlockedAt {
                                Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
                                    .font(.subheadline.weight(.semibold))
                            }
                        } else {
                            VStack(spacing: 7) {
                                ProgressView(value: Double(max(0, min(selected.current, selected.target))),
                                             total: Double(max(1, selected.target)))
                                    .tint(RoweBadgeFinish(id: selected.id).ink)
                                Text("\(selected.current) of \(selected.target)").font(.caption.monospacedDigit())
                            }
                            .accessibilityElement(children: .combine)
                            .frame(maxWidth: 195).padding(.top, 6)
                        }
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
        .offset(y: reduceMotion ? 0 : min(pull * 0.24, 22))
        .onChange(of: selected.id) { _, _ in showHow = false }
        .accessibilityAction(.escape, close)
    }

    private var actions: some View {
        VStack(spacing: 6) {
            if selected.isUnlocked {
                let wearing = equippedBadgeID == selected.id
                Button { equip(wearing ? nil : selected.id) } label: {
                    Label(wearing ? "Take it off" : "Wear it", systemImage: wearing ? "checkmark.seal.fill" : "medal.fill")
                        .frame(maxWidth: .infinity, minHeight: 47).contentShape(Capsule())
                }.buttonStyle(AchievementPillStyle(primary: true))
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicType.isAccessibilitySize ? 155 : 115), spacing: 12)], spacing: 18) {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    Button {
                        withAnimation(spring) { select(badge.id); gallery = false }
                    } label: {
                        VStack(spacing: 6) {
                            RoweAchievementArtwork(badgeID: badge.id, size: badge.id == selected.id ? 100 : (i.isMultiple(of: 3) ? 88 : 76), isUnlocked: badge.isUnlocked)
                                .modifier(StickerFlight(id: badge.id, namespace: namespace, reduceMotion: reduceMotion))
                                .rotationEffect(.degrees(reduceMotion ? 0 : [Double(-5), 3, -2, 5][i % 4]))
                            Text(badge.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                            if equippedBadgeID == badge.id {
                                Label("Wearing", systemImage: "checkmark").font(.caption2.weight(.bold))
                            }
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityElement(children: .ignore)
                    .accessibilityLabel(badge.title).accessibilityValue(badge.isUnlocked ? "Earned" : "Locked")
                }
            }.padding(18)
        }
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
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.height - 14, max(88, geo.size.width * 0.58))
            let pitch = size * 0.95
            let raw: CGFloat = reduceMotion ? 0 : drag / max(pitch, 1)
            let edge = (index == 0 && raw > 0) || (index == badges.count - 1 && raw < 0)
            let displacement = max(-1, min(1, raw)) * (edge ? 0.20 : 1.0)
            ZStack {
                ForEach(Array(badges.enumerated()), id: \.element.id) { i, badge in
                    if abs(i - index) <= 2 {
                        let p = CGFloat(i - index) + displacement
                        let weight = min(1, abs(p))
                        Button { select(i) } label: {
                            RoweAchievementArtwork(badgeID: badge.id, size: size, isUnlocked: badge.isUnlocked)
                                .modifier(StickerFlight(id: badge.id, namespace: namespace, reduceMotion: reduceMotion))
                                .scaleEffect(reduceMotion ? 1 - weight * 0.1 : 1 - weight * 0.31)
                                .rotationEffect(.degrees(reduceMotion ? 0 : Double(p) * 5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityHidden(true)
                        .offset(x: p * pitch)
                        .zIndex(Double(2 - weight))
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
