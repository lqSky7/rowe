#if canImport(UIKit)
import Portal
import SwiftUI
import UIKit

/// Portal Lift toolbar date wheel: compact circular Liquid Glass weekday/day glyph at rest
/// that lifts out of the navigation bar into an interactive scrolling date strip on tap or swipe.
struct IOSLiftToolbarDatePicker: View {
    @Binding var selection: Date
    @Binding var isExpanded: Bool
    let vertical: Bool
    let accentColor: Color
    var backdropColor: UIColor = .systemBackground
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lift(isPresented: $isExpanded) {
            IOSDateWheel(
                selection: $selection,
                isExpanded: $isExpanded,
                vertical: vertical,
                accentColor: accentColor,
                backdropColor: backdropColor
            )
        }
        .liftDismissal(.outsideInteraction)
        .liftAvoidance(.automatic, .tabBar)
        .animation(
            reduceMotion
                ? nil
                : .interpolatingSpring(mass: 1, stiffness: 472.5, damping: isExpanded ? 34.5 : 44),
            value: isExpanded
        )
        .fixedSize()
    }
}

@available(iOS 27.1, *)
struct IOSDateToolbarAxisReader: UIViewRepresentable {
    @Binding var isVertical: Bool

    func makeUIView(context: Context) -> AxisView {
        AxisView(isVertical: $isVertical)
    }

    func updateUIView(_ view: AxisView, context: Context) {
        view.isVertical = $isVertical
        view.updateAxis()
    }

    @MainActor
    final class AxisView: UIView {
        var isVertical: Binding<Bool>
        private var updatePending = false

        init(isVertical: Binding<Bool>) {
            self.isVertical = isVertical
            super.init(frame: .zero)
            registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
                (view: AxisView, _) in view.updateAxis()
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateAxis()
        }

        func updateAxis() {
            guard window != nil, !updatePending else { return }
            updatePending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updatePending = false
                guard self.window != nil else { return }
                let vertical = self.traitCollection.verticalBarEdge != .unspecified
                if self.isVertical.wrappedValue != vertical {
                    self.isVertical.wrappedValue = vertical
                }
            }
        }
    }
}

// MARK: - Animatable Date Wheel

private struct IOSDateWheel: View, Animatable {
    @Binding var selection: Date
    @Binding var isExpanded: Bool
    let vertical: Bool
    let accentColor: Color
    let backdropColor: UIColor
    nonisolated var progress: CGFloat

    init(
        selection: Binding<Date>,
        isExpanded: Binding<Bool>,
        vertical: Bool,
        accentColor: Color,
        backdropColor: UIColor
    ) {
        _selection = selection
        _isExpanded = isExpanded
        self.vertical = vertical
        self.accentColor = accentColor
        self.backdropColor = backdropColor
        progress = isExpanded.wrappedValue ? 1 : 0
    }

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        IOSDateWheelRepresentable(
            selection: $selection,
            isExpanded: $isExpanded,
            vertical: vertical,
            accentColor: accentColor,
            backdropColor: backdropColor,
            progress: progress
        )
        .transaction {
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }
}

private struct IOSDateWheelRepresentable: UIViewRepresentable {
    @Binding var selection: Date
    @Binding var isExpanded: Bool
    let vertical: Bool
    let accentColor: Color
    let backdropColor: UIColor
    let progress: CGFloat
    @Environment(\.liftGeometry) private var liftGeometry

    func makeUIView(context: Context) -> IOSDateWheelView {
        IOSDateWheelView(selection: selection, vertical: vertical)
    }

    func updateUIView(_ view: IOSDateWheelView, context: Context) {
        view.onOpen = { isExpanded = true }
        view.onClose = { isExpanded = false }
        view.onChange = { selection = $0 }
        view.liftGeometry = liftGeometry
        view.tintColor = UIColor(accentColor)
        view.backdropColor = backdropColor
        UIView.performWithoutAnimation {
            view.configure(
                selection: selection,
                expanded: isExpanded,
                vertical: vertical,
                progress: progress
            )
        }
    }

