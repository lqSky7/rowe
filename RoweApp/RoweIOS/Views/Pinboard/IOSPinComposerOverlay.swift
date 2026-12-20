import SwiftUI
import UIKit
import RoweCore

// MARK: - Pin Bubble State & Coordinator

enum IOSPinBubbleMode: Equatable {
    case resting
    case draggingUp
    case composing
    case pickingMedia
    case draggingToLaunch
    case launching
}

@MainActor
@Observable
final class IOSPinBubbleCoordinator {
    var mode: IOSPinBubbleMode = .resting
    var draftText: String = ""
    var draftAttachments: [PinMediaAttachment] = []
    var animatedMetrics: PinBubbleLensMetrics = PinBubbleLensMetrics()
    var sloshVelocity: Double = 0
    var smoothedFingerVelocity: CGSize = .zero
    var restingOrbCenter: CGPoint = .zero
    var topLeftSlotRect: CGRect = CGRect(x: 14, y: 186, width: 175, height: 150)
    var inFlightPinId: String? = nil
    var inFlightCardRect: CGRect? = nil
    var launchSurfaceProgress: Double = 0
    var settledBlurProgress: Double = 0
    var overlayOpacity: Double = 1
    var launchSpring: Animation = .spring(response: 0.36, dampingFraction: 0.82)
    var launchingPinText: String = ""
    var launchingAttachments: [PinMediaAttachment] = []
    var didCrossStretchThreshold: Bool = false
    var isArmedForLaunch: Bool = false
    var backdropSnapshot: UIImage? = nil
    var isTouchingRestingOrb: Bool = false
    var causticProgress: Double = 0
    var pullDragProgress: Double = 0
    var glyphParallaxOffset: CGSize = .zero
    @ObservationIgnored var lastPullLocation: CGPoint = .zero
    @ObservationIgnored var lastPullTranslation: CGSize = .zero
    @ObservationIgnored var lastLaunchTranslation: CGSize = .zero

    /// Near-transparent backdrop frost used whenever the composer is open but the user is NOT typing.
    static let idleBlurFloor: Double = 0.07

    /// True while the keyboard is up (or about to come up) for the composer text field.
    /// Full backdrop frost is reserved for this state; everything else rests at `idleBlurFloor`.
    @ObservationIgnored private(set) var isTypingIntent: Bool = false
    /// Settled frost level captured at the moment a launch/dismiss drag begins so the
    /// SpringBoard drag-out fade starts from what was on screen (never jumps to full frost).
    @ObservationIgnored var dragBlurCap: Double = 0

    var settleBlurTarget: Double {
        isTypingIntent ? 1.0 : Self.idleBlurFloor
    }

    @ObservationIgnored weak var snapshotSourceView: UIView?
    @ObservationIgnored private var launchFinishTask: Task<Void, Never>?
    @ObservationIgnored private var settleBlurTask: Task<Void, Never>?
    @ObservationIgnored private var causticFadeTask: Task<Void, Never>?

