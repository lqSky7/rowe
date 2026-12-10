import SwiftUI
import UIKit
import RoweCore

/// Applies native iOS 26 Liquid Glass when available, falling back cleanly to frosted material on iOS 18.
struct IOSLiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content
                    .glassEffect(interactive ? .regular.tint(tint).interactive() : .regular.tint(tint), in: shape)
            } else {
                content
                    .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            }
        } else {
            content
                .background {
                    if let tint {
                        ZStack {
                            shape.fill(.ultraThinMaterial)
                            shape.fill(tint.opacity(0.32))
                        }
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.32), .white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        }
    }
}

extension View {
    func roweIOSGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(IOSLiquidGlassModifier(shape: shape, interactive: interactive, tint: tint))
    }

    func roweIOSGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        roweIOSGlass(in: Capsule(), interactive: interactive, tint: tint)
    }

    func roweIOSGlassRoundedRect(radius: CGFloat = 16, interactive: Bool = false, tint: Color? = nil) -> some View {
        roweIOSGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous), interactive: interactive, tint: tint)
    }

    @ViewBuilder
    func roweIOSGlassMorphID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self.matchedGeometryEffect(id: id, in: namespace)
        }
    }

    /// Softly fades the leading and trailing edges of horizontally scrolling tag/filter bars.
    func roweHorizontalEdgeFade(edgeWidth: CGFloat = 16) -> some View {
        mask(
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let stop = min(0.18, Double(edgeWidth / w))
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: stop),
                        .init(color: .black, location: 1.0 - stop),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        )
    }
}

/// Wraps morphing Liquid Glass siblings in iOS 26's native `GlassEffectContainer` so
/// controls like '+' -> Task Composer morph using Apple's official Liquid Glass transition.
struct IOSGlassMorphContainer<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 24, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

struct IOSGlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 40
    var iconSize: CGFloat = 16
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleStyle())
        .roweIOSGlass(in: Circle(), interactive: true)
    }
}

struct IOSGlassPillButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Capsule())
        }
        .buttonStyle(RowePressScaleStyle())
        .roweIOSGlassCapsule(interactive: true)
    }
}

/// Space avatar supporting custom base64 photo or clean initials badge, with subtle sync ring pulse.
struct IOSSpaceAvatar: View {
    let space: Space
    var size: CGFloat = 36
    var cornerRadius: CGFloat = 10
    var syncPulseId: UUID? = nil
    var syncPulseDirection: SyncPulseDirection? = nil

    @State private var showPulseRing: Bool = false
    @State private var pulsePhase: CGFloat = 0
    @State private var pulseTask: Task<Void, Never>? = nil

    init(
        space: Space,
        size: CGFloat = 36,
        cornerRadius: CGFloat = 10,
        syncPulseId: UUID? = nil,
        syncPulseDirection: SyncPulseDirection? = nil
    ) {
        self.space = space
        self.size = size
        self.cornerRadius = cornerRadius
        self.syncPulseId = syncPulseId
        self.syncPulseDirection = syncPulseDirection
    }

    private var pulseRingColor: Color {
        syncPulseDirection == .received ? .cyan : .accentColor
    }

    @ViewBuilder
    private var avatarContent: some View {
        if let b64 = space.avatarImageBase64,
           let data = Data(base64Encoded: b64),
           let img = UIImage(data: data) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "#2D323E"), Color(hex: "#191C24")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(String(space.name.prefix(2)).uppercased())
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    var body: some View {
        avatarContent
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
            .overlay {
                if showPulseRing {
                    RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                        .stroke(
                            pulseRingColor.opacity(Double(max(0, 1.0 - pulsePhase)) * 0.85),
                            lineWidth: max(0.8, 2.0 - 0.9 * pulsePhase)
                        )
                        .padding(-2)
                        .scaleEffect(1.0 + 0.22 * pulsePhase)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size, height: size)
            .onChange(of: syncPulseId) { _, newId in
                guard newId != nil else { return }
                pulseTask?.cancel()
                pulsePhase = 0
                showPulseRing = true
                withAnimation(.easeOut(duration: 0.65)) {
                    pulsePhase = 1.0
                }
                pulseTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 680_000_000)
                    guard !Task.isCancelled else { return }
                    showPulseRing = false
                    pulsePhase = 0
                }
            }
            .onDisappear {
                pulseTask?.cancel()
            }
    }
}

