import SwiftUI
import RoweCore

/// The private shelf stays useful offline. Public results are ephemeral and bound
/// to this account's view identity; they never go into the local workspace cache.
struct RoweCommunityBoardSection<PrivateShelf: View>: View {
    let store: WorkspaceStore
    let scope: RoweBoardScope
    let participationChanged: (Bool) -> Void
    @ViewBuilder let privateShelf: () -> PrivateShelf
    @Environment(\.scenePhase) private var phase
    @State private var period: RoweBoardPeriod = .week
    @State private var spotlight: String?
    @State private var offset = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var centerOnSelf = true
    @State private var revision = 0
    @State private var page: RoweBoardPage?
    @State private var joined: Bool?
    @State private var alias = ""
    @State private var consent = false
    @State private var editing = false
    @State private var busy = false
    @State private var confirmingLeave = false
    @State private var uncertainLeave = false
    @State private var message: String?

    private var quietMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }

    private struct Request: Equatable {
        let period: RoweBoardPeriod
        let offset: Int
        let revision: Int
        let active: Bool
    }
    private var request: Request {
        Request(period: period, offset: offset, revision: revision, active: phase == .active)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if joined != true { privateShelf() }
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("COMMUNITY")
                            .font(.caption2.bold())
                            .tracking(1.6)
                            .foregroundStyle(.secondary)
                        Text("Leaderboard")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    }
                    Spacer()
                    RoweAchievementGlassCircleButton(
                        systemImage: "arrow.clockwise",
                        label: "Refresh leaderboard",
                        size: 44,
                        iconSize: 15
                    ) {
                        reload()
                    }
                    .disabled(busy)
                }

                if joined == true, phase == .active, let page, let me = page.me {
                    Text(standing(me, on: page))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if let message {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button {
                            if uncertainLeave { changeMembership(joining: false) } else { reload() }
                        } label: {
                            RoweFunctionalLabel(
                                Text(uncertainLeave ? "Retry leaving" : "Retry loading"),
                                symbol: "arrow.clockwise"
                            )
                        }
                        .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, compact: true))
                        .disabled(busy)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .roweAchievementGlassRoundedRect(radius: 16, interactive: false)
                }

                if joined == true {
                    rankedContent
                    if let sharing = page?.sharesWornBadge {
                        DisclosureGroup("Badge privacy") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Off by default. When on, other participants can see the one badge you are wearing, including its achievement and tier. Changing or taking it off updates your podium after it syncs. No badge history is shared.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Toggle(
                                    "Show my currently worn badge",
                                    isOn: Binding(get: { sharing }, set: { updateBadgeSharing($0) })
                                )
                                .disabled(busy)
                            }
                            .padding(.top, 8)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(14)
                        .roweAchievementGlassRoundedRect(radius: 16, interactive: false)
                    }

                    Button(role: .destructive) {
                        confirmingLeave = true
                    } label: {
                        RoweFunctionalLabel(Text("Leave leaderboard"), symbol: "rectangle.portrait.and.arrow.right")
                    }
                    .buttonStyle(RoweAchievementGlassPillStyle(role: .destructive, compact: true))
                    .disabled(busy)
                    .confirmationDialog("Leave the leaderboard?", isPresented: $confirmingLeave) {
                        Button("Leave and delete my scores", role: .destructive) { changeMembership(joining: false) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Your alias and all leaderboard days will be removed. Your private badges stay yours.")
                    }
                } else if joined == false {
                    Text("Your badge shelf is private. Join only if you want to compare active days with other participants on this server.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if editing {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("PUBLIC ALIAS")
                                    .font(.caption2.bold())
                                    .tracking(1.2)
                                    .foregroundStyle(.secondary)
                                TextField("Choose a public alias", text: $alias)
                                    .autocorrectionDisabled()
                                    .roweAchievementGlassInput(cornerRadius: 14)
                                Text("3–24 letters or numbers. You can also use - or _ between them. Pick something other than your name or email.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }

                            Divider().opacity(0.4)

                            Text("Members see only your alias, rank and number of active days. A day counts after a changed document syncs, at most once per UTC day after joining. Your worn badge is hidden unless you separately turn on badge sharing. No notes, badge history or profile details are shared. Leave any time to delete your scores.")
                                .font(.callout)
                                .foregroundStyle(.secondary)

                            Toggle("Share my alias and active days with participants", isOn: $consent)
                                .font(.subheadline.weight(.medium))
                                .padding(.vertical, 4)

                            HStack(spacing: 10) {
                                Button {
                                    changeMembership(joining: true)
                                } label: {
                                    RoweFunctionalLabel(Text("Join and share"), symbol: "checkmark")
                                }
                                .buttonStyle(RoweAchievementGlassPillStyle(role: .primary))
                                .disabled(!consent || !Self.validAlias(alias) || busy)

                                Button("Cancel") {
                                    editing = false
                                    alias = ""
                                    consent = false
                                }
                                .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary))
                                .disabled(busy)
                            }
                            .padding(.top, 2)
                        }
                        .padding(14)
                        .roweAchievementGlassRoundedRect(radius: 18, interactive: false)
                    } else {
                        Button {
                            editing = true
                        } label: {
                            RoweFunctionalLabel(Text("Choose a leaderboard alias"), symbol: "person.badge.plus")
                        }
                        .buttonStyle(RoweAchievementGlassPillStyle(role: .primary))
                    }
                } else if message == nil {
                    HStack {
                        RoweIsometricArtwork(kind: .spaceStats, size: 54, isPaused: quietMotion)
                        Text("Checking participation…").font(.footnote)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .roweAchievementGlassRoundedRect(radius: 22, interactive: false)
        }
        .task(id: request) { await load(request) }
        .onChange(of: joined) { _, value in participationChanged(value == true) }
        .onChange(of: phase) { _, value in
            if value != .active { page = nil }
        }
    }

    @ViewBuilder private var rankedContent: some View {
        Picker(
            "Leaderboard period",
            selection: Binding(
                get: { period },
                set: {
                    period = $0
                    centerOnSelf = true
                    offset = 0
                    page = nil
                }
            )
        ) {
            ForEach(RoweBoardPeriod.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
        .disabled(busy)

        if phase == .active, let page, page.period == period, page.offset == offset {
            if !page.rows.isEmpty {
                podium(page.rows)
                    .transition(quietMotion ? .identity : .opacity.combined(with: .offset(y: 4)))
            }
            if let me = page.me {
                Text("Active days · One per UTC day with a synced edit")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("From \(page.startUTC) until \(page.endUTC) (exclusive), UTC")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Your alias: \(me.alias)")
                    .font(.subheadline.weight(.bold))
                if page.meOffset != offset, page.meOffset <= 100_000 {
                    Button {
                        centerOnSelf = false
                        offset = page.meOffset
                        self.page = nil
                    } label: {
                        RoweFunctionalLabel(Text("Show my place on the podium"), symbol: "scope")
                    }
                    .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, compact: true))
                }
                if me.activeDays == 0 {
                    Text("No synced edits yet this period. Your next synced change will count.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(page.rows, id: \.alias) { row in
                HStack(spacing: 10) {
                    Text("#\(row.rank)").monospacedDigit().foregroundStyle(.secondary)
                    Text(row.alias).fontWeight(row.isMe ? .bold : .regular)
                    if row.isMe {
                        Text("YOU")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text("\(row.activeDays)").monospacedDigit().fontWeight(.semibold)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Rank \(row.rank), \(row.alias)\(row.isMe ? ", you" : ""), \(row.activeDays) active days"
                )
                Divider()
            }
            if offset > 0 || page.hasMore {
                HStack {
                    Button {
                        centerOnSelf = false
                        offset = max(0, offset - RoweBoardPage.size)
                        self.page = nil
                    } label: {
                        RoweFunctionalLabel(Text("Previous"), symbol: "chevron.left")
                    }
                    .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, compact: true))
                    .disabled(offset == 0 || busy)

                    Spacer()

                    Button {
                        centerOnSelf = false
                        offset += RoweBoardPage.size
                        self.page = nil
                    } label: {
                        HStack(spacing: 5) {
                            Text("Next")
                            RoweInlineGlyph("chevron.right")
                        }
                    }
                    .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, compact: true))
                    .disabled(!page.hasMore || busy)
                }
            }
        } else if message == nil {
            HStack {
                RoweIsometricArtwork(kind: .spaceStats, size: 54, isPaused: quietMotion)
                Text("Loading ranks…").font(.footnote)
            }
        }
    }

    private func standing(_ me: RoweBoardRow, on page: RoweBoardPage) -> String {
        let place = "You’re #\(me.rank)"
        // Only compare adjacent scores on the viewer’s own page. Ties share a rank.
        if let index = page.rows.firstIndex(where: \.isMe),
           let ahead = page.rows[..<index].last(where: { $0.activeDays > me.activeDays }) {
            let gap = ahead.activeDays - me.activeDays
            return "\(place) · \(gap) \(gap == 1 ? "day" : "days") behind \(ahead.alias)"
        }
        return "\(place) · \(me.activeDays) active \(me.activeDays == 1 ? "day" : "days") this \(period.rawValue)"
    }

    private func podium(_ rows: [RoweBoardRow]) -> some View {
        let maximum = max(1, rows.first?.activeDays ?? 1)
        return GeometryReader { geo in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .bottom, spacing: 10) {
                    ForEach(rows.reversed(), id: \.alias) { row in
                        Button {
                            RoweMicroFeedback.tap(enabled: !quietMotion)
                            withAnimation(quietMotion ? nil : .snappy) { spotlight = row.alias }
                        } label: {
                            column(row, maximum: maximum)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(row.alias)
                    }
                }
                .scrollTargetLayout()
                .frame(minHeight: geo.size.height, alignment: .bottom)
            }
            .safeAreaPadding(.horizontal, max(0, (geo.size.width - 108) / 2))
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $spotlight, anchor: .center)
            .scrollIndicators(.hidden)
            .onChange(of: rows, initial: true) { _, values in
                spotlight = (values.first(where: \.isMe) ?? values.first)?.alias
            }
        }
        .frame(height: 340)
        .background(RowePodiumLandscape())
        .padding(.horizontal, -16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityHidden(true) // Full-size text and counts are available in the list.
    }

    private func column(_ row: RoweBoardRow, maximum: Int) -> some View {
        let colors = [
            Color(red: 0.84, green: 0.79, blue: 0.99),
            Color(red: 0.71, green: 0.88, blue: 0.99),
            Color(red: 1, green: 0.82, blue: 0.74),
            Color(red: 0.98, green: 0.77, blue: 0.87)
        ]
        // Keep a participant’s costume stable when ranks change.
        let index = row.alias.utf8.reduce(0) { ($0 * 31 + Int($1)) % colors.count }
        let focused = spotlight == row.alias
        let fill = row.isMe ? Color(red: 0.74, green: 0.96, blue: 0.37) : colors[index]
        let poses: [BloubStateId] = [.wink, .wide, .idle, .notify]
        let pose = poses[index]
        return VStack(spacing: -4) {
            Group {
                if let id = row.wornBadgeId {
                    RoweAchievementArtwork(badgeID: id, size: 78, isUnlocked: true)
                } else {
                    BloubMascotView(
                        state: pose,
                        expression: row.isMe ? .proud : .happy,
                        color: fill,
                        size: 78,
                        frozenAt: pose.previewPoseTime,
                        reducedMotion: true,
                        interactive: false
                    )
                }
            }
            .allowsHitTesting(false)
            .scaleEffect(focused ? 1.08 : 0.84, anchor: .bottom)
            .rotationEffect(.degrees(quietMotion || focused ? 0 : (index.isMultiple(of: 2) ? 6 : -6)))
            .animation(quietMotion ? nil : .spring(response: 0.36, dampingFraction: 0.64), value: focused)
            .zIndex(1)

            VStack(spacing: 4) {
                Text(row.isMe ? "You" : row.alias)
                    .font(.caption.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .foregroundStyle(row.isMe ? Color.white : Color.black)
                    .background(row.isMe ? Color.black : Color.white.opacity(0.9), in: Capsule())
                Text("\(row.rank)")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5).lineLimit(1)
                    .foregroundStyle(.black.opacity(focused ? 0.85 : 0.52))
                Text("\(row.activeDays) \(row.activeDays == 1 ? "day" : "days")").font(.caption.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.top, 5)
            .padding(.horizontal, 3)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 132 + 112 * CGFloat(row.activeDays) / CGFloat(maximum))
            .background(
                LinearGradient(
                    colors: [fill, fill.opacity(0.91), fill.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
            )
        }
        .frame(width: 108)
    }

    private static func validAlias(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]{1,22}[A-Za-z0-9]$"#, options: .regularExpression)
            == value.startIndex..<value.endIndex
    }

    private func reload() {
        page = nil
        centerOnSelf = true
        offset = 0
        revision += 1
    }

    @MainActor private func load(_ key: Request) async {
        guard key.active, !busy else { return }
        do {
            let response = try await store.communityBoard(scope: scope, period: key.period, offset: key.offset)
            guard !Task.isCancelled, key == request, !busy else { return }
            joined = response.joined
            if response.joined, centerOnSelf, response.meOffset != offset, response.meOffset <= 100_000 {
                // Fetch the viewer's real page first, rather than leaving them offstage
                // in large communities or centering on a fabricated “you” point.
                centerOnSelf = false
                page = nil
                offset = response.meOffset
                return
            }
            centerOnSelf = false
            withAnimation(quietMotion ? nil : .easeOut(duration: 0.22)) {
                page = response.joined ? response : nil
            }
            if !response.joined { uncertainLeave = false }
            message = uncertainLeave ? "Leaving was not confirmed. Your listing is still visible; retry leaving." : nil
        } catch {
            guard !Task.isCancelled, key == request, !busy else { return }
            page = nil
            message = uncertainLeave
                ? "Leaving has not been confirmed. Your listing may still be visible."
                : "Couldn’t load this server’s leaderboard. Your private badges aren’t affected."
        }
    }

    @MainActor private func updateBadgeSharing(_ share: Bool) {
        guard joined == true, !busy else { return }
        busy = true
        revision += 1
        Task { @MainActor in
            do {
                try await store.setBoardBadgeSharing(scope: scope, share: share)
                busy = false
                message = nil
                reload()
            } catch {
                busy = false
                page = nil
                message = "Badge visibility wasn't confirmed. Reload your settings before assuming the badge is hidden."
            }
        }
    }

    @MainActor private func changeMembership(joining: Bool) {
        guard !busy, !joining || (consent && Self.validAlias(alias)) else { return }
        busy = true
        revision += 1
        let chosen = alias
        Task { @MainActor in
            do {
                if joining { try await store.joinCommunityBoard(scope: scope, alias: chosen) }
                else { try await store.leaveCommunityBoard(scope: scope) }
                joined = joining
                uncertainLeave = false
                page = nil
                message = nil
                editing = false
                consent = false
                alias = ""
                offset = 0
                busy = false
                reload()
            } catch {
                busy = false
                page = nil
                if joining {
                    // A missing response doesn't prove the join failed. Re-read before claiming privacy.
                    joined = nil
                    message = "Joining wasn't confirmed. \(error.localizedDescription) Check your participation before trying again."
                } else {
                    uncertainLeave = true
                    message = "Leaving wasn't confirmed. Your listing may still be visible. Reconnect and retry leaving."
                }
            }
        }
    }
}

/// A quiet horizon behind the podium, shared by the personal and public boards.
struct RowePodiumLandscape: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let mist = Color(roweMicroHex: "8CB1D0")
            ZStack {
                LinearGradient(colors: [.clear, mist.opacity(0.11), .clear], startPoint: .top, endPoint: .bottom)
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: "cloud.fill")
                        .font(.system(size: i == 1 ? 28 : 44))
                        .foregroundStyle(.white.opacity(scheme == .dark ? 0.07 : 0.92))
                        .position(x: w * [0.12, 0.6, 0.91][i], y: h * [0.22, 0.11, 0.32][i])
                }
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.45))
                    path.addCurve(to: CGPoint(x: w, y: h * 0.43),
                                  control1: CGPoint(x: w * 0.35, y: h * 0.29),
                                  control2: CGPoint(x: w * 0.65, y: h * 0.81))
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.addLine(to: CGPoint(x: 0, y: h))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [mist.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