    var isOverlayActive: Bool {
        mode != .resting
    }

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    var detectedLinkDomain: String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let ns = draftText as NSString
        let matches = detector.matches(in: draftText, options: [], range: NSRange(location: 0, length: ns.length))
        guard let url = matches.first?.url,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host else { return nil }
        return host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }

    func captureBackdropIfNeeded() {
        // No-op: native iOS 26 clear Liquid Glass refracts the live pinboard directly
        // without capturing a static screenshot on the main thread.
    }

    func cancelTasks() {
        launchFinishTask?.cancel()
        launchFinishTask = nil
        settleBlurTask?.cancel()
        settleBlurTask = nil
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

    /// Fades in the soft backdrop blur & optical glass frost slowly once the SpringBoard flight settles
    /// into input-taking mode (`.composing` or `.pickingMedia`).
    func scheduleSettleBlur(after delay: TimeInterval, reduceMotion: Bool) {
        settleBlurTask?.cancel()
        settleBlurTask = Task { @MainActor in
            if delay > 0.005 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            guard self.mode == .composing || self.mode == .pickingMedia else { return }
            let bloom: Animation = reduceMotion
                ? .easeInOut(duration: 0.22)
                : .spring(response: 0.56, dampingFraction: 1.0)
            withAnimation(bloom) {
                self.settledBlurProgress = self.settleBlurTarget
            }
        }
    }

    /// Switches between full typing frost and the near-transparent idle frost with the same calm bloom spring.
    func setTypingIntent(_ typing: Bool, reduceMotion: Bool) {
        guard isTypingIntent != typing else { return }
        isTypingIntent = typing
        guard mode == .composing || mode == .pickingMedia else { return }
        scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
    }

    func scheduleLaunchCompletion(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) {
        launchFinishTask?.cancel()
        launchFinishTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.08, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    func resetDraft() {
        cancelSettleBlur()
        draftText = ""
        draftAttachments = []
        launchingPinText = ""
        launchingAttachments = []
        inFlightCardRect = nil
        launchSurfaceProgress = 0
        settledBlurProgress = 0
        overlayOpacity = 1
        sloshVelocity = 0
        smoothedFingerVelocity = .zero
        didCrossStretchThreshold = false
        isArmedForLaunch = false
        isTouchingRestingOrb = false
        pullDragProgress = 0
        glyphParallaxOffset = .zero
        isTypingIntent = false
        dragBlurCap = 0
    }
}

// MARK: - Invisible UIKit Input Layer (Seated OUTSIDE .layerEffect -> Guaranteed Zero Yellow Shader Warning!)

private struct PinTransparentTextInputView: UIViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var isFocused: Bool
    var caretColor: UIColor
    var onPasteImage: (UIImage) -> Void
    var onFocusChanged: (Bool) -> Void

    static func containsLongUnbrokenToken(_ s: String) -> Bool {
        if s.contains("://") || s.contains("www.") { return true }
        var run = 0
        for scalar in s.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                run = 0
            } else {
                run += 1
                if run >= 18 { return true }
            }
        }
        return false
    }

    static func paragraphStyle(for text: String) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakStrategy = []
        p.lineBreakMode = containsLongUnbrokenToken(text) ? .byCharWrapping : .byWordWrapping
        return p
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InvisiblePasteUITextView {
        let tv = InvisiblePasteUITextView()
        tv.delegate = context.coordinator
        tv.onPasteImage = onPasteImage
        tv.onAfterPaste = { [weak coordinator = context.coordinator] view in
            guard let coordinator else { return }
            coordinator.parent.text = view.text ?? ""
            coordinator.parent.recalcHeight(view, synchronous: true)
        }
        tv.backgroundColor = .clear
        tv.isOpaque = false
        tv.font = UIFont.systemFont(ofSize: 16.5, weight: .regular)
        // Invisible glyphs so ONLY our pure-SwiftUI refracted Text layer underneath renders pixels,
        // while keeping native iOS caret, selection handles, autocorrect, and clipboard image paste!
        tv.textColor = .clear
        tv.tintColor = caretColor
        tv.isScrollEnabled = false
        tv.textContainer.widthTracksTextView = false
        tv.textContainer.lineBreakMode = .byWordWrapping
        tv.textContainer.maximumNumberOfLines = 0
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        tv.textContainer.lineFragmentPadding = 0
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .vertical)
        tv.autocorrectionType = .yes
        tv.returnKeyType = .default
        tv.typingAttributes = [
            .font: UIFont.systemFont(ofSize: 16.5, weight: .regular),
            .foregroundColor: UIColor.clear,
            .paragraphStyle: Self.paragraphStyle(for: text)
        ]
        return tv
    }

    func updateUIView(_ uiView: InvisiblePasteUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.onPasteImage = onPasteImage
        uiView.tintColor = caretColor
        uiView.onAfterPaste = { [weak coordinator = context.coordinator] view in
            guard let coordinator else { return }
            coordinator.parent.text = view.text ?? ""
            coordinator.parent.recalcHeight(view, synchronous: true)
        }
        if uiView.text != text {
            let sel = uiView.selectedRange
            uiView.text = text
            let len = (text as NSString).length
            uiView.selectedRange = NSRange(location: min(sel.location, len), length: 0)
            uiView.applyWrappingStyle()
        }
        if isFocused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                if !uiView.isFirstResponder {
                    uiView.becomeFirstResponder()
                }
            }
        } else if !isFocused && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
        recalcHeight(uiView, synchronous: false)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InvisiblePasteUITextView, context: Context) -> CGSize? {
        let width: CGFloat
        if let pw = proposal.width, pw.isFinite, pw > 0 {
            width = pw
        } else if uiView.bounds.width.isFinite, uiView.bounds.width > 0 {
            width = uiView.bounds.width
        } else {
            return nil
        }
        let h = uiView.measureHeight(forWidth: width)
        return CGSize(width: width, height: h)
    }

    fileprivate func recalcHeight(_ tv: InvisiblePasteUITextView, synchronous: Bool) {
        let width = tv.bounds.width > 20 ? tv.bounds.width : 280
        let clamped = tv.measureHeight(forWidth: width)
        if abs(clamped - measuredHeight) > 0.5 {
            if synchronous {
                measuredHeight = clamped
            } else {
                DispatchQueue.main.async {
                    measuredHeight = clamped
                }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PinTransparentTextInputView
        init(parent: PinTransparentTextInputView) { self.parent = parent }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.onFocusChanged(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onFocusChanged(false)
        }

        func textViewDidChange(_ textView: UITextView) {
            if let tv = textView as? InvisiblePasteUITextView {
                tv.applyWrappingStyle()
                tv.resetHorizontalScroll()
                parent.text = tv.text ?? ""
                parent.recalcHeight(tv, synchronous: true)
            } else {
                parent.text = textView.text ?? ""
            }
        }
    }

    final class InvisiblePasteUITextView: UITextView {
        var onPasteImage: ((UIImage) -> Void)?
        var onAfterPaste: ((InvisiblePasteUITextView) -> Void)?
        private var lastLayoutWidth: CGFloat = -1
        private var lastAppliedCharWrap: Bool?

        convenience init() {
            // Explicit TextKit-1 stack so long unbroken URLs wrap deterministically on paste.
            let storage = NSTextStorage()
            let lm = NSLayoutManager()
            let tc = NSTextContainer(size: CGSize(width: 280, height: CGFloat.greatestFiniteMagnitude))
            tc.widthTracksTextView = false
            tc.lineBreakMode = .byWordWrapping
            tc.maximumNumberOfLines = 0
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc)
            storage.addLayoutManager(lm)
            self.init(frame: .zero, textContainer: tc)
        }

        override var bounds: CGRect {
            didSet {
                syncContainerWidth()
                resetHorizontalScroll()
            }
        }

        override func layoutSubviews() {
            syncContainerWidth()
            super.layoutSubviews()
            resetHorizontalScroll()
        }

        func resetHorizontalScroll() {
            if abs(contentOffset.x) > 0.5 {
                contentOffset = CGPoint(x: 0, y: contentOffset.y)
            }
        }

        private func syncContainerWidth() {
            guard bounds.width.isFinite, bounds.width > 20 else { return }
            let targetW = max(20, bounds.width - textContainerInset.left - textContainerInset.right)
            if !textContainer.size.width.isFinite || abs(textContainer.size.width - targetW) > 0.5 {
                textContainer.size = CGSize(width: targetW, height: CGFloat.greatestFiniteMagnitude)
                lastLayoutWidth = targetW
                if textStorage.length > 0 {
                    layoutManager.invalidateLayout(
                        forCharacterRange: NSRange(location: 0, length: textStorage.length),
                        actualCharacterRange: nil
                    )
                }
            }
        }

        func applyWrappingStyle() {
            let current = text ?? ""
            let needsCharWrap = PinTransparentTextInputView.containsLongUnbrokenToken(current)
            let p = PinTransparentTextInputView.paragraphStyle(for: current)
            typingAttributes = [
                .font: UIFont.systemFont(ofSize: 16.5, weight: .regular),
                .foregroundColor: UIColor.clear,
                .paragraphStyle: p
            ]
            if textStorage.length > 0 {
                let fullRange = NSRange(location: 0, length: textStorage.length)
                textStorage.beginEditing()
                textStorage.addAttribute(.paragraphStyle, value: p, range: fullRange)
                textStorage.addAttribute(.font, value: UIFont.systemFont(ofSize: 16.5, weight: .regular), range: fullRange)
                textStorage.addAttribute(.foregroundColor, value: UIColor.clear, range: fullRange)
                textStorage.endEditing()
                if lastAppliedCharWrap != needsCharWrap {
                    lastAppliedCharWrap = needsCharWrap
                    layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
                }
            } else {
                lastAppliedCharWrap = needsCharWrap
            }
        }

        func measureHeight(forWidth width: CGFloat) -> CGFloat {
            let safeW = (width.isFinite && width > 20) ? width : 280
            let targetW = max(20, safeW - textContainerInset.left - textContainerInset.right)
            if !textContainer.size.width.isFinite || abs(textContainer.size.width - targetW) > 0.5 {
                textContainer.size = CGSize(width: targetW, height: CGFloat.greatestFiniteMagnitude)
                lastLayoutWidth = targetW
                if textStorage.length > 0 {
                    layoutManager.invalidateLayout(
                        forCharacterRange: NSRange(location: 0, length: textStorage.length),
                        actualCharacterRange: nil
                    )
                }
            }
            layoutManager.ensureLayout(for: textContainer)
            let used = layoutManager.usedRect(for: textContainer)
            let rawH = ceil(used.height + textContainerInset.top + textContainerInset.bottom + 2)
            let clamped = min(max(42, rawH), 164)
            let shouldScroll = rawH > 164
            if isScrollEnabled != shouldScroll {
                isScrollEnabled = shouldScroll
            }
            return clamped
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
            if let plain = UIPasteboard.general.string, !plain.isEmpty {
                // Insert pure text inheriting our wrapping attributes (avoids rich-pasteboard nowrap styles)
                insertText(plain)
                applyWrappingStyle()
                resetHorizontalScroll()
                setNeedsLayout()
                layoutIfNeeded()
                onAfterPaste?(self)
                return
            }
            super.paste(sender)
            applyWrappingStyle()
            resetHorizontalScroll()
            onAfterPaste?(self)
        }
    }
}

