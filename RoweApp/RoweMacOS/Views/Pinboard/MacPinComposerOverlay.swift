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

// MARK: - Native AppKit Multi-Line Pin Input (Matching TaskEditorTextView)

private struct PinComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onPasteImage: (NSImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> PinInputNSTextView {
        let tv = PinInputNSTextView()
        tv.delegate = context.coordinator
        tv.coordinator = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: 15.5, weight: .regular)
        tv.textColor = NSColor.labelColor
        tv.insertionPointColor = NSColor.labelColor
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 2
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.string = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
        return tv
    }

    func updateNSView(_ tv: PinInputNSTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            let len = (text as NSString).length
            tv.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
            tv.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PinInputNSTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 520
        if abs(nsView.frame.width - width) > 0.5 {
            nsView.frame.size.width = width
        }
        return CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PinComposerTextView
        init(parent: PinComposerTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? PinInputNSTextView else { return }
            parent.text = tv.string
            tv.invalidateIntrinsicContentSize()
        }
    }
}

private final class PinInputNSTextView: NSTextView {
    weak var coordinator: PinComposerTextView.Coordinator?

    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 64)
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let h = min(200, max(64, ceil(used.height + textContainerInset.height * 2 + 4)))
        return NSSize(width: NSView.noIntrinsicMetric, height: h)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 36 || event.keyCode == 76 {
            if mods == .shift {
                insertNewlineIgnoringFieldEditor(nil)
                invalidateIntrinsicContentSize()
                return
            } else if mods.isEmpty || mods == .command {
                coordinator?.parent.onSubmit()
                return
            }
        }
        super.keyDown(with: event)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL]
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), MacPinImageEncoder.extractImageFromPasteboard(.general) != nil {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if window?.firstResponder === self,
           mods == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v",
           let img = MacPinImageEncoder.extractImageFromPasteboard(.general) {
            coordinator?.parent.onPasteImage(img)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        if let img = MacPinImageEncoder.extractImageFromPasteboard(.general) {
            coordinator?.parent.onPasteImage(img)
            return
        }
        super.paste(sender)
    }
}

// MARK: - Clean Normal Pin Composer Popover (Matching TaskEditorPopover)

struct MacPinComposerPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let resolvedAccent: Color
    let onAccentForeground: Color
    let onClose: () -> Void

    @State private var draftText: String = ""
    @State private var draftAttachments: [PinMediaAttachment] = []
    @State private var isDropTargeted: Bool = false

    private var hasReadyContent: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(resolvedAccent)
                    Text("New Pin")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
                .keyboardShortcut(.escape, modifiers: [])
            }

            ZStack(alignment: .topLeading) {
                if draftText.isEmpty {
                    Text("Write a note, paste a URL or screenshot, or add #tags…")
                        .font(.system(size: 15.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                        .padding(.leading, 3)
                        .allowsHitTesting(false)
                }
                PinComposerTextView(
                    text: $draftText,
                    onSubmit: {
                        submitPin()
                    },
                    onPasteImage: { image in
                        if let att = MacPinImageEncoder.makeAttachment(from: image) {
                            HapticsManager.shared.tap()
                            draftAttachments.append(att)
                        }
                    }
                )
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            if !draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(draftAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                MacPinComposerThumb(attachment: att)
                                    .frame(width: 72, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                    )

                                Button {
                                    HapticsManager.shared.tap()
                                    draftAttachments.removeAll { $0.id == att.id }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Circle().fill(Color.black.opacity(0.72)))
                                }
                                .buttonStyle(.plain)
                                .padding(4)
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.28)

            HStack(spacing: 10) {
                Button {
                    HapticsManager.shared.tap()
                    let picked = MacPinImageEncoder.pickImagesViaOpenPanel()
                    if !picked.isEmpty {
                        draftAttachments.append(contentsOf: picked)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Image")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())

                Button {
                    if let clipImg = MacPinImageEncoder.extractImageFromPasteboard(.general),
                       let att = MacPinImageEncoder.makeAttachment(from: clipImg) {
                        HapticsManager.shared.tap()
                        draftAttachments.append(att)
                    } else if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !str.isEmpty {
                        HapticsManager.shared.tap()
                        draftText = draftText.isEmpty ? str : "\(draftText)\n\(str)"
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 12, weight: .medium))
                        Text("Paste")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())

                Spacer()

                Text("⏎ Save · ⇧⏎ Newline")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Button {
                    submitPin()
                } label: {
                    Text("Add Pin")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(hasReadyContent ? onAccentForeground : .secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(hasReadyContent ? resolvedAccent : Color.primary.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleButtonStyle())
                .disabled(!hasReadyContent)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(colorScheme == .dark ? Color(hex: "#1E1E22").opacity(0.96) : Color(nsColor: .windowBackgroundColor).opacity(0.98))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(isDropTargeted ? resolvedAccent : Color.primary.opacity(0.12), lineWidth: isDropTargeted ? 2 : 1)
                )
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.50 : 0.18), radius: 28, y: 12)
        .onDrop(of: [.image, .fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
            return true
        }
    }

    private func submitPin() {
        guard hasReadyContent else { return }
        HapticsManager.shared.tap()
        _ = store.createPin(text: draftText, attachments: draftAttachments)
        onClose()
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil),
                          let att = MacPinImageEncoder.makeAttachment(from: url) else { return }
                    Task { @MainActor in
                        draftAttachments.append(att)
                    }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                provider.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let nsImg = obj as? NSImage,
                          let att = MacPinImageEncoder.makeAttachment(from: nsImg) else { return }
                    Task { @MainActor in
                        draftAttachments.append(att)
                    }
                }
            }
        }
    }
}

private struct MacPinComposerThumb: View {
    let attachment: PinMediaAttachment
    @State private var cgImage: CGImage? = nil

    var body: some View {
        let resolved = cgImage ?? PinDecodedImageCache.shared.cachedCGImage(id: attachment.id, maxPixel: 320)
        Group {
            if let cg = resolved {
                Image(decorative: cg, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
            }
        }
        .task(id: attachment.id) {
            if cgImage == nil {
                cgImage = await PinDecodedImageCache.shared.decodeIfNeeded(id: attachment.id, base64: attachment.imageBase64, maxPixel: 320)
            }
        }
    }
}