    static func dismantleUIView(_ view: IOSDateWheelView, coordinator: ()) {
        view.tearDown()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: IOSDateWheelView, context: Context) -> CGSize? {
        IOSDateWheelGeometry.measuredSize(expanded: isExpanded, vertical: vertical)
    }
}

// MARK: - Geometry

private struct IOSDateWheelGeometry {
    let size: CGSize
    let scale: CGFloat
    let selectionCenter: CGPoint
    let selectionDiameter: CGFloat

    init(vertical: Bool, progress: CGFloat, selectionOffset: CGFloat = 0) {
        size = CGSize(
            width: 48 + (vertical ? 22 : 270) * progress,
            height: 48 + (vertical ? 270 : 22) * progress
        )
        scale = 1 + 0.05 * progress
        let length = vertical ? size.height : size.width
        let thickness = vertical ? size.width : size.height
        selectionDiameter = max(1, min(44, thickness - 8))
        let inset = min(length / 2, selectionDiameter / 2 + 4)
        let coordinate = length / 2 + selectionOffset * progress / scale
        let focus = min(max(coordinate, inset), max(inset, length - inset))
        selectionCenter = CGPoint(
            x: vertical ? size.width / 2 : focus,
            y: vertical ? focus : size.height / 2
        )
    }

    static func measuredSize(expanded: Bool, vertical: Bool) -> CGSize {
        let geometry = Self(vertical: vertical, progress: expanded ? 1 : 0)
        return CGSize(
            width: geometry.size.width * geometry.scale,
            height: geometry.size.height * geometry.scale
        )
    }
}

// MARK: - UIKit Wheel Surface

