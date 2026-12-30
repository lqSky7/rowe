import SwiftUI
import RoweCore


/// Text-adjacent glyphs retain Dynamic Type. A RoweIcon remains decorative: the parent control
/// supplies its meaning, not a file name or a second VoiceOver announcement.
struct RoweInlineGlyph: View {
    let systemName: String
    let weight: Font.Weight
    @ScaledMetric private var pointSize: CGFloat

    init(_ systemName: String, size: CGFloat = 16, relativeTo style: Font.TextStyle = .body,
         weight: Font.Weight = .regular) {
        self.systemName = systemName
        self.weight = weight
        _pointSize = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: some View {
        RoweIcon(systemName, size: pointSize, weight: weight)
            .accessibilityHidden(true)
    }
}

/// Preserve Label<Text, Image> so native menus can extract the image without hosting a
/// custom view. The synchronous renderer provides an offline, correctly templated rest frame.
struct RoweFunctionalLabel: View {
    let title: Text
    let symbol: String
    @Environment(\.roweIconPack) private var iconPack
    @ScaledMetric private var pointSize: CGFloat

    init(_ title: Text, symbol: String, size: CGFloat = 16, relativeTo style: Font.TextStyle = .body) {
        self.title = title
        self.symbol = symbol
        _pointSize = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: Label<Text, Image> {
        Label { title } icon: {
            RoweIconRenderer.swiftUIImage(systemName: symbol, size: pointSize, pack: iconPack)
                ?? Image(systemName: symbol)
        }
    }
}

// MARK: - 1. Liquid Ink-Droplet Accent Picker

/// Glossy 3D ink-droplet accent color picker with gliding selection halo,
/// contrast-aware checkmark, and radial neighbor ripple wave on tap.
public struct RoweInkDropletAccentPicker: View {
    @Environment(\.colorScheme) private var colorScheme

    @Binding public var selection: AccentColorChoice
    public var reduceMotion: Bool
    public var hapticEnabled: Bool

    @Namespace private var haloNS
    @State private var rippleCenterIndex: Int? = nil
    @State private var rippleActive = false
    @State private var rippleTask: Task<Void, Never>?

    public init(
        selection: Binding<AccentColorChoice>,
        reduceMotion: Bool = false,
        hapticEnabled: Bool = true
    ) {
        self._selection = selection
        self.reduceMotion = reduceMotion
        self.hapticEnabled = hapticEnabled
    }

    public var body: some View {
        let choices = AccentColorChoice.allCases
        let isDark = colorScheme == .dark

        #if os(iOS)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
            ForEach(Array(choices.enumerated()), id: \.element) { idx, choice in
                swatchButton(choice: choice, index: idx, isDark: isDark, size: 36, hitSize: 44)
            }
        }
        #else
        HStack(spacing: 10) {
            ForEach(Array(choices.enumerated()), id: \.element) { idx, choice in
                swatchButton(choice: choice, index: idx, isDark: isDark, size: 26, hitSize: 34)
            }
        }
        #endif
    }

    private func swatchButton(
        choice: AccentColorChoice,
        index: Int,
        isDark: Bool,
        size: CGFloat,
        hitSize: CGFloat
    ) -> some View {
        let isSelected = selection == choice
        let swatchColor = Color(roweMicroHex: choice.resolvedHex(isDark: isDark))
        let checkInk: Color = choice.prefersDarkForeground(isDark: isDark) ? Color.black.opacity(0.84) : .white

        let rippleScale: CGFloat = {
            guard rippleActive, let center = rippleCenterIndex, !reduceMotion else { return 1.0 }
            let dist = abs(index - center)
            if dist == 0 { return 1.16 }
            if dist == 1 { return 1.08 }
            if dist == 2 { return 1.03 }
            return 1.0
        }()

        return Button {
            RoweMicroFeedback.snap(enabled: hapticEnabled)
            withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                selection = choice
            }
            triggerRipple(at: index)
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(swatchColor.opacity(0.70), lineWidth: 2.2)
                        .frame(width: size + 9, height: size + 9)
                        .matchedGeometryEffect(id: "accentHalo", in: haloNS)
                }

