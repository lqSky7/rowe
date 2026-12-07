import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

// MARK: - macOS Image Compression, ImageIO Pre-Decoding & Dominant Hex Sampling

enum MacPinImageEncoder {
    static func makeAttachment(from cgImage: CGImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
        let origW = CGFloat(cgImage.width)
        let origH = CGFloat(cgImage.height)
        guard origW > 0, origH > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(origW, origH))
        let targetW = max(1, Int((origW * scale).rounded()))
        let targetH = max(1, Int((origH * scale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let resizedCG = ctx.makeImage() else { return nil }

        let outRep = NSBitmapImageRep(cgImage: resizedCG)
        guard let jpegData = outRep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }

        let hex = sampleDominantHex(from: resizedCG)
        let att = PinMediaAttachment(
            imageBase64: jpegData.base64EncodedString(),
            width: targetW,
            height: targetH,
            dominantHex: hex
        )
        PinDecodedImageCache.shared.store(resizedCG, id: att.id, maxPixel: 960)
        PinDecodedImageCache.shared.store(resizedCG, id: att.id, maxPixel: 320)
        return att
    }

    static func makeAttachment(from image: NSImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return makeAttachment(from: cg, maxDimension: maxDimension, quality: quality)
        }
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let cgImage = bitmap.cgImage else {
            return nil
        }
        return makeAttachment(from: cgImage, maxDimension: maxDimension, quality: quality)
    }

    static func makeAttachment(from url: URL) -> PinMediaAttachment? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil) {
                return makeAttachment(from: cg)
            }
        }
        guard let img = NSImage(contentsOf: url) else { return nil }
        return makeAttachment(from: img)
    }

    @MainActor
    static func pickImagesViaOpenPanel() -> [PinMediaAttachment] {
        let panel = NSOpenPanel()
        panel.title = "Choose Images for Pinboard"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { makeAttachment(from: $0) }
    }

    static func extractImageFromPasteboard(_ pb: NSPasteboard = .general) -> NSImage? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
                   let img = NSImage(contentsOf: url) {
                    return img
                }
            }
        }
        if let data = pb.data(forType: .png), let img = NSImage(data: data) { return img }
        if let data = pb.data(forType: .tiff), let img = NSImage(data: data) { return img }
        if let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], let first = imgs.first {
            return first
        }
        return NSImage(pasteboard: pb)
    }

    private static func sampleDominantHex(from cgImage: CGImage) -> String? {
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }
}

// MARK: - macOS Full-Bottom Liquid Glass Bubble Coordinator

enum MacPinBubbleMode: Equatable {
    case resting
    case draggingUp
    case composing
    case launching
}

@MainActor
@Observable
final class MacPinBubbleCoordinator {
    var mode: MacPinBubbleMode = .resting
    var draftText: String = ""
    var draftAttachments: [PinMediaAttachment] = []
    var dragOffsetY: CGFloat = 0
    var settledBlurProgress: Double = 0.0
    var launchCenter: CGPoint = .zero
    var launchSize: CGSize = .zero
    var launchOpacity: Double = 1.0
    var topLeftSlotRect: CGRect = CGRect(x: 24, y: 120, width: 240, height: 150)
    var inFlightPinId: String? = nil

    /// Near-transparent backdrop frost used whenever the composer is open but the user is NOT typing.
    static let idleBlurFloor: Double = 0.07

    @ObservationIgnored private(set) var isTypingIntent: Bool = false
    @ObservationIgnored var dragBlurCap: Double = 0
    @ObservationIgnored var isDraggingComposer: Bool = false
    @ObservationIgnored private var completionTask: Task<Void, Never>?
    @ObservationIgnored private var settleBlurTask: Task<Void, Never>?

    var settleBlurTarget: Double {
        isTypingIntent ? 1.0 : Self.idleBlurFloor
    }

    var isExpanded: Bool {
        mode == .composing || mode == .launching
    }

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    func cancelSettleBlur() {
        settleBlurTask?.cancel()
        settleBlurTask = nil
    }

