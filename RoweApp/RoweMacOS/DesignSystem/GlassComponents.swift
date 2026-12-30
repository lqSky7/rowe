import AppKit
import SwiftUI
import RoweCore

/// Hides/shows the macOS traffic light buttons cleanly when the sidebar is collapsed.
struct RoweWindowConfigurator: NSViewRepresentable {
    let hideTrafficLights: Bool

    func makeNSView(context: Context) -> NSView {
        let view = WindowHookView()
        view.hideTrafficLights = hideTrafficLights
        #if ROWE_SIDEBAR_GEOMETRY_TEST
        SidebarGeometryRegression.noteWindowHook("makeNSView")
        #endif
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let hook = nsView as? WindowHookView {
            hook.hideTrafficLights = hideTrafficLights
            hook.requestMinimumRepair()
        }
        if let window = nsView.window {
            configure(window, hideTrafficLights: hideTrafficLights)
        }
    }

    private func configure(_ window: NSWindow, hideTrafficLights: Bool) {
        Self.configureTrafficLights(window, hidden: hideTrafficLights)
    }

    private static func configureTrafficLights(_ window: NSWindow, hidden: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(type)?.isHidden = hidden
        }
    }

    private static func requiredMinimum(_ window: NSWindow) -> NSSize {
        let minimum = RoweMacWindowLayout.minimumWindow
        let prior = window.contentMinSize
        return NSSize(width: max(minimum.width, prior.width),
                      height: max(minimum.height, prior.height))
    }

    private static func needsMinimumRepair(_ window: NSWindow) -> Bool {
        guard window.styleMask.contains(.titled), window.styleMask.contains(.resizable),
              !window.styleMask.contains(.fullScreen) else { return false }
        let required = requiredMinimum(window)
        let current = window.contentRect(forFrameRect: window.frame).size
        return window.contentMinSize != required || current.width + 0.5 < required.width
            || current.height + 0.5 < required.height
    }

    /// Scene resizability guards interactive resize. AppKit restoration can
    /// attach an already undersized frame before the scene is ready, so repair
    /// it when the real workspace window mounts as well.
    private static func enforceMinimumContentSize(_ window: NSWindow) {
        guard needsMinimumRepair(window) else { return }
        let required = requiredMinimum(window)
        #if ROWE_SIDEBAR_GEOMETRY_TEST
        SidebarGeometryRegression.noteWindowHook("repair style=\(window.styleMask.rawValue), frame=\(window.frame), previous minimum=\(window.contentMinSize), required=\(required)")
        SidebarGeometryRegression.minimumRepairCount += 1
        #endif
        if window.contentMinSize != required { window.contentMinSize = required }
        let current = window.contentRect(forFrameRect: window.frame).size
        guard current.width + 0.5 < required.width || current.height + 0.5 < required.height else { return }
        // Preserve a larger restored dimension and anchor at the old top-left
        // wherever the display permits.
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero,
            size: NSSize(width: max(current.width, required.width),
                         height: max(current.height, required.height))))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - frame.width))
            frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - frame.height))
        }
        window.setFrame(frame, display: false)
    }

    private final class WindowHookView: NSView {
        var hideTrafficLights: Bool = false
        private var minimumRepairQueued = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            #if ROWE_SIDEBAR_GEOMETRY_TEST
            SidebarGeometryRegression.noteWindowHook("viewDidMoveToWindow window=\(String(describing: window?.frame))")
            #endif
            guard let window else { return }
            #if ROWE_SIDEBAR_GEOMETRY_TEST
            SidebarGeometryRegression.minimumHookAttachmentCount += 1
            #endif
            RoweWindowConfigurator.configureTrafficLights(window, hidden: hideTrafficLights)
            requestMinimumRepair()
        }

        func requestMinimumRepair() {
            guard let window, !minimumRepairQueued,
                  RoweWindowConfigurator.needsMinimumRepair(window) else { return }
            minimumRepairQueued = true
            // Defer correction until SwiftUI finishes attaching its hierarchy;
            // never resize a detached, fullscreen, or unrelated window.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self else { return }
                self.minimumRepairQueued = false
                guard let window, self.window === window else { return }
                RoweWindowConfigurator.enforceMinimumContentSize(window)
            }
        }
    }
}