@MainActor
private final class IOSDateWheelView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var onChange: ((Date) -> Void)?
    var liftGeometry: LiftGeometry?
    var backdropColor: UIColor = .systemBackground

    private let calendar = Calendar.current
    private let scroll = IOSDateWheelScrollView()
    private let backdrop = IOSDateWheelBackdrop()
    private let material: UIVisualEffectView
    private let surface = UIView()
    private let ink = UIView()
    private let selectionSurface = UIView()
    private let fade = CAGradientLayer()
    private let glyphs = (0..<10).map { _ in IOSDateWheelGlyph() }
    private let feedback = UISelectionFeedbackGenerator()
    private let pitch: CGFloat = 48
    private let radius = 180
    private var baseDate: Date
    private var selectedIndex = 0
    private var expanded = false
    private var progress: CGFloat = 0
    private var expandedSelectionOffset: CGFloat = 0
    private var geometry = IOSDateWheelGeometry(vertical: false, progress: 0)
    private var configuring = false
    private var needsRecentering = true
    private var touchStart = CGPoint.zero
    private var beganExpanded = false
    private var vertical = false
    private var touching = false
    private var moved = false
    private var settling = false
    private var tappedIndex: Int?
    private var dismissal: Task<Void, Never>?
    private lazy var press = UILongPressGestureRecognizer(target: self, action: #selector(track(_:)))

    private var currentOffset: CGFloat { vertical ? scroll.contentOffset.y : scroll.contentOffset.x }
    private var direction: CGFloat {
        !vertical && effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
    }
    private var position: CGFloat { direction * (currentOffset / pitch - CGFloat(radius)) }
    private var length: CGFloat { vertical ? surface.bounds.height : surface.bounds.width }
    private var focus: CGFloat {
        vertical ? geometry.selectionCenter.y : geometry.selectionCenter.x
    }

    init(selection: Date, vertical: Bool = false) {
        baseDate = Calendar.current.startOfDay(for: selection)
        self.vertical = vertical
        self.geometry = IOSDateWheelGeometry(vertical: vertical, progress: 0)
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = true
            material = UIVisualEffectView(effect: effect)
        } else {
            material = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        }
        super.init(frame: .zero)
        addSubview(backdrop)
        addSubview(surface)
        surface.addSubview(material)
        material.clipsToBounds = true
        if #available(iOS 26.0, *) { material.cornerConfiguration = .capsule() }
        surface.addSubview(selectionSurface)
        surface.addSubview(ink)
        ink.isUserInteractionEnabled = false
        ink.clipsToBounds = true
        ink.accessibilityElementsHidden = true
        glyphs.forEach { ink.addSubview($0) }
        ink.layer.mask = fade
        fade.colors = [
            UIColor.clear.cgColor,
            UIColor.black.cgColor,
            UIColor.black.cgColor,
            UIColor.clear.cgColor
        ]
        fade.locations = [0, 0.06, 0.94, 1]
        fade.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        fade.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
        addSubview(scroll)
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.decelerationRate = .fast
        scroll.alwaysBounceHorizontal = !vertical
        scroll.alwaysBounceVertical = vertical
        scroll.accessibilityElementsHidden = true
        press.minimumPressDuration = 0
        press.cancelsTouchesInView = false
        press.delegate = self
        scroll.addGestureRecognizer(press)
        isAccessibilityElement = true
        accessibilityLabel = "Choose date"
        accessibilityTraits = [.button, .adjustable]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func configure(selection: Date, expanded: Bool, vertical: Bool, progress: CGFloat) {
        configuring = true
        defer { configuring = false }
        if !calendar.isDate(selection, inSameDayAs: date(at: selectedIndex)) {
            dismissal?.cancel()
            stopScrolling()
            baseDate = calendar.startOfDay(for: selection)
            selectedIndex = 0
            needsRecentering = true
        }
        if self.expanded && !expanded {
            dismissal?.cancel()
            settling = false
            stopScrolling()
            scroll.setContentOffset(offset(for: selectedIndex), animated: false)
        }
        if self.vertical != vertical {
            dismissal?.cancel()
            stopScrolling()
            rebase()
            self.vertical = vertical
            expandedSelectionOffset = 0
        }
        self.expanded = expanded
        self.progress = progress
        if !expanded, progress <= 0.001, selectedIndex != 0 { rebase() }
        accessibilityValue = selection.formatted(date: .complete, time: .omitted)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let wasConfiguring = configuring
        configuring = true
        if expanded, let source = liftGeometry?.sourceFrame(in: self) {
            expandedSelectionOffset = vertical ? source.midY - bounds.midY : source.midX - bounds.midX
        }
        geometry = IOSDateWheelGeometry(
            vertical: vertical,
            progress: progress,
            selectionOffset: expandedSelectionOffset
        )
        surface.bounds.size = geometry.size
        surface.center = CGPoint(x: bounds.midX, y: bounds.midY)
        surface.transform = CGAffineTransform(scaleX: geometry.scale, y: geometry.scale)
        backdrop.update(
            capsule: surface.frame,
            expandedCapsule: IOSDateWheelGeometry.measuredSize(expanded: true, vertical: vertical),
            progress: progress,
            color: backdropColor
        )
        material.frame = surface.bounds
        material.layer.cornerRadius = min(surface.bounds.width, surface.bounds.height) / 2
        ink.frame = surface.bounds
        ink.layer.cornerRadius = min(surface.bounds.width, surface.bounds.height) / 2
        fade.frame = ink.bounds
        fade.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
        fade.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
        // Keep the input viewport under the opening finger as the visible strip expands.
        scroll.frame = liftGeometry?.sourceFrame(in: self, presentation: true) ?? bounds
        scroll.alwaysBounceHorizontal = !vertical
        scroll.alwaysBounceVertical = vertical
        let extent = CGFloat(radius * 2) * pitch
        scroll.contentSize = CGSize(
            width: scroll.bounds.width + (vertical ? 0 : extent),
            height: scroll.bounds.height + (vertical ? extent : 0)
        )
        if needsRecentering {
            scroll.contentOffset = offset(for: 0)
            needsRecentering = false
        }
        configuring = wasConfiguring
        drawDates()
    }

    private func drawDates() {
        let bounds = surface.bounds
        guard !bounds.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let amount = min(1, max(0, progress))
        let center = geometry.selectionCenter
        let diameter = geometry.selectionDiameter
        selectionSurface.frame = CGRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter
        )
        selectionSurface.layer.cornerRadius = diameter / 2
        selectionSurface.backgroundColor = tintColor.withAlphaComponent(0.14 * amount)
        let start = position - direction * focus / pitch
        let end = position + direction * (length - focus) / pitch
        let first = Int(floor(min(start, end))) - 1
        for (slot, glyph) in glyphs.enumerated() {
            let index = first + slot
            glyph.configure(
                date: date(at: index),
                selected: index == selectedIndex && expanded,
                tint: tintColor,
                progress: amount
            )
            let distance = direction * (CGFloat(index) - position) * pitch
            glyph.frame = vertical
                ? CGRect(x: 0, y: focus + distance - pitch / 2, width: bounds.width, height: pitch)
                : CGRect(x: focus + distance - pitch / 2, y: 0, width: pitch, height: bounds.height)
            glyph.alpha = index == selectedIndex ? 1 : amount
        }
    }

    private func date(at index: Int) -> Date {
        calendar.date(byAdding: .day, value: index, to: baseDate) ?? baseDate
    }

    private func offset(for index: Int) -> CGPoint {
        let offset = (CGFloat(radius) + direction * CGFloat(min(radius, max(-radius, index)))) * pitch
        return vertical ? CGPoint(x: 0, y: offset) : CGPoint(x: offset, y: 0)
    }

    private func selectNearest() {
        let index = min(radius, max(-radius, Int(position.rounded())))
        guard index != selectedIndex else { return }
        selectedIndex = index
        let day = date(at: index)
        accessibilityValue = day.formatted(date: .complete, time: .omitted)
        onChange?(day)
        feedback.selectionChanged()
    }

    private func rebase() {
        baseDate = date(at: selectedIndex)
        selectedIndex = 0
        needsRecentering = true
        setNeedsLayout()
    }

    func stopScrolling() {
        scroll.setContentOffset(scroll.contentOffset, animated: false)
    }

    func tearDown() {
        dismissal?.cancel()
        expanded = false
        touching = false
        settling = false
        stopScrolling()
    }

    @objc private func track(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: window)
        switch gesture.state {
        case .began:
            dismissal?.cancel()
            touching = true
            beganExpanded = expanded
            moved = scroll.isDragging || scroll.isDecelerating
            touchStart = point
            tappedIndex = nil
            if expanded {
                let local = gesture.location(in: surface)
                let along = vertical ? local.y : local.x
                tappedIndex = Int((position + direction * (along - focus) / pitch).rounded())
            }
            feedback.prepare()
            if !expanded { onOpen?() }
        case .changed:
            if hypot(point.x - touchStart.x, point.y - touchStart.y) > 6 { moved = true }
        case .ended:
            touching = false
            if beganExpanded && !moved && !scroll.isDragging {
                if let index = tappedIndex, index != selectedIndex { choose(index) }
                else { onClose?() }
            } else if moved && !scroll.isDragging && !scroll.isDecelerating && !settling {
                settle()
            }
        case .cancelled, .failed:
            touching = false
        default:
            break
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer === scroll.panGestureRecognizer
            || gestureRecognizer === scroll.panGestureRecognizer
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, surface.frame.contains(point) else { return nil }
        return scroll.hitTest(convert(point, to: scroll), with: event)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dismissal?.cancel()
        moved = true
        settling = false
        if !expanded { onOpen?() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard expanded, !configuring, !needsRecentering else { return }
        selectNearest()
        drawDates()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let along = vertical ? targetContentOffset.pointee.y : targetContentOffset.pointee.x
        let target = Int((direction * (along / pitch - CGFloat(radius))).rounded())
        targetContentOffset.pointee = offset(for: target)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    private func choose(_ index: Int) {
        dismissal?.cancel()
        let target = offset(for: index)
        if UIAccessibility.isReduceMotionEnabled || target == scroll.contentOffset {
            scroll.setContentOffset(target, animated: false)
            settle()
        } else {
            settling = true
            scroll.setContentOffset(target, animated: true)
        }
    }

    private func settle() {
        guard expanded, !configuring, !needsRecentering else { return }
        selectNearest()
        let target = offset(for: selectedIndex)
        let along = vertical ? target.y : target.x
        if abs(currentOffset - along) > 0.5 {
            choose(selectedIndex)
            return
        }
        if scroll.contentOffset != target { scroll.setContentOffset(target, animated: false) }
        settling = false
        if abs(selectedIndex) >= radius - 60 { rebase() }
        guard !touching, !UIAccessibility.isVoiceOverRunning else { return }
        dismissal?.cancel()
        dismissal = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return }
            guard let self, expanded, !touching, !scroll.isDragging,
                  !scroll.isDecelerating, !settling else { return }
            onClose?()
        }
    }

    override func accessibilityActivate() -> Bool {
        if expanded { onClose?() } else { onOpen?() }
        return true
    }

    override func accessibilityIncrement() { adjust(by: 1) }
    override func accessibilityDecrement() { adjust(by: -1) }
    override func accessibilityPerformEscape() -> Bool { onClose?(); return true }

    private func adjust(by amount: Int) {
        dismissal?.cancel()
        stopScrolling()
        baseDate = date(at: selectedIndex + amount)
        selectedIndex = 0
        onChange?(baseDate)
        accessibilityValue = baseDate.formatted(date: .complete, time: .omitted)
        needsRecentering = true
        setNeedsLayout()
    }
}

