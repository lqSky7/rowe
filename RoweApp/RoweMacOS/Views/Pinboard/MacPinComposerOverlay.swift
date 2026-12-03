import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

// MARK: - macOS Image Compression & Dominant Hex Sampling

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

// MARK: - Clean Native macOS Pin Composer Sheet

struct MacPinComposerSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    var onClose: () -> Void

    @State private var draftText: String = ""
    @State private var draftAttachments: [PinMediaAttachment] = []
    @FocusState private var isTextFocused: Bool

    private var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New Pin")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }

            if !draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(draftAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                PinCachedCGImageView(
                                    attachmentId: att.id,
                                    base64: att.imageBase64,
                                    dominantHex: att.dominantHex,
                                    maxPixel: 320,
                                    contentMode: .fill
                                )
                                .frame(width: 78, height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.8)
                                )

                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        draftAttachments.removeAll { $0.id == att.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Circle().fill(.black.opacity(0.72)))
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

            // Explicit foregroundStyle(.primary) auto-growing TextField guarantees crisp visible text in both light & dark mode!
            ScrollView {
                TextField("Write a note, paste a link, or drop images…", text: $draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.primary)
                    .focused($isTextFocused)
                    .lineLimit(4...12)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(11)
            }
            .frame(minHeight: 96, maxHeight: 190)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(colorScheme == .dark ? 0.55 : 0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
            )

            HStack(spacing: 10) {
                Button {
                    let picked = MacPinImageEncoder.pickImagesViaOpenPanel()
                    if !picked.isEmpty {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            draftAttachments.append(contentsOf: picked)
                        }
                    }
                } label: {
                    Label("Add Images…", systemImage: "photo.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.bordered)

                if let clipImg = NSImage(pasteboard: .general) {
                    Button {
                        if let att = MacPinImageEncoder.makeAttachment(from: clipImg) {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                draftAttachments.append(att)
                            }
                        }
                    } label: {
                        Label("Paste Image", systemImage: "doc.on.clipboard")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button("Cancel") {
                    onClose()
                }
                .buttonStyle(.bordered)

                Button("Save Pin") {
                    commitPin()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasReadyContent)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 470)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isTextFocused = true
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in
            handleDroppedProviders(providers)
            return true
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: url) {
                            draftAttachments.append(att)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let nsImg = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if let att = MacPinImageEncoder.makeAttachment(from: nsImg) {
                            draftAttachments.append(att)
                        }
                    }
                }
            }
        }
    }

    private func commitPin() {
        guard hasReadyContent else { return }
        HapticsManager.shared.boundarySnap()
        _ = store.createPin(text: draftText, attachments: draftAttachments)
        onClose()
    }
}