// MARK: - Animatable Optical Liquid Glass Backdrop + Rim Scene (Modeled on lnreader-ios RefractingOnboardingLens)

private struct PinRefractingBackdropCanvas: View, Animatable {
    var metrics: PinBubbleLensMetrics
    var launchProgress: Double
    var settledBlur: Double
    var causticProgress: Double
    let screenSize: CGSize
    /// Where the bubble lives when tucked away (corner orb).
    let restCenter: CGPoint
    /// Where the bubble settles for input (typing / media position).
    let focusCenter: CGPoint
    let backdropSnapshot: UIImage?
    let accentColor: Color
    let isDark: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool

    nonisolated var animatableData: AnimatablePair<PinBubbleLensMetrics, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get { AnimatablePair(metrics, AnimatablePair(launchProgress, AnimatablePair(settledBlur, causticProgress))) }
        set {
            metrics = newValue.first
            launchProgress = newValue.second.first
            settledBlur = newValue.second.second.first
            causticProgress = newValue.second.second.second
        }
    }

    private var cardSurface: Color {
        isDark ? Color(uiColor: .secondarySystemBackground) : Color(uiColor: .systemBackground)
    }

    /// 0 at the resting corner -> 1 at the input position, evaluated on the *presented* (per-frame animated)
    /// bubble center, so the frost tracks the bubble's real on-screen flight instead of snapping in/out.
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
        let blurProgress = min(1.0, max(0.0, settledBlur)) * focusProximity * max(0.0, 1.0 - launchProgress * 2.4)
        let glassFade = max(0.0, 1.0 - launchProgress)
        let cardSolid = min(1.0, max(0.0, launchProgress))
        let shellOptical = max(metrics.power, max(0.36, causticProgress * 0.78))
        let causticDir = CGPoint(
            x: -0.707 * (1.0 - focusProximity),
            y: -0.707 * (1.0 - focusProximity) + 1.0 * focusProximity
        )

        ZStack {
            if lensActive > 0.01 || cardSolid > 0.01 {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(Color.black.opacity((isDark ? (0.28 - 0.08 * cardSolid) : (0.13 - 0.07 * cardSolid)) * max(lensActive, cardSolid)))
                    .frame(width: w * (0.94 + 0.06 * cardSolid), height: h * (0.94 + 0.06 * cardSolid))
                    .blur(radius: 18 - 10 * cardSolid)
                    .position(x: metrics.x, y: metrics.y + (10 - 7 * cardSolid))
            }

            if glassFade > 0.01 {
                bubbleClearGlassSurface(
                    width: w,
                    height: h,
                    cornerRadius: r,
                    typingFrost: blurProgress,
                    shellOptical: shellOptical,
                    causticProgress: causticProgress * glassFade,
                    causticDirection: causticDir
                )
                .position(x: metrics.x, y: metrics.y)
                .opacity(glassFade)
            }

            if cardSolid > 0.005 {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .stroke(Color.primary.opacity(isDark ? 0.13 : 0.08), lineWidth: 0.8)
                    )
                    .frame(width: w, height: h)
                    .position(x: metrics.x, y: metrics.y)
                    .opacity(cardSolid)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func bubbleClearGlassSurface(
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        typingFrost: Double,
        shellOptical: Double,
        causticProgress: Double,
        causticDirection: CGPoint
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            // Native clear Liquid Glass (.glassEffect(.clear)) refracts ONLY the live background behind the bubble.
            if #available(iOS 26.0, *), !reduceTransparency {
                Color.clear
                    .frame(width: width, height: height)
                    .glassEffect(.clear, in: shape)
            } else {
                CrazyBubbleSettledMaterialFill(
                    cornerRadius: cornerRadius,
                    opacity: reduceTransparency ? 0.96 : max(0.18, typingFrost),
                    isDark: isDark,
                    reduceTransparency: reduceTransparency
                )
                .frame(width: width, height: height)
            }

            // Typing legibility frost: Light Mode uses `.thinMaterial` for crisp daylight contrast;
            // Dark Mode uses `.ultraThinMaterial`, gated by typing intent and live bubble position.
            CrazyBubbleSettledMaterialFill(
                cornerRadius: cornerRadius,
                opacity: typingFrost,
                isDark: isDark,
                reduceTransparency: reduceTransparency
            )
            .frame(width: width, height: height)

            // Physical 3D crystal glass shell: touch-down/dock caustic crescent + dark meniscus rim + specular lip
            CrazyBubbleGlassShellOverlay(
                width: width,
                height: height,
                cornerRadius: cornerRadius,
                opticalPower: shellOptical,
                frostProgress: typingFrost,
                causticProgress: causticProgress,
                causticDirection: causticDirection,
                accentColor: accentColor,
                isDark: isDark,
                reduceTransparency: reduceTransparency,
                reduceMotion: reduceMotion
            )
        }
    }
}