/// Shared top-leading circular space avatar toolbar item:
/// - Removes the iOS 26 Liquid Glass bubble via `.sharedBackgroundVisibility(.hidden)`
/// - Attaches `.matchedTransitionSource` directly to the `ToolbarItem` on iOS 26 so the
///   iOS 18+ `.navigationTransition(.zoom(...))` in/out animation originates from the PFP.
@MainActor
@ToolbarContentBuilder
func iosSettingsAvatarToolbarItem(
    space: Space,
    syncPulseId: UUID?,
    syncPulseDirection: SyncPulseDirection?,
    zoomNamespace: Namespace.ID,
    action: @escaping @MainActor () -> Void
) -> some ToolbarContent {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                action()
            } label: {
                IOSSpaceAvatar(
                    space: space,
                    size: 32,
                    cornerRadius: 16,
                    syncPulseId: syncPulseId,
                    syncPulseDirection: syncPulseDirection
                )
            }
            .buttonStyle(.plain)
        }
        .sharedBackgroundVisibility(.hidden)
        .matchedTransitionSource(id: "settings-avatar", in: zoomNamespace)
    } else {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                IOSHaptics.shared.tap()
                IOSKeyboard.dismiss()
                action()
            } label: {
                IOSSpaceAvatar(
                    space: space,
                    size: 32,
                    cornerRadius: 16,
                    syncPulseId: syncPulseId,
                    syncPulseDirection: syncPulseDirection
                )
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: "settings-avatar", in: zoomNamespace)
        }
    }
    #else
    ToolbarItem(placement: .topBarLeading) {
        Button {
            IOSHaptics.shared.tap()
            IOSKeyboard.dismiss()
            action()
        } label: {
            IOSSpaceAvatar(
                space: space,
                size: 32,
                cornerRadius: 16,
                syncPulseId: syncPulseId,
                syncPulseDirection: syncPulseDirection
            )
        }
        .buttonStyle(.plain)
        .matchedTransitionSource(id: "settings-avatar", in: zoomNamespace)
    }
    #endif
}

/// In-memory cache for bundled JPEG wallpapers so iOS carousels and grids scroll at 120fps ProMotion.
@MainActor
private enum IOSWallpaperCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 20
        return c
    }()

    static func image(named name: String) -> UIImage? {
        if let cached = cache.object(forKey: name as NSString) {
            return cached
        }
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Wallpapers")
                ?? Bundle.main.url(forResource: name, withExtension: "jpg"),
              let img = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}

struct IOSCoverArtwork: View {
    let artworkName: String