/// Wraps macOS 26's native `NSGlassEffectView` for custom popups and menus,
/// falling back cleanly to `NSVisualEffectView` on macOS 15.
struct RoweNativeGlassBackdrop: NSViewRepresentable {
    let cornerRadius: CGFloat
    let isClear: Bool

    init(cornerRadius: CGFloat = 14, isClear: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isClear = isClear
    }

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.style = isClear ? .clear : .regular
            return glass
        } else {
            let fx = NSVisualEffectView()
            fx.material = isClear ? .hudWindow : .popover
            fx.blendingMode = .withinWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = cornerRadius
            fx.layer?.cornerCurve = .continuous
            return fx
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            glass.style = isClear ? .clear : .regular
        } else {
            nsView.layer?.cornerRadius = cornerRadius
        }
    }
}

/// Native macOS sidebar backdrop using Apple's recommended `NSVisualEffectView`
/// with `.material = .sidebar` and `.blendingMode = .behindWindow` for crisp contrast.
struct MacSidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let fx = NSVisualEffectView()
        fx.material = .sidebar
        fx.blendingMode = .behindWindow
        fx.state = .followsWindowActiveState
        return fx
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .behindWindow
        nsView.state = .followsWindowActiveState
    }
}

/// Sticky top bar shape with outward-flaring (concave) bottom corner fillets so
/// the frosted header flows seamlessly into the left/right edges of the scroll viewport.
private struct RoweStickyTopBarConcaveShape: Shape {
    let earRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(earRadius, rect.width * 0.25, rect.height * 0.5)
        let barBottom = rect.maxY - r
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        // Ease into the straight sidebar divider and the horizontal bar edge.
        let inset = r * 0.32
        p.addCurve(
            to: CGPoint(x: rect.maxX - r, y: barBottom),
            control1: CGPoint(x: rect.maxX, y: barBottom + inset),
            control2: CGPoint(x: rect.maxX - inset, y: barBottom)
        )
        p.addLine(to: CGPoint(x: rect.minX + r, y: barBottom))
        p.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY),
            control1: CGPoint(x: rect.minX + inset, y: barBottom),
            control2: CGPoint(x: rect.minX, y: barBottom + inset)
        )
        p.closeSubpath()
        return p
    }
}

struct RoweStickyTopBarGlassModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let earRadius: CGFloat = 11

    func body(content: Content) -> some View {
        content
            .background(alignment: .top) {
                let shape = RoweStickyTopBarConcaveShape(earRadius: earRadius)
                Group {
                    if reduceTransparency {
                        shape.fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        shape.fill(.thinMaterial)
                    }
                }
                .padding(.bottom, -earRadius)
                .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Applies a translucent `.thinMaterial` surface with concave bottom fillets
    /// for sticky macOS top bars so scrolled content glides visibly underneath.
    func roweStickyTopBarGlass() -> some View {
        modifier(RoweStickyTopBarGlassModifier())
    }
}

/// Applies native macOS 26+ Liquid Glass when available, falling back cleanly
/// to translucent material + subtle specular rim on macOS 15.
struct LiquidGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.55), .white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
                .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
        }
    }
}

extension View {
    func roweGlass<S: InsettableShape>(in shape: S, interactive: Bool = true) -> some View {
        modifier(LiquidGlassSurfaceModifier(shape: shape, interactive: interactive))
    }

    func roweGlassCapsule(interactive: Bool = true) -> some View {
        roweGlass(in: Capsule(), interactive: interactive)
    }

    func roweGlassRoundedRect(radius: CGFloat = 16, interactive: Bool = true) -> some View {
        roweGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous), interactive: interactive)
    }

    /// Standard interactive Liquid Glass bar for all text inputs & search fields.
    func roweGlassInput(cornerRadius: CGFloat = 11) -> some View {
        self
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .roweGlassRoundedRect(radius: cornerRadius, interactive: true)
    }
}

/// Native macOS 26 refracting Liquid Glass lens segmented control powered by `RoweLiquidGlassLensSegmentedBar`
/// (Core Animation SDF displacement + CAPortalLayer 1.1x magnification + chromatic aberration on hold/drag,
/// with automatic frosted fallback on pre-macOS 26 and Reduce Motion / Reduce Transparency).
struct LiquidGlassSegmentedControl<Item: Hashable>: View {
    @RoweMacReducedMotion private var reduceMotion
    enum SegmentContent {
        case title(String)
        case symbol(String, accessibilityLabel: String?)
    }