// MARK: - Animatable Interior Container Tracking Exact Bubble Frame

private struct PinAnimatableBubbleFrame<Content: View>: View, Animatable {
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

// MARK: - Morphing Liquid Glass Pin Composer Overlay

struct IOSPinComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSPinBubbleCoordinator
    let keyboardHeight: CGFloat
    let resolvedAccent: Color

    @State private var measuredTextHeight: CGFloat = 44
    @State private var isTextFocused: Bool = false
    @GestureState private var isPullUpGestureActive: Bool = false
    @GestureState private var isComposerDragGestureActive: Bool = false
    /// Keyboard request deferred until the SpringBoard flight has visually landed. Bringing the keyboard up
    /// stalls the main thread for a few hundred ms; doing it mid-flight made the ~0.3s spring finish
    /// "inside" the stall so the bubble appeared to snap straight to the typing position.
    @State private var pendingFocusTask: Task<Void, Never>?

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: isDark)
            ? Color(hex: "#111317")
            : .white
    }

    var body: some View {
        GeometryReader { geo in
            let effectiveMetrics = (coordinator.mode == .resting && coordinator.animatedMetrics.width <= 60)
                ? restingMetrics(for: geo.size)
                : coordinator.animatedMetrics

            ZStack {
                // Tap outside scrim (always present for stable ZStack identity; only hit-testable once open)
                Color.clear
                    .contentShape(Rectangle())
                    .allowsHitTesting(coordinator.mode != .resting && coordinator.mode != .draggingUp && coordinator.mode != .launching)
                    .onTapGesture {
                        handleBackdropTap(in: geo.size)
                    }

                // Single unified bubble rendered across resting -> draggingUp -> composing -> launching -> resting
                // so there is ZERO view swap and ZERO blink.
                PinRefractingBackdropCanvas(
                    metrics: effectiveMetrics,
                    launchProgress: coordinator.launchSurfaceProgress,
                    settledBlur: coordinator.settledBlurProgress,
                    causticProgress: coordinator.causticProgress,
                    screenSize: geo.size,
                    restCenter: coordinator.restingOrbCenter == .zero
                        ? CGPoint(x: geo.size.width, y: geo.size.height)
                        : coordinator.restingOrbCenter,
                    focusCenter: coordinator.mode == .pickingMedia
                        ? mediaPickerMetrics(for: geo.size).center
                        : composerMetrics(for: geo.size).center,
                    backdropSnapshot: coordinator.backdropSnapshot,
                    accentColor: resolvedAccent,
                    isDark: isDark,
                    reduceTransparency: reduceTransparency,
                    reduceMotion: reduceMotion
                )
                .opacity(coordinator.overlayOpacity)

                PinAnimatableBubbleFrame(metrics: effectiveMetrics) { bubbleSize, radius in
                    bubbleInteriorContent(bubbleSize: bubbleSize, cornerRadius: radius, screenSize: geo.size)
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
                        .accessibilityLabel("New Pin")
                        .accessibilityHint("Tap or pull up to add a pin")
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
                syncAnimatedMetricsForModeTransition(from: oldMode, to: newMode, screenSize: geo.size)
            }
            .onChange(of: coordinator.inFlightCardRect) { _, exactRect in
                guard coordinator.mode == .launching, let rect = exactRect, rect.width > 40, rect.height > 24 else { return }
                let exactMetrics = PinBubbleLensMetrics(
                    x: Double(rect.midX),
                    y: Double(rect.midY),
                    halfW: Double(rect.width * 0.5),
                    halfH: Double(rect.height * 0.5),
                    cornerRadius: 18,
                    power: 0.0,
                    dispersion: 0.0,
                    backdropBlur: 0
                )
                withAnimation(coordinator.launchSpring) {
                    coordinator.animatedMetrics = exactMetrics
                }
            }
            .onChange(of: measuredTextHeight) { _, _ in
                if coordinator.mode == .composing {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        coordinator.animatedMetrics = composerMetrics(for: geo.size)
                    }
                }
            }
            .onChange(of: coordinator.draftAttachments.count) { _, _ in
                if coordinator.mode == .composing {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        coordinator.animatedMetrics = composerMetrics(for: geo.size)
                    }
                }
            }
        }
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard, edges: .all)
        .onDisappear {
            pendingFocusTask?.cancel()
            pendingFocusTask = nil
        }
    }

    // MARK: - Deferred Keyboard Focus

    /// Roughly when the velocity-coupled flight spring (response 0.29–0.38s) has visually settled.
    private var flightSettleDelay: TimeInterval { reduceMotion ? 0.18 : 0.42 }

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

    // MARK: - Interior Content (100% Pure SwiftUI Inside Meniscus Shader + Invisible Input Above)

    @ViewBuilder
    private func bubbleInteriorContent(bubbleSize: CGSize, cornerRadius: CGFloat, screenSize: CGSize) -> some View {
        switch coordinator.mode {
        case .resting, .draggingUp:
            let restRadius = restingOrbRadius(for: screenSize)
            let cornerOffset: CGFloat = coordinator.mode == .resting ? (-restRadius * 0.37) : 0
            CrazyBubbleOpticalGlyphView(
                systemName: "pin.fill",
                basePointSize: 22,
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

        case .pickingMedia:
            IOSPinMediaCameraBubble(
                attachments: $coordinator.draftAttachments,
                resolvedAccent: resolvedAccent,
                onAccentForeground: onAccentForeground,
                cornerRadius: cornerRadius,
                meniscusIntensity: 0,
                sloshVelocity: coordinator.sloshVelocity,
                onDone: {
                    coordinator.isArmedForLaunch = coordinator.hasReadyContent
                    isTextFocused = false
                    IOSKeyboard.dismiss()
                    let target = composerMetrics(for: screenSize)
                    let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                        from: coordinator.animatedMetrics.center,
                        to: target.center,
                        velocity: CGSize(width: 0, height: 240),
                        reduceMotion: reduceMotion
                    )
                    withAnimation(spring) {
                        coordinator.mode = .composing
                        coordinator.animatedMetrics = target
                    }
                }
            )

        case .launching:
            launchingCardMorphPreview(bubbleSize: bubbleSize)

        case .composing, .draggingToLaunch:
            ZStack {
                // LAYER A: Crisp SwiftUI composer visuals seated cleanly on top of clear Liquid Glass (no interior refraction).
                pureSwiftUIComposerVisuals
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)

                // LAYER B: Invisible UIKit text/paste responder + hit targets.
                if coordinator.mode == .composing {
                    interactiveComposerControlsOverlay
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .simultaneousGesture(composerLaunchOrDismissGesture(screenSize: screenSize))
        }
    }

    private var pureSwiftUIComposerVisuals: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !coordinator.draftAttachments.isEmpty {
                refractedAttachmentStack
            }

            if let domain = coordinator.detectedLinkDomain {
                HStack(spacing: 5) {
                    RoweIcon("link", size: 11, weight: .bold)
                        .foregroundStyle(resolvedAccent)
                    Text(domain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            }

            // Pure SwiftUI rendered text so every letter visibly bends & disperses through the glass meniscus!
            ZStack(alignment: .topLeading) {
                if coordinator.draftText.isEmpty {
                    Text(coordinator.draftAttachments.isEmpty ? "Pin a thought, link, or photo…" : "Add a note or swipe up to pin…")
                        .font(.system(size: 16.5, weight: .regular))
                        .foregroundStyle(.secondary.opacity(0.78))
                        .padding(.top, 8)
                        .padding(.horizontal, 4)
                } else {
                    Text(coordinator.draftText)
                        .font(.system(size: 16.5, weight: .regular))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(height: coordinator.mode == .launching ? max(28, measuredTextHeight * 0.6) : measuredTextHeight, alignment: .topLeading)

            Spacer(minLength: 0)

            // Bottom-trailing single-icon bar rendered inside the refracting glass layer
            if coordinator.mode != .launching {
                HStack(spacing: 10) {
                    if coordinator.isArmedForLaunch && coordinator.hasReadyContent {
                        HStack(spacing: 4) {
                            RoweIcon("arrow.up", size: 11, weight: .bold)
                            Text("Swipe up to pin")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                    }

                    Spacer()

                    // Paste photo from clipboard icon right next to Gallery
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.09))
                        RoweIcon("doc.on.clipboard", size: 15, weight: .semibold)
                            .foregroundStyle(.primary)
                    }
                    .frame(width: 36, height: 36)

                    // Gallery / Photos icon
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.09))
                        RoweIcon("photo.on.rectangle.angled", size: 15.5, weight: .semibold)
                            .foregroundStyle(.primary)
                    }
                    .frame(width: 36, height: 36)

                    // Tick (✓) appears once photos/text are entered
                    if coordinator.hasReadyContent {
                        ZStack {
                            Circle()
                                .fill(resolvedAccent)
                            RoweIcon("checkmark", size: 14.5, weight: .bold)
                                .foregroundStyle(onAccentForeground)
                        }
                        .frame(width: 36, height: 36)
                        .transition(.scale(scale: 0.65).combined(with: .opacity))
                    }
                }
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.80), value: coordinator.hasReadyContent)
        .animation(.spring(response: 0.26, dampingFraction: 0.80), value: coordinator.isArmedForLaunch)
    }

    private var refractedAttachmentStack: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.draftAttachments) { att in
                    PinCachedCGImageView(
                        attachmentId: att.id,
                        base64: att.imageBase64,
                        dominantHex: att.dominantHex,
                        maxPixel: 320,
                        contentMode: .fill
                    )
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.8)
                    )
                }
            }
        }
        .frame(height: 74)
        .allowsHitTesting(false)
    }

    /// Transparent hit-target & keyboard responder layer seated ABOVE `.layerEffect` (zero shader conflict).
    private var interactiveComposerControlsOverlay: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !coordinator.draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coordinator.draftAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                Color.clear
                                    .frame(width: 72, height: 72)
                                Button {
                                    IOSHaptics.shared.tap()
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                        coordinator.draftAttachments.removeAll { $0.id == att.id }
                                    }
                                } label: {
                                    RoweIcon("xmark", size: 9.5, weight: .bold)
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(.black.opacity(0.62)))
                                        .padding(4)
                                }
                            }
                        }
                    }
                }
                .frame(height: 74)
            }

            if coordinator.detectedLinkDomain != nil {
                Color.clear.frame(height: 24)
            }

            PinTransparentTextInputView(
                text: $coordinator.draftText,
                measuredHeight: $measuredTextHeight,
                isFocused: isTextFocused,
                caretColor: UIColor(resolvedAccent),
                onPasteImage: { pasted in
                    if let att = PinImageEncoder.makeAttachment(from: pasted) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            coordinator.draftAttachments.append(att)
                        }
                        IOSHaptics.shared.playPinTickArmed()
                    }
                },
                onFocusChanged: { focused in
                    if focused {
                        coordinator.isArmedForLaunch = false
                        isTextFocused = true
                        coordinator.setTypingIntent(true, reduceMotion: reduceMotion)
                    } else if coordinator.mode == .composing || coordinator.mode == .pickingMedia {
                        // Keyboard went away while the composer stays open -> calm fade to near-transparent frost.
                        isTextFocused = false
                        cancelDeferredFocus()
                        coordinator.setTypingIntent(false, reduceMotion: reduceMotion)
                    }
                }
            )
            .frame(height: measuredTextHeight)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Spacer()

                // Hit target for Paste Photo from clipboard icon (>= 44x44 touch padding)
                Button {
                    let pb = UIPasteboard.general
                    let pastedImage: UIImage? = pb.image
                        ?? pb.data(forPasteboardType: "public.png").flatMap(UIImage.init(data:))
                        ?? pb.data(forPasteboardType: "public.jpeg").flatMap(UIImage.init(data:))
                    if let img = pastedImage, let att = PinImageEncoder.makeAttachment(from: img) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            coordinator.draftAttachments.append(att)
                        }
                        IOSHaptics.shared.playPinTickArmed()
                    } else {
                        IOSHaptics.shared.tap()
                    }
                } label: {
                    Color.clear
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .frame(width: 36, height: 36)

                // Hit target for the Photos icon (>= 44x44 touch padding)
                Button {
                    IOSHaptics.shared.tap()
                    isTextFocused = false
                    IOSKeyboard.dismiss()
                    let mediaTarget = mediaPickerMetrics(for: UIScreen.main.bounds.size)
                    let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                        from: coordinator.animatedMetrics.center,
                        to: mediaTarget.center,
                        velocity: CGSize(width: 0, height: -320),
                        reduceMotion: reduceMotion
                    )
                    withAnimation(spring) {
                        coordinator.mode = .pickingMedia
                        coordinator.animatedMetrics = mediaTarget
                    }
                } label: {
                    Color.clear
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .frame(width: 36, height: 36)

                // Hit target for Tick (✓): immediately saves and launches the pin onto the board!
                if coordinator.hasReadyContent {
                    Button {
                        launchPinOntoBoard(
                            fromMetrics: coordinator.animatedMetrics,
                            releaseVelocity: CGSize(width: 0, height: -950)
                        )
                    } label: {
                        Color.clear
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .frame(width: 36, height: 36)
                }
            }
        }
    }

    // MARK: - Target Lens Metrics & SpringBoard Gesture Transitions

    private func restingOrbRadius(for screenSize: CGSize) -> CGFloat {
        min(102, max(88, screenSize.width * 0.25))
    }

    /// Fixed calm center-lower composer resting position that stays independent of keyboard open/close.
    func composerMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let cardW = min(366, max(288, screenSize.width - 28))
        let mediaH: CGFloat = coordinator.draftAttachments.isEmpty ? 0 : 83
        let linkH: CGFloat = coordinator.detectedLinkDomain == nil ? 0 : 32
        let cardH = min(360, max(128, measuredTextHeight + mediaH + linkH + 68))
        let safeTop = cardH * 0.5 + 88
        let preferredY = screenSize.height * 0.44
        let centerY = max(safeTop, min(preferredY, screenSize.height * 0.48))

        return PinBubbleLensMetrics(
            x: Double(screenSize.width * 0.5),
            y: Double(centerY),
            halfW: Double(cardW * 0.5),
            halfH: Double(cardH * 0.5),
            cornerRadius: 34,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 0
        )
    }

    private func mediaPickerMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        let cardW = min(382, max(300, screenSize.width - 20))
        let cardH = min(440, max(324, screenSize.height * 0.50))
        return PinBubbleLensMetrics(
            x: Double(screenSize.width * 0.5),
            y: Double(screenSize.height * 0.47),
            halfW: Double(cardW * 0.5),
            halfH: Double(cardH * 0.5),
            cornerRadius: 36,
            power: 0.78,
            dispersion: 0.52,
            backdropBlur: 0
        )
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

    private func openComposerFromRestingTap(screenSize: CGSize) {
        coordinator.captureBackdropIfNeeded()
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
            coordinator.launchSurfaceProgress = 0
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
                    coordinator.captureBackdropIfNeeded()
                    coordinator.cancelSettleBlur()
                    coordinator.cancelCausticFade()
                    coordinator.settledBlurProgress = 0
                    if !coordinator.isTouchingRestingOrb {
                        IOSHaptics.shared.playPinTouchDown()
                    }
                    coordinator.isTouchingRestingOrb = true
                    coordinator.didCrossStretchThreshold = false
                    coordinator.smoothedFingerVelocity = value.velocity
                    coordinator.launchSurfaceProgress = 0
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

    /// Pixel-identical card preview rendered inside the flying frame during `.launching` so handoff has ZERO blink.
    private func launchingCardMorphPreview(bubbleSize: CGSize) -> some View {
        let trimmed = coordinator.launchingPinText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMedia = !coordinator.launchingAttachments.isEmpty
        let isShortQuote = !hasMedia && !trimmed.isEmpty && trimmed.count <= 72
        return VStack(alignment: .leading, spacing: 0) {
            if let first = coordinator.launchingAttachments.first {
                PinCachedCGImageView(
                    attachmentId: first.id,
                    base64: first.imageBase64,
                    dominantHex: first.dominantHex,
                    maxPixel: 720,
                    contentMode: .fill
                )
                .frame(width: bubbleSize.width)
                .aspectRatio(CGFloat(first.aspectRatio), contentMode: .fit)
                .clipped()
            }
            if !trimmed.isEmpty {
                Text(trimmed)
                    .font(.system(
                        size: isShortQuote ? 17.5 : (!hasMedia ? 15 : 13.5),
                        weight: isShortQuote ? .semibold : (!hasMedia ? .medium : .regular),
                        design: isShortQuote ? .serif : .default
                    ))
                    .foregroundStyle(.primary)
                    .lineLimit(!hasMedia ? 8 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            Spacer(minLength: 0)
        }
        .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)
    }

    private func syncAnimatedMetricsForModeTransition(
        from oldMode: IOSPinBubbleMode,
        to newMode: IOSPinBubbleMode,
        screenSize: CGSize
    ) {
        if newMode == .composing {
            let wantsKeyboard = !coordinator.isArmedForLaunch && coordinator.draftAttachments.isEmpty
            coordinator.setTypingIntent(wantsKeyboard, reduceMotion: reduceMotion)
            if wantsKeyboard {
                // Let the flight land first, then raise the keyboard (see `pendingFocusTask`).
                scheduleDeferredFocus(after: oldMode == .pickingMedia ? 0.05 : flightSettleDelay)
            } else {
                cancelDeferredFocus()
            }
            // Start the frost bloom immediately; `focusProximity` in the canvas gates it by the bubble's
            // live on-screen position so it ramps in with the flight instead of popping in on landing.
            coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
        } else if newMode == .pickingMedia {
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
            let fadeOut: Animation = reduceMotion
                ? .easeOut(duration: 0.14)
                : .spring(response: 0.26, dampingFraction: 1.0)
            withAnimation(fadeOut) {
                coordinator.settledBlurProgress = 0
            }
        }
    }

    private func composerLaunchOrDismissGesture(screenSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isComposerDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard coordinator.mode == .composing || coordinator.mode == .draggingToLaunch else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) * 0.80 || coordinator.mode == .draggingToLaunch else { return }
                coordinator.lastLaunchTranslation = value.translation

                if coordinator.mode == .composing {
                    coordinator.cancelSettleBlur()
                    coordinator.dragBlurCap = coordinator.settledBlurProgress
                    coordinator.mode = .draggingToLaunch
                    if isTextFocused {
                        isTextFocused = false
                    }
                }

                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedFingerVelocity
                )
                coordinator.smoothedFingerVelocity = smoothed
                coordinator.sloshVelocity = min(max(Double(smoothed.height) / 1500.0, -1.0), 1.0)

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
        coordinator.sloshVelocity = 0

        if PinSpringBoardPhysics.shouldCommitLaunch(translationY: dy, velocityY: velocity.height) && coordinator.hasReadyContent {
            launchPinOntoBoard(fromMetrics: coordinator.animatedMetrics, releaseVelocity: velocity)
        } else if dy > 68 || PinSpringBoardPhysics.project(value: dy, velocity: velocity.height) > 175 {
            tuckBackToResting(screenSize: screenSize, releaseVelocity: velocity)
        } else {
            let target = composerMetrics(for: screenSize)
            let calmReturnSpring: Animation = reduceMotion
                ? .easeInOut(duration: 0.18)
                : .spring(response: 0.44, dampingFraction: 0.84)
            withAnimation(calmReturnSpring) {
                coordinator.mode = .composing
                coordinator.animatedMetrics = target
            }
        }
    }

    private func handleBackdropTap(in screenSize: CGSize) {
        if coordinator.mode == .pickingMedia {
            let target = composerMetrics(for: screenSize)
            let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                from: coordinator.animatedMetrics.center,
                to: target.center,
                velocity: .zero,
                reduceMotion: reduceMotion
            )
            withAnimation(spring) {
                coordinator.mode = .composing
                coordinator.animatedMetrics = target
            }
            return
        }
        if keyboardHeight > 20 {
            isTextFocused = false
            coordinator.isArmedForLaunch = coordinator.hasReadyContent
            IOSKeyboard.dismiss()
            return
        }
        if !coordinator.hasReadyContent {
            tuckBackToResting(screenSize: screenSize, releaseVelocity: .zero)
        }
    }

    private func launchPinOntoBoard(fromMetrics: PinBubbleLensMetrics, releaseVelocity: CGSize) {
        let textToSave = coordinator.draftText
        let attachmentsToSave = coordinator.draftAttachments
        isTextFocused = false
        IOSKeyboard.dismiss()

        let slotRect = coordinator.topLeftSlotRect
        let estHeight: CGFloat = {
            if let first = attachmentsToSave.first {
                let mediaH = slotRect.width / max(0.35, CGFloat(first.aspectRatio))
                let textH: CGFloat = textToSave.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 44
                return min(340, max(96, mediaH + textH))
            }
            return min(176, max(52, measuredTextHeight + 24))
        }()
        let landingCenter = CGPoint(x: slotRect.midX, y: slotRect.minY + estHeight * 0.5)
        let landingMetrics = PinBubbleLensMetrics(
            x: Double(landingCenter.x),
            y: Double(landingCenter.y),
            halfW: Double(slotRect.width * 0.5),
            halfH: Double(estHeight * 0.5),
            cornerRadius: 18,
            power: 0.0,
            dispersion: 0.0,
            backdropBlur: 0
        )

        let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: fromMetrics.center,
            to: landingCenter,
            velocity: releaseVelocity,
            reduceMotion: reduceMotion
        )
        IOSHaptics.shared.playPinSettle(speedNorm: speedNorm)

        coordinator.launchingPinText = textToSave
        coordinator.launchingAttachments = attachmentsToSave
        coordinator.inFlightCardRect = nil
        coordinator.launchSpring = spring
        coordinator.overlayOpacity = 1.0

        withAnimation(spring) {
            let created = store.createPin(text: textToSave, attachments: attachmentsToSave)
            coordinator.inFlightPinId = created.id
            coordinator.mode = .launching
            coordinator.launchSurfaceProgress = 1.0
            coordinator.animatedMetrics = landingMetrics
        }

        let settleDuration = reduceMotion ? 0.18 : (0.42 - 0.08 * speedNorm)
        coordinator.scheduleLaunchCompletion(after: settleDuration) {
            var revealNoAnim = Transaction()
            revealNoAnim.disablesAnimations = true
            withTransaction(revealNoAnim) {
                coordinator.inFlightPinId = nil
            }
            withAnimation(.easeOut(duration: 0.09)) {
                coordinator.overlayOpacity = 0.0
            }
            coordinator.scheduleLaunchCompletion(after: 0.10) {
                let rest = restingMetrics(for: UIScreen.main.bounds.size)
                var resetNoAnim = Transaction()
                resetNoAnim.disablesAnimations = true
                withTransaction(resetNoAnim) {
                    coordinator.resetDraft()
                    coordinator.backdropSnapshot = nil
                    coordinator.animatedMetrics = rest
                    coordinator.overlayOpacity = 0.0
                    coordinator.mode = .resting
                }
                withAnimation(.easeOut(duration: 0.22)) {
                    coordinator.overlayOpacity = 1.0
                }
            }
        }
    }

    private func tuckBackToResting(screenSize: CGSize, releaseVelocity: CGSize) {
        isTextFocused = false
        IOSKeyboard.dismiss()
        IOSHaptics.shared.playPinRebound()

        let rest = restingMetrics(for: screenSize)
        let calmCloseSpring: Animation = reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.46, dampingFraction: 0.86)
        coordinator.pulseDockCaustic(reduceMotion: reduceMotion)
        withAnimation(calmCloseSpring) {
            coordinator.animatedMetrics = rest
            coordinator.pullDragProgress = 0
            coordinator.glyphParallaxOffset = .zero
            coordinator.mode = .resting
        }
        coordinator.scheduleLaunchCompletion(after: reduceMotion ? 0.18 : 0.46) {
            if coordinator.mode == .resting {
                coordinator.resetDraft()
                coordinator.backdropSnapshot = nil
            }
        }
    }
}
