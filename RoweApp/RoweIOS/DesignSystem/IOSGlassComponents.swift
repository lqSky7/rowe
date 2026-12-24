import EventKit
import ImageIO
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

    @ViewBuilder
    func roweIOSGlassTransitionMatchedGeometry() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectTransition(.matchedGeometry)
        } else {
            self
        }
    }

    @ViewBuilder
    func roweIOSGlassTransitionMaterialize() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectTransition(.materialize)
        } else {
            self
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
            RoweIcon(systemImage, size: 15)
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
                    RoweIcon(systemImage, size: 13, weight: .semibold)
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

    private var avatarContent: some View {
        WorkspaceAvatarImage(payload: space.avatarImageBase64) {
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

/// Bounded, downsampled, off-main-thread cache for bundled JPEG wallpapers so iOS carousels
/// and grids scroll at 120Hz ProMotion without synchronous UIImage decode hitches or RAM spikes.
private final class IOSWallpaperCache: @unchecked Sendable {
    static let shared = IOSWallpaperCache()

    private let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 20
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    private let urlLock = NSLock()
    private var urlCache: [String: URL?] = [:]

    func url(named name: String) -> URL? {
        urlLock.lock()
        defer { urlLock.unlock() }
        if let hit = urlCache[name] { return hit }
        let found = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Wallpapers")
            ?? Bundle.main.url(forResource: name, withExtension: "jpg")
        urlCache[name] = found
        return found
    }

    func cachedImage(named name: String) -> CGImage? {
        cache.object(forKey: name as NSString)
    }

    func decodeIfNeeded(named name: String, maxPixel: Int = 1100) async -> CGImage? {
        if let hit = cachedImage(named: name) { return hit }
        guard let url = url(named: name) else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }.value
        if let decoded {
            cache.setObject(decoded, forKey: name as NSString, cost: max(1024, decoded.bytesPerRow * decoded.height))
        }
        return decoded
    }
}

struct IOSCoverArtwork: View {
    let artworkName: String
    @State private var loadedCG: CGImage?

    var body: some View {
        let hasBundledWallpaper = IOSWallpaperCache.shared.url(named: artworkName) != nil
        if hasBundledWallpaper {
            let resolved = loadedCG ?? IOSWallpaperCache.shared.cachedImage(named: artworkName)
            GeometryReader { geo in
                if let cg = resolved {
                    Image(decorative: cg, scale: 1.0, orientation: .up)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: fallbackColors(for: artworkName),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .task(id: artworkName) {
                if let cached = IOSWallpaperCache.shared.cachedImage(named: artworkName) {
                    loadedCG = cached
                } else {
                    loadedCG = await IOSWallpaperCache.shared.decodeIfNeeded(named: artworkName)
                }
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

    /// Continuous interactive progress:
    /// - `0.0`: hidden/collapsed
    /// - `0.0..<1.0`: actively pulling down to expand the glass search card
    /// - `1.0`: fully expanded (locked open when `isExpanded == true`)
    /// - `> 1.0`: elastic rubber-band stretch during deep pull (up to ~1.18)
    var progress: CGFloat = 0
    var isExpanded: Bool = false
    var isPulling: Bool = false
    /// Stays `true` through the collapse/cancel spring so the search card smoothly
    /// shrinks, tucks up, and fades out instead of popping out of the view tree on frame 1.
    var isVisible: Bool = false

    @ObservationIgnored private var collapseGeneration = 0
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    private init() {}

    static func expandAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.36, dampingFraction: 0.82)
    }

    static func collapseAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.14)
            : .spring(response: 0.30, dampingFraction: 0.90)
    }

    func updatePullProgress(_ rawProgress: CGFloat) {
        guard !isExpanded else { return }
        if rawProgress > 0.001 && !isPulling { collapseGeneration += 1 }
        if rawProgress > 0.001 {
            hideTask?.cancel()
            hideTask = nil
            isVisible = true
            isPulling = true
            progress = rawProgress
        } else if isPulling || progress > 0 {
            isPulling = false
            progress = 0
            scheduleHide(after: 0.05)
        }
    }

    func commitPullExpand(reduceMotion: Bool) {
        hideTask?.cancel()
        hideTask = nil
        isVisible = true
        isPulling = false
        withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
            isExpanded = true
            progress = 1
        }
    }

    func cancelPull(reduceMotion: Bool) {
        guard !isExpanded else { return }
        isPulling = false
        withAnimation(Self.collapseAnimation(reduceMotion: reduceMotion)) {
            progress = 0
        }
        scheduleHide(after: reduceMotion ? 0.18 : 0.36)
    }

    func expand(store: WorkspaceStore, reduceMotion: Bool) {
        collapseGeneration += 1
        hideTask?.cancel()
        hideTask = nil
        let wasVisible = isVisible
        isVisible = true
        isPulling = false
        if !store.isQuickOpenPresented {
            store.isQuickOpenPresented = true
        }
        if wasVisible {
            withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
                isExpanded = true
                progress = 1
            }
        } else {
            progress = 0
            isExpanded = false
            // Mount the pill at Dynamic Island size first so CoreAnimation springs smoothly from 0 -> 1.
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, self.isVisible else { return }
                withAnimation(Self.expandAnimation(reduceMotion: reduceMotion)) {
                    self.isExpanded = true
                    self.progress = 1
                }
            }
        }
    }

    func collapse(store: WorkspaceStore, reduceMotion: Bool, onCollapsed: (() -> Void)? = nil) {
        guard isExpanded || isPulling || progress > 0.005 else { return }
        hideTask?.cancel()
        hideTask = nil
        isPulling = false
        collapseGeneration += 1
        let generation = collapseGeneration
        withAnimation(Self.collapseAnimation(reduceMotion: reduceMotion), completionCriteria: .removed) {
            isExpanded = false
            progress = 0
        } completion: { [weak self] in
            guard let self, self.collapseGeneration == generation,
                  !self.isExpanded, !self.isPulling, self.progress == 0 else { return }
            self.isVisible = false
            onCollapsed?()
        }
        if store.isQuickOpenPresented { store.isQuickOpenPresented = false }
    }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if !self.isExpanded && !self.isPulling && self.progress <= 0.005 {
                self.isVisible = false
            }
        }
    }
}