    func scheduleSettleBlur(after delay: TimeInterval, reduceMotion: Bool) {
        cancelSettleBlur()
        settleBlurTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled, self.mode == .composing else { return }
            let bloom: Animation = reduceMotion
                ? .easeInOut(duration: 0.22)
                : .spring(response: 0.56, dampingFraction: 1.0)
            withAnimation(bloom) {
                self.settledBlurProgress = self.settleBlurTarget
            }
        }
    }

    /// Switches between full typing frost and near-transparent idle frost with the same calm bloom spring.
    func setTypingIntent(_ typing: Bool, reduceMotion: Bool) {
        guard isTypingIntent != typing else { return }
        isTypingIntent = typing
        guard mode == .composing else { return }
        scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
    }

    func open(reduceMotion: Bool = false) {
        HapticsManager.shared.tap()
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.80)) {
            mode = .composing
            dragOffsetY = 0
            launchOpacity = 1.0
        }
    }

    func closeAndReset(reduceMotion: Bool = false) {
        completionTask?.cancel()
        cancelSettleBlur()
        isTypingIntent = false
        dragBlurCap = 0
        isDraggingComposer = false
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.84)) {
            mode = .resting
            dragOffsetY = 0
            settledBlurProgress = 0
            launchOpacity = 1.0
        }
        draftText = ""
        draftAttachments = []
    }

    func launch(store: WorkspaceStore, canvasSize: CGSize, reduceMotion: Bool = false) {
        guard hasReadyContent else { return }
        HapticsManager.shared.boundarySnap()
        cancelSettleBlur()
        isTypingIntent = false
        dragBlurCap = 0
        isDraggingComposer = false
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.24, dampingFraction: 0.92)) {
            settledBlurProgress = 0
        }

        let created = store.createPin(text: draftText, attachments: draftAttachments)
        inFlightPinId = created.id

        let targetRect = topLeftSlotRect.width > 40 ? topLeftSlotRect : CGRect(x: 24, y: 120, width: 240, height: 150)
        launchCenter = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.50 + dragOffsetY)
        launchSize = CGSize(width: min(500, canvasSize.width - 80), height: draftAttachments.isEmpty ? 188 : 268)
        mode = .launching

        let flightSpring: Animation = reduceMotion
            ? .easeInOut(duration: 0.20)
            : .spring(response: 0.46, dampingFraction: 0.84)

        withAnimation(flightSpring) {
            launchCenter = CGPoint(x: targetRect.midX, y: targetRect.midY)
            launchSize = CGSize(width: targetRect.width, height: max(120, min(220, targetRect.height)))
            dragOffsetY = 0
        }

        completionTask?.cancel()
        completionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: reduceMotion ? 180_000_000 : 340_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                self.inFlightPinId = nil
                self.launchOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 190_000_000)
            guard !Task.isCancelled else { return }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                self.mode = .resting
                self.draftText = ""
                self.draftAttachments = []
                self.launchOpacity = 1.0
            }
        }
    }
}

// MARK: - Full-Bottom Liquid Glass Bubble Composer (lnreader-ios Onboarding Style)

