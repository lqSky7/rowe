import SwiftUI

// MARK: - RoweAppearanceDiorama (Live Morphing Mini-Diorama Cards)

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

/// Interactive Settings > Appearance card featuring a live-morphing miniature UI stage
/// that physically animates between OFF ("without") and ON ("with") states, paired with
/// `RoweElasticToggle`.
public struct RoweAppearanceDioramaCard: View {
    public let kind: RoweAppearanceDioramaKind
    public let title: String
    public var subtitle: String?
    public var badge: String?
    @Binding public var isOn: Bool
    public var accentColor: Color
    public var reduceMotion: Bool
    public var hapticEnabled: Bool

    @State private var pulseCount: Int = 0
    @State private var isPulsing: Bool = false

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
        HStack(spacing: 14) {
            dioramaStage
                .onTapGesture {
                    RoweMicroFeedback.tap(enabled: hapticEnabled)
                    pulseCount += 1
                    withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                        isPulsing = true
                    }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 280_000_000)
                        withAnimation(RoweMotion.dioramaMorph(reduceMotion: reduceMotion)) {
                            isPulsing = false
                        }
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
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
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            RoweElasticToggle(
                isOn: $isOn,
                accentColor: accentColor,
                reduceMotion: reduceMotion,
                hapticEnabled: hapticEnabled
            )
        }
        .padding(.vertical, 6)
        .animation(RoweMotion.dioramaMorph(reduceMotion: reduceMotion), value: isOn)
    }

    private var dioramaStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isOn ? accentColor.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1)
                )

            stageContent
                .scaleEffect(isPulsing ? 1.07 : 1.0)
        }
        .frame(width: 92, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    @ViewBuilder
    private var stageContent: some View {
        switch kind {
        case .sound:
            HStack(spacing: 4) {
                RoweKineticIcon(
                    isOn ? "speaker.wave.2.fill" : "speaker.slash",
                    size: 18,
                    weight: .semibold,
                    trigger: pulseCount + (isOn ? 1 : 0),
                    reduceMotion: reduceMotion
                )
                .foregroundStyle(isOn ? accentColor : .secondary)

                if isOn {
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule()
                                .fill(accentColor.opacity(0.85 - Double(i) * 0.2))
                                .frame(width: 2.5, height: CGFloat(10 + i * 5))
                        }
                    }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }

        case .haptics:
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isOn ? accentColor.opacity(0.18) : Color.primary.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(isOn ? accentColor : Color.primary.opacity(0.28), lineWidth: 1.2)
                    )
                    .frame(width: 22, height: 34)
                    .offset(x: isPulsing && isOn ? 2.5 : 0)

                if isOn {
                    HStack(spacing: 28) {
                        Capsule().fill(accentColor).frame(width: 2.5, height: 14)
                        Capsule().fill(accentColor).frame(width: 2.5, height: 14)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }

        case .hideClasses, .hideCalendar:
            let hiddenTarget = isOn
            HStack(spacing: 4) {
                tabPill(active: false, accent: false)
                if !hiddenTarget {
                    tabPill(active: true, accent: true)
                        .transition(.scale(scale: 0.1).combined(with: .opacity))
                }
                tabPill(active: false, accent: false)
                tabPill(active: false, accent: false)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.08)))

        case .applyDocStyleToApp:
            HStack(spacing: 0) {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.3)).frame(width: 12, height: 2.5)
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.2)).frame(width: 10, height: 2.5)
                    Spacer()
                }
                .padding(5)
                .frame(width: 22)
                .background(isOn ? accentColor.opacity(0.24) : Color.primary.opacity(0.08))

                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).fill(accentColor.opacity(0.8)).frame(width: 26, height: 4)
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.22)).frame(width: 34, height: 2.5)
                    RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.16)).frame(width: 28, height: 2.5)
                    Spacer()
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isOn ? accentColor.opacity(0.10) : Color.primary.opacity(0.03))
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(6)

        case .largeDocImages:
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.28)).frame(width: 44, height: 3)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.75), accentColor.opacity(0.35)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: isOn ? 74 : 36, height: isOn ? 28 : 20)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.18)).frame(width: 56, height: 3)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)

        case .liquidGlassHabitCards:
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.45)).frame(width: 32, height: 3.5)
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .fill(i < 3 ? accentColor : Color.primary.opacity(0.18))
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? accentColor.opacity(0.16) : Color.primary.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(isOn ? Color.white.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
            )
            .shadow(color: isOn ? accentColor.opacity(0.25) : .clear, radius: 5, y: 2)

        case .reduceAnimations:
            HStack(spacing: 6) {
                if !isOn {
                    Circle().fill(accentColor.opacity(0.25)).frame(width: 8, height: 8)
                    Circle().fill(accentColor.opacity(0.50)).frame(width: 10, height: 10)
                }
                Circle()
                    .fill(accentColor)
                    .frame(width: 12, height: 12)
                    .offset(y: (!isOn && isPulsing) ? -8 : 0)
            }

        case .crazyTaskCompose:
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 66, height: 22)
                Circle()
                    .fill(accentColor)
                    .frame(width: isOn ? 14 : 10, height: isOn ? 14 : 10)
                    .offset(x: isOn ? 18 : -18, y: isOn ? -10 : 0)
                    .shadow(color: isOn ? accentColor.opacity(0.45) : .clear, radius: 4)
            }

        case .crazySyncWave:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: 68, height: 38)
                if isOn {
                    LinearGradient(
                        colors: [.clear, accentColor.opacity(0.45), .purple.opacity(0.35), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 36, height: 38)
                    .offset(x: isPulsing ? 16 : -10)
                } else {
                    Circle().fill(accentColor).frame(width: 8, height: 8)
                }
            }

        case .crazyPinboardComposer, .crazyCalendarTaskComposer:
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: 68, height: 40)
                RoundedRectangle(cornerRadius: isOn ? 12 : 4, style: .continuous)
                    .fill(accentColor.opacity(isOn ? 0.85 : 0.45))
                    .frame(width: isOn ? 44 : 16, height: isOn ? 24 : 16)
                    .padding(4)
            }

        case .crazyAllDocsView, .crazyClassView:
            if isOn {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 48, height: 20)
                        .offset(y: -10)
                        .scaleEffect(0.86)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accentColor.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accentColor.opacity(0.6), lineWidth: 1))
                        .frame(width: 56, height: 26)
                        .offset(y: 4)
                }
            } else {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.14)).frame(width: 26, height: 26)
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.14)).frame(width: 26, height: 26)
                }
            }
        }
    }

    private func tabPill(active: Bool, accent: Bool) -> some View {
        Circle()
            .fill(accent ? accentColor : Color.primary.opacity(0.28))
            .frame(width: active ? 10 : 8, height: active ? 10 : 8)
    }
}