    var body: some View {
        if let wallpaper = IOSWallpaperCache.image(named: artworkName) {
            GeometryReader { geo in
                Image(uiImage: wallpaper)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        } else {
            LinearGradient(
                colors: fallbackColors(for: artworkName),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private func fallbackColors(for name: String) -> [Color] {
        switch name {
        case "sage_wash": [Color(hex: "#EEF3EC"), Color(hex: "#B8CFC0")]
        case "obsidian_silk": [Color(hex: "#121318"), Color(hex: "#2B3245")]
        case "terracotta_arch": [Color(hex: "#F4E9DD"), Color(hex: "#C97A53")]
        case "nordic_mist": [Color(hex: "#DCE8F2"), Color(hex: "#9BB8CE")]
        default: [Color(hex: "#FBF8F1"), Color(hex: "#DFCEB4")]
        }
    }
}

/// Torn-edge Washi Tape & Ink-Aware Doodle Separators (zero contrast bugs on light cards in Dark Mode).
struct IOSWashiTapeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let teeth = 5
        let toothW: CGFloat = 5
        let stepY = rect.height / CGFloat(teeth)
        path.move(to: CGPoint(x: toothW, y: 0))
        path.addLine(to: CGPoint(x: rect.width - toothW, y: 0))
        for i in 0..<teeth {
            path.addLine(to: CGPoint(x: rect.width, y: (CGFloat(i) + 0.5) * stepY))
            path.addLine(to: CGPoint(x: rect.width - toothW, y: CGFloat(i + 1) * stepY))
        }
        path.addLine(to: CGPoint(x: toothW, y: rect.height))
        for i in (0..<teeth).reversed() {
            path.addLine(to: CGPoint(x: 0, y: (CGFloat(i) + 0.5) * stepY))
            path.addLine(to: CGPoint(x: toothW, y: CGFloat(i) * stepY))
        }
        path.closeSubpath()
        return path
    }
}

struct IOSWashiSeparatorView: View {
    let patternId: String
    let height: CGFloat

    init(patternId: String = "peachy_peach", height: CGFloat = 22) {
        self.patternId = patternId
        self.height = height
    }

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            switch patternId {
            case "groovy_water":
                ctx.fill(Path(rect), with: .color(Color(hex: "#2C73D2")))
                var x: CGFloat = -6
                while x < size.width + 16 {
                    var w = Path()
                    w.move(to: CGPoint(x: x, y: 0))
                    w.addCurve(to: CGPoint(x: x + 12, y: size.height),
                               control1: CGPoint(x: x + 16, y: size.height * 0.33),
                               control2: CGPoint(x: x - 4, y: size.height * 0.66))
                    ctx.stroke(w, with: .color(Color(hex: "#F7F3E8")), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    x += 18
                }
            case "childhood_clouds":
                ctx.fill(Path(rect), with: .color(Color(hex: "#C5A8C9")))
                var x: CGFloat = 10
                while x < size.width + 16 {
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: size.height * 0.28, width: 22, height: 9), cornerRadius: 4.5), with: .color(Color(hex: "#E6CC53")))
                    x += 34
                }
            case "botanical_ink":
                ctx.fill(Path(rect), with: .color(Color(hex: "#FAF9F6")))
                var x: CGFloat = 12
                while x < size.width + 12 {
                    ctx.fill(Path(ellipseIn: CGRect(x: x + 6, y: size.height * 0.22, width: 6, height: 4.5)), with: .color(Color(hex: "#E03A2D")))
                    x += 26
                }
            case "sage_linen":
                ctx.fill(Path(rect), with: .color(Color(hex: "#D4DFD5")))
                ctx.fill(Path(CGRect(x: 0, y: size.height * 0.42, width: size.width, height: 3)), with: .color(Color(hex: "#5D7A65").opacity(0.28)))
            default: // peachy_peach
                ctx.fill(Path(rect), with: .color(Color(hex: "#F5ECE5")))
                var x: CGFloat = 10
                while x < size.width + 16 {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: size.height * 0.22, width: 14, height: 12)), with: .color(Color(hex: "#F2B69E")))
                    x += 32
                }
            }
        }
        .frame(height: height)
        .clipShape(IOSWashiTapeShape())
    }
}

struct IOSDoodleSeparatorView: View {
    var color: Color = .primary

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let midY = size.height / 2
            let step: CGFloat = 14
            path.move(to: CGPoint(x: 2, y: midY))
            var x: CGFloat = 2
            var up = true
            while x + step <= size.width - 2 {
                let nextX = x + step
                let ctrlY = up ? midY - 4.5 : midY + 4.5
                path.addQuadCurve(to: CGPoint(x: nextX, y: midY), control: CGPoint(x: (x + nextX) / 2, y: ctrlY))
                x = nextX
                up.toggle()
            }
            ctx.stroke(path, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        }
        .frame(height: 14)
    }
}

/// Shared coordinator driving the interactive pull-to-search & expandable glass search bar.
@MainActor
@Observable
final class IOSExpandableSearchCoordinator {
    static let shared = IOSExpandableSearchCoordinator()

    var progress: CGFloat = 0
    var isExpanded: Bool = false

    private init() {}

    static func expandAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.18)
            : .interactiveSpring(response: 0.36, dampingFraction: 0.84)
    }

    func expand(store: WorkspaceStore, reduceMotion: Bool) {
        withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
            isExpanded = true
            progress = 1
        }
        if !store.isQuickOpenPresented {
            store.isQuickOpenPresented = true
        }
    }

    func collapse(store: WorkspaceStore, reduceMotion: Bool) {
        withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
            isExpanded = false
            progress = 0
        }
        if store.isQuickOpenPresented {
            store.isQuickOpenPresented = false
        }
    }

    func handlePullDown(
        state: UIGestureRecognizer.State,
        translation: CGFloat,
        velocity: CGFloat,
        reduceMotion: Bool,
        onDidExpand: @escaping () -> Void
    ) {
        let threshold: CGFloat = 84
        switch state {
        case .began, .changed:
            let p = max(0, min(1, translation / threshold))
            progress = p
        case .ended, .cancelled, .failed:
            if translation >= threshold || (translation > 36 && velocity > 480) {
                withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
                    isExpanded = true
                    progress = 1
                }
                onDidExpand()
            } else {
                withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
                    isExpanded = false
                    progress = 0
                }
            }
        default:
            break
        }
    }
}

