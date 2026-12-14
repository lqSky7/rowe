import Photos
import PhotosUI
import SwiftUI
import UIKit
import RoweCore

// MARK: - Crazy Calendar Task Bubble State & Coordinator

enum IOSCalendarTaskBubbleMode: Equatable {
    case resting
    case draggingUp
    case composing
    case pickingPhoto
    case deleteConfirm
    case draggingToLaunch
}

@MainActor
@Observable
final class IOSCalendarTaskBubbleCoordinator {
    var mode: IOSCalendarTaskBubbleMode = .resting
    var editingItem: ResolvedTaskItem? = nil
    var draftText: String = ""
    var scheduleDate: Date = Calendar.current.startOfDay(for: Date())
    var repeatRule: RepeatRule? = nil
    var attachedImagesBase64: [String] = []
    var showCalendarPicker: Bool = false
    var undoStack: [String] = []
    var redoStack: [String] = []

    var animatedMetrics: PinBubbleLensMetrics = PinBubbleLensMetrics()
    var sloshVelocity: Double = 0
    var smoothedFingerVelocity: CGSize = .zero
    var restingOrbCenter: CGPoint = .zero
    var settledBlurProgress: Double = 0
    var overlayOpacity: Double = 1
    var didCrossStretchThreshold: Bool = false
    var isTouchingRestingOrb: Bool = false
    var causticProgress: Double = 0
    var pullDragProgress: Double = 0
    var glyphParallaxOffset: CGSize = .zero
    @ObservationIgnored var lastPullLocation: CGPoint = .zero
    @ObservationIgnored var lastPullTranslation: CGSize = .zero
    @ObservationIgnored var lastLaunchTranslation: CGSize = .zero

    static let idleBlurFloor: Double = 0.08
    @ObservationIgnored private(set) var isTypingIntent: Bool = false
    @ObservationIgnored var dragBlurCap: Double = 0
    @ObservationIgnored private var settleBlurTask: Task<Void, Never>?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    @ObservationIgnored private var causticFadeTask: Task<Void, Never>?

    var settleBlurTarget: Double {
        (isTypingIntent || showCalendarPicker || mode == .pickingPhoto || mode == .deleteConfirm) ? 1.0 : Self.idleBlurFloor
    }

    var isOverlayActive: Bool {
        mode != .resting
    }

    var isEditing: Bool {
        editingItem != nil
    }

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachedImagesBase64.isEmpty || isEditing
    }

    func cancelTasks() {
        settleBlurTask?.cancel()
        settleBlurTask = nil
        resetTask?.cancel()
        resetTask = nil
        causticFadeTask?.cancel()
        causticFadeTask = nil
    }

    func cancelCausticFade() {
        causticFadeTask?.cancel()
        causticFadeTask = nil
    }

    func pulseDockCaustic(reduceMotion: Bool) {
        causticFadeTask?.cancel()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.82)) {
            causticProgress = reduceMotion ? 0.45 : 0.88
        }
        causticFadeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((reduceMotion ? 0.14 : 0.22) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .easeOut(duration: 0.34)) {
                self.causticProgress = 0
            }
        }
    }

    func cancelSettleBlur() {
        settleBlurTask?.cancel()
        settleBlurTask = nil
    }

    func scheduleSettleBlur(after delay: TimeInterval, reduceMotion: Bool) {
        settleBlurTask?.cancel()
        settleBlurTask = Task { @MainActor in
            if delay > 0.005 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            guard self.mode == .composing || self.mode == .pickingPhoto || self.mode == .deleteConfirm else { return }
            let bloom: Animation = reduceMotion
                ? .easeInOut(duration: 0.22)
                : .spring(response: 0.56, dampingFraction: 1.0)
            withAnimation(bloom) {
                self.settledBlurProgress = self.settleBlurTarget
            }
        }
    }

    func setTypingIntent(_ typing: Bool, reduceMotion: Bool) {
        guard isTypingIntent != typing else { return }
        isTypingIntent = typing
        guard mode == .composing || mode == .pickingPhoto || mode == .deleteConfirm else { return }
        scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
    }

    func scheduleReset(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) {
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.08, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    func configureForNewTask(date: Date?) {
        editingItem = nil
        draftText = ""
        scheduleDate = Calendar.current.startOfDay(for: date ?? Date())
        repeatRule = nil
        attachedImagesBase64 = []
        showCalendarPicker = false
        undoStack = []
        redoStack = []
    }

    func configureForEditing(_ item: ResolvedTaskItem) {
        editingItem = item
        draftText = item.block.content
        scheduleDate = Calendar.current.startOfDay(for: item.block.task?.scheduleDate ?? Date())
        repeatRule = item.block.task?.repeatRule
        attachedImagesBase64 = item.block.task?.attachedImagesBase64 ?? []
        showCalendarPicker = false
        undoStack = []
        redoStack = []
    }

    func resetDraft() {
        cancelSettleBlur()
        editingItem = nil
        draftText = ""
        scheduleDate = Calendar.current.startOfDay(for: Date())
        repeatRule = nil
        attachedImagesBase64 = []
        showCalendarPicker = false
        undoStack = []
        redoStack = []
        settledBlurProgress = 0
        overlayOpacity = 1
        sloshVelocity = 0
        smoothedFingerVelocity = .zero
        didCrossStretchThreshold = false
        isTouchingRestingOrb = false
        pullDragProgress = 0
        glyphParallaxOffset = .zero
        isTypingIntent = false
        dragBlurCap = 0
    }

    func openFromExternal(
        date: Date?,
        editing: ResolvedTaskItem?,
        screenSize: CGSize,
        reduceMotion: Bool
    ) {
        cancelTasks()
        if let editing {
            configureForEditing(editing)
        } else {
            configureForNewTask(date: date)
        }
        let cornerCenter = CGPoint(x: screenSize.width, y: screenSize.height)
        let orbRadius = Double(min(102, max(88, screenSize.width * 0.25)))
        restingOrbCenter = cornerCenter

        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            settledBlurProgress = 0
            overlayOpacity = 1
            animatedMetrics = PinBubbleLensMetrics(
                x: Double(cornerCenter.x),
                y: Double(cornerCenter.y),
                halfW: orbRadius,
                halfH: orbRadius,
                cornerRadius: orbRadius,
                power: 0.72,
                dispersion: 0.48,
                backdropBlur: 0
            )
            mode = .draggingUp
        }

        let targetW = min(366, max(288, screenSize.width - 28))
        let textW = max(180, targetW - 36)
        let estTextH: CGFloat = {
            guard !draftText.isEmpty else { return 34 }
            let rect = (draftText as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: 17, weight: .medium)],
                context: nil
            )
            return min(max(34, ceil(rect.height) + 10), 112)
        }()
        let mediaH: CGFloat = attachedImagesBase64.isEmpty ? 0 : 51
        let targetH: CGFloat = min(min(560, screenSize.height - 150), max(164, estTextH + mediaH + 140))
        let targetCenter = CGPoint(x: screenSize.width * 0.5, y: screenSize.height * 0.40)
        let targetMetrics = PinBubbleLensMetrics(
            x: Double(targetCenter.x),
            y: Double(targetCenter.y),
            halfW: Double(targetW * 0.5),
            halfH: Double(targetH * 0.5),
            cornerRadius: 30,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 0
        )
        let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: cornerCenter,
            to: targetCenter,
            velocity: CGSize(width: -260, height: -860),
            reduceMotion: reduceMotion
        )
        IOSHaptics.shared.playPinComposerPop(speedNorm: speedNorm)
        withAnimation(spring) {
            mode = .composing
            animatedMetrics = targetMetrics
        }
    }
}