struct MacPinComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: MacPinBubbleCoordinator
    let canvasSize: CGSize
    let resolvedAccent: Color
    let onAccentForeground: Color
    let isHiddenForSelection: Bool

    @State private var isRestingHovered: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var pasteFeedbackMessage: String? = nil
    @State private var pendingFocusTask: Task<Void, Never>?
    @FocusState private var isTextFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }
    private var flightSettleDelay: TimeInterval { reduceMotion ? 0.14 : 0.34 }

    var body: some View {
        let veilAlpha = (isDark ? 0.24 : 0.12) * max(0.0, min(1.0, coordinator.settledBlurProgress))
        ZStack(alignment: .bottomTrailing) {
            // Soft ambient veil gated by settledBlurProgress (transparent while moving/idle, blooms when typing)
            if coordinator.mode == .composing {
                Color.black.opacity(veilAlpha)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        coordinator.closeAndReset(reduceMotion: reduceMotion)
                    }
            }

            switch coordinator.mode {
            case .resting, .draggingUp:
                if !isHiddenForSelection {
                    cornerGlassOrb
                        .transition(.scale(scale: 0.72, anchor: .bottomTrailing).combined(with: .opacity))
                }

            case .composing:
                expandedBubbleComposer
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .transition(.scale(scale: 0.86, anchor: .bottomTrailing).combined(with: .opacity))

            case .launching:
                launchingBubbleGhost
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onChange(of: coordinator.mode) { _, newMode in
            if newMode == .composing {
                let wantsKeyboard = coordinator.draftAttachments.isEmpty
                coordinator.setTypingIntent(wantsKeyboard, reduceMotion: reduceMotion)
                coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
                if wantsKeyboard {
                    scheduleDeferredFocus(after: flightSettleDelay)
                } else {
                    cancelDeferredFocus()
                }
            } else {
                cancelDeferredFocus()
                isTextFocused = false
                coordinator.setTypingIntent(false, reduceMotion: reduceMotion)
            }
        }
        .onChange(of: isTextFocused) { _, focused in
            guard coordinator.mode == .composing else { return }
            if !focused {
                cancelDeferredFocus()
            }
            coordinator.setTypingIntent(focused, reduceMotion: reduceMotion)
        }
        .onDisappear {
            cancelDeferredFocus()
            coordinator.cancelSettleBlur()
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

    /// Sculptural iOS-inspired floating Liquid Glass corner orb (tucked bottom-right, pulls up into the big composer)
    private var cornerGlassOrb: some View {
        let orbDiameter: CGFloat = 156
        let lift = max(0, -coordinator.dragOffsetY)
        let hoverScale: CGFloat = isRestingHovered ? 1.06 : 1.0
        let dragScale: CGFloat = 1.0 + min(0.14, lift / 420)

        return ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.18 : 0.65),
                                    resolvedAccent.opacity(isDark ? 0.14 : 0.10),
                                    Color.clear
                                ],
                                center: .topLeading,
                                startRadius: 6,
                                endRadius: orbDiameter * 0.65
                            )
                        )
                }
                .overlay {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDark ? 0.44 : 0.88),
                                    Color.white.opacity(isDark ? 0.10 : 0.28),
                                    resolvedAccent.opacity(isDark ? 0.20 : 0.16)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.35
                        )
                }
                .shadow(color: .black.opacity(isDark ? 0.48 : 0.18), radius: 24, x: -4, y: 8)

            Image(systemName: "pin.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.primary)
                .offset(x: -24, y: -24)
        }
        .frame(width: orbDiameter, height: orbDiameter)
        .scaleEffect(hoverScale * dragScale)
        .offset(x: 42, y: 42 - min(44, lift * 0.45))
        .contentShape(Circle())
        .animation(.spring(response: 0.30, dampingFraction: 0.78), value: isRestingHovered)
        .onHover { isRestingHovered = $0 }
        .onTapGesture {
            coordinator.open(reduceMotion: reduceMotion)
        }
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    if value.translation.height < 0 {
                        coordinator.mode = .draggingUp
                        coordinator.dragOffsetY = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.height < -32 || value.predictedEndTranslation.height < -80 {
                        coordinator.open(reduceMotion: reduceMotion)
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                            coordinator.mode = .resting
                            coordinator.dragOffsetY = 0
                        }
                    }
                }
        )
        .onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { providers in
            coordinator.open(reduceMotion: reduceMotion)
            handleDroppedProviders(providers)
            return true
        }
        .help("Pin a thought, link, or photo")
    }

    /// Expanded floating Liquid Glass composer bubble — big, spacious, iOS-inspired desktop card
    private var expandedBubbleComposer: some View {
        let cardWidth = min(640, max(480, canvasSize.width - 96))

        return VStack(alignment: .leading, spacing: 14) {
            // Drag handle + header
            HStack {
                Capsule()
                    .fill(Color.primary.opacity(0.24))
                    .frame(width: 40, height: 4)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 6) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(resolvedAccent)
                            Text("Pin to Board")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        Button {
                            HapticsManager.shared.tap()
                            coordinator.closeAndReset(reduceMotion: reduceMotion)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.primary.opacity(0.08)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                    }
            }

            // Visible photo thumbnails strip
            if !coordinator.draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(coordinator.draftAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                PinCachedCGImageView(
                                    attachmentId: att.id,
                                    base64: att.imageBase64,
                                    dominantHex: att.dominantHex,
                                    maxPixel: 320,
                                    contentMode: .fill
                                )
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
                                )

                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        coordinator.draftAttachments.removeAll { $0.id == att.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 21, height: 21)
                                        .background(Circle().fill(.black.opacity(0.75)))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -4)
                            }
                            .padding(.top, 5)
                            .padding(.trailing, 5)
                        }
                    }
                }
                .frame(height: 108)
            }

            // Spacious borderless editorial TextField with explicit .foregroundStyle(.primary)
            ScrollView {
                TextField("Pin a thought, link, or drop images…", text: $coordinator.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.primary)
                    .focused($isTextFocused)
                    .lineLimit(5...14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 2)
            }
            .frame(minHeight: 150, maxHeight: 300)

            if let msg = pasteFeedbackMessage {
                Text(msg)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }

            // Bottom action strip inside the bubble
            HStack(spacing: 10) {
                Button {
                    let picked = MacPinImageEncoder.pickImagesViaOpenPanel()
                    if !picked.isEmpty {
                        HapticsManager.shared.tap()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            coordinator.draftAttachments.append(contentsOf: picked)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("Photos")
                            .font(.system(size: 13.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.12 : 0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    if let clipImg = MacPinImageEncoder.extractImageFromPasteboard(.general),
                       let att = MacPinImageEncoder.makeAttachment(from: clipImg) {
                        HapticsManager.shared.tap()
                        pasteFeedbackMessage = nil
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            coordinator.draftAttachments.append(att)
                        }
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            pasteFeedbackMessage = "No image found in clipboard"
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                pasteFeedbackMessage = nil
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Paste Photo")
                            .font(.system(size: 13.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.12 : 0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Paste photo from clipboard")

                Spacer()

                Text("⌘↩ or swipe up")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.tertiary)

                Button {
                    coordinator.launch(store: store, canvasSize: canvasSize, reduceMotion: reduceMotion)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                        Text("Pin")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(coordinator.hasReadyContent ? onAccentForeground : .secondary)
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background(
                        Capsule()
                            .fill(coordinator.hasReadyContent ? resolvedAccent : Color.primary.opacity(0.08))
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!coordinator.hasReadyContent)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(28)
        .frame(width: cardWidth)
        .roweGlassRoundedRect(radius: 30, interactive: false)
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.30 : 0.72),
                            Color.white.opacity(isDark ? 0.08 : 0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .shadow(color: .black.opacity(isDark ? 0.48 : 0.18), radius: 34, y: 14)
        .offset(y: coordinator.dragOffsetY)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    if !coordinator.isDraggingComposer {
                        coordinator.isDraggingComposer = true
                        coordinator.dragBlurCap = coordinator.settledBlurProgress
                        coordinator.cancelSettleBlur()
                        cancelDeferredFocus()
                    }
                    coordinator.dragOffsetY = value.translation.height
                    let dragDistance = abs(Double(value.translation.height))
                    coordinator.settledBlurProgress = max(0.0, 1.0 - dragDistance / 64.0) * coordinator.dragBlurCap
                }
                .onEnded { value in
                    coordinator.isDraggingComposer = false
                    if value.translation.height < -70 && coordinator.hasReadyContent {
                        coordinator.launch(store: store, canvasSize: canvasSize, reduceMotion: reduceMotion)
                    } else if value.translation.height > 90 {
                        coordinator.closeAndReset(reduceMotion: reduceMotion)
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                            coordinator.dragOffsetY = 0
                        }
                        coordinator.scheduleSettleBlur(after: 0, reduceMotion: reduceMotion)
                    }
                }
        )
        .onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
            return true
        }
    }

    private var launchingBubbleGhost: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let first = coordinator.draftAttachments.first {
                PinCachedCGImageView(
                    attachmentId: first.id,
                    base64: first.imageBase64,
                    dominantHex: first.dominantHex,
                    maxPixel: 480,
                    contentMode: .fill
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            if !coordinator.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(coordinator.draftText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .padding(12)
            }
        }
        .frame(width: max(80, coordinator.launchSize.width), height: max(80, coordinator.launchSize.height))
        .roweGlassRoundedRect(radius: 18, interactive: false)
        .opacity(coordinator.launchOpacity)
        .position(coordinator.launchCenter)
        .allowsHitTesting(false)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: url) {
                            coordinator.draftAttachments.append(att)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let nsImg = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: nsImg) {
                            coordinator.draftAttachments.append(att)
                        }
                    }
                }
            }
        }
    }
}