/// Interactive Pull-to-Search modifier that bridges any scrollable screen to the shared
/// `IOSExpandableSearchCoordinator` in `IOSRootShellView`.
struct IOSPullDownToSearchModifier: ViewModifier {
    @Binding var isPresented: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let coordinator = IOSExpandableSearchCoordinator.shared
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onChanged { value in
                        guard !isPresented && !coordinator.isExpanded else { return }
                        let dy = value.translation.height
                        let dx = abs(value.translation.width)
                        guard dy > 24, dy > dx * 1.6 else { return }
                        coordinator.handlePullDown(
                            state: .changed,
                            translation: dy - 24,
                            velocity: 0,
                            reduceMotion: reduceMotion,
                            onDidExpand: { isPresented = true }
                        )
                    }
                    .onEnded { value in
                        guard !isPresented && !coordinator.isExpanded else { return }
                        let dy = value.translation.height
                        let velocity = value.predictedEndTranslation.height - dy
                        coordinator.handlePullDown(
                            state: .ended,
                            translation: max(0, dy - 24),
                            velocity: velocity,
                            reduceMotion: reduceMotion,
                            onDidExpand: { isPresented = true }
                        )
                    }
            )
    }
}

extension View {
    func iosPullDownToSearch(isPresented: Binding<Bool>, reduceMotion: Bool = false) -> some View {
        modifier(IOSPullDownToSearchModifier(isPresented: isPresented, reduceMotion: reduceMotion))
    }
}

/// Smooth edge fade for top & bottom of scrollable iOS views in both Light & Dark Mode.
/// Uses pure surface color fade in Light Mode / custom paper backgrounds so white pages never get a grayish haze.
struct IOSProgressiveBlurEdge: View {
    enum Edge { case top, bottom }
    let edge: Edge
    var height: CGFloat = 72
    var surfaceColor: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    init(edge: Edge, height: CGFloat = 72, surfaceColor: Color? = nil) {
        self.edge = edge
        self.height = height
        self.surfaceColor = surfaceColor
    }