/// Coordinates the morphing Liquid Glass bottom tab bar across every scrollable screen:
/// - Automatically compacts the 5-tab bar into 1 active icon + wide Ambient Status / Calendar pill on scroll down
/// - Restores the full 5-tab bar on scroll up or when reaching the top
/// - Manages the expanding upward Status+Calendar card and Quick-Create card + ambient EventKit snapshot
@MainActor
@Observable
final class IOSBottomBarCoordinator {
    static let shared = IOSBottomBarCoordinator()

    enum ExpandedMenu: Equatable {
        case statusAndCalendar
        case quickCreate
    }

    var isCompact: Bool = false
    var expandedMenu: ExpandedMenu? = nil
    var statusDotBounce: Int = 0
    var todayEvents: [RoweCalendarEvent] = []

    @ObservationIgnored private var lastScrollY: CGFloat = 0
    @ObservationIgnored private var scrollAccumDelta: CGFloat = 0
    @ObservationIgnored private var ambientReader: CalendarReader?
    @ObservationIgnored private var ambientTask: Task<Void, Never>?
    @ObservationIgnored private var lastEventRefresh: Date = .distantPast

    private init() {}

    func reportScroll(adjustedOffset: CGFloat, isInteracting: Bool, reduceMotion: Bool) {
        let clampedY = max(0, adjustedOffset)
        let dy = clampedY - lastScrollY
        lastScrollY = clampedY

        if clampedY <= 14 {
            scrollAccumDelta = 0
            if isCompact {
                setCompact(false, reduceMotion: reduceMotion)
            }
            return
        }

        guard isInteracting else { return }

        if expandedMenu != nil && abs(dy) > 4 {
            closeMenu(reduceMotion: reduceMotion)
        }

        if (dy > 0 && scrollAccumDelta < 0) || (dy < 0 && scrollAccumDelta > 0) {
            scrollAccumDelta = dy
        } else {
            scrollAccumDelta += dy
        }

        if scrollAccumDelta > 22 && clampedY > 36 && !isCompact {
            scrollAccumDelta = 0
            setCompact(true, reduceMotion: reduceMotion)
        } else if scrollAccumDelta < -16 && isCompact {
            scrollAccumDelta = 0
            setCompact(false, reduceMotion: reduceMotion)
        }
    }

