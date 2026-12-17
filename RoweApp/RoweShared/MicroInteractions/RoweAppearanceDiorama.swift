import SwiftUI

// MARK: - RoweAppearanceDiorama (Live Morphing Illustrated Settings Cards)

public enum RoweAppearanceDioramaKind: String, Sendable, CaseIterable {
    case sound
    case haptics
    case hideClasses
    case hideCalendar
    case applyDocStyleToApp
    case largeDocImages
    case liquidGlassHabitCards
    case reduceAnimations
    case crazyTaskCompose
    case crazySyncWave
    case crazyPinboardComposer
    case crazyCalendarTaskComposer
    case crazyAllDocsView
    case crazyClassView
}

/// Interactive Settings > Appearance card pairing a bespoke miniature Rowe UI illustration
/// (physically morphing between OFF "without" and ON "with") with the platform's native
/// system `Toggle` switch.
public struct RoweAppearanceDioramaCard: View {
    public let kind: RoweAppearanceDioramaKind
    public let title: String
    public var subtitle: String?
    public var badge: String?
    @Binding public var isOn: Bool
    public var accentColor: Color
    public var reduceMotion: Bool
    public var hapticEnabled: Bool

    @State private var demoPhase: CGFloat = 0
    @State private var demoTask: Task<Void, Never>?

    public init(
        kind: RoweAppearanceDioramaKind,
        title: String,
        subtitle: String? = nil,
        badge: String? = nil,
        isOn: Binding<Bool>,
        accentColor: Color = .accentColor,
        reduceMotion: Bool = false,
        hapticEnabled: Bool = true
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self._isOn = isOn
        self.accentColor = accentColor
        self.reduceMotion = reduceMotion
        self.hapticEnabled = hapticEnabled
    }

