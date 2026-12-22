import Accessibility
import SwiftUI
import RoweCore

/// Shared bridge between the account-scoped RoweCore store and the collectible gallery.
/// Never hide earned badges behind the network: the last known ledger is local-first.
struct RoweAchievementsDestination: View {
    @Bindable var store: WorkspaceStore
    @State private var refreshInProgress = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        Group {
            if store.hasLoadedFromDisk {
                RoweAchievementsView(
                    // Keep earned stickers together. Stable ties retain the catalog order.
                    achievements: store.achievements.sorted { lhs, rhs in
                        if lhs.isUnlocked != rhs.isUnlocked { return lhs.isUnlocked }
                        if let a = lhs.unlockedAt, let b = rhs.unlockedAt { return a > b }
                        return lhs.target < rhs.target
                    },
                    equippedBadgeID: store.wornAchievementID,
                    activityByPeriod: activityByPeriod,
                    reduceAnimations: systemReduceMotion || store.settings.reduceAnimations,
                    communityStore: store,
                    onEquip: { store.setWornAchievement($0) }
                )
                .id(AccountScope(server: store.authSession?.serverURL, user: store.authSession?.user.id))
                .safeAreaInset(edge: .top, spacing: 0) {
                    if store.isSignedIn, let message = store.achievementSyncError {
                        HStack(spacing: 10) {
                            Image(systemName: "icloud.slash").accessibilityHidden(true)
                            Text(message).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                            Button("Retry") { Task { await refresh() } }
                                .buttonStyle(RoweAchievementGlassPillStyle(role: .secondary, compact: true))
                                .disabled(refreshInProgress)
                                .accessibilityLabel("Retry badge sync")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .roweAchievementGlassRoundedRect(radius: 18, interactive: false)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                    }
                }
                .refreshable { await refresh() }
            } else {
                RoweIsometricEmptyStateView(
                    kind: .spaceStats,
                    title: "Opening your badges…",
                    message: "Loading this workspace’s progress.",
                    isPaused: systemReduceMotion || store.settings.reduceAnimations
                )
            }
        }
        .environment(\.roweAchievementReducedMotion, systemReduceMotion || store.settings.reduceAnimations)
    }

    @MainActor private func refresh() async {
        guard store.isSignedIn, !refreshInProgress else { return }
        refreshInProgress = true
        defer { refreshInProgress = false }
        await store.refreshAchievements()
    }

    private var activityByPeriod: [String: [RowePodiumEntry]] {
        let earned = store.achievements.compactMap { badge -> RoweBadgePodium.EarnedBadge? in
            guard badge.isUnlocked, let date = badge.unlockedAt else { return nil }
            return .init(id: badge.id, category: badge.category, date: date)
        }
        return RoweBadgePodium.periods(for: earned).mapValues { counts in
            counts.map { RowePodiumEntry(id: $0.category, title: $0.category.capitalized, count: $0.count) }
        }
    }

    private struct AccountScope: Hashable {
        let server: String?
        let user: String?
    }
}

/// A worn badge belongs to the current profile; do not decorate another account’s avatar.
struct RoweWornAchievementMark: View {
    let store: WorkspaceStore
    let size: CGFloat

    @ViewBuilder var body: some View {
        if let id = store.wornAchievementID,
           let badge = store.achievements.first(where: { $0.id == id && $0.isUnlocked }) {
            RoweAchievementArtwork(badgeID: id, size: size, isUnlocked: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Wearing the \(badge.title) badge")
                .allowsHitTesting(false)
        }
    }
}

/// React only to a milestone earned by a local action, never the entire synced or
/// backfilled ledger. An existing award does not replay on launch or scene activation.
struct RoweAchievementUnlockNotice: ViewModifier {
    let store: WorkspaceStore
    let enabled: Bool
    let onOpen: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var notice: RoweAchievementProgress?

    private var motion: Animation? {
        systemReduceMotion || store.settings.reduceAnimations ? nil : .spring(response: 0.34, dampingFraction: 0.88)
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let notice, enabled, scenePhase == .active {
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(motion) { self.notice = nil }
                            onOpen()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "rosette")
                                    .font(.title3.weight(.semibold)).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Achievement unlocked")
                                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(notice.title).font(.headline).lineLimit(2)
                                }
                            }
                            .padding(.leading, 16)
                            .padding(.trailing, 8)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Achievement unlocked: \(notice.title)")
                        .accessibilityHint("Opens your badges")

                        Button {
                            withAnimation(motion) { self.notice = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Dismiss achievement")
                    }
                    .buttonStyle(.plain)
                    .roweAchievementGlassRoundedRect(radius: 20, interactive: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .transition(.opacity)
                }
            }
            .onChange(of: store.latestAchievementUnlock?.id) { _, _ in
                guard enabled, scenePhase == .active, store.hasLoadedFromDisk,
                      let earned = store.latestAchievementUnlock else { return }
                withAnimation(motion) { notice = earned }
                AccessibilityNotification.Announcement("Achievement unlocked: \(earned.title)").post()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { notice = nil }
            }
            .onChange(of: store.authSession?.user.id) { _, _ in notice = nil }
            .onChange(of: store.authSession?.serverURL) { _, _ in notice = nil }
            .onChange(of: enabled) { _, enabled in if !enabled { notice = nil } }
            .task(id: notice?.id) {
                guard let id = notice?.id, !voiceOver else { return }
                do {
                    try await Task.sleep(for: .seconds(6))
                    guard notice?.id == id else { return }
                    withAnimation(motion) { notice = nil }
                } catch {
                    // A newer award, sign-out or scene disappearance cancels dismissal.
                }
            }
    }
}