    func setCompact(_ compact: Bool, reduceMotion: Bool) {
        guard isCompact != compact else { return }
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.4, dampingFraction: 0.78)
        withAnimation(anim) {
            isCompact = compact
            if !compact && expandedMenu == .statusAndCalendar {
                expandedMenu = nil
            }
        }
    }

    func toggleMenu(_ menu: ExpandedMenu, reduceMotion: Bool) {
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.4, dampingFraction: 0.78)
        withAnimation(anim) {
            if expandedMenu == menu {
                expandedMenu = nil
            } else {
                expandedMenu = menu
            }
        }
    }

    func closeMenu(reduceMotion: Bool) {
        guard expandedMenu != nil else { return }
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.16)
            : .spring(response: 0.4, dampingFraction: 0.78)
        withAnimation(anim) {
            expandedMenu = nil
        }
    }

    func bounceStatusDot() {
        statusDotBounce += 1
    }

    func resetOnTabChange(reduceMotion: Bool) {
        lastScrollY = 0
        scrollAccumDelta = 0
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.4, dampingFraction: 0.78)
        withAnimation(anim) {
            isCompact = false
            expandedMenu = nil
        }
    }

    func refreshAmbientEventsIfAuthorized() {
        // Check permission before honoring the refresh budget: a revoked calendar must
        // never be displayed just because Home remounted within those 45 seconds.
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            ambientTask?.cancel()
            ambientTask = nil
            ambientReader = nil
            lastEventRefresh = .distantPast
            if !todayEvents.isEmpty { todayEvents = [] }
            return
        }
        let now = Date()
        let cal = Calendar.current
        guard now.timeIntervalSince(lastEventRefresh) >= 45 || !cal.isDate(lastEventRefresh, inSameDayAs: now),
              let day = cal.dateInterval(of: .day, for: now) else { return }
        let reader = ambientReader ?? CalendarReader()
        ambientReader = reader
        lastEventRefresh = now
        ambientTask?.cancel()
        ambientTask = Task { [weak self] in
            let snapshot = await reader.ambientEvents(in: day)
            guard !Task.isCancelled, let self else { return }
            self.ambientTask = nil
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
                self.refreshAmbientEventsIfAuthorized()
                return
            }
            self.todayEvents = snapshot
        }
    }

    func ambientEventSummary(at now: Date) -> (event: RoweCalendarEvent, isLive: Bool, subtitle: String)? {
        if let live = todayEvents.first(where: { now >= $0.startDate && now < $0.endDate }) {
            let minsLeft = max(1, Int(ceil(live.endDate.timeIntervalSince(now) / 60.0)))
            let sub = minsLeft >= 60 ? "\(minsLeft / 60)h \(minsLeft % 60)m left" : "\(minsLeft)m left"
            return (live, true, sub)
        }
        if let next = todayEvents.first(where: { $0.startDate > now && $0.startDate.timeIntervalSince(now) <= 7200 }) {
            let minsUntil = max(1, Int(ceil(next.startDate.timeIntervalSince(now) / 60.0)))
            let sub = minsUntil >= 60 ? "in \(minsUntil / 60)h \(minsUntil % 60)m" : "in \(minsUntil)m"
            return (next, false, sub)
        }
        return nil
    }

    func upcomingEvents(at now: Date, limit: Int = 3) -> [RoweCalendarEvent] {
        Array(todayEvents.filter { $0.endDate > now }.prefix(limit))
    }
}

/// Interactive Top-Overscroll Pull-to-Search modifier (Kavsoft-style expanding search bar).
/// Uses `onScrollPhaseChange` + `onScrollGeometryChange` so:
/// - Normal scrolling or momentum bounce at the top NEVER triggers or flashes search.
/// - Deliberately pulling past the top edge interactively expands the floating Liquid Glass
///   search card and blurs the background 1:1 with the finger.
/// - Releasing past the commit threshold snaps open & focuses the search bar; releasing early
///   or sliding back up smoothly collapses it without opening.
struct IOSPullDownToSearchModifier: ViewModifier {
    @Binding var isPresented: Bool
    let reduceMotion: Bool

    @State private var isInteracting = false
    @State private var currentOverscroll: CGFloat = 0
    @State private var hasTriggeredDetent = false

    private let deadzone: CGFloat = 10
    private let expandDistance: CGFloat = 112
    private let commitThreshold: CGFloat = 58