    let items: [Item]
    @Binding var selection: Item
    let height: CGFloat
    let contentForItem: (Item) -> SegmentContent

    init(
        items: [Item],
        selection: Binding<Item>,
        height: CGFloat = 32,
        title: @escaping (Item) -> String
    ) {
        self.items = items
        self._selection = selection
        self.height = height
        self.contentForItem = { .title(title($0)) }
    }

    init(
        items: [Item],
        selection: Binding<Item>,
        height: CGFloat = 32,
        systemImage: @escaping (Item) -> String,
        accessibilityLabel: ((Item) -> String)? = nil
    ) {
        self.items = items
        self._selection = selection
        self.height = height
        self.contentForItem = { .symbol(systemImage($0), accessibilityLabel: accessibilityLabel?($0)) }
    }

    var body: some View {
        RoweLiquidGlassLensSegmentedBar(
            items: items,
            selection: $selection,
            height: height,
            reduceMotion: reduceMotion,
            descriptorForItem: { item in
                switch contentForItem(item) {
                case .title(let text):
                    return .title(text)
                case .symbol(let name, let accLabel):
                    return .symbol(name, accessibilityLabel: accLabel)
                }
            },
            labelBuilder: { item, isSelected in
                AnyView(segmentLabel(for: item, isSelected: isSelected))
            }
        )
        .frame(height: height)
    }

    @ViewBuilder
    private func segmentLabel(for item: Item, isSelected: Bool) -> some View {
        switch contentForItem(item) {
        case .title(let text):
            Text(text)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .symbol(let name, let accLabel):
            RoweMacLensGlyph(name: name, visualSelection: isSelected)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(accLabel ?? name)
        }
    }
}

/// NSHostingView's visual selection changes during a drag. The authored glyph
/// instead listens to the committed selection; legacy packs keep their previous feel.
struct RoweMacLensGlyph: View {
    @Environment(\.roweMacLensIconInput) private var input
    @Environment(\.roweIconPack) private var pack
    let name: String
    let visualSelection: Bool

    var body: some View {
        RoweKineticIcon(name, size: 15, trigger: pack == .iconSe ? input.epoch : 0,
                        isActive: pack == .iconSe ? input.selected : visualSelection)
    }
}

struct GlassCircleButton: View {
    let systemImage: String
    let helpText: String
    let size: CGFloat
    let iconSize: CGFloat
    let action: () -> Void

    init(
        systemImage: String,
        helpText: String,
        size: CGFloat = 32,
        iconSize: CGFloat? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.helpText = helpText
        self.size = size
        self.iconSize = iconSize ?? (size >= 30 ? 13 : 11)
        self.action = action
    }

    var body: some View {
        RoweMacInteractionButton(previews: .iconSe) {
            HapticsManager.shared.tap()
            action()
        } label: { glyph in
            glyph(systemImage, size: iconSize, legacySize: 15)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .frame(width: size, height: size)
        .roweGlass(in: Circle(), interactive: true)
        .help(helpText)
        .accessibilityLabel(Text(helpText))
    }
}

struct GlassPillButton: View {
    let title: String
    let systemImage: String?
    let tint: Color?
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.action = action
    }