                Circle()
                    .fill(swatchColor)
                    .frame(width: isSelected ? size + 2 : size, height: isSelected ? size + 2 : size)
                    .overlay(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.38), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .center
                                )
                            )
                            .padding(2)
                    )
                    .overlay {
                        if isSelected {
                            RoweIcon("checkmark", size: size * 0.38, weight: .bold)
                                .foregroundStyle(checkInk)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .shadow(color: isSelected ? swatchColor.opacity(0.38) : .clear, radius: 6, y: 2)
                    .scaleEffect(rippleScale)
            }
            .frame(width: hitSize, height: hitSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .help(choice.rawValue)
        #endif
        .accessibilityLabel(choice.rawValue)
        .onDisappear { rippleTask?.cancel() }
    }

    private func triggerRipple(at index: Int) {
        rippleTask?.cancel()
        rippleCenterIndex = index
        withAnimation(.spring(response: 0.22, dampingFraction: 0.56)) {
            rippleActive = true
        }
        rippleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.70)) {
                rippleActive = false
            }
        }
    }
}

// MARK: - 2. Wave-Tick Vernier Scale Ruler (macOS Interface Scale)

/// Engraved horizontal vernier scale ruler with Gaussian wave-magnified ticks
/// around the active thumb/hover position and haptic detents on 5% steps.
public struct RoweVernierScaleRuler: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduced: Bool { systemReduceMotion || reduceMotion }
    @Binding public var scale: Double
    public var accentColor: Color
    public var reduceMotion: Bool
    public var hapticEnabled: Bool

    @Namespace private var presetNS
    @State private var hoverFraction: CGFloat? = nil
    @GestureState private var dragPreview: Double?
    @GestureState private var gestureIsActive = false
    @State private var lastPreviewValue: Double?
    private var isDragging: Bool { gestureIsActive }
    private var displayedScale: Double { dragPreview ?? scale }


    private let minScale: Double = 0.85
    private let maxScale: Double = 1.35
    private let tickCount: Int = 21 // 85% to 135% every 2.5%
    private let presets: [Double] = [0.90, 1.00, 1.10, 1.20, 1.30]

    public init(
        scale: Binding<Double>,
        accentColor: Color = .accentColor,
        reduceMotion: Bool = false,
        hapticEnabled: Bool = true
    ) {
        self._scale = scale
        self.accentColor = accentColor
        self.reduceMotion = reduceMotion
        self.hapticEnabled = hapticEnabled
    }

    private var currentFraction: CGFloat {
        CGFloat((displayedScale - minScale) / (maxScale - minScale))
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    Text("Aa")
                        .font(.system(size: 15 * CGFloat(displayedScale), weight: .semibold, design: .rounded))
                    Text("\(Int((displayedScale * 100).rounded()))%")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(accentColor)
                .frame(width: 45, height: 36)
                .accessibilityHidden(true)

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let activeFrac = isDragging ? currentFraction : (hoverFraction ?? currentFraction)
                    let thumbX = w * currentFraction
                    let thumbW: CGFloat = isDragging && !reduced ? 16 : 14

                    ZStack(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(0..<tickCount, id: \.self) { idx in
                                let tickFrac = CGFloat(idx) / CGFloat(tickCount - 1)
                                let isMajor = idx % 2 == 0
                                let dist = abs(tickFrac - activeFrac)
                                let wave = reduced ? 0 : exp(-pow(dist / 0.11, 2))
                                let baseH: CGFloat = isMajor ? 14 : 8
                                let h = baseH + wave * 11
                                let opacity = min(1.0, (isMajor ? 0.42 : 0.22) + Double(wave) * 0.42)

                                RoundedRectangle(cornerRadius: 1)
                                    .fill(dist < 0.045 ? accentColor : Color.primary.opacity(opacity))
                                    .frame(width: isMajor ? 2 : 1.5, height: h)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(height: 30)
                        .animation(
                            isDragging || reduced ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.80),
                            value: activeFrac
                        )

                        // Sculpted thumb pill
                        Capsule()
                            .fill(.white)
                            .overlay(Capsule().strokeBorder(accentColor, lineWidth: 2))
                            .shadow(color: .black.opacity(0.20), radius: 4, y: 1.5)
                            .frame(width: thumbW, height: 24)
                            .offset(x: min(max(0, thumbX - thumbW * 0.5), w - thumbW))
                            .animation(RoweMotion.pillGlide(reduceMotion: reduced), value: isDragging)
                    }
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            hoverFraction = min(1, max(0, loc.x / w))
                        case .ended:
                            hoverFraction = nil
                        }
                    }
                    #endif
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .updating($gestureIsActive) { _, active, _ in active = true }
                            .updating($dragPreview) { value, preview, transaction in
                                transaction.animation = nil
                                preview = RoweDesktopMotion.scale(at: Double(value.location.x / w), snapped: false)
                            }
                            .onChanged { value in
                                let snapped = RoweDesktopMotion.scale(at: Double(value.location.x / w), snapped: true)
                                if let previous = lastPreviewValue, previous != snapped {
                                    RoweMicroFeedback.detent(enabled: hapticEnabled)
                                }
                                lastPreviewValue = snapped
                            }
                            .onEnded { value in
                                // Only now can the window change scale. Its track geometry stays fixed throughout the drag.
                                let result = RoweDesktopMotion.scale(at: Double(value.location.x / w), snapped: true)
                                if result != scale { scale = result }
                                lastPreviewValue = nil
                                hoverFraction = nil
                            }
                    )
                }
                .frame(height: 34)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Interface scale")
                .accessibilityValue("\(Int((displayedScale * 100).rounded())) percent")
                .accessibilityAdjustableAction { direction in
                    let delta: Double
                    switch direction {
                    case .increment: delta = 0.05
                    case .decrement: delta = -0.05
                    @unknown default: return
                    }
                    let committed = min(maxScale, max(minScale, (scale * 20).rounded() / 20 + delta))
                    if scale != committed { scale = committed }
                }
            }
            .onChange(of: isDragging) { _, active in
                if !active { lastPreviewValue = nil; hoverFraction = nil }
            }

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { preset in
                    let isSelected = abs(displayedScale - preset) < 0.01
                    Button {
                        RoweMicroFeedback.tap(enabled: hapticEnabled)
                        if scale != preset { scale = preset }
                    } label: {
                        Text("\(Int(round(preset * 100)))%")
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? accentColor : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(accentColor.opacity(0.15))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(accentColor.opacity(0.55), lineWidth: 1)
                                        )
                                        .matchedGeometryEffect(id: "scalePresetPill", in: presetNS)
                                } else {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 3. Animated Theme Picker (Platform-Authentic iPhone / macOS Miniature)

/// Interactive 3-card AppearanceMode picker featuring platform-authentic miniature
/// iPhone (iOS) or macOS window (macOS) previews, animated celestial icons, and a
/// gliding selection ring.
public struct RoweAnimatedThemePicker: View {
    @Binding public var selection: AppearanceMode
    public var accentColor: Color
    public var isCompactMobile: Bool
    public var reduceMotion: Bool
    public var hapticEnabled: Bool

    @Namespace private var themeBorderNS

    public init(
        selection: Binding<AppearanceMode>,
        accentColor: Color = .accentColor,
        isCompactMobile: Bool = false,
        reduceMotion: Bool = false,
        hapticEnabled: Bool = true
    ) {
        self._selection = selection
        self.accentColor = accentColor
        self.isCompactMobile = isCompactMobile
        self.reduceMotion = reduceMotion
        self.hapticEnabled = hapticEnabled
    }

    public var body: some View {
        HStack(spacing: isCompactMobile ? 14 : 18) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                let isSelected = selection == mode
                Button {
                    RoweMicroFeedback.snap(enabled: hapticEnabled)
                    withAnimation(RoweMotion.elasticBouncy(reduceMotion: reduceMotion)) {
                        selection = mode
                    }
                } label: {
                    VStack(spacing: 8) {
                        themeCardArtwork(mode: mode, isSelected: isSelected)
                            .frame(height: isCompactMobile ? 114 : 94)
                            .clipShape(RoundedRectangle(cornerRadius: isCompactMobile ? 16 : 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: isCompactMobile ? 16 : 12, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                            )
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: isCompactMobile ? 16 : 12, style: .continuous)
                                        .strokeBorder(accentColor, lineWidth: 2.2)
                                        .shadow(color: accentColor.opacity(0.30), radius: 6, y: 2)
                                        .matchedGeometryEffect(id: "themeActiveBorder", in: themeBorderNS)
                                }
                            }
                            .scaleEffect(isSelected ? 1.02 : 0.98)

                        Text(mode.rawValue)
                            .font(.system(size: isCompactMobile ? 13.5 : 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? accentColor : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func themeCardArtwork(mode: AppearanceMode, isSelected: Bool) -> some View {
        switch mode {
        case .light:
            ZStack {
                LinearGradient(
                    colors: [Color(roweMicroHex: "#F4E2C8"), Color(roweMicroHex: "#E3C198")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                miniDevicePreview(isDark: false)
                RoweIcon("sun.max.fill", size: 12, weight: .semibold)
                    .foregroundStyle(Color(roweMicroHex: "#D97706"))
                    .rotationEffect(.degrees(isSelected && !reduceMotion ? 30 : 0))
                    .scaleEffect(isSelected ? 1.12 : 0.94)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(6)
            }

        case .dark:
            ZStack {
                LinearGradient(
                    colors: [Color(roweMicroHex: "#3C4659"), Color(roweMicroHex: "#171B24")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                miniDevicePreview(isDark: true)
                RoweIcon("moon.stars.fill", size: 11.5, weight: .semibold)
                    .foregroundStyle(Color(roweMicroHex: "#E2E8F0"))
                    .offset(y: isSelected ? -1 : 1)
                    .scaleEffect(isSelected ? 1.12 : 0.94)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(6)
            }

        case .system:
            GeometryReader { geo in
                ZStack {
                    LinearGradient(
                        colors: [Color(roweMicroHex: "#F4E2C8"), Color(roweMicroHex: "#E3C198")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    miniDevicePreview(isDark: false)

                    ZStack {
                        LinearGradient(
                            colors: [Color(roweMicroHex: "#3C4659"), Color(roweMicroHex: "#171B24")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        miniDevicePreview(isDark: true)
                    }
                    .mask(
                        HStack(spacing: 0) {
                            Color.clear.frame(width: geo.size.width * (isSelected ? 0.46 : 0.50))
                            Color.black
                        }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func miniDevicePreview(isDark: Bool) -> some View {
        if isCompactMobile {
            // Authentic miniature iPhone with Dynamic Island + iOS card UI
            VStack(spacing: 5) {
                Capsule()
                    .fill(Color.black.opacity(0.88))
                    .frame(width: 22, height: 5)
                    .padding(.top, 5)

                VStack(alignment: .leading, spacing: 3.5) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(isDark ? Color.white.opacity(0.82) : Color.black.opacity(0.75))
                        .frame(width: 30, height: 3.5)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20))
                        .frame(width: 44, height: 2.5)
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(accentColor)
                            .frame(width: 5, height: 5)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(isDark ? Color.white.opacity(0.36) : Color.black.opacity(0.26))
                            .frame(width: 28, height: 2.5)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isDark ? Color(roweMicroHex: "#24272F") : Color(roweMicroHex: "#F4F1EB"))
                )
                .padding(.horizontal, 6)

                Spacer(minLength: 0)

                // Miniature iOS floating tab pill
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                    .frame(width: 36, height: 7)
                    .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isDark ? Color(roweMicroHex: "#14161A") : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)
        } else {
            // Authentic miniature macOS window with traffic lights + sidebar + doc pane
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 2.5) {
                        Circle().fill(Color(roweMicroHex: "#FF5F57")).frame(width: 3.5, height: 3.5)
                        Circle().fill(Color(roweMicroHex: "#FEBC2E")).frame(width: 3.5, height: 3.5)
                        Circle().fill(Color(roweMicroHex: "#28C840")).frame(width: 3.5, height: 3.5)
                    }
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.20))
                        .frame(width: 16, height: 2.5)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
                        .frame(width: 12, height: 2)
                    Spacer()
                }
                .padding(5)
                .frame(width: 26)
                .background(isDark ? Color(roweMicroHex: "#23262D") : Color(roweMicroHex: "#F2EFE9"))

                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(isDark ? Color.white.opacity(0.80) : Color.black.opacity(0.72))
                        .frame(width: 28, height: 3.5)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(isDark ? Color.white.opacity(0.26) : Color.black.opacity(0.20))
                        .frame(width: 40, height: 2.5)
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 1).fill(accentColor).frame(width: 4.5, height: 4.5)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(isDark ? Color.white.opacity(0.36) : Color.black.opacity(0.25))
                            .frame(width: 24, height: 2.5)
                    }
                    Spacer()
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isDark ? Color(roweMicroHex: "#181A1F") : Color.white)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 0)
        }
    }
}

/// Only the surviving visible thumbnail participates in a layout change. Position
/// is shared; glyph, artwork and text keep their original aspect and final metrics.
private enum DocumentReplicaKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var documentIsFlyingReplica: Bool {
        get { self[DocumentReplicaKey.self] }
        set { self[DocumentReplicaKey.self] = newValue }
    }
}

struct DocumentLayoutFocus: ViewModifier {
    @Environment(\.documentIsFlyingReplica) private var replica
    let id: String
    let focused: String?
    let namespace: Namespace.ID
    let reduced: Bool
    func body(content: Content) -> some View {
        if !replica, !reduced, id == focused {
            content.matchedGeometryEffect(id: id, in: namespace, properties: .position)
        } else { content }
    }
}