// MARK: - Animatable Optical Liquid Glass Backdrop for Calendar Task Bubble

private struct TaskBubbleBackdropCanvas: View, Animatable {
    var metrics: PinBubbleLensMetrics
    var settledBlur: Double
    var causticProgress: Double
    let screenSize: CGSize
    let restCenter: CGPoint
    let focusCenter: CGPoint
    let accentColor: Color
    let isDark: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool

    nonisolated var animatableData: AnimatablePair<PinBubbleLensMetrics, AnimatablePair<Double, Double>> {
        get { AnimatablePair(metrics, AnimatablePair(settledBlur, causticProgress)) }
        set {
            metrics = newValue.first
            settledBlur = newValue.second.first
            causticProgress = newValue.second.second
        }
    }

    private var focusProximity: Double {
        let span = max(1.0, hypot(Double(focusCenter.x - restCenter.x), Double(focusCenter.y - restCenter.y)))
        let dist = hypot(metrics.x - Double(focusCenter.x), metrics.y - Double(focusCenter.y))
        let t = min(1.0, max(0.0, 1.0 - dist / span))
        return t * t * (3.0 - 2.0 * t)
    }

    var body: some View {
        let w = max(16, metrics.width)
        let h = max(16, metrics.height)
        let r = metrics.cornerRadius
        let lensActive = min(1.0, max(0.0, metrics.power / 0.35))
        let blurProgress = min(1.0, max(0.0, settledBlur)) * focusProximity
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        let shellOptical = max(metrics.power, max(0.36, causticProgress * 0.78))
        let causticDir = CGPoint(
            x: -0.707 * (1.0 - focusProximity),
            y: -0.707 * (1.0 - focusProximity) + 1.0 * focusProximity
        )

        ZStack {
            if lensActive > 0.01 {
                shape
                    .fill(Color.black.opacity((isDark ? 0.28 : 0.13) * lensActive))
                    .frame(width: w * 0.94, height: h * 0.94)
                    .blur(radius: 18)
                    .position(x: metrics.x, y: metrics.y + 10)
            }

            ZStack {
                if #available(iOS 26.0, *), !reduceTransparency {
                    Color.clear
                        .frame(width: w, height: h)
                        .glassEffect(.clear, in: shape)
                } else {
                    CrazyBubbleSettledMaterialFill(
                        cornerRadius: r,
                        opacity: reduceTransparency ? 0.96 : max(0.22, blurProgress),
                        isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    .frame(width: w, height: h)
                }

                CrazyBubbleSettledMaterialFill(
                    cornerRadius: r,
                    opacity: blurProgress,
                    isDark: isDark,
                    reduceTransparency: reduceTransparency
                )
                .frame(width: w, height: h)

                CrazyBubbleGlassShellOverlay(
                    width: w,
                    height: h,
                    cornerRadius: r,
                    opticalPower: shellOptical,
                    frostProgress: blurProgress,
                    causticProgress: causticProgress,
                    causticDirection: causticDir,
                    accentColor: accentColor,
                    isDark: isDark,
                    reduceTransparency: reduceTransparency,
                    reduceMotion: reduceMotion
                )
            }
            .position(x: metrics.x, y: metrics.y)
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .allowsHitTesting(false)
    }
}

private struct TaskAnimatableBubbleFrame<Content: View>: View, Animatable {
    var metrics: PinBubbleLensMetrics
    let content: (CGSize, CGFloat) -> Content

    nonisolated var animatableData: PinBubbleLensMetrics {
        get { metrics }
        set { metrics = newValue }
    }

    var body: some View {
        let w = max(24, metrics.width)
        let h = max(24, metrics.height)
        let r = metrics.cornerRadius
        content(CGSize(width: w, height: h), r)
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .position(x: metrics.x, y: metrics.y)
    }
}

// MARK: - Smart Pasteable UITextView for Crazy Calendar Task Composer

private struct CrazyTaskTextInputView: UIViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let availableWidth: CGFloat
    let placeholder: String
    var isFocused: Bool
    var tintColor: UIColor
    var onSubmit: () -> Void
    var onPasteImage: (UIImage) -> Void
    var onFocusChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> CrazyTaskUITextView {
        let tv = CrazyTaskUITextView()
        tv.delegate = context.coordinator
        tv.onPasteImage = onPasteImage
        tv.onLayoutWidthChanged = { [weak coordinator = context.coordinator] view in
            coordinator?.parent.recalcHeight(view)
        }
        tv.backgroundColor = .clear
        tv.isOpaque = false
        tv.clipsToBounds = true
        tv.font = UIFont.systemFont(ofSize: 17, weight: .medium)
        tv.textColor = .label
        tv.tintColor = tintColor
        tv.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.widthTracksTextView = true
        tv.textContainer.lineBreakMode = .byWordWrapping
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.isScrollEnabled = false
        tv.returnKeyType = .done
        tv.placeholderLabel.text = placeholder
        return tv
    }