@MainActor
private final class IOSDateWheelScrollView: UIScrollView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { true }
}

@MainActor
private final class IOSDateWheelGlyph: UIView {
    private let weekday = UILabel()
    private let number = UILabel()
    private var date: Date?
    private var progress: CGFloat = 0

    init() {
        super.init(frame: .zero)
        weekday.font = .preferredFont(forTextStyle: .subheadline)
        number.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 17, weight: .regular)
        )
        for label in [weekday, number] {
            label.textAlignment = .center
            addSubview(label)
        }
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func configure(date: Date, selected: Bool, tint: UIColor, progress: CGFloat) {
        if self.date != date {
            self.date = date
            weekday.text = date.formatted(.dateTime.weekday(.narrow))
            number.text = date.formatted(.dateTime.day())
        }
        self.progress = progress
        weekday.textColor = selected ? tint : .label
        number.textColor = selected ? tint : .label
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = 1 - (1 - progress) / 17
        let overlap = number.font.pointSize * (2 / 17) * (1 - progress)
        let weekdayHeight = ceil(weekday.font.lineHeight)
        let numberHeight = ceil(number.font.lineHeight)
        weekday.bounds.size = CGSize(width: bounds.width, height: weekdayHeight)
        number.bounds.size = CGSize(width: bounds.width, height: numberHeight)
        weekday.center = CGPoint(x: bounds.midX, y: bounds.midY - (numberHeight * scale - overlap) / 2)
        number.center = CGPoint(x: bounds.midX, y: bounds.midY + (weekdayHeight * scale - overlap) / 2)
        weekday.transform = CGAffineTransform(scaleX: scale, y: scale)
        number.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}

