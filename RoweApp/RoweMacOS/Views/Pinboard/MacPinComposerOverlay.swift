import AppKit
import AVFoundation
import CoreImage
import Photos
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

// MARK: - macOS Image Compression, Pre-Decoding & Dominant Hex Sampling

enum MacPinImageEncoder {
    static func makeAttachment(from image: NSImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let cgImage = bitmap.cgImage else {
            return nil
        }
        return makeAttachment(fromCGImage: cgImage, maxDimension: maxDimension, quality: quality)
    }

    static func makeAttachment(fromCGImage cgImage: CGImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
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

// MARK: - macOS Pin Bubble State & Coordinator

enum MacPinBubbleMode: Equatable {
    case resting
    case draggingUp
    case composing
    case pickingMedia
    case draggingToLaunch
    case launching
}

@MainActor
@Observable
final class MacPinBubbleCoordinator {
    var mode: MacPinBubbleMode = .resting
    var draftText: String = ""
    var draftAttachments: [PinMediaAttachment] = []
    var animatedMetrics: PinBubbleLensMetrics = PinBubbleLensMetrics()
    var sloshVelocity: Double = 0
    var smoothedVelocity: CGSize = .zero
    var topLeftSlotRect: CGRect = CGRect(x: 24, y: 120, width: 240, height: 150)
    var inFlightPinId: String? = nil
    var canvasSize: CGSize = CGSize(width: 900, height: 680)

    @ObservationIgnored private var completionTask: Task<Void, Never>?

    var isExpanded: Bool {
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

    func restingMetrics(in size: CGSize) -> PinBubbleLensMetrics {
        PinBubbleLensMetrics(
            x: Double(size.width * 0.5),
            y: Double(max(60, size.height - 44)),
            halfW: 25,
            halfH: 25,
            cornerRadius: 25,
            power: 0.56,
            dispersion: 0.40,
            backdropBlur: 0
        )
    }

    func open(reduceMotion: Bool = false) {
        HapticsManager.shared.tap()
        let start = restingMetrics(in: canvasSize)
        if mode == .resting {
            var noAnim = Transaction()
            noAnim.disablesAnimations = true
            withTransaction(noAnim) {
                animatedMetrics = start
            }
        }
        let targetCenter = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.46)
        let target = PinBubbleLensMetrics(
            x: Double(targetCenter.x),
            y: Double(targetCenter.y),
            halfW: 215,
            halfH: 72,
            cornerRadius: 32,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 6.0
        )
        let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: start.center,
            to: targetCenter,
            velocity: CGSize(width: 0, height: -880),
            reduceMotion: reduceMotion
        )
        withAnimation(spring) {
            mode = .composing
            animatedMetrics = target
        }
    }

    func scheduleAfter(_ seconds: TimeInterval, action: @escaping @MainActor () -> Void) {
        completionTask?.cancel()
        completionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.06, seconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    func closeAndReset(reduceMotion: Bool = false) {
        let rest = restingMetrics(in: canvasSize)
        let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: animatedMetrics.center,
            to: rest.center,
            velocity: .zero,
            reduceMotion: reduceMotion
        )
        withAnimation(spring) {
            animatedMetrics = rest
        }
        scheduleAfter(reduceMotion ? 0.14 : 0.28) {
            var noAnim = Transaction()
            noAnim.disablesAnimations = true
            withTransaction(noAnim) {
                self.mode = .resting
                self.draftText = ""
                self.draftAttachments = []
                self.sloshVelocity = 0
                self.smoothedVelocity = .zero
            }
        }
    }
}

// MARK: - Metal-Safe Pure-SwiftUI Mac Live Camera + Recent Photos Grid

private final class MacLiveCameraController: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.rowe.mac.pinboard.camera", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.rowe.mac.pinboard.frames", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var isConfigured = false
    private var lastTimestamp: CFTimeInterval = 0
    private var latestFullCGImage: CGImage?
    private let lock = NSLock()