    var body: some View {
        RoweMacInteractionButton(previews: systemImage == nil ? .none : .iconSe, hasIcon: systemImage != nil) {
            HapticsManager.shared.tap()
            action()
        } label: { glyph in
            HStack(spacing: 6) {
                if let systemImage {
                    glyph(systemImage, size: 12)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(tint ?? .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill((tint ?? .clear).opacity(tint == nil ? 0 : 0.14))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .roweGlassCapsule(interactive: true)
    }
}

private struct RoweAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    /// Resolved Rowe app accent color propagated from `CraftWindowShell` into popovers and sheets.
    var roweAccentColor: Color {
        get { self[RoweAccentColorKey.self] }
        set { self[RoweAccentColorKey.self] = newValue }
    }
}

/// Custom Liquid Glass dropdown picker (default replacement for SwiftUI's default popup `Picker`).
/// Uses NSGlassEffectView + concentric corner radii (outer 14, padding 5, inner 9).
/// Selection highlight and checkmark inherit `roweAccentColor`; popup item text stays `.primary`.
struct RoweGlassMenuPicker<Item: Hashable>: View {
    @RoweMacReducedMotion private var reduceMotion
    @Environment(\.roweAccentColor) private var roweAccentColor

    let items: [Item]
    @Binding var selection: Item
    let titleForItem: (Item) -> String
    var onSelect: ((Item) -> Void)?

    @State private var isOpen = false
    @State private var hoveredItem: Item?
    @Namespace private var pickerHoverNS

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
            HapticsManager.shared.tap()
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8)) {
                isOpen.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Text(titleForItem(selection))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                RoweIcon("chevron.up.chevron.down", size: 9.5, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .contentShape(Capsule())
        }
        .buttonStyle(RowePressScaleButtonStyle())
        .roweGlassCapsule(interactive: true)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items, id: \.self) { item in
                    let isSelected = item == selection
                    let isHovered = hoveredItem == item
                    Button {
                        HapticsManager.shared.tap()
                        selection = item
                        onSelect?(item)
                        isOpen = false
                    } label: {
                        HStack(spacing: 8) {
                            RoweIcon("checkmark", size: 10.5, weight: .semibold)
                                .foregroundStyle(roweAccentColor)
                                .opacity(isSelected ? 1 : 0)
                                .frame(width: 14)

                            Text(titleForItem(item))
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)

                            Spacer(minLength: 12)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(roweAccentColor.opacity(isHovered ? 0.26 : 0.18))
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                                    .matchedGeometryEffect(id: "pickerHoverPill", in: pickerHoverNS)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(reduceMotion ? nil : RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                            hoveredItem = hovering ? item : (hoveredItem == item ? nil : hoveredItem)
                        }
                    }
                }
            }
            .padding(5)
            .frame(minWidth: 165)
            .background(RoweNativeGlassBackdrop(cornerRadius: 14))
            .presentationBackground(.clear)
        }
    }
}

/// Custom circular Liquid Glass trigger button with a matching NSGlassEffectView action popup.
/// Solves SwiftUI `Menu` shrinking/blue-tinting circular glass buttons.
struct RoweGlassActionMenuItem: Identifiable {
    let id: String
    let title: String
    let icon: String?
    let isSelected: Bool
    let isDestructive: Bool
    let action: () -> Void

    init(
        id: String? = nil,
        title: String,
        icon: String? = nil,
        isSelected: Bool = false,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.id = id ?? title
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.isDestructive = isDestructive
        self.action = action
    }
}

/// Reusable Liquid Glass action popup menu with any custom trigger label.
/// Replaces SwiftUI's default dropdown `Menu` while keeping popup item text `.primary`
/// and tinting only the selection highlight and checkmark with `roweAccentColor`.
struct RoweGlassActionMenu<Label: View>: View {
    @RoweMacReducedMotion private var reduceMotion
    @Environment(\.roweAccentColor) private var roweAccentColor

    let items: [RoweGlassActionMenuItem]
    let minWidth: CGFloat
    let helpText: String
    let label: () -> Label

    @State private var isOpen = false
    @State private var hoveredId: String?
    @State private var hoverCounts: [String: Int] = [:]
    @Namespace private var hoverPillNS

    init(
        items: [RoweGlassActionMenuItem],
        minWidth: CGFloat = 180,
        helpText: String = "",
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.items = items
        self.minWidth = minWidth
        self.helpText = helpText
        self.label = label
    }

    var body: some View {
        Button {
            HapticsManager.shared.tap()
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8)) {
                isOpen.toggle()
            }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .help(helpText)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in
                    let isHovered = hoveredId == item.id
                    Button {
                        HapticsManager.shared.tap()
                        isOpen = false
                        item.action()
                    } label: {
                        HStack(spacing: 8) {
                            if let icon = item.icon {
                                RoweKineticIcon(icon, size: 12, trigger: hoverCounts[item.id, default: 0])
                                    .foregroundStyle(item.isDestructive ? .red : .secondary)
                                    .frame(width: 16)
                            }
                            Text(item.title)
                                .font(.system(size: 12.5, weight: item.isSelected ? .semibold : .regular))
                                .foregroundStyle(item.isDestructive ? .red : .primary)
                            Spacer(minLength: 10)
                            if item.isSelected {
                                RoweIcon("checkmark", size: 10.5, weight: .semibold)
                                    .foregroundStyle(roweAccentColor)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background {
                            if item.isSelected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(roweAccentColor.opacity(isHovered ? 0.26 : 0.18))
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                                    .matchedGeometryEffect(id: "actionMenuHoverPill", in: hoverPillNS)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(reduceMotion ? nil : RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                            hoveredId = hovering ? item.id : (hoveredId == item.id ? nil : hoveredId)
                        }
                        if hovering {
                            hoverCounts[item.id, default: 0] += 1
                        }
                    }
                }
            }
            .padding(5)
            .frame(minWidth: minWidth)
            .background(RoweNativeGlassBackdrop(cornerRadius: 14))
            .presentationBackground(.clear)
        }
    }
}