// MARK: - Feathered Backdrop

@MainActor
private final class IOSDateWheelBackdrop: UIView {
    private let feather = CALayer()
    private var cachedCapsule = CGSize.zero
    private let reach: CGFloat = 90
    private var maskTask: Task<Void, Never>?
    private var maskGeneration = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        feather.magnificationFilter = .linear
        layer.mask = feather
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func update(
        capsule: CGRect,
        expandedCapsule: CGSize,
        progress: CGFloat,
        color: UIColor = .systemBackground
    ) {
        let scale: CGFloat = 1
        if expandedCapsule != cachedCapsule {
            cachedCapsule = expandedCapsule
            maskGeneration += 1
            let generation = maskGeneration
            let drawing = maskDrawing(capsule: expandedCapsule, scale: scale)
            maskTask?.cancel()
            maskTask = Task { @MainActor [weak self] in
                let image = await Task.detached(priority: .userInitiated) {
                    drawing.render()
                }.value
                guard !Task.isCancelled, let self, self.maskGeneration == generation else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.feather.contents = image
                self.feather.contentsScale = scale
                CATransaction.commit()
                self.maskTask = nil
            }
        }
        let amount = min(1, max(0, progress))
        isHidden = amount <= 0
        guard amount > 0 else { return }
        frame = capsule.insetBy(dx: -reach, dy: -reach)
        feather.frame = bounds
        backgroundColor = color.resolvedColor(with: traitCollection)
            .withAlphaComponent(0.95 * amount)
    }