    var onPreviewFrame: (@Sendable (CGImage) -> Void)?

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configure()
            }
            if self.isConfigured && !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func snapCurrentFrame() -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return latestFullCGImage
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .high
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            isConfigured = true
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastTimestamp >= (1.0 / 24.0) else { return }
        lastTimestamp = now

        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ci = CIImage(cvPixelBuffer: pb)
        let ext = ci.extent
        guard ext.width > 1, ext.height > 1 else { return }

        // Mirror horizontally for natural Mac webcam preview
        let mirrored = ci.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -ext.width, y: 0))
        if let fullCG = ciContext.createCGImage(mirrored, from: CGRect(origin: .zero, size: ext.size)) {
            lock.lock()
            latestFullCGImage = fullCG
            lock.unlock()
        }

        let side = min(ext.width, ext.height)
        let cropRect = CGRect(x: (ext.width - side) * 0.5, y: (ext.height - side) * 0.5, width: side, height: side)
        let scale = min(1.0, 260.0 / side)
        let thumbCI = mirrored
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY).scaledBy(x: scale, y: scale))
        let outRect = CGRect(x: 0, y: 0, width: (side * scale).rounded(), height: (side * scale).rounded())
        if let cg = ciContext.createCGImage(thumbCI, from: outRect) {
            onPreviewFrame?(cg)
        }
    }
}

private struct MacPinMediaCameraBubble: View {
    @Binding var attachments: [PinMediaAttachment]
    let resolvedAccent: Color
    let onAccentForeground: Color
    let cornerRadius: CGFloat
    let meniscusIntensity: Double
    let sloshVelocity: Double
    var onDone: () -> Void

