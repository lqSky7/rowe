import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

// MARK: - macOS Image Compression & Dominant Hex Sampling

enum MacPinImageEncoder {
    static func makeAttachment(from image: NSImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let cgImage = bitmap.cgImage else {
            return nil
        }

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
        return PinMediaAttachment(
            imageBase64: jpegData.base64EncodedString(),
            width: targetW,
            height: targetH,
            dominantHex: hex
        )
    }

    static func makeAttachment(from url: URL) -> PinMediaAttachment? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        return makeAttachment(from: img)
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

// MARK: - macOS Pin Bubble Coordinator

@MainActor
@Observable
final class MacPinBubbleCoordinator {
    var isExpanded: Bool = false
    var draftText: String = ""
    var draftAttachments: [PinMediaAttachment] = []
    var dragOffsetY: CGFloat = 0

    var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    func open() {
        HapticsManager.shared.tap()
        isExpanded = true
        dragOffsetY = 0
    }

    func closeAndReset() {
        isExpanded = false
        draftText = ""
        draftAttachments = []
        dragOffsetY = 0
    }
}

// MARK: - Bottom-Center Resting Liquid Glass Bubble & Composer (macOS)

struct MacPinComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: MacPinBubbleCoordinator
    @FocusState private var isTextFocused: Bool

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    var body: some View {
        ZStack(alignment: .bottom) {
            if coordinator.isExpanded {
                Color.black.opacity(0.16)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(springAnim) {
                            coordinator.closeAndReset()
                        }
                    }
                    .transition(.opacity)
            }

            if coordinator.isExpanded {
                expandedComposerCard
                    .padding(.bottom, 26)
                    .transition(.scale(scale: 0.86, anchor: .bottom).combined(with: .opacity))
            } else {
                restingBubbleButton
                    .padding(.bottom, 20)
                    .transition(.scale(scale: 0.88).combined(with: .opacity))
            }
        }
        .animation(springAnim, value: coordinator.isExpanded)
    }

    private var springAnim: Animation {
        reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.80)
    }

    private var restingBubbleButton: some View {
        HStack(spacing: 8) {
            Image(systemName: "pin.fill")
                .font(.system(size: 13.5, weight: .semibold))
            Text("Pin")
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .frame(height: 42)
        .roweGlassCapsule(interactive: true)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.12), radius: 14, y: 6)
        .offset(y: min(0, coordinator.dragOffsetY * 0.45))
        .contentShape(Capsule())
        .onTapGesture {
            withAnimation(springAnim) {
                coordinator.open()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    coordinator.dragOffsetY = value.translation.height
                }
                .onEnded { value in
                    if value.translation.height < -32 {
                        withAnimation(springAnim) {
                            coordinator.open()
                        }
                    } else {
                        withAnimation(springAnim) {
                            coordinator.dragOffsetY = 0
                        }
                    }
                }
        )
        .help("Click or drag up to pin a thought, link, or photo (⌘N)")
    }

    private var expandedComposerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !coordinator.draftAttachments.isEmpty {
                attachmentStrip
            }

            ZStack(alignment: .topLeading) {
                if coordinator.draftText.isEmpty && coordinator.draftAttachments.isEmpty {
                    Text("Pin a thought, link, or drop photos…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .padding(.top, 6)
                        .padding(.leading, 4)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $coordinator.draftText)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .focused($isTextFocused)
                    .frame(minHeight: 54, maxHeight: 150)
            }

            // Strictly minimal chrome: ONLY Photos icon in the bottom-trailing corner,
            // joined by ✓ once content is ready.
            HStack(spacing: 10) {
                Spacer()

                Button {
                    pickPhotosFromPanel()
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .help("Attach Photos")

                if coordinator.hasReadyContent {
                    Button {
                        commitPin()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.accentColor))
                    }
                    .buttonStyle(RowePressScaleButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Save Pin (⌘↩)")
                    .transition(.scale(scale: 0.65).combined(with: .opacity))
                }
            }
        }
        .padding(16)
        .frame(width: 440)
        .roweGlassRoundedRect(radius: 24)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 24, y: 10)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isTextFocused = true
            }
        }
        .onExitCommand {
            withAnimation(springAnim) {
                coordinator.closeAndReset()
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in
            handleDroppedProviders(providers)
            return true
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(coordinator.draftAttachments) { att in
                    ZStack(alignment: .topTrailing) {
                        if let data = Data(base64Encoded: att.imageBase64), let nsImg = NSImage(data: data) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 66, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Button {
                            withAnimation(springAnim) {
                                coordinator.draftAttachments.removeAll { $0.id == att.id }
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(.black.opacity(0.68)))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(height: 74)
    }

    private func pickPhotosFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Attach Photos to Pin"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let att = MacPinImageEncoder.makeAttachment(from: url) {
                    coordinator.draftAttachments.append(att)
                }
            }
        }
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

    private func commitPin() {
        guard coordinator.hasReadyContent else { return }
        HapticsManager.shared.boundarySnap()
        _ = store.createPin(text: coordinator.draftText, attachments: coordinator.draftAttachments)
        withAnimation(springAnim) {
            coordinator.closeAndReset()
        }
    }
}