    func body(content: Content) -> some View {
        let coordinator = IOSExpandableSearchCoordinator.shared
        content
            .onScrollPhaseChange { oldPhase, newPhase in
                let nowInteracting = (newPhase == .interacting)
                if nowInteracting {
                    isInteracting = true
                } else if oldPhase == .interacting {
                    isInteracting = false
                    let effectivePull = max(0, currentOverscroll - deadzone)
                    if coordinator.isPulling && !coordinator.isExpanded {
                        if effectivePull >= commitThreshold {
                            IOSHaptics.shared.snap()
                            IOSKeyboard.dismiss()
                            coordinator.commitPullExpand(reduceMotion: reduceMotion)
                            if !isPresented {
                                isPresented = true
                            }
                        } else {
                            coordinator.cancelPull(reduceMotion: reduceMotion)
                        }
                    }
                    currentOverscroll = 0
                    hasTriggeredDetent = false
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, adjustedOffset in
                IOSBottomBarCoordinator.shared.reportScroll(
                    adjustedOffset: adjustedOffset,
                    isInteracting: isInteracting,
                    reduceMotion: reduceMotion
                )

                guard !isPresented && !coordinator.isExpanded else { return }
                let overscroll = max(0, -adjustedOffset)

                // Only respond while the user is actively dragging with their finger,
                // never on momentum deceleration bounce at the top edge.
                guard isInteracting else {
                    if coordinator.isPulling && overscroll < 2 {
                        coordinator.cancelPull(reduceMotion: reduceMotion)
                        currentOverscroll = 0
                        hasTriggeredDetent = false
                    }
                    return
                }

                currentOverscroll = overscroll
                let effectivePull = max(0, overscroll - deadzone)

                if effectivePull > 0 {
                    let linear = effectivePull / expandDistance
                    let mappedProgress: CGFloat
                    if linear <= 1.0 {
                        mappedProgress = linear
                    } else {
                        // Gentle elastic rubber-band stretch on deep over-pull
                        let extra = effectivePull - expandDistance
                        mappedProgress = 1.0 + 0.18 * (1.0 - exp(-extra / 85.0))
                    }
                    coordinator.updatePullProgress(mappedProgress)

                    if effectivePull >= commitThreshold && !hasTriggeredDetent {
                        hasTriggeredDetent = true
                        IOSHaptics.shared.tap()
                    } else if effectivePull < commitThreshold * 0.78 && hasTriggeredDetent {
                        hasTriggeredDetent = false
                    }
                } else if coordinator.isPulling {
                    coordinator.updatePullProgress(0)
                    hasTriggeredDetent = false
                }
            }
            .onDisappear {
                if isInteracting {
                    isInteracting = false
                    currentOverscroll = 0
                    hasTriggeredDetent = false
                    if coordinator.isPulling && !coordinator.isExpanded {
                        coordinator.cancelPull(reduceMotion: reduceMotion)
                    }
                }
            }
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

// MARK: - Connected presentation
/// Use the native interruptible spring for whole sheets/covers. Matching an interior
/// child to the complete source snapshot distorts photos and type. Don't add a
/// second spring to the destination. Programmatic opens need not have a source.
struct IOSConnectedPresentationZoom: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    let sourceID: String?
    let namespace: Namespace.ID
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let sourceID, !reduceMotion, !systemReduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

// A tap is evidence for a source only during its synchronous navigation callback.
// Nested routes, other tabs, keyboard opens and restored paths cannot reuse it.
@MainActor
final class IOSDocumentTapContext {
    var source: (id: String, key: String)?
    func route(for id: String) -> IOSRoute {
        guard let source, source.id == id else { return .document(id) }
        return .cardDocument(id, source: source.key)
    }
}

struct IOSDocumentCardLink {
    let namespace: Namespace.ID
    let context: IOSDocumentTapContext

    @MainActor func route(for id: String) -> IOSRoute { context.route(for: id) }
    @MainActor func open(_ id: String, scope: UUID, eligible: Bool, action: () -> Void) {
        guard eligible else { action(); return }
        context.source = (id, Self.key(id, scope))
        defer { context.source = nil }
        action()
    }
    static func key(_ id: String, _ scope: UUID) -> String { "\(scope.uuidString)/\(id)" }
}

private enum IOSDocumentCardLinkKey: EnvironmentKey {
    static var defaultValue: IOSDocumentCardLink? { nil }
}
extension EnvironmentValues {
    var documentCardLink: IOSDocumentCardLink? {
        get { self[IOSDocumentCardLinkKey.self] }
        set { self[IOSDocumentCardLinkKey.self] = newValue }
    }
}

struct IOSDocumentCardSource: ViewModifier {
    @Environment(\.documentCardLink) private var link
    let id: String
    let scope: UUID
    func body(content: Content) -> some View {
        if let link {
            content.matchedTransitionSource(id: IOSDocumentCardLink.key(id, scope), in: link.namespace)
        } else { content }
    }
}