struct RoweGlassCircleMenu: View {
    @RoweMacReducedMotion private var reduceMotion
    @Environment(\.roweAccentColor) private var roweAccentColor

    let mascotStore: WorkspaceStore?
    let systemImage: String
    let helpText: String
    let size: CGFloat
    let items: [RoweGlassActionMenuItem]

    @State private var isOpen = false
    @State private var hoveredId: String?
    @State private var hoverCounts: [String: Int] = [:]
    @Namespace private var hoverPillNS

    init(
        systemImage: String,
        helpText: String = "",
        size: CGFloat = 32,
        mascotStore: WorkspaceStore? = nil,
        items: [RoweGlassActionMenuItem]
    ) {
        self.mascotStore = mascotStore
        self.systemImage = systemImage
        self.helpText = helpText
        self.size = size
        self.items = items
    }

    var body: some View {
        Group {
            if let mascotStore {
                Button {
                    HapticsManager.shared.tap()
                    isOpen.toggle()
                } label: {
                    RoweMoreArtwork(store: mascotStore, label: helpText, size: size - 4)
                        .frame(width: size, height: size)
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .roweGlass(in: Circle(), interactive: true)
                .help(helpText)
            } else {
                GlassCircleButton(systemImage: systemImage, helpText: helpText, size: size) {
                    isOpen.toggle()
                }
            }
        }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in
                    let isHovered = hoveredId == item.id
                    Button {
                        HapticsManager.shared.tap()
                        isOpen = false
                        item.action()
                    } label: {
                        HStack(spacing: 8) {
                            if let icon = item.icon {
                                RoweKineticIcon(icon, size: 12, trigger: hoverCounts[item.id, default: 0])
                                    .foregroundStyle(item.isDestructive ? .red : .secondary)
                                    .frame(width: 16)
                            }
                            Text(item.title)
                                .font(.system(size: 12.5, weight: item.isSelected ? .semibold : .regular))
                                .foregroundStyle(item.isDestructive ? .red : .primary)
                            Spacer(minLength: 10)
                            if item.isSelected {
                                RoweIcon("checkmark", size: 10.5, weight: .semibold)
                                    .foregroundStyle(roweAccentColor)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background {
                            if item.isSelected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(roweAccentColor.opacity(isHovered ? 0.26 : 0.18))
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(0.09))
                                    .matchedGeometryEffect(id: "actionMenuHoverPill", in: hoverPillNS)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(reduceMotion ? nil : RoweMotion.pillGlide(reduceMotion: reduceMotion)) {
                            hoveredId = hovering ? item.id : (hoveredId == item.id ? nil : hoveredId)
                        }
                        if hovering {
                            hoverCounts[item.id, default: 0] += 1
                        }
                    }
                }
            }
            .padding(5)
            .frame(minWidth: 180)
            .background(RoweNativeGlassBackdrop(cornerRadius: 14))
            .presentationBackground(.clear)
        }
    }
}