    private func maskDrawing(capsule: CGSize, scale: CGFloat) -> MaskDrawing {
        let pill = CGRect(x: reach, y: reach, width: capsule.width, height: capsule.height)
        let size = CGSize(width: pill.width + 2 * reach, height: pill.height + 2 * reach)
        let radius = min(pill.width, pill.height) / 2
        let outline = UIBezierPath(roundedRect: pill, cornerRadius: radius)
        return MaskDrawing(path: outline.cgPath.copy()!, size: size, scale: scale, reach: reach)
    }

    private struct MaskDrawing: @unchecked Sendable {
        let path: CGPath
        let size: CGSize
        let scale: CGFloat
        let reach: CGFloat

        nonisolated func render() -> CGImage? {
            let width = Int(ceil(size.width * scale))
            let height = Int(ceil(size.height * scale))
            guard width > 0, height > 0 else { return nil }
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(path)
            context.fillPath()
            guard let data = context.data else { return nil }
            let pixels = data.assumingMemoryBound(to: UInt8.self)
            let rowBytes = context.bytesPerRow
            let limit = width + height
            let distances = UnsafeMutablePointer<Int>.allocate(capacity: width * height)
            defer { distances.deallocate() }

            var column = 0
            while column < width {
                let x = column
                column += 1
                var distance = limit
                var y = 0
                while y < height {
                    if pixels[y * rowBytes + x * 4 + 3] >= 128 { distance = 0 }
                    else { distance += 1 }
                    distances[y * width + x] = distance * distance
                    y += 1
                }
                distance = limit
                y = height - 1
                while y >= 0 {
                    if pixels[y * rowBytes + x * 4 + 3] >= 128 { distance = 0 }
                    else { distance += 1 }
                    let index = y * width + x
                    distances[index] = min(distances[index], distance * distance)
                    y -= 1
                }
            }
            let radius = reach * scale
            let radiusSquared = Int(ceil(radius * radius))
            let opacity = UnsafeMutablePointer<UInt8>.allocate(capacity: radiusSquared + 1)
            let sites = UnsafeMutablePointer<Int>.allocate(capacity: width)
            let boundaries = UnsafeMutablePointer<Double>.allocate(capacity: width + 1)
            defer {
                opacity.deallocate()
                sites.deallocate()
                boundaries.deallocate()
            }
            var squared = 0
            while squared <= radiusSquared {
                let t = max(0, 1 - sqrt(Double(squared)) / Double(radius))
                opacity[squared] = UInt8((255 * pow(t * t * (3 - 2 * t), 1.2)).rounded())
                squared += 1
            }
            var y = 0
            while y < height {
                let row = y * width
                var last = 0
                sites[0] = 0
                boundaries[0] = -.infinity
                boundaries[1] = .infinity
                var x = 1
                while x < width {
                    var intersection: Double
                    repeat {
                        let previous = sites[last]
                        intersection = Double(
                            distances[row + x] + x * x
                                - distances[row + previous] - previous * previous
                        ) / Double(2 * (x - previous))
                        if intersection > boundaries[last] { break }
                        last -= 1
                    } while last >= 0
                    last += 1
                    sites[last] = x
                    boundaries[last] = intersection
                    boundaries[last + 1] = .infinity
                    x += 1
                }
                var nearest = 0
                x = 0
                while x < width {
                    while boundaries[nearest + 1] < Double(x) { nearest += 1 }
                    let dx = x - sites[nearest]
                    let sq = dx * dx + distances[row + sites[nearest]]
                    let alpha = opacity[min(sq, radiusSquared)]
                    let pixel = y * rowBytes + x * 4
                    pixels[pixel] = alpha
                    pixels[pixel + 1] = alpha
                    pixels[pixel + 2] = alpha
                    pixels[pixel + 3] = alpha
                    x += 1
                }
                y += 1
            }
            return context.makeImage()
        }
    }
}
#endif