    @State private var cameraController = MacLiveCameraController()
    @State private var livePreviewCG: CGImage? = nil
    @State private var cameraAuthorized: Bool = (AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
    @State private var recentPhotoThumbs: [(id: String, asset: PHAsset, cgImage: CGImage)] = []
    @State private var selectedAssetIds: [String] = []
    @State private var hasClipboardImage: Bool = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 2) {
                        cameraTile
                        browseFilesTile
                        if hasClipboardImage {
                            clipboardTile
                        }
                        ForEach(recentPhotoThumbs, id: \.id) { item in
                            photoCell(item: item)
                        }
                    }
                    .padding(.bottom, 54)
                }
                .scrollIndicators(.hidden)
                .compositingGroup()
                .modifier(MacPureSwiftUIMeniscusModifier(
                    size: geo.size,
                    cornerRadius: cornerRadius,
                    intensity: meniscusIntensity,
                    sloshVelocity: sloshVelocity
                ))

                HStack {
                    Button {
                        HapticsManager.shared.tap()
                        onDone()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .roweGlass(in: Circle(), interactive: true)

                    Spacer()

                    Button {
                        confirmSelection()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                            if !selectedAssetIds.isEmpty {
                                Text("\(selectedAssetIds.count)")
                                    .font(.system(size: 12.5, weight: .bold))
                            }
                        }
                        .foregroundStyle(onAccentForeground)
                        .padding(.horizontal, selectedAssetIds.isEmpty ? 12 : 14)
                        .frame(height: 34)
                        .background(Capsule().fill(resolvedAccent))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task {
            let imgs = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage]
            hasClipboardImage = !(imgs?.isEmpty ?? true)

            cameraController.onPreviewFrame = { cg in
                Task { @MainActor in
                    livePreviewCG = cg
                }
            }
            let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
            if camStatus == .authorized {
                cameraAuthorized = true
                cameraController.start()
            } else if camStatus == .notDetermined {
                let ok = await AVCaptureDevice.requestAccess(for: .video)
                cameraAuthorized = ok
                if ok { cameraController.start() }
            }

            let phStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if phStatus == .authorized || phStatus == .limited {
                loadRecentMacPhotos()
            } else if phStatus == .notDetermined {
                let updated = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                if updated == .authorized || updated == .limited {
                    loadRecentMacPhotos()
                }
            }
        }
        .onDisappear {
            cameraController.onPreviewFrame = nil
            cameraController.stop()
        }
    }

    private var cameraTile: some View {
        ZStack {
            if cameraAuthorized, let cg = livePreviewCG {
                Image(decorative: cg, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFill()
                VStack {
                    Spacer()
                    Circle()
                        .fill(.white.opacity(0.92))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(.black.opacity(0.3), lineWidth: 1.5).padding(3))
                        .padding(.bottom, 7)
                }
            } else {
                Color.primary.opacity(0.08)
                VStack(spacing: 4) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Camera")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            if let cg = cameraController.snapCurrentFrame(),
               let att = MacPinImageEncoder.makeAttachment(fromCGImage: cg) {
                HapticsManager.shared.boundarySnap()
                attachments.append(att)
                onDone()
            }
        }
    }

    private var browseFilesTile: some View {
        ZStack {
            Color.primary.opacity(0.09)
            VStack(spacing: 4) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Browse…")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            let panel = NSOpenPanel()
            panel.title = "Attach Photos to Pin"
            panel.allowedContentTypes = [.image]
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            if panel.runModal() == .OK {
                for url in panel.urls {
                    if let att = MacPinImageEncoder.makeAttachment(from: url) {
                        attachments.append(att)
                    }
                }
                if !attachments.isEmpty {
                    onDone()
                }
            }
        }
    }

    private var clipboardTile: some View {
        ZStack {
            Color.primary.opacity(0.09)
            VStack(spacing: 4) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Paste")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            if let imgs = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] {
                for img in imgs {
                    if let att = MacPinImageEncoder.makeAttachment(from: img) {
                        attachments.append(att)
                    }
                }
                onDone()
            }
        }
    }

    private func photoCell(item: (id: String, asset: PHAsset, cgImage: CGImage)) -> some View {
        let idx = selectedAssetIds.firstIndex(of: item.id)
        return ZStack(alignment: .topTrailing) {
            Image(decorative: item.cgImage, scale: 1.0, orientation: .up)
                .resizable()
                .scaledToFill()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped()

            if let idx {
                Color.black.opacity(0.16)
                Text("\(idx + 1)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(onAccentForeground)
                    .frame(width: 21, height: 21)
                    .background(Circle().fill(resolvedAccent))
                    .padding(5)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            HapticsManager.shared.toggle()
            if let existing = selectedAssetIds.firstIndex(of: item.id) {
                selectedAssetIds.remove(at: existing)
            } else {
                selectedAssetIds.append(item.id)
            }
        }
    }

    private func loadRecentMacPhotos() {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 36
        let assets = PHAsset.fetchAssets(with: .image, options: opts)
        let manager = PHImageManager.default()
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .opportunistic
        reqOpts.resizeMode = .fast
        reqOpts.isNetworkAccessAllowed = true

        assets.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            manager.requestImage(
                for: asset,
                targetSize: CGSize(width: 260, height: 260),
                contentMode: .aspectFill,
                options: reqOpts
            ) { nsImg, _ in
                guard let nsImg,
                      let tiff = nsImg.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let cg = rep.cgImage else { return }
                Task { @MainActor in
                    if let existingIdx = recentPhotoThumbs.firstIndex(where: { $0.id == id }) {
                        recentPhotoThumbs[existingIdx] = (id: id, asset: asset, cgImage: cg)
                    } else {
                        recentPhotoThumbs.append((id: id, asset: asset, cgImage: cg))
                    }
                }
            }
        }
    }

    private func confirmSelection() {
        guard !selectedAssetIds.isEmpty else {
            onDone()
            return
        }
        let chosen = selectedAssetIds.compactMap { id in
            recentPhotoThumbs.first(where: { $0.id == id })?.asset
        }
        let manager = PHImageManager.default()
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .highQualityFormat
        reqOpts.isSynchronous = false
        reqOpts.isNetworkAccessAllowed = true

        Task { @MainActor in
            for asset in chosen {
                let encoded: PinMediaAttachment? = await withCheckedContinuation { cont in
                    var resumed = false
                    manager.requestImage(
                        for: asset,
                        targetSize: CGSize(width: 1280, height: 1280),
                        contentMode: .aspectFit,
                        options: reqOpts
                    ) { nsImg, info in
                        let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                        guard !degraded, !resumed else { return }
                        resumed = true
                        if let nsImg {
                            cont.resume(returning: MacPinImageEncoder.makeAttachment(from: nsImg))
                        } else {
                            cont.resume(returning: nil)
                        }
                    }
                }
                if let encoded {
                    attachments.append(encoded)
                }
            }
            HapticsManager.shared.boundarySnap()
            onDone()
        }
    }
}