    public var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                titleBlock
                Spacer(minLength: 8)
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .tint(accentColor)
            }

            dioramaStage(width: nil, height: 74)
        }
        .padding(.vertical, 6)
        .animation(RoweMotion.dioramaMorph(reduceMotion: reduceMotion), value: isOn)
        .onChange(of: isOn) { _, _ in
            replayDemo()
        }
        .onDisappear { demoTask?.cancel() }
        #else
        HStack(spacing: 16) {
            dioramaStage(width: 122, height: 70)

            titleBlock

            Spacer(minLength: 10)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(accentColor)
        }
        .padding(.vertical, 6)
        .animation(RoweMotion.dioramaMorph(reduceMotion: reduceMotion), value: isOn)
        .onChange(of: isOn) { _, _ in
            RoweMicroFeedback.tap(enabled: hapticEnabled)
            replayDemo()
        }
        .onDisappear { demoTask?.cancel() }
        #endif
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)

                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dioramaStage(width: CGFloat?, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isOn ? accentColor.opacity(0.38) : Color.primary.opacity(0.10),
                            lineWidth: 1
                        )
                )

            stageContent
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .overlay(alignment: .topTrailing) {
            statePill
                .padding(6)
        }
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            RoweMicroFeedback.tap(enabled: hapticEnabled)
            replayDemo()
        }
    }

    private var statePill: some View {
        Text(stateBadgeText)
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .tracking(0.3)
            .foregroundStyle(isOn ? accentColor : .secondary)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(isOn ? accentColor.opacity(0.14) : Color.primary.opacity(0.07))
            )
    }

    private var stateBadgeText: String {
        switch kind {
        case .hideClasses, .hideCalendar:
            return isOn ? "HIDDEN" : "SHOWN"
        case .largeDocImages:
            return isOn ? "FULL" : "COMPACT"
        case .liquidGlassHabitCards:
            return isOn ? "GLASS" : "MATTE"
        case .reduceAnimations:
            return isOn ? "CALM" : "ELASTIC"
        case .crazyAllDocsView, .crazyClassView:
            return isOn ? "STACK" : "GRID"
        case .crazyPinboardComposer, .crazyCalendarTaskComposer:
            return isOn ? "BUBBLE" : "SHEET"
        default:
            return isOn ? "ON" : "OFF"
        }
    }

    private func replayDemo() {
        guard !reduceMotion else { return }
        demoTask?.cancel()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.56)) {
            demoPhase = 1
        }
        demoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 340_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(RoweMotion.dioramaMorph(reduceMotion: reduceMotion)) {
                demoPhase = 0
            }
        }
    }

    // MARK: - Bespoke Miniature UI Illustrations

    @ViewBuilder
    private var stageContent: some View {
        switch kind {
        case .sound:
            soundStage
        case .haptics:
            hapticsStage
        case .hideClasses:
            tabBarStage(hiddenSymbol: "books.vertical.fill")
        case .hideCalendar:
            tabBarStage(hiddenSymbol: "calendar")
        case .applyDocStyleToApp:
            docStyleAppStage
        case .largeDocImages:
            largeImageDocStage
        case .liquidGlassHabitCards:
            habitCardGlassStage
        case .reduceAnimations:
            reduceMotionStage
        case .crazyTaskCompose:
            taskComposeDropletStage
        case .crazySyncWave:
            syncWaveStage
        case .crazyPinboardComposer:
            composerBubbleStage(icon: "photo.fill")
        case .crazyCalendarTaskComposer:
            composerBubbleStage(icon: "checkmark.square.fill")
        case .crazyAllDocsView:
            cardStackVsGridStage(isClass: false)
        case .crazyClassView:
            cardStackVsGridStage(isClass: true)
        }
    }

    // 1. UI Sound Effects — speaker + sculpted acoustic bars
    private var soundStage: some View {
        HStack(spacing: 10) {
            Image(systemName: isOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isOn ? accentColor : .secondary.opacity(0.75))
                .scaleEffect(1.0 + demoPhase * 0.14)

            HStack(spacing: 3.5) {
                let heights: [CGFloat] = [10, 22, 30, 18, 12]
                ForEach(0..<heights.count, id: \.self) { idx in
                    let activeH = heights[idx] + (idx % 2 == 0 ? demoPhase * 6 : -demoPhase * 3)
                    Capsule()
                        .fill(isOn ? accentColor.opacity(0.92 - Double(idx) * 0.10) : Color.primary.opacity(0.14))
                        .frame(width: 3.5, height: isOn ? max(6, activeH) : 4)
                }
            }
            .frame(height: 36)
        }
    }

    // 2. Tactile Haptics — sleek miniature device + radiating haptic arcs
    private var hapticsStage: some View {
        HStack(spacing: 7) {
            hapticArcs(leading: true)
                .opacity(isOn ? 1 : 0.12)
                .scaleEffect(isOn ? (1.0 + demoPhase * 0.14) : 0.72)

            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isOn ? accentColor.opacity(0.16) : Color.primary.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isOn ? accentColor : Color.primary.opacity(0.28), lineWidth: 1.4)
                    )
                    .frame(width: 24, height: 40)

                Capsule()
                    .fill(isOn ? accentColor.opacity(0.85) : Color.primary.opacity(0.32))
                    .frame(width: 8, height: 2.2)
                    .offset(y: -14)
            }
            .offset(x: (isOn && !reduceMotion) ? (demoPhase * 2.5) : 0)

            hapticArcs(leading: false)
                .opacity(isOn ? 1 : 0.12)
                .scaleEffect(isOn ? (1.0 + demoPhase * 0.14) : 0.72)
        }
    }

    private func hapticArcs(leading: Bool) -> some View {
        HStack(spacing: 3) {
            if leading {
                Capsule().fill(accentColor.opacity(0.45)).frame(width: 2.2, height: 12)
                Capsule().fill(accentColor.opacity(0.90)).frame(width: 2.5, height: 22)
            } else {
                Capsule().fill(accentColor.opacity(0.90)).frame(width: 2.5, height: 22)
                Capsule().fill(accentColor.opacity(0.45)).frame(width: 2.2, height: 12)
            }
        }
    }

    // 3 & 4. Hide Classes / Hide Calendar — real miniature Rowe floating tab bar
    private func tabBarStage(hiddenSymbol: String) -> some View {
        let tabs = ["house.fill", "books.vertical.fill", "calendar", "pin.fill"]
        return HStack(spacing: 6) {
            ForEach(tabs, id: \.self) { symbol in
                let isTarget = symbol == hiddenSymbol
                if !(isTarget && isOn) {
                    ZStack {
                        if isTarget {
                            Capsule()
                                .fill(accentColor.opacity(0.20))
                                .overlay(Capsule().strokeBorder(accentColor.opacity(0.55), lineWidth: 0.8))
                                .frame(width: 28, height: 22)
                        }
                        Image(systemName: symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isTarget ? accentColor : .secondary)
                    }
                    .frame(width: isTarget ? 28 : 22, height: 22)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.08))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
        )
    }

    // 5. Apply Document Style to App — miniature split window chrome + styled page
    private var docStyleAppStage: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 2) {
                    Circle().fill(Color.primary.opacity(0.26)).frame(width: 3, height: 3)
                    Circle().fill(Color.primary.opacity(0.20)).frame(width: 3, height: 3)
                }
                RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.32)).frame(width: 16, height: 2.5)
                RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.18)).frame(width: 12, height: 2)
                RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.18)).frame(width: 14, height: 2)
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 28)
            .background(isOn ? accentColor.opacity(0.28) : Color.primary.opacity(0.08))

            VStack(alignment: .leading, spacing: 3.5) {
                RoundedRectangle(cornerRadius: 1.5).fill(accentColor).frame(width: 32, height: 4)
                RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.26)).frame(width: 48, height: 2.5)
                RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.18)).frame(width: 38, height: 2.5)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? accentColor.opacity(0.14) : Color.primary.opacity(0.03))
        }
        .frame(width: 94, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isOn ? accentColor.opacity(0.48) : Color.primary.opacity(0.14), lineWidth: 0.9)
        )
    }

    // 6. Large Document Images — real miniature doc page with landscape image morphing compact <-> full width
    private var largeImageDocStage: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            RoundedRectangle(cornerRadius: 1.2)
                .fill(Color.primary.opacity(0.35))
                .frame(width: 38, height: 3)

            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.70), accentColor.opacity(0.26)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Crisp mini photo icon inside the frame
                Image(systemName: "photo.fill")
                    .font(.system(size: isOn ? 12 : 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: isOn ? 84 : 38, height: isOn ? 28 : 20)

            RoundedRectangle(cornerRadius: 1.2)
                .fill(Color.primary.opacity(0.20))
                .frame(width: 58, height: 2.5)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: 98, height: 50, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                )
        )
    }

    // 7. Liquid Glass Habit Cards — real miniature Habit Card morphing matte <-> refractive crystal glass
    private var habitCardGlassStage: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(accentColor)
                    .frame(width: 16, height: 16)
                    .shadow(color: isOn ? accentColor.opacity(0.55) : .clear, radius: 5)
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.primary.opacity(0.58))
                    .frame(width: 44, height: 3.5)
                HStack(spacing: 3.5) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .fill(i < 4 ? accentColor : Color.primary.opacity(0.18))
                            .frame(width: 5.5, height: 5.5)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isOn ? accentColor.opacity(0.14) : Color.primary.opacity(0.09))

                if isOn {
                    // Glass specular diagonal highlight
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.36), .clear, .white.opacity(0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isOn
                        ? LinearGradient(colors: [.white.opacity(0.65), accentColor.opacity(0.40)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        : LinearGradient(colors: [Color.primary.opacity(0.10), Color.primary.opacity(0.10)], startPoint: .top, endPoint: .bottom),
                    lineWidth: isOn ? 1.15 : 0.75
                )
        )
        .shadow(color: isOn ? accentColor.opacity(0.24) : .clear, radius: 6, y: 2)
    }

    // 8. Reduce Animations — bouncing motion trail vs calm straight line
    private var reduceMotionStage: some View {
        ZStack {
            Capsule()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 72, height: 2)
                .offset(y: 12)

            if !isOn {
                // Elastic arc trail ghosts
                Circle().fill(accentColor.opacity(0.22)).frame(width: 9, height: 9).offset(x: -24, y: 6)
                Circle().fill(accentColor.opacity(0.45)).frame(width: 11, height: 11).offset(x: -10, y: -4)
                Circle()
                    .fill(accentColor)
                    .frame(width: 14, height: 14)
                    .shadow(color: accentColor.opacity(0.42), radius: 4, y: 2)
                    .offset(x: 16, y: -8 - demoPhase * 5)
            } else {
                // Calm direct linear state
                Circle()
                    .fill(accentColor)
                    .frame(width: 13, height: 13)
                    .offset(x: 0, y: 12)
            }
        }
        .frame(width: 84, height: 42)
    }

    // 9. Crazy Task Compose Animation — glass droplet flying into task checkbox vs plain row
    private var taskComposeDropletStage: some View {
        ZStack {
            // Mini task row card
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(isOn ? accentColor : Color.primary.opacity(0.32), lineWidth: 1.2)
                    .frame(width: 11, height: 11)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.primary.opacity(0.36))
                    .frame(width: 44, height: 3.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(width: 88, height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
            .offset(y: -8)

            if isOn {
                // Curved flight droplet glowing from bottom-right
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(0.90), accentColor],
                            center: .topLeading,
                            startRadius: 1,
                            endRadius: 10
                        )
                    )
                    .frame(width: 13, height: 13)
                    .shadow(color: accentColor.opacity(0.55), radius: 5)
                    .offset(
                        x: 24 - demoPhase * 48,
                        y: 12 - demoPhase * 20
                    )
            } else {
                Circle()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: 10, height: 10)
                    .offset(x: 28, y: 13)
            }
        }
        .frame(width: 96, height: 48)
    }

    // 10. Crazy Sync Animation — shimmering rainbow wave vs quiet status dot
    private var syncWaveStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(width: 92, height: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                )

            if isOn {
                LinearGradient(
                    colors: [
                        .clear,
                        Color.cyan.opacity(0.55),
                        Color.purple.opacity(0.50),
                        Color.pink.opacity(0.50),
                        Color.orange.opacity(0.45),
                        .clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(width: 58, height: 64)
                .rotationEffect(.degrees(18))
                .offset(x: -14 + demoPhase * 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                HStack(spacing: 5) {
                    Circle().fill(accentColor).frame(width: 7, height: 7)
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.24)).frame(width: 30, height: 3)
                }
            }
        }
        .frame(width: 92, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // 11 & 12. Crazy Pinboard / Calendar Composer — refractive morphing bubble vs classic bottom sheet
    private func composerBubbleStage(icon: String) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .frame(width: 92, height: 48)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                )

            if isOn {
                // Floating crystal glass composer bubble emerging from bottom-trailing
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 32, height: 3)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(accentColor.opacity(0.18))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.9))
                )
                .shadow(color: accentColor.opacity(0.30), radius: 5, y: 2)
                .offset(y: -8 - demoPhase * 3)
            } else {
                // Classic docked bottom sheet
                VStack(spacing: 4) {
                    Capsule().fill(Color.primary.opacity(0.22)).frame(width: 18, height: 2.5)
                    HStack(spacing: 5) {
                        Image(systemName: icon)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.primary.opacity(0.24))
                            .frame(width: 38, height: 2.5)
                    }
                }
                .frame(width: 92, height: 24)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 8)
                        .fill(Color.primary.opacity(0.11))
                )
            }
        }
        .frame(width: 92, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // 13 & 14. Crazy All Docs / Crazy Class View — 3D stacked card deck vs classic 2x2 grid
    private func cardStackVsGridStage(isClass: Bool) -> some View {
        Group {
            if isOn {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 58, height: 22)
                        .offset(y: -12)
                        .scaleEffect(0.86)

                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.40), lineWidth: 0.8)
                        )
                        .frame(width: 66, height: 24)
                        .offset(y: -4)
                        .scaleEffect(0.93)

                    HStack(spacing: 6) {
                        if isClass {
                            Image(systemName: "books.vertical.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            RoundedRectangle(cornerRadius: 1.2)
                                .fill(Color.primary.opacity(0.60))
                                .frame(width: isClass ? 34 : 44, height: 3)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color.primary.opacity(0.24))
                                .frame(width: isClass ? 24 : 32, height: 2.2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: 76, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentColor.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(accentColor.opacity(0.75), lineWidth: 1.1)
                            )
                    )
                    .shadow(color: accentColor.opacity(0.24), radius: 5, y: 2)
                    .offset(y: 7 - demoPhase * 3)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 3.5) {
                            if isClass {
                                Image(systemName: "books.vertical.fill")
                                    .font(.system(size: 8.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color.primary.opacity(0.34))
                                .frame(width: 24, height: 2.5)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color.primary.opacity(0.18))
                                .frame(width: 18, height: 2)
                        }
                        .padding(6)
                        .frame(width: 40, height: 38, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.09))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                )
                        )
                    }
                }
            }
        }
        .frame(width: 96, height: 48)
    }
}