/// Clean right-aligned Liquid Glass stepper (replaces tiny native macOS NSStepper).
struct RoweGlassStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let displayValue: String

    var body: some View {
        HStack(spacing: 4) {
            RoweIconActionButton {
                guard value > range.lowerBound else { return }
                HapticsManager.shared.tap()
                value -= 1
            } label: { epoch in
                RoweKineticIcon("minus", size: 10.5, weight: .semibold, trigger: epoch, authoredOnly: true)
                    .foregroundStyle(value > range.lowerBound ? .primary : .tertiary)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .disabled(value <= range.lowerBound)
            .accessibilityLabel(Text("Decrease value"))
            .buttonStyle(RowePressScaleButtonStyle())

            Text(displayValue)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 44)

            RoweIconActionButton {
                guard value < range.upperBound else { return }
                HapticsManager.shared.tap()
                value += 1
            } label: { epoch in
                RoweKineticIcon("plus", size: 10.5, weight: .semibold, trigger: epoch, authoredOnly: true)
                    .foregroundStyle(value < range.upperBound ? .primary : .tertiary)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .disabled(value >= range.upperBound)
            .accessibilityLabel(Text("Increase value"))
            .buttonStyle(RowePressScaleButtonStyle())
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .roweGlassCapsule(interactive: true)
    }
}

/// Compact `#image N` Liquid Glass chip: click to open a steady, non-jumping image preview
/// popover with one-click Copy Image support.
struct TaskImageChip: View {
    let index: Int
    let base64: String
    var interactive: Bool = true
    var onRemove: (() -> Void)? = nil

    @State private var isPreviewOpen = false
    @State private var didCopy = false
    @State private var decodedCG: CGImage?

    private var cacheId: String {
        "task-chip-\(RoweImageDimensionProbe.fastBase64CacheId(base64))"
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                HapticsManager.shared.tap()
                isPreviewOpen.toggle()
            } label: {
                HStack(spacing: 4) {
                    RoweIcon("photo", size: 10, weight: .medium)
                        .foregroundStyle(.secondary)
                    Text("#image \(index)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onRemove {
                Button {
                    HapticsManager.shared.tap()
                    isPreviewOpen = false
                    onRemove()
                } label: {
                    RoweIcon("xmark", size: 8.5, weight: .bold)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text("Remove image \(index)"))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .roweGlassCapsule(interactive: interactive)
        .popover(isPresented: $isPreviewOpen, arrowEdge: .bottom) {
            let resolved = decodedCG ?? PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 640)
            Group {
                if let cg = resolved {
                    VStack(spacing: 8) {
                        Image(decorative: cg, scale: 1.0, orientation: .up)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 320, maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        HStack(spacing: 8) {
                            GlassPillButton(
                                didCopy ? "Copied" : "Copy Image",
                                systemImage: didCopy ? "checkmark" : "doc.on.doc",
                                tint: didCopy ? .green : nil
                            ) {
                                let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.writeObjects([img])
                                withAnimation(.easeInOut(duration: 0.16)) { didCopy = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
                            }

                            if let onRemove {
                                GlassPillButton("Remove", systemImage: "trash", tint: .red) {
                                    isPreviewOpen = false
                                    onRemove()
                                }
                            }

                            Spacer()

                            GlassPillButton("Close") {
                                isPreviewOpen = false
                            }
                        }
                    }
                } else {
                    ProgressView()
                        .frame(width: 140, height: 100)
                }
            }
            .padding(10)
            .background(RoweNativeGlassBackdrop(cornerRadius: 14))
            .presentationBackground(.clear)
            .task(id: cacheId) {
                if let cached = PinDecodedImageCache.shared.cachedCGImage(id: cacheId, maxPixel: 640) {
                    decodedCG = cached
                    return
                }
                decodedCG = await PinDecodedImageCache.shared.decodeIfNeeded(id: cacheId, base64: base64, maxPixel: 640)
            }
        }
    }
}

enum TaskImageEncoder {
    /// Compresses an NSImage (from pasteboard or file picker) to compact base64 JPEG (max 900px).
    static func encodeToBase64(_ image: NSImage, maxDimension: CGFloat = 900) -> String? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let target = NSSize(width: round(orig.width * scale), height: round(orig.height * scale))
        let resized = NSImage(size: target)
        resized.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1.0)
        resized.unlockFocus()
        guard let tiff = resized.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else {
            return nil
        }
        return jpeg.base64EncodedString()
    }
}

/// Unified root-view page header used across macOS sidebar destinations
/// (Calendar, All Docs, Tasks, Connections, Shared with Me).
/// Provides consistent typography, live-count subtitle slot, and traffic-light clearance.
struct RowePageHeader<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    let isSidebarVisible: Bool
    let reduceMotion: Bool
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        isSidebarVisible: Bool,
        reduceMotion: Bool = false,
        @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isSidebarVisible = isSidebarVisible
        self.reduceMotion = reduceMotion
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading()

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                trailing()
            }
        }
        .padding(.leading, isSidebarVisible ? 20 : 58)
        .padding(.trailing, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .animation(CraftTheme.craftSpring(reduceMotion: reduceMotion), value: isSidebarVisible)
    }
}