    private var fadeGradient: LinearGradient {
        let bg = surfaceColor ?? Color(uiColor: .systemBackground)
        let stops: [Gradient.Stop] = edge == .top
            ? [
                .init(color: bg.opacity(0.96), location: 0.0),
                .init(color: bg.opacity(0.72), location: 0.38),
                .init(color: bg.opacity(0.24), location: 0.72),
                .init(color: bg.opacity(0.0), location: 1.0)
            ]
            : [
                .init(color: bg.opacity(0.0), location: 0.0),
                .init(color: bg.opacity(0.24), location: 0.30),
                .init(color: bg.opacity(0.72), location: 0.65),
                .init(color: bg.opacity(0.96), location: 1.0)
            ]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        ZStack {
            // Only layer .ultraThinMaterial in Dark Mode without an explicit light paper color;
            // in Light Mode, .ultraThinMaterial over white paper creates a muddy gray haze.
            if surfaceColor == nil && colorScheme == .dark {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(
                        LinearGradient(
                            stops: edge == .top
                                ? [.init(color: .black, location: 0.0), .init(color: .black.opacity(0.45), location: 0.55), .init(color: .clear, location: 1.0)]
                                : [.init(color: .clear, location: 0.0), .init(color: .black.opacity(0.45), location: 0.45), .init(color: .black, location: 1.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            fadeGradient
        }
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// Liquid Glass morphing container matching Apple Notes iOS 26 / Kavsoft ExpandableGlassMenu:
/// - `0 -> 0.35`: label gradually fades out
/// - `0.35 -> 1.0`: content fades in while smoothly growing via aspect-fit scale + frame interpolation
/// - `0 -> 0.5 -> 1.0`: Gaussian blur loop (`0 -> 14pt -> 0`) creates the liquid glass morph
struct IOSExpandableGlassMenu<Content: View, Label: View>: View, Animatable {
    var alignment: Alignment = .leading
    nonisolated var progress: CGFloat
    var labelSize: CGSize
    var cornerRadius: CGFloat = 23
    @ViewBuilder var content: Content
    @ViewBuilder var label: Label

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    @State private var contentSize: CGSize = .zero

    private var clampedProgress: CGFloat {
        min(max(progress, 0), 1)
    }

    private var labelFadeOut: CGFloat {
        min(clampedProgress / 0.35, 1)
    }

    private var contentOpacity: CGFloat {
        max(clampedProgress - 0.35, 0) / 0.65
    }

    private var blurProgress: CGFloat {
        clampedProgress > 0.5 ? (1 - clampedProgress) / 0.5 : clampedProgress / 0.5
    }

    var body: some View {
        let resolvedContentWidth = max(labelSize.width, contentSize.width)
        let resolvedContentHeight = max(labelSize.height, contentSize.height)
        let widthDiff = resolvedContentWidth - labelSize.width
        let heightDiff = resolvedContentHeight - labelSize.height
        let rWidth = widthDiff * contentOpacity
        let rHeight = heightDiff * contentOpacity

        let fitScale: CGFloat = {
            guard contentSize.width > 1, contentSize.height > 1 else { return 1.0 }
            let raw = min(labelSize.width / contentSize.width, labelSize.height / contentSize.height)
            return max(0.62, min(1.0, raw))
        }()
        let currentScale = fitScale + (1.0 - fitScale) * contentOpacity

        ZStack(alignment: alignment) {
            content
                .scaleEffect(currentScale)
                .compositingGroup()
                .blur(radius: 14 * blurProgress)
                .opacity(contentOpacity)
                .allowsHitTesting(contentOpacity > 0.5)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { newValue in
                    if newValue.width > 0 && newValue.height > 0 {
                        contentSize = newValue
                    }
                }
                .fixedSize()
                .frame(
                    width: labelSize.width + rWidth,
                    height: labelSize.height + rHeight
                )

            label
                .compositingGroup()
                .blur(radius: 14 * blurProgress)
                .opacity(1 - labelFadeOut)
                .allowsHitTesting(labelFadeOut < 0.5)
                .frame(width: labelSize.width, height: labelSize.height)
        }
        .compositingGroup()
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .modifier(IOSExpandableGlassSurfaceModifier(cornerRadius: cornerRadius))
    }
}

private struct IOSExpandableGlassSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .roweIOSGlassRoundedRect(radius: cornerRadius, interactive: true)
        }
    }
}

private struct IOSRoweAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    /// Resolved Rowe app accent color propagated from `IOSRootShellView` into popovers and sheets.
    var roweAccentColor: Color {
        get { self[IOSRoweAccentColorKey.self] }
        set { self[IOSRoweAccentColorKey.self] = newValue }
    }
}

/// Custom Liquid Glass dropdown picker for iOS (default replacement for SwiftUI's default popup `Picker`).
/// Selection highlight and checkmark inherit `roweAccentColor`; popup item text stays `.primary`.
struct IOSGlassMenuPicker<Item: Hashable>: View {
    @Environment(\.roweAccentColor) private var roweAccentColor

    let items: [Item]
    @Binding var selection: Item
    let titleForItem: (Item) -> String
    var onSelect: ((Item) -> Void)?

    @State private var isOpen = false

    init(
        items: [Item],
        selection: Binding<Item>,
        titleForItem: @escaping (Item) -> String,
        onSelect: ((Item) -> Void)? = nil
    ) {
        self.items = items
        self._selection = selection
        self.titleForItem = titleForItem
        self.onSelect = onSelect
    }

    var body: some View {
        Button {
            IOSHaptics.shared.tap()
            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                isOpen.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Text(titleForItem(selection))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Capsule())
        }
        .buttonStyle(RowePressScaleStyle())
        .roweIOSGlassCapsule(interactive: true)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(items, id: \.self) { item in
                    let isSelected = item == selection
                    Button {
                        IOSHaptics.shared.tap()
                        selection = item
                        onSelect?(item)
                        isOpen = false
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(roweAccentColor)
                                .opacity(isSelected ? 1 : 0)
                                .frame(width: 16)

                            Text(titleForItem(item))
                                .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)

                            Spacer(minLength: 14)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? roweAccentColor.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .frame(minWidth: 190)
            .roweIOSGlassRoundedRect(radius: 16, interactive: false)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(.clear)
        }
    }
}
