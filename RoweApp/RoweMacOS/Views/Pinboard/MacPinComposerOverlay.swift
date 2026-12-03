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
    var launchCenter: CGPoint = .zero
    var launchSize: CGSize = .zero
    var launchOpacity: Double = 1.0
    var topLeftSlotRect: CGRect = CGRect(x: 24, y: 120, width: 240, height: 150)
    var inFlightPinId: String? = nil

    @ObservationIgnored private var completionTask: Task<Void, Never>?

    var isExpanded: Bool {
        mode == .composing || mode == .launching
    }

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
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
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.84)) {
            mode = .resting
            dragOffsetY = 0
            launchOpacity = 1.0
        }
        draftText = ""
        draftAttachments = []
    }

    func launch(store: WorkspaceStore, canvasSize: CGSize, reduceMotion: Bool = false) {
        guard hasReadyContent else { return }
        HapticsManager.shared.boundarySnap()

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
    @FocusState private var isTextFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Soft ambient veil when composing (clicking outside collapses smoothly)
            if coordinator.mode == .composing {
                Color.black.opacity(isDark ? 0.30 : 0.14)
                    .ignoresSafeArea()
                    .onTapGesture {
                        coordinator.closeAndReset(reduceMotion: reduceMotion)
                    }
                    .transition(.opacity)
            }

            switch coordinator.mode {
            case .resting, .draggingUp:
                if !isHiddenForSelection {
                    fullBottomRestingDome
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

            case .composing:
                expandedBubbleComposer
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .transition(.scale(scale: 0.86, anchor: .bottom).combined(with: .opacity))

            case .launching:
                launchingBubbleGhost
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onChange(of: coordinator.mode) { _, newMode in
            if newMode == .composing {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isTextFocused = true
                }
            } else {
                isTextFocused = false
            }
        }
    }

    /// Full-width sculptural Liquid Glass dome covering the bottom area (just like lnreader-ios onboarding!)
    private var fullBottomRestingDome: some View {
        let domeWidth = max(420, canvasSize.width - 48)
        let lift = max(0, -coordinator.dragOffsetY)
        let visibleHeight: CGFloat = 70 + min(56, lift * 0.45) + (isRestingHovered ? 5 : 0)

        return ZStack(alignment: .top) {
            // Sculptural Liquid Glass bottom dome shape (rounded top arch, seamless bottom bleed)
            UnevenRoundedRectangle(
                topLeadingRadius: 42,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 42,
                style: .continuous
            )
            .fill(.ultraThinMaterial)
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 42,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 42,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.14 : 0.56),
                            resolvedAccent.opacity(isDark ? 0.10 : 0.07),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 42,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 42,
                    style: .continuous
                )
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.34 : 0.78),
                            Color.white.opacity(isDark ? 0.08 : 0.24),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.15
                )
            }
            .shadow(color: .black.opacity(isDark ? 0.42 : 0.14), radius: 26, y: -4)

            // Subtle grabber + prompt inside the dome
            VStack(spacing: 8) {
                Capsule()
                    .fill(Color.primary.opacity(isDark ? 0.32 : 0.22))
                    .frame(width: 44, height: 4.5)
                    .padding(.top, 11)

                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(resolvedAccent)
                    Text("Click or drag up to pin a thought, link, or photo…")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(isRestingHovered ? 0.92 : 0.72))
                }
            }
        }
        .frame(width: domeWidth, height: visibleHeight)
        .contentShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 42,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 42,
                style: .continuous
            )
        )
        .animation(.spring(response: 0.30, dampingFraction: 0.80), value: isRestingHovered)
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
                    if value.translation.height < -38 || value.predictedEndTranslation.height < -90 {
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
    }

    /// Expanded floating Liquid Glass composer bubble with guaranteed visible text & photos
    private var expandedBubbleComposer: some View {
        let cardWidth = min(520, max(380, canvasSize.width - 72))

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
                                .frame(width: 78, height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
                                )

                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        coordinator.draftAttachments.removeAll { $0.id == att.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 19, height: 19)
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
                .frame(height: 88)
            }

            // Borderless editorial TextField with explicit .foregroundStyle(.primary) (100% visible!)
            ScrollView {
                TextField("Write a note, paste a link, or drop images…", text: $coordinator.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.primary)
                    .focused($isTextFocused)
                    .lineLimit(3...10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
            }
            .frame(minHeight: 74, maxHeight: 170)

            // Bottom action strip inside the bubble
            HStack(spacing: 8) {
                Button {
                    let picked = MacPinImageEncoder.pickImagesViaOpenPanel()
                    if !picked.isEmpty {
                        HapticsManager.shared.tap()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            coordinator.draftAttachments.append(contentsOf: picked)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Photos")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.primary.opacity(isDark ? 0.11 : 0.07)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                if let clipImg = NSImage(pasteboard: .general) {
                    Button {
                        if let att = MacPinImageEncoder.makeAttachment(from: clipImg) {
                            HapticsManager.shared.tap()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                coordinator.draftAttachments.append(att)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Paste")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.primary.opacity(isDark ? 0.11 : 0.07)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text("⌘↩ or swipe up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)

                Button {
                    coordinator.launch(store: store, canvasSize: canvasSize, reduceMotion: reduceMotion)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                        Text("Pin")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(coordinator.hasReadyContent ? onAccentForeground : .secondary)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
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
        .padding(22)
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
                    coordinator.dragOffsetY = value.translation.height
                }
                .onEnded { value in
                    if value.translation.height < -70 && coordinator.hasReadyContent {
                        coordinator.launch(store: store, canvasSize: canvasSize, reduceMotion: reduceMotion)
                    } else if value.translation.height > 90 {
                        coordinator.closeAndReset(reduceMotion: reduceMotion)
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                            coordinator.dragOffsetY = 0
                        }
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
