import SwiftUI
import UIKit
import RoweCore

/// Morphing Liquid Glass Bottom Tab Bar combining:
/// 1. 5-tab Liquid Glass capsule ↔ 1 active-tab icon on scroll down (`matchedGeometryEffect`)
/// 2. Workspace Status + Ambient "Now" Calendar Pill expanding upward into a 4-row Status & Schedule glass card
/// 3. Morphing Quick-Create `+` button with 4-action upward Liquid Glass menu (New Doc, Task, Pin, Class)
struct IOSMorphingGlassTabBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSBottomBarCoordinator
    @Binding var selectedTab: IOSTab
    let resolvedAccent: Color
    let hideQuickCreatePlus: Bool
    var onSelectTab: (IOSTab) -> Void
    var onPrimaryCreate: () -> Void
    var onCreateDoc: () -> Void
    var onCreateTask: () -> Void
    var onCreatePin: () -> Void
    var onCreateClass: () -> Void
    var onOpenSearch: () -> Void
    var onOpenCalendarTab: () -> Void
    var onTabBarFrameChange: (CGRect) -> Void

    @Namespace private var morphNS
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

            ZStack(alignment: .bottom) {
                // Tap-outside dismiss layer when either upward glass card is open
                if coordinator.expandedMenu != nil {
                    Color.black.opacity(isDark ? 0.18 : 0.08)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            coordinator.closeMenu(reduceMotion: reduceMotion)
                        }
                        .transition(.opacity)
                }

                VStack(alignment: .trailing, spacing: 10) {
                    // Upward Expanding Glass Card
                    if coordinator.expandedMenu == .statusAndCalendar {
                        statusAndCalendarCard(upcoming: upcoming, now: now)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .scale(scale: 0.86, anchor: .bottom).combined(with: .opacity).combined(with: .offset(y: 14)),
                                        removal: .scale(scale: 0.90, anchor: .bottom).combined(with: .opacity).combined(with: .offset(y: 10))
                                    )
                            )
                    } else if coordinator.expandedMenu == .quickCreate {
                        quickCreateCard
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .scale(scale: 0.84, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .offset(y: 14)),
                                        removal: .scale(scale: 0.88, anchor: .bottomTrailing).combined(with: .opacity).combined(with: .offset(y: 10))
                                    )
                            )
                    }

                    // Bottom Morphing Bar Row
                    barRow(ambientEvent: ambientEvent)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { rect in
                            if rect.width > 60 {
                                onTabBarFrameChange(rect)
                            }
                        }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .animation(morphSpring, value: coordinator.isCompact)
            .animation(morphSpring, value: coordinator.expandedMenu)
            .animation(morphSpring, value: selectedTab)
        }
        .onAppear {
            coordinator.refreshAmbientEventsIfAuthorized(force: true)
        }
        .onChange(of: coordinator.statusDotBounce) { _, _ in
            triggerDotBounce()
        }
    }

    // MARK: - Main Morphing Row

    @ViewBuilder
    private func barRow(ambientEvent: (event: IOSCalendarEventItem, isLive: Bool, subtitle: String)?) -> some View {
        IOSGlassMorphContainer(spacing: 12) {
            HStack(spacing: 10) {
                if coordinator.isCompact {
                    // 1. Collapsed single active-tab icon button
                    Button {
                        IOSHaptics.shared.tap()
                        coordinator.setCompact(false, reduceMotion: reduceMotion)
                    } label: {
                        RoweIcon(selectedTab.icon, size: 19, weight: .semibold)
                            .foregroundStyle(resolvedAccent)
                            .frame(width: 50, height: 50)
                            .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .modifier(LiquidGlassCapsuleModifier(isDark: isDark))
                    .matchedGeometryEffect(id: "tabCapsuleBg", in: morphNS)
                    .accessibilityLabel("Expand Tabs")

                    // 2. Wide Ambient "Now" Calendar / Workspace Status Pill
                    Button {
                        IOSHaptics.shared.tap()
                        coordinator.refreshAmbientEventsIfAuthorized()
                        coordinator.toggleMenu(.statusAndCalendar, reduceMotion: reduceMotion)
                    } label: {
                        compactAmbientStatusPill(ambientEvent: ambientEvent)
                            .frame(height: 50)
                            .frame(maxWidth: .infinity)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .modifier(LiquidGlassCapsuleModifier(isDark: isDark))
                    .matchedGeometryEffect(id: "statusPillBg", in: morphNS)
                } else {
                    // 1. Full 5-Tab Liquid Glass Capsule
                    HStack(spacing: 2) {
                        ForEach(IOSTab.allCases, id: \.self) { tab in
                            let isSelected = selectedTab == tab
                            Button {
                                IOSHaptics.shared.toggle()
                                IOSKeyboard.dismiss()
                                coordinator.closeMenu(reduceMotion: reduceMotion)
                                onSelectTab(tab)
                            } label: {
                                ZStack {
                                    if isSelected {
                                        Capsule()
                                            .fill(resolvedAccent.opacity(isDark ? 0.22 : 0.14))
                                            .matchedGeometryEffect(id: "activeTabPill", in: morphNS)
                                    }
                                    RoweIcon(tab.icon, size: 18.5, weight: isSelected ? .semibold : .medium)
                                        .foregroundStyle(isSelected ? resolvedAccent : .primary.opacity(0.72))
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tab.label)
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 50)
                    .modifier(LiquidGlassCapsuleModifier(isDark: isDark))
                    .matchedGeometryEffect(id: "tabCapsuleBg", in: morphNS)

                    // 2. Compact Circular Space Avatar + Live Status Dot Button
                    Button {
                        IOSHaptics.shared.tap()
                        coordinator.refreshAmbientEventsIfAuthorized()
                        coordinator.toggleMenu(.statusAndCalendar, reduceMotion: reduceMotion)
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            spaceAvatarBadge(size: 32)
                                .matchedGeometryEffect(id: "statusAvatar", in: morphNS)

                            Circle()
                                .fill(ambientEvent?.isLive == true ? resolvedAccent : statusColor)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                                .scaleEffect(dotScale)
                                .matchedGeometryEffect(id: "statusDot", in: morphNS)
                                .offset(x: 2, y: 2)
                        }
                        .frame(width: 50, height: 50)
                        .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .modifier(LiquidGlassCapsuleModifier(isDark: isDark))
                    .matchedGeometryEffect(id: "statusPillBg", in: morphNS)
                    .accessibilityLabel("Workspace Status & Schedule")
                }

                // 3. Morphing Quick-Create '+' Button (tap = tab primary action or menu on Calendar; long-press = 4-action glass card)
                if !hideQuickCreatePlus {
                    quickCreateButton
                }
            }
        }
    }

    private func compactAmbientStatusPill(ambientEvent: (event: IOSCalendarEventItem, isLive: Bool, subtitle: String)?) -> some View {
        HStack(spacing: 10) {
            if let ambient = ambientEvent {
                RoweIsometricArtwork(
                    kind: ambient.event.artKind,
                    size: 28,
                    isPaused: store.settings.reduceAnimations
                )
                .matchedGeometryEffect(id: "statusAvatar", in: morphNS)

                VStack(alignment: .leading, spacing: 1) {
                    Text(ambient.event.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(ambient.isLive ? "Now · \(ambient.subtitle)" : "Next · \(ambient.subtitle)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ambient.isLive ? resolvedAccent : .secondary)
                        .lineLimit(1)
                }
            } else {
                spaceAvatarBadge(size: 30)
                    .matchedGeometryEffect(id: "statusAvatar", in: morphNS)

                VStack(alignment: .leading, spacing: 1) {
                    Text(store.space.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(statusSubtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Circle()
                .fill(ambientEvent?.isLive == true ? resolvedAccent : statusColor)
                .frame(width: 10, height: 10)
                .scaleEffect(dotScale)
                .matchedGeometryEffect(id: "statusDot", in: morphNS)
        }
        .padding(.horizontal, 12)
    }

    private var quickCreateButton: some View {
        let isMenuOpen = coordinator.expandedMenu == .quickCreate
        return Button {
            IOSHaptics.shared.tap()
            if isMenuOpen {
                coordinator.closeMenu(reduceMotion: reduceMotion)
            } else if selectedTab == .events {
                // On read-only Calendar tab, tapping '+' opens the universal Quick-Create card
                coordinator.toggleMenu(.quickCreate, reduceMotion: reduceMotion)
            } else {
                coordinator.closeMenu(reduceMotion: reduceMotion)
                onPrimaryCreate()
            }
        } label: {
            RoweIcon(isMenuOpen ? "xmark" : "plus", size: isMenuOpen ? 16 : 20, weight: .semibold)
                .foregroundStyle(isMenuOpen ? resolvedAccent : .primary)
                .rotationEffect(.degrees(isMenuOpen ? 90 : 0))
                .frame(width: 50, height: 50)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleStyle())
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.32)
                .onEnded { _ in
                    IOSHaptics.shared.snap()
                    coordinator.toggleMenu(.quickCreate, reduceMotion: reduceMotion)
                }
        )
        .modifier(LiquidGlassCapsuleModifier(isDark: isDark))
        .matchedGeometryEffect(id: "quickCreateBg", in: morphNS)
        .accessibilityLabel("Quick Create")
    }

    // MARK: - Expanding Upward Status + Ambient Calendar Glass Card

    private func statusAndCalendarCard(upcoming: [IOSCalendarEventItem], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TODAY'S SCHEDULE")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            IOSHaptics.shared.tap()
                            coordinator.closeMenu(reduceMotion: reduceMotion)
                            onOpenCalendarTab()
                        } label: {
                            Text("Open Calendar")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(resolvedAccent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    ForEach(upcoming) { event in
                        let isLive = now >= event.startDate && now < event.endDate
                        Button {
                            IOSHaptics.shared.tap()
                            coordinator.closeMenu(reduceMotion: reduceMotion)
                            onOpenCalendarTab()
                        } label: {
                            HStack(spacing: 9) {
                                Capsule()
                                    .fill(isLive ? resolvedAccent : Color.primary.opacity(0.22))
                                    .frame(width: 3, height: 24)
                                RoweIsometricArtwork(kind: event.artKind, size: 22, isPaused: store.settings.reduceAnimations)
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
                                if isLive {
                                    Circle()
                                        .fill(resolvedAccent)
                                        .frame(width: 7, height: 7)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 8)

                Divider().opacity(0.22).padding(.horizontal, 12)
            }

            // 4 Workspace Status / Mode Rows (inspired by reference clip)
            VStack(spacing: 2) {
                statusMenuRow(
                    title: store.isSyncing ? "Syncing Workspace…" : "Sync Now",
                    dotColor: .green,
                    isChecked: store.isSignedIn && !store.isSyncing
                ) {
                    store.triggerManualSync()
                    selectStatusAction()
                }

                statusMenuRow(
                    title: "Focus Mode",
                    dotColor: .indigo,
                    isChecked: store.focusBehavior.isEnabled
                ) {
                    store.toggleFocusEnabled(!store.focusBehavior.isEnabled)
                    selectStatusAction()
                }

                statusMenuRow(
                    title: hasUnlockedVaultNotes ? "Lock Vault Notes (\(store.unlockedDocumentIds.count))" : "Vault Protected",
                    dotColor: .orange,
                    isChecked: !hasUnlockedVaultNotes
                ) {
                    if hasUnlockedVaultNotes {
                        store.relockAllDocuments()
                    }
                    selectStatusAction()
                }

                statusMenuRow(
                    title: "Quick Search",
                    dotColor: resolvedAccent,
                    isChecked: store.isQuickOpenPresented
                ) {
                    selectStatusAction()
                    onOpenSearch()
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 268)
        .modifier(LiquidGlassCardModifier(isDark: isDark))
    }

    private func statusMenuRow(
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
                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .bold))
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

    // MARK: - Expanding Upward 4-Action Quick-Create Glass Card

    private var quickCreateCard: some View {
        VStack(spacing: 2) {
            quickCreateRow("New Document", icon: "doc.badge.plus", dotColor: .blue) {
                coordinator.closeMenu(reduceMotion: reduceMotion)
                onCreateDoc()
            }
            quickCreateRow("New Task", icon: "checkmark.square", dotColor: .green) {
                coordinator.closeMenu(reduceMotion: reduceMotion)
                onCreateTask()
            }
            quickCreateRow("New Pin", icon: "pin.fill", dotColor: .orange) {
                coordinator.closeMenu(reduceMotion: reduceMotion)
                onCreatePin()
            }
            quickCreateRow("New Class", icon: "books.vertical.fill", dotColor: .purple) {
                coordinator.closeMenu(reduceMotion: reduceMotion)
                onCreateClass()
            }
        }
        .padding(.vertical, 6)
        .frame(width: 224)
        .modifier(LiquidGlassCardModifier(isDark: isDark))
    }

    private func quickCreateRow(
        _ title: String,
        icon: String,
        dotColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                RoweIcon(icon, size: 15, weight: .semibold)
                    .foregroundStyle(.primary)
                    .frame(width: 20)

                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func spaceAvatarBadge(size: CGFloat) -> some View {
        IOSSpaceAvatar(space: store.space, size: size, cornerRadius: size * 0.5)
    }

    private func selectStatusAction() {
        coordinator.bounceStatusDot()
        coordinator.closeMenu(reduceMotion: reduceMotion)
    }

    private func triggerDotBounce() {
        guard !reduceMotion else { return }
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
}

// MARK: - Liquid Glass Surface Modifiers (iOS 26 Native + iOS 18-25 Material Fallback)

private struct LiquidGlassCapsuleModifier: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(isDark ? 0.24 : 0.40), lineWidth: 1)
                )
                .shadow(color: .black.opacity(isDark ? 0.32 : 0.12), radius: 14, y: 6)
        }
    }
}

private struct LiquidGlassCardModifier: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(isDark ? 0.24 : 0.40), lineWidth: 1)
                )
                .shadow(color: .black.opacity(isDark ? 0.36 : 0.14), radius: 20, y: 10)
        }
    }
}