    func updateUIView(_ uiView: CrazyTaskUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.onPasteImage = onPasteImage
        uiView.onLayoutWidthChanged = { [weak coordinator = context.coordinator] view in
            coordinator?.parent.recalcHeight(view)
        }
        uiView.tintColor = tintColor
        uiView.placeholderLabel.text = placeholder
        if uiView.text != text {
            uiView.text = text
        }
        uiView.placeholderLabel.isHidden = !text.isEmpty
        if isFocused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                if !uiView.isFirstResponder {
                    uiView.becomeFirstResponder()
                }
            }
        } else if !isFocused && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
        recalcHeight(uiView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CrazyTaskUITextView, context: Context) -> CGSize? {
        let width = max(180, proposal.width ?? (uiView.bounds.width > 40 ? uiView.bounds.width : availableWidth))
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let clamped = min(max(32, ceil(fit.height)), 112)
        return CGSize(width: width, height: clamped)
    }

    fileprivate func recalcHeight(_ tv: UITextView) {
        let width = tv.bounds.width > 40 ? tv.bounds.width : max(180, availableWidth)
        let fit = tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let clamped = min(max(32, ceil(fit.height)), 112)
        let shouldScroll = fit.height > 112
        if tv.isScrollEnabled != shouldScroll {
            tv.isScrollEnabled = shouldScroll
        }
        if abs(clamped - measuredHeight) > 0.5 {
            DispatchQueue.main.async {
                measuredHeight = clamped
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CrazyTaskTextInputView
        init(parent: CrazyTaskTextInputView) { self.parent = parent }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onFocusChanged(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onFocusChanged(false)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == ">" && range.length == 0 && range.location >= 1 {
                let ns = (textView.text ?? "") as NSString
                if range.location <= ns.length && ns.character(at: range.location - 1) == 45 {
                    let replaceRange = NSRange(location: range.location - 1, length: 1)
                    let updated = ns.replacingCharacters(in: replaceRange, with: "→")
                    textView.text = updated
                    textView.selectedRange = NSRange(location: range.location, length: 0)
                    parent.text = updated
                    if let pv = textView as? CrazyTaskUITextView {
                        pv.placeholderLabel.isHidden = updated.isEmpty
                    }
                    parent.recalcHeight(textView)
                    return false
                }
            }
            if text == "\n" {
                parent.onSubmit()
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text ?? ""
            if let pv = textView as? CrazyTaskUITextView {
                pv.placeholderLabel.isHidden = !(textView.text ?? "").isEmpty
            }
            parent.recalcHeight(textView)
        }
    }

    final class CrazyTaskUITextView: UITextView {
        var onPasteImage: ((UIImage) -> Void)?
        var onLayoutWidthChanged: ((UITextView) -> Void)?
        private var lastMeasuredWidth: CGFloat = 0
        let placeholderLabel: UILabel = {
            let l = UILabel()
            l.font = UIFont.systemFont(ofSize: 17, weight: .medium)
            l.textColor = .placeholderText
            l.numberOfLines = 1
            return l
        }()

        override init(frame: CGRect, textContainer: NSTextContainer?) {
            super.init(frame: frame, textContainer: textContainer)
            addSubview(placeholderLabel)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            placeholderLabel.frame = CGRect(x: 0, y: 4, width: bounds.width, height: 22)
            if bounds.width > 40 && abs(bounds.width - lastMeasuredWidth) > 1.0 {
                lastMeasuredWidth = bounds.width
                onLayoutWidthChanged?(self)
            }
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), UIPasteboard.general.hasImages {
                return true
            }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            if let img = UIPasteboard.general.image {
                onPasteImage?(img)
                return
            }
            super.paste(sender)
        }
    }
}

// MARK: - Morphing Liquid Glass Crazy Calendar Task Composer Overlay

struct IOSCalendarTaskComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSCalendarTaskBubbleCoordinator
    let keyboardHeight: CGFloat
    let resolvedAccent: Color
    var onCreatedTaskForFlight: ((ResolvedTaskItem, CGRect, CGRect) -> Void)? = nil
    var onOpenDayDocument: ((String) -> Void)? = nil

    private static let prompts: [String] = [
        "What dya wanna do today?",
        "What's next on your mind?",
        "Something quick to knock out?",
        "What are we getting done?",
        "Capture it before it slips…"
    ]
    @MainActor private static var promptCursor: Int = 0

    @State private var measuredTextHeight: CGFloat = 34
    @State private var isTextFocused: Bool = false
    @State private var pendingFocusTask: Task<Void, Never>?
    @State private var isApplyingHistory: Bool = false
    @State private var promptPlaceholder: String = "What dya wanna do today?"
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var expandPhotoPicker: Bool = false
    @State private var showInlineCamera: Bool = false
    @State private var previewImageIndex: Int? = nil
    @State private var didCopyPreviewImage: Bool = false
    @State private var cardFrame: CGRect = .zero
    @State private var textFieldFrame: CGRect = .zero
    @GestureState private var isPullUpGestureActive: Bool = false
    @GestureState private var isComposerDragGestureActive: Bool = false
    @Namespace private var photoExpandNS

    private let allowedRepeats: [RepeatFrequency] = [.daily, .weekly, .monthly]

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: isDark) ? Color.black : .white
    }

    private var dateLabel: String {
        if Calendar.current.isDateInToday(coordinator.scheduleDate) { return "Today" }
        if Calendar.current.isDateInTomorrow(coordinator.scheduleDate) { return "Tomorrow" }
        return coordinator.scheduleDate.formatted(.dateTime.month(.abbreviated).day())
    }

    private var flightSettleDelay: TimeInterval { reduceMotion ? 0.18 : 0.40 }

    var body: some View {
        GeometryReader { geo in
            let effectiveMetrics = (coordinator.mode == .resting && coordinator.animatedMetrics.width <= 60)
                ? restingMetrics(for: geo.size)
                : coordinator.animatedMetrics

            ZStack {
                Color.black.opacity(coordinator.isOverlayActive ? 0.18 * coordinator.settledBlurProgress : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .allowsHitTesting(coordinator.mode != .resting && coordinator.mode != .draggingUp)
                    .onTapGesture {
                        handleBackdropTap(in: geo.size)
                    }

                TaskBubbleBackdropCanvas(
                    metrics: effectiveMetrics,
                    settledBlur: coordinator.settledBlurProgress,
                    causticProgress: coordinator.causticProgress,
                    screenSize: geo.size,
                    restCenter: coordinator.restingOrbCenter == .zero
                        ? CGPoint(x: geo.size.width, y: geo.size.height)
                        : coordinator.restingOrbCenter,
                    focusCenter: currentFocusMetrics(for: geo.size).center,
                    accentColor: resolvedAccent,
                    isDark: isDark,
                    reduceTransparency: reduceTransparency,
                    reduceMotion: reduceMotion
                )
                .opacity(coordinator.overlayOpacity)

                TaskAnimatableBubbleFrame(metrics: effectiveMetrics) { bubbleSize, radius in
                    bubbleInterior(bubbleSize: bubbleSize, cornerRadius: radius, screenSize: geo.size)
                }
                .opacity(coordinator.overlayOpacity)

                // Stationary corner hitbox outside the Animatable frame so DragGesture(minimumDistance: 0)
                // never cancels or loses touch when the bubble shrinks/moves or the user slows/stops mid-drag.
                if coordinator.mode == .resting || coordinator.mode == .draggingUp {
                    let restR = restingOrbRadius(for: geo.size)
                    Circle()
                        .fill(Color.clear)
                        .frame(width: restR * 2, height: restR * 2)
                        .contentShape(Circle())
                        .position(
                            x: coordinator.restingOrbCenter == .zero ? geo.size.width : coordinator.restingOrbCenter.x,
                            y: coordinator.restingOrbCenter == .zero ? geo.size.height : coordinator.restingOrbCenter.y
                        )
                        .gesture(restingPullUpGesture(screenSize: geo.size))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("New Task")
                        .accessibilityHint("Tap or pull up to add a task")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction {
                            guard coordinator.mode == .resting else { return }
                            openComposerFromRestingTap(screenSize: geo.size)
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: isPullUpGestureActive) { wasActive, nowActive in
                guard wasActive && !nowActive else { return }
                let size = geo.size
                DispatchQueue.main.async {
                    if coordinator.mode == .draggingUp {
                        finalizePullUpGesture(
                            location: coordinator.lastPullLocation,
                            translation: coordinator.lastPullTranslation,
                            velocity: coordinator.smoothedFingerVelocity,
                            screenSize: size
                        )
                    } else if coordinator.mode == .resting && coordinator.isTouchingRestingOrb {
                        coordinator.isTouchingRestingOrb = false
                        withAnimation(.easeOut(duration: 0.22)) {
                            coordinator.causticProgress = 0
                        }
                    }
                }
            }
            .onChange(of: isComposerDragGestureActive) { wasActive, nowActive in
                guard wasActive && !nowActive else { return }
                let size = geo.size
                DispatchQueue.main.async {
                    if coordinator.mode == .draggingToLaunch {
                        finalizeComposerDrag(
                            translation: coordinator.lastLaunchTranslation,
                            velocity: coordinator.smoothedFingerVelocity,
                            screenSize: size
                        )
                    }
                }
            }
            .onAppear {
                let rest = restingMetrics(for: geo.size)
                coordinator.restingOrbCenter = CGPoint(x: geo.size.width, y: geo.size.height)
                if coordinator.mode == .resting {
                    var noAnim = Transaction()
                    noAnim.disablesAnimations = true
                    withTransaction(noAnim) {
                        coordinator.animatedMetrics = rest
                    }
                }
            }
            .onChange(of: geo.size) { _, newSize in
                coordinator.restingOrbCenter = CGPoint(x: newSize.width, y: newSize.height)
                if coordinator.mode == .resting {
                    coordinator.animatedMetrics = restingMetrics(for: newSize)
                }
            }
            .onChange(of: coordinator.mode) { oldMode, newMode in
                handleModeTransition(from: oldMode, to: newMode, screenSize: geo.size)
            }
            .onChange(of: measuredTextHeight) { _, _ in
                if coordinator.mode == .composing {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        coordinator.animatedMetrics = composerMetrics(for: geo.size)
                    }
                }
            }
            .onChange(of: coordinator.showCalendarPicker) { _, _ in
                if coordinator.mode == .composing {
                    coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        coordinator.animatedMetrics = composerMetrics(for: geo.size)
                    }
                }
            }
            .onChange(of: coordinator.attachedImagesBase64.count) { _, _ in
                if coordinator.mode == .composing {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        coordinator.animatedMetrics = composerMetrics(for: geo.size)
                    }
                }
            }
            .onChange(of: coordinator.draftText) { oldValue, newValue in
                guard !isApplyingHistory, oldValue != newValue, coordinator.mode == .composing else { return }
                coordinator.undoStack.append(oldValue)
                if coordinator.undoStack.count > 40 { coordinator.undoStack.removeFirst() }
                coordinator.redoStack.removeAll()
            }
        }
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard, edges: .all)
        .fullScreenCover(isPresented: $expandPhotoPicker) {
            NavigationStack {
                PhotosPicker("", selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .navigationTitle("Photos")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { expandPhotoPicker = false }
                        }
                    }
            }
            .navigationTransition(.zoom(sourceID: "crazy-task-photo-expand", in: photoExpandNS))
        }
        .sheet(isPresented: Binding(
            get: { previewImageIndex != nil },
            set: { if !$0 { previewImageIndex = nil; didCopyPreviewImage = false } }
        )) {
            if let idx = previewImageIndex, coordinator.attachedImagesBase64.indices.contains(idx) {
                imagePreviewSheet(index: idx, base64: coordinator.attachedImagesBase64[idx])
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data),
                   let encoded = Self.encodeCompressedBase64(img) {
                    await MainActor.run {
                        IOSHaptics.shared.tap()
                        coordinator.attachedImagesBase64.append(encoded)
                        selectedPhotoItem = nil
                        expandPhotoPicker = false
                        switchToCompose(screenSize: UIScreen.main.bounds.size, refocus: true)
                    }
                }
            }
        }
        .onDisappear {
            pendingFocusTask?.cancel()
            pendingFocusTask = nil
        }
    }

    // MARK: - Interior Views

    @ViewBuilder
    private func bubbleInterior(bubbleSize: CGSize, cornerRadius: CGFloat, screenSize: CGSize) -> some View {
        switch coordinator.mode {
        case .resting, .draggingUp:
            let restRadius = restingOrbRadius(for: screenSize)
            let cornerOffset: CGFloat = coordinator.mode == .resting ? (-restRadius * 0.37) : 0
            CrazyBubbleOpticalGlyphView(
                systemName: "plus",
                basePointSize: 24,
                bubbleSize: bubbleSize,
                cornerRadius: cornerRadius,
                isResting: coordinator.mode == .resting,
                isTouching: coordinator.isTouchingRestingOrb,
                dragProgress: coordinator.pullDragProgress,
                parallaxOffset: coordinator.glyphParallaxOffset,
                cornerOffset: cornerOffset,
                opticalPower: coordinator.animatedMetrics.power,
                dispersion: coordinator.animatedMetrics.dispersion,
                isDark: isDark,
                reduceTransparency: reduceTransparency,
                reduceMotion: reduceMotion
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)

        case .pickingPhoto:
            inlinePhotoPickerContent(screenSize: screenSize)

        case .deleteConfirm:
            deleteConfirmContent(screenSize: screenSize)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)

        case .composing, .draggingToLaunch:
            composeContent(screenSize: screenSize)
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    cardFrame = frame
                }
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .simultaneousGesture(composerDragGesture(screenSize: screenSize))
        }
    }

    private func composeContent(screenSize: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            // 1. Top bar: Schedule Date + Close
            HStack {
                Menu {
                    Button("Today", systemImage: "sun.max") {
                        IOSHaptics.shared.tap()
                        coordinator.scheduleDate = Calendar.current.startOfDay(for: Date())
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            coordinator.showCalendarPicker = false
                        }
                    }
                    Button("Tomorrow", systemImage: "sunrise") {
                        IOSHaptics.shared.tap()
                        coordinator.scheduleDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            coordinator.showCalendarPicker = false
                        }
                    }
                    Divider()
                    Button("Open Calendar…", systemImage: "calendar") {
                        IOSHaptics.shared.tap()
                        isTextFocused = false
                        IOSKeyboard.dismiss()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            coordinator.showCalendarPicker.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 14))
                            .foregroundStyle(resolvedAccent)
                        Text(dateLabel)
                            .font(.system(size: 15, weight: .medium))
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }

                Spacer()

                Button {
                    IOSHaptics.shared.tap()
                    tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())
            }

            if coordinator.showCalendarPicker {
                DatePicker(
                    "Schedule Date",
                    selection: $coordinator.scheduleDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(resolvedAccent)
                .onChange(of: coordinator.scheduleDate) { _, newDate in
                    IOSHaptics.shared.tap()
                    coordinator.scheduleDate = Calendar.current.startOfDay(for: newDate)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        coordinator.showCalendarPicker = false
                    }
                    isTextFocused = true
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            // 2. Task title input with smart -> arrow, Return-to-submit & clipboard image paste
            let cardW = min(366, max(288, screenSize.width - 28))
            CrazyTaskTextInputView(
                text: $coordinator.draftText,
                measuredHeight: $measuredTextHeight,
                availableWidth: max(180, cardW - 36),
                placeholder: promptPlaceholder,
                isFocused: isTextFocused,
                tintColor: UIColor(resolvedAccent),
                onSubmit: { saveAndClose(screenSize: screenSize) },
                onPasteImage: { pasted in
                    if let encoded = Self.encodeCompressedBase64(pasted) {
                        IOSHaptics.shared.tap()
                        coordinator.attachedImagesBase64.append(encoded)
                    }
                },
                onFocusChanged: { focused in
                    if focused {
                        isTextFocused = true
                        coordinator.setTypingIntent(true, reduceMotion: reduceMotion)
                    } else if coordinator.mode == .composing {
                        isTextFocused = false
                        cancelDeferredFocus()
                        coordinator.setTypingIntent(false, reduceMotion: reduceMotion)
                    }
                }
            )
            .frame(maxWidth: .infinity, minHeight: measuredTextHeight, maxHeight: measuredTextHeight)
            .clipped()
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                textFieldFrame = frame
            }

            if !coordinator.attachedImagesBase64.isEmpty {
                attachedPhotosStrip
            }

            Spacer(minLength: 0)

            // 3. Bottom action toolbar (Repeat, Photos, Undo/Redo or Delete, Add/Done + Long-press Day Doc)
            HStack(spacing: 10) {
                Menu {
                    if coordinator.repeatRule != nil {
                        Button("Off", role: .destructive) {
                            IOSHaptics.shared.tap()
                            coordinator.repeatRule = nil
                        }
                        Divider()
                    }
                    ForEach(allowedRepeats, id: \.self) { freq in
                        Button {
                            IOSHaptics.shared.tap()
                            let weekday = Calendar.current.component(.weekday, from: coordinator.scheduleDate)
                            coordinator.repeatRule = RepeatRule(
                                frequency: freq,
                                weekdayIndex: freq == .weekly ? weekday : nil,
                                startDate: coordinator.scheduleDate
                            )
                        } label: {
                            Label(freq.rawValue, systemImage: coordinator.repeatRule?.frequency == freq ? "checkmark" : "")
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "repeat")
                            .font(.system(size: 13.5, weight: .medium))
                        if let freq = coordinator.repeatRule?.frequency {
                            Text(freq.rawValue)
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(coordinator.repeatRule != nil ? resolvedAccent : .secondary)
                    .padding(.horizontal, coordinator.repeatRule != nil ? 11 : 0)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(
                        Capsule().fill(coordinator.repeatRule != nil ? resolvedAccent.opacity(0.15) : Color.primary.opacity(0.06))
                    )
                }

                Button {
                    IOSHaptics.shared.tap()
                    isTextFocused = false
                    IOSKeyboard.dismiss()
                    Task { await IOSPhotoLibraryPermission.ensureAuthorized() }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        coordinator.showCalendarPicker = false
                        coordinator.mode = .pickingPhoto
                        coordinator.animatedMetrics = photoPickerMetrics(for: screenSize)
                    }
                } label: {
                    Image(systemName: coordinator.attachedImagesBase64.isEmpty ? "photo.badge.plus" : "photo.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(coordinator.attachedImagesBase64.isEmpty ? .secondary : resolvedAccent)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle().fill(coordinator.attachedImagesBase64.isEmpty ? Color.primary.opacity(0.06) : resolvedAccent.opacity(0.15))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())

                if coordinator.isEditing {
                    Button {
                        IOSHaptics.shared.tap()
                        isTextFocused = false
                        IOSKeyboard.dismiss()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            coordinator.showCalendarPicker = false
                            coordinator.mode = .deleteConfirm
                            coordinator.animatedMetrics = deleteConfirmMetrics(for: screenSize)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.red)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.red.opacity(0.10)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(RowePressScaleStyle())
                } else {
                    Button {
                        guard let prev = coordinator.undoStack.popLast() else { return }
                        IOSHaptics.shared.tap()
                        isApplyingHistory = true
                        coordinator.redoStack.append(coordinator.draftText)
                        coordinator.draftText = prev
                        DispatchQueue.main.async { isApplyingHistory = false }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(coordinator.undoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                            .frame(width: 28, height: 28)
                    }
                    .disabled(coordinator.undoStack.isEmpty)
                    .buttonStyle(RowePressScaleStyle())

                    Button {
                        guard let next = coordinator.redoStack.popLast() else { return }
                        IOSHaptics.shared.tap()
                        isApplyingHistory = true
                        coordinator.undoStack.append(coordinator.draftText)
                        coordinator.draftText = next
                        DispatchQueue.main.async { isApplyingHistory = false }
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(coordinator.redoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                            .frame(width: 28, height: 28)
                    }
                    .disabled(coordinator.redoStack.isEmpty)
                    .buttonStyle(RowePressScaleStyle())
                }

                Spacer()

                Text(coordinator.isEditing ? "Done" : "Add")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(onAccentForeground)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(resolvedAccent))
                    .opacity(coordinator.hasReadyContent ? 1.0 : 0.55)
                    .contentShape(Capsule())
                    .onTapGesture {
                        saveAndClose(screenSize: screenSize)
                    }
                    .onLongPressGesture(minimumDuration: 0.45) {
                        IOSHaptics.shared.snap()
                        let targetDocId: String
                        if let item = coordinator.editingItem {
                            targetDocId = item.documentId
                        } else {
                            targetDocId = store.ensureTaskDayDocument(for: coordinator.scheduleDate).id
                        }
                        tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
                        onOpenDayDocument?(targetDocId)
                    }
            }
        }
    }

    private var attachedPhotosStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(coordinator.attachedImagesBase64.enumerated()), id: \.offset) { idx, b64 in
                    HStack(spacing: 5) {
                        Button {
                            IOSHaptics.shared.tap()
                            didCopyPreviewImage = false
                            previewImageIndex = idx
                        } label: {
                            HStack(spacing: 5) {
                                PinCachedCGImageView(
                                    attachmentId: "cal-composer-thumb-\(idx)-\(b64.count)-\(b64.prefix(16))",
                                    base64: b64,
                                    maxPixel: 80,
                                    contentMode: .fill
                                )
                                .frame(width: 20, height: 20)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Text("#image \(idx + 1)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)

                        Button {
                            IOSHaptics.shared.tap()
                            coordinator.attachedImagesBase64.remove(at: idx)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .contextMenu {
                        Button("Copy Image", systemImage: "doc.on.doc") { copyImage(at: idx) }
                        Button("Preview", systemImage: "eye") {
                            didCopyPreviewImage = false
                            previewImageIndex = idx
                        }
                        Divider()
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            IOSHaptics.shared.tap()
                            coordinator.attachedImagesBase64.remove(at: idx)
                        }
                    }
                }
            }
        }
    }

    private func inlinePhotoPickerContent(screenSize: CGSize) -> some View {
        Group {
            if showInlineCamera {
                IOSInlineCameraView(
                    onCapture: { captured in
                        if let encoded = Self.encodeCompressedBase64(captured) {
                            coordinator.attachedImagesBase64.append(encoded)
                        }
                        showInlineCamera = false
                        switchToCompose(screenSize: screenSize, refocus: true)
                    },
                    onBack: {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            showInlineCamera = false
                        }
                    }
                )
            } else {
                PhotosPicker("", selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared())
                    .photosPickerStyle(.inline)
                    .photosPickerDisabledCapabilities(.collectionNavigation)
                    .photosPickerAccessoryVisibility(.hidden)
                    .overlay(alignment: .topLeading) {
                        photoOverlayButton(systemImage: "chevron.left") {
                            IOSHaptics.shared.tap()
                            switchToCompose(screenSize: screenSize, refocus: true)
                        }
                        .padding(12)
                    }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 8) {
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                photoOverlayButton(systemImage: "camera.fill") {
                                    IOSHaptics.shared.tap()
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                        showInlineCamera = true
                                    }
                                }
                            }
                            photoOverlayButton(systemImage: "doc.on.clipboard") {
                                pasteClipboardImage()
                                if !coordinator.attachedImagesBase64.isEmpty {
                                    switchToCompose(screenSize: screenSize, refocus: true)
                                }
                            }
                            photoOverlayButton(systemImage: "arrow.up.left.and.arrow.down.right") {
                                IOSHaptics.shared.tap()
                                expandPhotoPicker = true
                            }
                            .matchedTransitionSource(id: "crazy-task-photo-expand", in: photoExpandNS)
                        }
                        .padding(12)
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func photoOverlayButton(systemImage: String, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn.buttonStyle(.plain).background(.ultraThinMaterial, in: Circle())
        }
    }

    private func deleteConfirmContent(screenSize: CGSize) -> some View {
        let trimmed = coordinator.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 14) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(.red)
                .padding(.top, 4)

            VStack(spacing: 4) {
                Text("Delete Task?")
                    .font(.system(size: 17, weight: .bold))
                Text(trimmed.isEmpty ? "This task will be permanently deleted." : "\"\(String(trimmed.prefix(54)))\" will be permanently deleted.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button {
                    IOSHaptics.shared.tap()
                    switchToCompose(screenSize: screenSize, refocus: true)
                } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(RowePressScaleStyle())

                Button(role: .destructive) {
                    if let item = coordinator.editingItem {
                        IOSHaptics.shared.errorBuzz()
                        store.deleteBlock(in: item.documentId, blockId: item.block.id)
                    }
                    tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
                } label: {
                    Text("Delete")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.red))
                }
                .buttonStyle(RowePressScaleStyle())
            }
        }
    }

    @ViewBuilder
    private func imagePreviewSheet(index: Int, base64: String) -> some View {
        NavigationStack {
            VStack(spacing: 16) {
                PinCachedCGImageView(
                    attachmentId: "cal-composer-preview-\(index)-\(base64.count)-\(base64.prefix(16))",
                    base64: base64,
                    maxPixel: 1400,
                    contentMode: .fit
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 12) {
                    Button {
                        copyImage(at: index)
                        withAnimation(.easeInOut(duration: 0.16)) { didCopyPreviewImage = true }
                    } label: {
                        Label(didCopyPreviewImage ? "Copied" : "Copy Image", systemImage: didCopyPreviewImage ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(didCopyPreviewImage ? .green : .primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true)

                    Button(role: .destructive) {
                        IOSHaptics.shared.tap()
                        if coordinator.attachedImagesBase64.indices.contains(index) {
                            coordinator.attachedImagesBase64.remove(at: index)
                        }
                        previewImageIndex = nil
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 20)
                            .frame(height: 50)
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .roweIOSGlassCapsule(interactive: true)
                }
            }
            .padding(20)
            .navigationTitle("#image \(index + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { previewImageIndex = nil }
                }
            }
        }
    }

    // MARK: - Metrics & Physics

    private func restingOrbRadius(for screenSize: CGSize) -> CGFloat {
        min(102, max(88, screenSize.width * 0.25))
    }

    private func restingMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let pt = coordinator.restingOrbCenter == .zero
            ? CGPoint(x: screenSize.width, y: screenSize.height)
            : coordinator.restingOrbCenter
        let radius = Double(restingOrbRadius(for: screenSize))
        return PinBubbleLensMetrics(
            x: Double(pt.x),
            y: Double(pt.y),
            halfW: radius,
            halfH: radius,
            cornerRadius: radius,
            power: 0.0,
            dispersion: 0.0,
            backdropBlur: 0
        )
    }

    private func currentFocusMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        switch coordinator.mode {
        case .pickingPhoto: return photoPickerMetrics(for: screenSize)
        case .deleteConfirm: return deleteConfirmMetrics(for: screenSize)
        default: return composerMetrics(for: screenSize)
        }
    }

    private func composerMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let cardW = min(366, max(288, screenSize.width - 28))
        let mediaH: CGFloat = coordinator.attachedImagesBase64.isEmpty ? 0 : 51
        let calendarH: CGFloat = coordinator.showCalendarPicker ? 327 : 0
        let maxCardH = min(560, max(240, screenSize.height - 150))
        let cardH = min(maxCardH, max(164, measuredTextHeight + mediaH + calendarH + 140))
        let preferredY = coordinator.showCalendarPicker ? screenSize.height * 0.44 : screenSize.height * 0.38
        let safeTop = cardH * 0.5 + 72
        let safeBottom = max(safeTop, screenSize.height - cardH * 0.5 - 290)
        let centerY = max(safeTop, min(preferredY, coordinator.showCalendarPicker ? screenSize.height * 0.48 : safeBottom))

        return PinBubbleLensMetrics(
            x: Double(screenSize.width * 0.5),
            y: Double(centerY),
            halfW: Double(cardW * 0.5),
            halfH: Double(cardH * 0.5),
            cornerRadius: 30,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 0
        )
    }

    private func photoPickerMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let cardW = min(382, max(300, screenSize.width - 20))
        let cardH = min(340, max(272, screenSize.height * 0.38))
        return PinBubbleLensMetrics(
            x: Double(screenSize.width * 0.5),
            y: Double(screenSize.height * 0.43),
            halfW: Double(cardW * 0.5),
            halfH: Double(cardH * 0.5),
            cornerRadius: 30,
            power: 0.78,
            dispersion: 0.50,
            backdropBlur: 0
        )
    }

    private func deleteConfirmMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let cardW = min(340, max(280, screenSize.width - 40))
        let cardH: CGFloat = 210
        return PinBubbleLensMetrics(
            x: Double(screenSize.width * 0.5),
            y: Double(screenSize.height * 0.43),
            halfW: Double(cardW * 0.5),
            halfH: Double(cardH * 0.5),
            cornerRadius: 30,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 0
        )
    }

    // MARK: - Gestures & Lifecycle

    private func cyclePrompt() {
        let idx = Self.promptCursor % Self.prompts.count
        Self.promptCursor += 1
        promptPlaceholder = Self.prompts[idx]
    }

    private func openComposerFromRestingTap(screenSize: CGSize) {
        cyclePrompt()
        coordinator.configureForNewTask(date: nil)
        coordinator.cancelSettleBlur()
        coordinator.cancelCausticFade()
        coordinator.settledBlurProgress = 0
        coordinator.isTouchingRestingOrb = false
        coordinator.pullDragProgress = 0
        coordinator.glyphParallaxOffset = .zero
        let cornerCenter = CGPoint(x: screenSize.width, y: screenSize.height)
        coordinator.restingOrbCenter = cornerCenter
        let target = composerMetrics(for: screenSize)
        let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: cornerCenter,
            to: target.center,
            velocity: CGSize(width: -240, height: -760),
            reduceMotion: reduceMotion
        )
        IOSHaptics.shared.playPinComposerPop(speedNorm: speedNorm)
        withAnimation(spring) {
            coordinator.overlayOpacity = 1
            coordinator.causticProgress = 0
            coordinator.mode = .composing
            coordinator.animatedMetrics = target
        }
    }

    private func restingPullUpGesture(screenSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isPullUpGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                let cornerCenter = CGPoint(x: screenSize.width, y: screenSize.height)
                let dist = hypot(value.translation.width, value.translation.height)
                coordinator.lastPullLocation = value.location
                coordinator.lastPullTranslation = value.translation

                if coordinator.mode == .resting && dist < 5 {
                    if !coordinator.isTouchingRestingOrb {
                        coordinator.cancelCausticFade()
                        IOSHaptics.shared.playPinTouchDown()
                        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.80)) {
                            coordinator.isTouchingRestingOrb = true
                            coordinator.causticProgress = 1.0
                        }
                    }
                    return
                }

                if coordinator.mode == .resting {
                    cyclePrompt()
                    coordinator.configureForNewTask(date: nil)
                    coordinator.cancelSettleBlur()
                    coordinator.cancelCausticFade()
                    coordinator.settledBlurProgress = 0
                    if !coordinator.isTouchingRestingOrb {
                        IOSHaptics.shared.playPinTouchDown()
                    }
                    coordinator.isTouchingRestingOrb = true
                    coordinator.didCrossStretchThreshold = false
                    coordinator.smoothedFingerVelocity = value.velocity
                    coordinator.overlayOpacity = 1
                    coordinator.mode = .draggingUp
                }
                guard coordinator.mode == .draggingUp else { return }
                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedFingerVelocity
                )
                coordinator.smoothedFingerVelocity = smoothed
                let target = composerMetrics(for: screenSize)
                let dragMetrics = PinSpringBoardPhysics.viscoelasticDragFromResting(
                    startCenter: cornerCenter,
                    targetCenter: target.center,
                    fingerLocation: value.location,
                    smoothedVelocity: smoothed,
                    baseRadius: 34.0
                )
                let travel = max(90.0, Double(cornerCenter.y - target.center.y))
                let rawProgress = min(1.0, max(0.0, Double(cornerCenter.y - value.location.y) / travel))
                let remainingCaustic = max(0.0, 1.0 - rawProgress * 1.85)
                let parallax = CGSize(
                    width: min(max(-smoothed.width * 0.007, -12), 12),
                    height: min(max(-smoothed.height * 0.007 - CGFloat(rawProgress) * 4.5, -14), 14)
                )
                withAnimation(.interactiveSpring(response: 0.14, dampingFraction: 0.88)) {
                    coordinator.animatedMetrics = dragMetrics
                    coordinator.pullDragProgress = rawProgress
                    coordinator.causticProgress = remainingCaustic
                    coordinator.glyphParallaxOffset = parallax
                }
                if !coordinator.didCrossStretchThreshold && value.translation.height < -38 {
                    coordinator.didCrossStretchThreshold = true
                    IOSHaptics.shared.playPinStretchThreshold()
                }
            }
            .onEnded { value in
                if coordinator.mode == .resting {
                    coordinator.isTouchingRestingOrb = false
                    openComposerFromRestingTap(screenSize: screenSize)
                    return
                }
                guard coordinator.mode == .draggingUp else { return }
                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedFingerVelocity
                )
                finalizePullUpGesture(
                    location: value.location,
                    translation: value.translation,
                    velocity: smoothed,
                    screenSize: screenSize
                )
            }
    }

    private func finalizePullUpGesture(
        location: CGPoint,
        translation: CGSize,
        velocity: CGSize,
        screenSize: CGSize
    ) {
        coordinator.isTouchingRestingOrb = false
        coordinator.smoothedFingerVelocity = .zero
        let cornerCenter = CGPoint(x: screenSize.width, y: screenSize.height)
        let target = composerMetrics(for: screenSize)

        if PinSpringBoardPhysics.shouldCommitOpen(
            startY: cornerCenter.y,
            currentY: location.y,
            targetY: target.center.y,
            velocityY: velocity.height
        ) || translation.height < -44 {
            let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
                from: coordinator.animatedMetrics.center,
                to: target.center,
                velocity: velocity,
                reduceMotion: reduceMotion
            )
            IOSHaptics.shared.playPinComposerPop(speedNorm: speedNorm)
            withAnimation(spring) {
                coordinator.mode = .composing
                coordinator.causticProgress = 0
                coordinator.pullDragProgress = 0
                coordinator.glyphParallaxOffset = .zero
                coordinator.animatedMetrics = target
            }
        } else {
            tuckBackToResting(screenSize: screenSize, releaseVelocity: velocity)
        }
    }

    private func composerDragGesture(screenSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($isComposerDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !coordinator.showCalendarPicker else { return }
                guard coordinator.mode == .composing || coordinator.mode == .draggingToLaunch else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) * 0.9 || coordinator.mode == .draggingToLaunch else { return }
                coordinator.lastLaunchTranslation = value.translation

                if coordinator.mode == .composing {
                    coordinator.cancelSettleBlur()
                    coordinator.dragBlurCap = coordinator.settledBlurProgress
                    coordinator.mode = .draggingToLaunch
                    if isTextFocused {
                        isTextFocused = false
                        IOSKeyboard.dismiss()
                    }
                }

                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedFingerVelocity
                )
                coordinator.smoothedFingerVelocity = smoothed
                let dragDistance = hypot(Double(value.translation.width), Double(value.translation.height))
                let moveBlur = max(0.0, 1.0 - dragDistance / 64.0) * coordinator.dragBlurCap
                let base = composerMetrics(for: screenSize)

                withAnimation(.interactiveSpring(response: 0.14, dampingFraction: 0.88)) {
                    coordinator.settledBlurProgress = moveBlur
                    coordinator.animatedMetrics = PinSpringBoardPhysics.viscoelasticLaunchDrag(
                        composerMetrics: base,
                        translation: value.translation,
                        smoothedVelocity: smoothed
                    )
                }
            }
            .onEnded { value in
                guard coordinator.mode == .draggingToLaunch else { return }
                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedFingerVelocity
                )
                finalizeComposerDrag(
                    translation: value.translation,
                    velocity: smoothed,
                    screenSize: screenSize
                )
            }
    }

    private func finalizeComposerDrag(
        translation: CGSize,
        velocity: CGSize,
        screenSize: CGSize
    ) {
        let dy = translation.height
        coordinator.smoothedFingerVelocity = .zero

        if PinSpringBoardPhysics.shouldCommitLaunch(translationY: dy, velocityY: velocity.height) && coordinator.hasReadyContent {
            saveAndClose(screenSize: screenSize)
        } else if dy > 64 || PinSpringBoardPhysics.project(value: dy, velocity: velocity.height) > 165 {
            tuckBackToResting(screenSize: screenSize, releaseVelocity: velocity)
        } else {
            let target = composerMetrics(for: screenSize)
            withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.84)) {
                coordinator.mode = .composing
                coordinator.animatedMetrics = target
            }
        }
    }

    private func handleModeTransition(from oldMode: IOSCalendarTaskBubbleMode, to newMode: IOSCalendarTaskBubbleMode, screenSize: CGSize) {
        if newMode != .pickingPhoto {
            showInlineCamera = false
        }
        if newMode == .composing {
            let wantsKeyboard = !coordinator.showCalendarPicker
            coordinator.setTypingIntent(wantsKeyboard, reduceMotion: reduceMotion)
            if wantsKeyboard {
                scheduleDeferredFocus(after: (oldMode == .pickingPhoto || oldMode == .deleteConfirm) ? 0.06 : flightSettleDelay)
            } else {
                cancelDeferredFocus()
            }
            coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
        } else if newMode == .pickingPhoto || newMode == .deleteConfirm {
            cancelDeferredFocus()
            isTextFocused = false
            coordinator.setTypingIntent(false, reduceMotion: reduceMotion)
            coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
        } else if newMode == .draggingToLaunch {
            cancelDeferredFocus()
            coordinator.cancelSettleBlur()
        } else {
            cancelDeferredFocus()
            isTextFocused = false
            coordinator.setTypingIntent(false, reduceMotion: reduceMotion)
            coordinator.cancelSettleBlur()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 1.0)) {
                coordinator.settledBlurProgress = 0
            }
        }
    }

    private func scheduleDeferredFocus(after delay: TimeInterval) {
        pendingFocusTask?.cancel()
        pendingFocusTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, coordinator.mode == .composing, coordinator.isTypingIntent else { return }
            isTextFocused = true
        }
    }

    private func cancelDeferredFocus() {
        pendingFocusTask?.cancel()
        pendingFocusTask = nil
    }

    private func switchToCompose(screenSize: CGSize, refocus: Bool) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            coordinator.mode = .composing
            coordinator.animatedMetrics = composerMetrics(for: screenSize)
        }
        if refocus {
            scheduleDeferredFocus(after: 0.06)
        }
    }

    private func handleBackdropTap(in screenSize: CGSize) {
        if coordinator.mode == .pickingPhoto || coordinator.mode == .deleteConfirm {
            switchToCompose(screenSize: screenSize, refocus: false)
            return
        }
        if coordinator.showCalendarPicker {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                coordinator.showCalendarPicker = false
            }
            return
        }
        if keyboardHeight > 20 {
            isTextFocused = false
            IOSKeyboard.dismiss()
            return
        }
        tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
    }

    private func saveAndClose(screenSize: CGSize) {
        let trimmed = coordinator.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !coordinator.attachedImagesBase64.isEmpty else { return }
        let finalTitle = trimmed.isEmpty ? "Image Task" : trimmed

        isTextFocused = false
        IOSKeyboard.dismiss()

        if let item = coordinator.editingItem {
            store.updateBlock(in: item.documentId, blockId: item.block.id) { block in
                block.content = finalTitle
                var meta = block.task ?? TaskMetadata(isInbox: item.isInbox)
                meta.scheduleDate = coordinator.scheduleDate
                meta.repeatRule = coordinator.repeatRule
                meta.attachedImagesBase64 = coordinator.attachedImagesBase64
                block.task = meta
            }
            IOSHaptics.shared.taskComplete()
            tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
        } else {
            let created = store.addInboxTask(
                title: finalTitle,
                scheduleDate: coordinator.scheduleDate,
                repeatRule: coordinator.repeatRule,
                attachedImagesBase64: coordinator.attachedImagesBase64
            )
            if !reduceMotion && store.settings.crazyTaskComposeAnimation, let onCreatedTaskForFlight {
                IOSHaptics.shared.tap()
                let tfFrame = textFieldFrame
                let cFrame = cardFrame
                var noAnim = Transaction()
                noAnim.disablesAnimations = true
                withTransaction(noAnim) {
                    coordinator.resetDraft()
                    coordinator.animatedMetrics = restingMetrics(for: screenSize)
                    coordinator.mode = .resting
                }
                onCreatedTaskForFlight(created, tfFrame, cFrame)
            } else {
                IOSHaptics.shared.taskComplete()
                tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
            }
        }
    }

    private func tuckBackToResting(screenSize: CGSize, releaseVelocity: CGSize) {
        isTextFocused = false
        IOSKeyboard.dismiss()
        IOSHaptics.shared.playPinRebound()

        let rest = restingMetrics(for: screenSize)
        coordinator.pulseDockCaustic(reduceMotion: reduceMotion)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.44, dampingFraction: 0.86)) {
            coordinator.animatedMetrics = rest
            coordinator.pullDragProgress = 0
            coordinator.glyphParallaxOffset = .zero
            coordinator.mode = .resting
        }
        coordinator.scheduleReset(after: reduceMotion ? 0.18 : 0.44) {
            if coordinator.mode == .resting {
                coordinator.resetDraft()
            }
        }
    }

    private func copyImage(at index: Int) {
        guard coordinator.attachedImagesBase64.indices.contains(index),
              let data = Data(base64Encoded: coordinator.attachedImagesBase64[index]),
              let img = UIImage(data: data) else {
            IOSHaptics.shared.errorBuzz()
            return
        }
        IOSHaptics.shared.taskComplete()
        UIPasteboard.general.image = img
    }

    private func pasteClipboardImage() {
        guard let img = UIPasteboard.general.image,
              let encoded = Self.encodeCompressedBase64(img) else {
            IOSHaptics.shared.errorBuzz()
            return
        }
        IOSHaptics.shared.tap()
        coordinator.attachedImagesBase64.append(encoded)
    }

    private static func encodeCompressedBase64(_ image: UIImage, maxDimension: CGFloat = 900) -> String? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let target = CGSize(width: max(1, round(orig.width * scale)), height: max(1, round(orig.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.72)?.base64EncodedString()
    }
}