// MARK: - Animatable Bottom-Center Liquid Glass Bubble & Composer (macOS)

private struct MacPinAnimatableFrame<Content: View>: View, Animatable {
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
            .roweGlass(in: RoundedRectangle(cornerRadius: r, style: .continuous), interactive: false)
            .position(x: metrics.x, y: metrics.y)
    }
}

struct MacPureSwiftUIMeniscusModifier: ViewModifier {
    let size: CGSize
    let cornerRadius: CGFloat
    let intensity: Double
    let sloshVelocity: Double

    @ViewBuilder
    func body(content: Content) -> some View {
        if intensity > 0.005, size.width > 20, size.height > 20,
           Bundle.main.url(forResource: "default", withExtension: "metallib") != nil {
            content.layerEffect(
                ShaderLibrary.pinInteriorMeniscus(
                    .float2(Float(size.width), Float(size.height)),
                    .float(Float(cornerRadius)),
                    .float(Float(intensity)),
                    .float(Float(sloshVelocity))
                ),
                maxSampleOffset: CGSize(width: 36, height: 36)
            )
        } else {
            content
        }
    }
}

struct MacPinComposerOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    @Bindable var coordinator: MacPinBubbleCoordinator
    @FocusState private var isTextFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDark))
    }

    private var onAccentForeground: Color {
        store.settings.accentColor.prefersDarkForeground(isDark: isDark)
            ? Color(hex: "#111317")
            : .white
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if coordinator.isExpanded {
                    Color.black.opacity(min(0.18, Double(coordinator.animatedMetrics.backdropBlur) / 34.0))
                        .ignoresSafeArea()
                        .onTapGesture {
                            if coordinator.mode == .pickingMedia {
                                morphBackToComposer(in: geo.size)
                            } else if !coordinator.hasReadyContent {
                                coordinator.closeAndReset(reduceMotion: reduceMotion)
                            }
                        }
                }

                if coordinator.mode == .resting {
                    restingOrb(in: geo.size)
                } else {
                    MacPinAnimatableFrame(metrics: coordinator.animatedMetrics) { bubbleSize, radius in
                        activeBubbleContent(bubbleSize: bubbleSize, cornerRadius: radius, canvasSize: geo.size)
                    }
                    .shadow(color: .black.opacity(isDark ? 0.44 : 0.16), radius: 24, y: 10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                coordinator.canvasSize = geo.size
                coordinator.animatedMetrics = coordinator.restingMetrics(in: geo.size)
            }
            .onChange(of: geo.size) { _, newSize in
                coordinator.canvasSize = newSize
                if coordinator.mode == .resting {
                    coordinator.animatedMetrics = coordinator.restingMetrics(in: newSize)
                } else if coordinator.mode == .composing {
                    coordinator.animatedMetrics = composerTargetMetrics(in: newSize)
                }
            }
            .onChange(of: coordinator.draftAttachments.count) { _, _ in
                if coordinator.mode == .composing {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                        coordinator.animatedMetrics = composerTargetMetrics(in: geo.size)
                    }
                }
            }
        }
    }

    private func restingOrb(in size: CGSize) -> some View {
        let rest = coordinator.restingMetrics(in: size)
        return ZStack {
            Color.clear
            Image(systemName: "pin.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .frame(width: 50, height: 50)
        .contentShape(Circle())
        .roweGlass(in: Circle(), interactive: true)
        .shadow(color: .black.opacity(isDark ? 0.36 : 0.12), radius: 14, y: 6)
        .position(x: rest.x, y: rest.y)
        .onTapGesture {
            coordinator.open(reduceMotion: reduceMotion)
        }
        .gesture(
            DragGesture(minimumDistance: 5)
                .onChanged { value in
                    if coordinator.mode == .resting {
                        HapticsManager.shared.tap()
                        var noAnim = Transaction()
                        noAnim.disablesAnimations = true
                        withTransaction(noAnim) {
                            coordinator.animatedMetrics = rest
                            coordinator.mode = .draggingUp
                        }
                    }
                    let smoothed = PinSpringBoardPhysics.smoothVelocity(
                        instantaneous: value.velocity,
                        previous: coordinator.smoothedVelocity
                    )
                    coordinator.smoothedVelocity = smoothed
                    let targetCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.46)
                    withAnimation(.interactiveSpring(response: 0.11, dampingFraction: 0.88)) {
                        coordinator.animatedMetrics = PinSpringBoardPhysics.viscoelasticDragFromResting(
                            startCenter: rest.center,
                            targetCenter: targetCenter,
                            fingerLocation: value.location,
                            smoothedVelocity: smoothed,
                            baseRadius: 25
                        )
                    }
                }
                .onEnded { value in
                    let smoothed = PinSpringBoardPhysics.smoothVelocity(
                        instantaneous: value.velocity,
                        previous: coordinator.smoothedVelocity
                    )
                    coordinator.smoothedVelocity = .zero
                    let targetCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.46)
                    if PinSpringBoardPhysics.shouldCommitOpen(
                        startY: rest.y,
                        currentY: value.location.y,
                        targetY: targetCenter.y,
                        velocityY: smoothed.height
                    ) {
                        let openTarget = composerTargetMetrics(in: size)
                        let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                            from: coordinator.animatedMetrics.center,
                            to: openTarget.center,
                            velocity: smoothed,
                            reduceMotion: reduceMotion
                        )
                        HapticsManager.shared.boundarySnap()
                        withAnimation(spring) {
                            coordinator.mode = .composing
                            coordinator.animatedMetrics = openTarget
                        }
                    } else {
                        coordinator.closeAndReset(reduceMotion: reduceMotion)
                    }
                }
        )
        .help("Click or drag up to pin a thought, link, or photo (⌘N)")
    }

    @ViewBuilder
    private func activeBubbleContent(bubbleSize: CGSize, cornerRadius: CGFloat, canvasSize: CGSize) -> some View {
        switch coordinator.mode {
        case .resting, .draggingUp:
            ZStack {
                Image(systemName: "pin.fill")
                    .font(.system(size: min(18, bubbleSize.width * 0.36), weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .pickingMedia:
            MacPinMediaCameraBubble(
                attachments: $coordinator.draftAttachments,
                resolvedAccent: resolvedAccent,
                onAccentForeground: onAccentForeground,
                cornerRadius: cornerRadius,
                meniscusIntensity: reduceMotion ? 0 : 0.42,
                sloshVelocity: coordinator.sloshVelocity,
                onDone: {
                    morphBackToComposer(in: canvasSize)
                }
            )

        case .composing, .draggingToLaunch, .launching:
            ZStack {
                // Pure SwiftUI visual interior refracted by `pinInteriorMeniscus`
                pureSwiftUIVisuals
                    .padding(16)
                    .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)
                    .compositingGroup()
                    .modifier(MacPureSwiftUIMeniscusModifier(
                        size: bubbleSize,
                        cornerRadius: cornerRadius,
                        intensity: reduceMotion ? 0 : 0.40,
                        sloshVelocity: coordinator.sloshVelocity
                    ))

                // Transparent input + hit targets seated outside `.layerEffect`
                if coordinator.mode == .composing {
                    interactiveMacControlsOverlay(in: canvasSize)
                        .padding(16)
                        .frame(width: bubbleSize.width, height: bubbleSize.height, alignment: .topLeading)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .simultaneousGesture(composerDragGesture(in: canvasSize))
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isTextFocused = true
                }
            }
            .onExitCommand {
                coordinator.closeAndReset(reduceMotion: reduceMotion)
            }
            .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in
                handleDroppedProviders(providers)
                return true
            }
        }
    }

    private var pureSwiftUIVisuals: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !coordinator.draftAttachments.isEmpty {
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
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .frame(height: 70)
                .allowsHitTesting(false)
            }

            if let domain = coordinator.detectedLinkDomain {
                HStack(spacing: 5) {
                    Image(systemName: "link")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(resolvedAccent)
                    Text(domain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            }

            ZStack(alignment: .topLeading) {
                if coordinator.draftText.isEmpty {
                    Text(coordinator.draftAttachments.isEmpty ? "Pin a thought, link, or drop photos…" : "Add a note or swipe up / ⌘↩ to pin…")
                        .font(.system(size: 15.5))
                        .foregroundStyle(.secondary.opacity(0.75))
                        .padding(.top, 4)
                } else {
                    Text(coordinator.draftText)
                        .font(.system(size: 15.5))
                        .foregroundStyle(.primary)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }

            Spacer(minLength: 0)

            if coordinator.mode != .launching {
                HStack(spacing: 10) {
                    Spacer()

                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.09))
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(width: 34, height: 34)

                    if coordinator.hasReadyContent {
                        ZStack {
                            Circle()
                                .fill(resolvedAccent)
                            Image(systemName: "checkmark")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(onAccentForeground)
                        }
                        .frame(width: 34, height: 34)
                        .transition(.scale(scale: 0.65).combined(with: .opacity))
                    }
                }
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: coordinator.hasReadyContent)
    }

    private func interactiveMacControlsOverlay(in canvasSize: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if !coordinator.draftAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coordinator.draftAttachments) { att in
                            ZStack(alignment: .topTrailing) {
                                Color.clear.frame(width: 68, height: 68)
                                Button {
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        coordinator.draftAttachments.removeAll { $0.id == att.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Circle().fill(.black.opacity(0.68)))
                                        .padding(3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(height: 70)
            }

            if coordinator.detectedLinkDomain != nil {
                Color.clear.frame(height: 22)
            }

            TextField("", text: $coordinator.draftText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15.5))
                .foregroundStyle(.clear)
                .focused($isTextFocused)
                .lineLimit(2...6)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Spacer()

                Button {
                    HapticsManager.shared.tap()
                    let mediaMetrics = mediaTargetMetrics(in: canvasSize)
                    let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
                        from: coordinator.animatedMetrics.center,
                        to: mediaMetrics.center,
                        velocity: CGSize(width: 0, height: -300),
                        reduceMotion: reduceMotion
                    )
                    withAnimation(spring) {
                        coordinator.mode = .pickingMedia
                        coordinator.animatedMetrics = mediaMetrics
                    }
                } label: {
                    Color.clear
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: 34, height: 34)
                .help("Camera & Photos")

                if coordinator.hasReadyContent {
                    Button {
                        launchPinOntoBoard(in: canvasSize, releaseVelocity: CGSize(width: 0, height: -900))
                    } label: {
                        Color.clear
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: 34, height: 34)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Pin to Board (⌘↩ or swipe up)")
                }
            }
        }
    }

    private func composerTargetMetrics(in size: CGSize) -> PinBubbleLensMetrics {
        let extraMedia: Double = coordinator.draftAttachments.isEmpty ? 0 : 78
        let extraLink: Double = coordinator.detectedLinkDomain == nil ? 0 : 28
        let lineBreaks = Double(min(5, coordinator.draftText.components(separatedBy: "\n").count - 1))
        let textExtra = max(lineBreaks * 20.0, Double(min(100, coordinator.draftText.count / 42 * 20)))
        let totalH = min(380.0, 144.0 + extraMedia + extraLink + textExtra)
        return PinBubbleLensMetrics(
            x: Double(size.width * 0.5),
            y: Double(size.height * 0.46),
            halfW: 215,
            halfH: totalH * 0.5,
            cornerRadius: 32,
            power: 0.72,
            dispersion: 0.46,
            backdropBlur: 6.0
        )
    }

    private func mediaTargetMetrics(in size: CGSize) -> PinBubbleLensMetrics {
        PinBubbleLensMetrics(
            x: Double(size.width * 0.5),
            y: Double(size.height * 0.46),
            halfW: 210,
            halfH: 205,
            cornerRadius: 34,
            power: 0.78,
            dispersion: 0.52,
            backdropBlur: 7.0
        )
    }

    private func morphBackToComposer(in size: CGSize) {
        let target = composerTargetMetrics(in: size)
        let (spring, _) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: coordinator.animatedMetrics.center,
            to: target.center,
            velocity: CGSize(width: 0, height: 220),
            reduceMotion: reduceMotion
        )
        withAnimation(spring) {
            coordinator.mode = .composing
            coordinator.animatedMetrics = target
        }
    }

    private func composerDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard coordinator.mode == .composing || coordinator.mode == .draggingToLaunch else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) * 0.80 || coordinator.mode == .draggingToLaunch else { return }

                if coordinator.mode == .composing {
                    coordinator.mode = .draggingToLaunch
                }
                let smoothed = PinSpringBoardPhysics.smoothVelocity(
                    instantaneous: value.velocity,
                    previous: coordinator.smoothedVelocity
                )
                coordinator.smoothedVelocity = smoothed
                coordinator.sloshVelocity = min(max(Double(smoothed.height) / 1400.0, -1.0), 1.0)
                let base = composerTargetMetrics(in: size)
                withAnimation(.interactiveSpring(response: 0.12, dampingFraction: 0.88)) {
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
                    previous: coordinator.smoothedVelocity
                )
                coordinator.smoothedVelocity = .zero
                coordinator.sloshVelocity = 0

                if PinSpringBoardPhysics.shouldCommitLaunch(translationY: value.translation.height, velocityY: smoothed.height) && coordinator.hasReadyContent {
                    launchPinOntoBoard(in: size, releaseVelocity: smoothed)
                } else if value.translation.height > 64 {
                    coordinator.closeAndReset(reduceMotion: reduceMotion)
                } else {
                    morphBackToComposer(in: size)
                }
            }
    }

    private func launchPinOntoBoard(in size: CGSize, releaseVelocity: CGSize) {
        guard coordinator.hasReadyContent else { return }
        HapticsManager.shared.boundarySnap()
        let created = store.createPin(text: coordinator.draftText, attachments: coordinator.draftAttachments)
        coordinator.inFlightPinId = created.id

        let slot = coordinator.topLeftSlotRect
        let estH: CGFloat = {
            if let first = coordinator.draftAttachments.first {
                return min(260, max(110, slot.width / CGFloat(first.aspectRatio)))
            }
            return 124
        }()
        let landCenter = CGPoint(x: slot.midX, y: slot.minY + estH * 0.5)
        let landMetrics = PinBubbleLensMetrics(
            x: Double(landCenter.x),
            y: Double(landCenter.y),
            halfW: Double(slot.width * 0.5),
            halfH: Double(estH * 0.5),
            cornerRadius: 16,
            power: 0.16,
            dispersion: 0.12,
            backdropBlur: 0
        )

        let (spring, speedNorm) = PinSpringBoardPhysics.velocityCoupledSpring(
            from: coordinator.animatedMetrics.center,
            to: landCenter,
            velocity: releaseVelocity,
            reduceMotion: reduceMotion
        )
        withAnimation(spring) {
            coordinator.mode = .launching
            coordinator.animatedMetrics = landMetrics
        }

        coordinator.scheduleAfter(reduceMotion ? 0.16 : (0.36 - 0.08 * speedNorm)) {
            withAnimation(.easeOut(duration: 0.12)) {
                coordinator.inFlightPinId = nil
            }
            var noAnim = Transaction()
            noAnim.disablesAnimations = true
            withTransaction(noAnim) {
                coordinator.draftText = ""
                coordinator.draftAttachments = []
                coordinator.mode = .resting
                coordinator.animatedMetrics = coordinator.restingMetrics(in: size)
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
}
