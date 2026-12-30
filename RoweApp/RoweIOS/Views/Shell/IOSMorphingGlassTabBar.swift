import Portal
import SwiftUI
import UIKit
import RoweCore

/// Expanding Liquid Glass Workspace Status + Ambient "Now" Calendar Pill (placed cleanly in Home,
/// preserving the native iOS 26 UITabBarController & all default system tab bar gestures).
/// Uses Portal `Lift` + `.spring(response: 0.4, dampingFraction: 0.78)` + dot scale bounce.
struct IOSWorkspaceStatusPill: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSBottomBarCoordinator
    let resolvedAccent: Color
    var onOpenSearch: () -> Void

    @State private var isExpanded: Bool = false
    @State private var dotScale: CGFloat = 1.0

    private var reduceMotion: Bool {
        store.settings.reduceAnimations || systemReduceMotion
    }

    private var morphSpring: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.4, dampingFraction: 0.78)
    }

    private var isDark: Bool { colorScheme == .dark }

    private var statusColor: Color {
        if store.isSyncing { return .blue }
        if store.focusBehavior.isEnabled { return .indigo }
        if !store.isSignedIn { return .orange }
        return .green
    }

    private var statusSubtitle: String {
        if store.isSyncing { return "Syncing…" }
        if store.focusBehavior.isEnabled { return "Focus Active" }
        if !store.isSignedIn { return "Local Only" }
        return "Synced"
    }

    private var hasUnlockedVaultNotes: Bool {
        store.hasVaultPin && !store.unlockedDocumentIds.isEmpty
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let now = timeline.date
            let ambientEvent = coordinator.ambientEventSummary(at: now)
            let upcoming = coordinator.upcomingEvents(at: now, limit: 3)

            Lift(isPresented: $isExpanded) {
                VStack(alignment: .leading, spacing: 0) {
                    // Header Pill (always mounted & live)
                    Button {
                        IOSHaptics.shared.tap()
                        coordinator.refreshAmbientEventsIfAuthorized()
                        withAnimation(morphSpring) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            if let ambient = ambientEvent {
                                RoweIsometricArtwork(
                                    kind: ambient.event.artKind,
                                    size: 26,
                                    isPaused: true
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ambient.event.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(ambient.isLive ? "Now · \(ambient.subtitle)" : "Next · \(ambient.subtitle)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(ambient.isLive ? resolvedAccent : .secondary)
                                        .lineLimit(1)
                                }
                            } else {
                                IOSSpaceAvatar(space: store.space, size: 28, cornerRadius: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(store.space.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(statusSubtitle)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            Circle()
                                .fill(ambientEvent?.isLive == true ? resolvedAccent : statusColor)
                                .frame(width: 9.5, height: 9.5)
                                .scaleEffect(dotScale)

                            RoweKineticIcon(
                                isExpanded ? "chevron.up" : "chevron.down",
                                size: 10.5, weight: .bold,
                                trigger: isExpanded ? 1 : 0,
                                reduceMotion: reduceMotion
                            )
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Divider().opacity(0.22).padding(.horizontal, 12)

                        if !upcoming.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TODAY'S SCHEDULE")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .tracking(0.8)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.top, 10)

                                ForEach(upcoming) { event in
                                    let isLive = now >= event.startDate && now < event.endDate
                                    HStack(spacing: 9) {
                                        Capsule()
                                            .fill(isLive ? resolvedAccent : Color.primary.opacity(0.22))
                                            .frame(width: 3, height: 22)
                                        RoweIsometricArtwork(kind: event.artKind, size: 20, isPaused: true)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(event.title)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(event.startDate.formatted(.dateTime.hour().minute())) – \(event.endDate.formatted(.dateTime.hour().minute()))")
                                                .font(.system(size: 11))
                                                .foregroundStyle(isLive ? resolvedAccent : .secondary)
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(.bottom, 6)

                            Divider().opacity(0.22).padding(.horizontal, 12)
                        }

                        VStack(spacing: 2) {
                            statusRow(
                                title: store.isSyncing ? "Syncing Workspace…" : "Sync Now",
                                dotColor: .green,
                                isChecked: store.isSignedIn && !store.isSyncing
                            ) {
                                store.triggerManualSync()
                                selectAndClose()
                            }

                            statusRow(
                                title: "Focus Mode",
                                dotColor: .indigo,
                                isChecked: store.focusBehavior.isEnabled
                            ) {
                                store.toggleFocusEnabled(!store.focusBehavior.isEnabled)
                                selectAndClose()
                            }

                            statusRow(
                                title: hasUnlockedVaultNotes ? "Lock Vault Notes (\(store.unlockedDocumentIds.count))" : "Vault Protected",
                                dotColor: .orange,
                                isChecked: !hasUnlockedVaultNotes
                            ) {
                                if hasUnlockedVaultNotes {
                                    store.relockAllDocuments()
                                }
                                selectAndClose()
                            }

                            statusRow(
                                title: "Quick Search",
                                dotColor: resolvedAccent,
                                isChecked: store.isQuickOpenPresented
                            ) {
                                selectAndClose()
                                onOpenSearch()
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: isExpanded ? 24 : 16, style: .continuous)
                        .fill(isExpanded ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.primary.opacity(isDark ? 0.08 : 0.045)))
                        .overlay(
                            RoundedRectangle(cornerRadius: isExpanded ? 24 : 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(isExpanded ? (isDark ? 0.22 : 0.40) : (isDark ? 0.08 : 0.05)), lineWidth: isExpanded ? 1.0 : 0.75)
                        )
                        .shadow(color: .black.opacity(isExpanded ? (isDark ? 0.34 : 0.14) : 0), radius: isExpanded ? 20 : 0, y: isExpanded ? 10 : 0)
                )
            }
            .animation(morphSpring, value: isExpanded)
            .liftPlacement(.source(anchor: .top))
            .liftDismissal(.outsideInteraction)
            .liftAvoidance(.automatic, .tabBar)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { coordinator.refreshAmbientEventsIfAuthorized() }
        }
    }

    private func statusRow(
        title: String,
        dotColor: Color,
        isChecked: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                RoweIcon("checkmark", size: 11.5, weight: .bold)
                    .foregroundStyle(.primary)
                    .opacity(isChecked ? 1 : 0)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Circle()
                    .fill(dotColor)
                    .frame(width: 10, height: 10)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectAndClose() {
        if !reduceMotion {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.45)) {
                dotScale = 1.42
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 140_000_000)
                withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                    dotScale = 1.0
                }
            }
        }
        withAnimation(morphSpring) {
            isExpanded = false
        }
    }
}
