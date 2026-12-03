import SwiftUI
import UIKit
import RoweCore

// MARK: - Pin Bubble Coordinator

enum IOSPinBubbleMode: Equatable {
    case resting
    case draggingUp
    case composing
    case pickingMedia
    case launching
}

@MainActor
@Observable
final class IOSPinBubbleCoordinator {
    var mode: IOSPinBubbleMode = .resting
    var draftText: String = ""
    var draftAttachments: [PinMediaAttachment] = []
    var lensMetrics: PinBubbleLensMetrics = PinBubbleLensMetrics()
    var sloshVelocity: Double = 0
    var restingOrbCenter: CGPoint = .zero
    var topLeftSlotCenter: CGPoint = CGPoint(x: 110, y: 240)
    var didCrossStretchThreshold: Bool = false

    var isOverlayActive: Bool {
        mode != .resting
    }

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    func resetDraft() {
        draftText = ""
        draftAttachments = []
        sloshVelocity = 0
        didCrossStretchThreshold = false
    }
}

// MARK: - Custom UITextView Supporting Image + URL + Text Paste

private struct PinPasteTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var isFocused: Bool
    var onPasteImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ImagePasteUITextView {
        let tv = ImagePasteUITextView()
        tv.delegate = context.coordinator
        tv.onPasteImage = onPasteImage
        tv.backgroundColor = .clear
        tv.font = UIFont.systemFont(ofSize: 16.5, weight: .regular)
        tv.textColor = .label
        tv.tintColor = .tintColor
        tv.isScrollEnabled = false
        tv.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 10, right: 6)
        tv.textContainer.lineFragmentPadding = 0
        tv.autocorrectionType = .yes
        tv.returnKeyType = .default
        return tv
    }

    func updateUIView(_ uiView: ImagePasteUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.onPasteImage = onPasteImage
        if uiView.text != text {
            uiView.text = text
        }
        if isFocused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if !isFocused && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
        recalcHeight(uiView)
    }

    private func recalcHeight(_ tv: UITextView) {
        let width = max(180, tv.bounds.width)
        let fit = tv.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let clamped = min(max(46, fit.height), 160)
        tv.isScrollEnabled = fit.height > 160
        if abs(clamped - measuredHeight) > 1.5 {
            DispatchQueue.main.async {
                measuredHeight = clamped
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PinPasteTextView
        init(parent: PinPasteTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text ?? ""
            parent.recalcHeight(textView)
        }
    }

    final class ImagePasteUITextView: UITextView {
        var onPasteImage: ((UIImage) -> Void)?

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

// MARK: - Morphing Liquid Glass Pin Composer Overlay

struct IOSPinComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: IOSPinBubbleCoordinator
    let keyboardHeight: CGFloat
    let resolvedAccent: Color

    @State private var measuredTextHeight: CGFloat = 48
    @State private var composerDragOffset: CGSize = .zero
    @State private var isTextFocused: Bool = false

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if coordinator.isOverlayActive {
                    scrimLayer
                    bubbleLayer(in: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onChange(of: coordinator.mode) { _, newMode in
            isTextFocused = (newMode == .composing)
        }
    }

    private var scrimLayer: some View {
        let opacity: Double = {
            switch coordinator.mode {
            case .resting: return 0
            case .draggingUp: return min(0.24, Double(coordinator.lensMetrics.backdropBlur) / 30.0)
            case .composing, .pickingMedia: return 0.24
            case .launching: return 0.08
            }
        }()
        return Color.black.opacity(opacity)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                if coordinator.mode == .composing || coordinator.mode == .pickingMedia {
                    tuckBackToResting()
                }
            }
            .animation(.easeInOut(duration: 0.2), value: coordinator.mode)
    }

    @ViewBuilder
    private func bubbleLayer(in screenSize: CGSize) -> some View {
        let metrics = targetMetrics(for: screenSize)
        let currentW = max(50, metrics.width)
        let currentH = max(50, metrics.height)
        let radius = metrics.cornerRadius

        ZStack {
            if coordinator.mode == .pickingMedia {
                IOSPinMediaCameraBubble(
                    attachments: $coordinator.draftAttachments,
                    onDone: {
                        withAnimation(springCurve(velocity: 0)) {
                            coordinator.mode = .composing
                        }
                    }
                )
            } else if coordinator.mode == .composing || coordinator.mode == .launching {
                composerInterior
                    .opacity(coordinator.mode == .launching ? 0.35 : 1.0)
            } else {
                Image(systemName: "pin.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: currentW, height: currentH)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .modifier(PinInteriorMeniscusModifier(
            size: CGSize(width: currentW, height: currentH),
            cornerRadius: radius,
            intensity: (coordinator.mode == .composing || coordinator.mode == .pickingMedia) && !reduceMotion ? 0.38 : 0.0,
            sloshVelocity: coordinator.sloshVelocity
        ))
        .roweIOSGlassRoundedRect(radius: radius, interactive: false)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 22, y: 10)
        .position(
            x: metrics.x + composerDragOffset.width * 0.22,
            y: metrics.y + composerDragOffset.height
        )
        .highPriorityGesture(composerSwipeGesture(screenSize: screenSize))
    }

    private var composerInterior: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !coordinator.draftAttachments.isEmpty {
                attachmentStrip
            }

            ZStack(alignment: .topLeading) {
                if coordinator.draftText.isEmpty && coordinator.draftAttachments.isEmpty {
                    Text("Pin a thought, link, or photo…")
                        .font(.system(size: 16.5))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .padding(.top, 10)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }
                PinPasteTextView(
                    text: $coordinator.draftText,
                    measuredHeight: $measuredTextHeight,
                    isFocused: isTextFocused,
                    onPasteImage: { pasted in
                        if let att = PinImageEncoder.makeAttachment(from: pasted) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                coordinator.draftAttachments.append(att)
                            }
                            IOSHaptics.shared.playPinTickArmed()
                        }
                    }
                )
                .frame(height: measuredTextHeight)
            }

            // Strictly minimal chrome: ONLY Photos icon in the bottom-trailing corner,
            // joined by the ✓ badge once text or media is ready.
            HStack(spacing: 10) {
                Spacer()

                Button {
                    IOSHaptics.shared.tap()
                    IOSKeyboard.dismiss()
                    withAnimation(springCurve(velocity: 0)) {
                        coordinator.mode = .pickingMedia
                    }
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(RowePressScaleStyle())

                if coordinator.hasReadyContent {
                    Button {
                        launchPinOntoBoard(velocityNorm: 0.65)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(resolvedAccent))
                    }
                    .buttonStyle(RowePressScaleStyle())
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: coordinator.hasReadyContent)
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.draftAttachments) { att in
                    ZStack(alignment: .topTrailing) {
                        if let data = Data(base64Encoded: att.imageBase64), let uiImg = UIImage(data: data) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 68, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                coordinator.draftAttachments.removeAll { $0.id == att.id }
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(.black.opacity(0.65)))
                        }
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(height: 76)
    }

    private func targetMetrics(for screenSize: CGSize) -> PinBubbleLensMetrics {
        switch coordinator.mode {
        case .resting:
            let center = coordinator.restingOrbCenter == .zero
                ? CGPoint(x: screenSize.width - 43, y: screenSize.height - 52)
                : coordinator.restingOrbCenter
            return PinBubbleLensMetrics(x: center.x, y: center.y, halfW: 25, halfH: 25, cornerRadius: 25)

        case .draggingUp:
            return coordinator.lensMetrics

        case .composing:
            let cardW = min(364, max(280, screenSize.width - 28))
            let mediaExtra: CGFloat = coordinator.draftAttachments.isEmpty ? 0 : 84
            let cardH = max(124, measuredTextHeight + mediaExtra + 68)
            let kbBottom = max(keyboardHeight + 18, 128)
            let centerY = max(cardH / 2 + 72, screenSize.height - kbBottom - cardH / 2)
            return PinBubbleLensMetrics(
                x: screenSize.width / 2,
                y: centerY,
                halfW: cardW / 2,
                halfH: cardH / 2,
                cornerRadius: 26,
                power: 0.72,
                dispersion: 0.45,
                backdropBlur: 7.5
            )

        case .pickingMedia:
            let cardW = min(372, max(296, screenSize.width - 24))
            let cardH = min(430, max(310, screenSize.height * 0.48))
            let centerY = screenSize.height * 0.48
            return PinBubbleLensMetrics(
                x: screenSize.width / 2,
                y: centerY,
                halfW: cardW / 2,
                halfH: cardH / 2,
                cornerRadius: 28,
                power: 0.78,
                dispersion: 0.50,
                backdropBlur: 8.0
            )

        case .launching:
            let target = coordinator.topLeftSlotCenter
            return PinBubbleLensMetrics(
                x: target.x,
                y: target.y,
                halfW: 72,
                halfH: 48,
                cornerRadius: 18,
                power: 0.85,
                dispersion: 0.72,
                backdropBlur: 0
            )
        }
    }

    private func composerSwipeGesture(screenSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard coordinator.mode == .composing else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) * 0.85 else { return }
                composerDragOffset = CGSize(width: dx * 0.2, height: dy)
                coordinator.sloshVelocity = min(max(Double(value.velocity.height) / 1400.0, -1.0), 1.0)
            }
            .onEnded { value in
                guard coordinator.mode == .composing else { return }
                let dy = value.translation.height
                let vy = value.velocity.height
                coordinator.sloshVelocity = 0

                if (dy < -52 || vy < -520) && coordinator.hasReadyContent {
                    let speedNorm = min(max(Double(abs(vy)) / 1800.0, 0.25), 1.0)
                    composerDragOffset = .zero
                    launchPinOntoBoard(velocityNorm: speedNorm)
                } else if dy > 56 || vy > 520 {
                    composerDragOffset = .zero
                    tuckBackToResting()
                } else {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                        composerDragOffset = .zero
                    }
                }
            }
    }

    private func launchPinOntoBoard(velocityNorm: Double) {
        let textToSave = coordinator.draftText
        let attachmentsToSave = coordinator.draftAttachments
        IOSKeyboard.dismiss()
        IOSHaptics.shared.playPinSettle(speedNorm: velocityNorm)

        withAnimation(springCurve(velocity: velocityNorm * 6.0)) {
            coordinator.mode = .launching
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 210_000_000)
            _ = store.createPin(text: textToSave, attachments: attachmentsToSave)
            coordinator.resetDraft()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                coordinator.mode = .resting
            }
        }
    }

    private func tuckBackToResting() {
        IOSKeyboard.dismiss()
        IOSHaptics.shared.playPinRebound()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            composerDragOffset = .zero
            coordinator.mode = .resting
        }
        coordinator.resetDraft()
    }

    private func springCurve(velocity: Double) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.16)
        }
        return .interpolatingSpring(mass: 1.0, stiffness: 250, damping: 24, initialVelocity: velocity)
    }
}

// MARK: - Metal Interior Meniscus Modifier

private struct PinInteriorMeniscusModifier: ViewModifier {
    let size: CGSize
    let cornerRadius: CGFloat
    let intensity: Double
    let sloshVelocity: Double

    @ViewBuilder
    func body(content: Content) -> some View {
        if intensity > 0.01 {
            content.layerEffect(
                ShaderLibrary.pinInteriorMeniscus(
                    .float2(Float(size.width), Float(size.height)),
                    .float(Float(cornerRadius)),
                    .float(Float(intensity)),
                    .float(Float(sloshVelocity))
                ),
                maxSampleOffset: CGSize(width: 48, height: 48)
            )
        } else {
            content
        }
    }
}
