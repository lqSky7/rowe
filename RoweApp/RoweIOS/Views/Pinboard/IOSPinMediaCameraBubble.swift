import AVFoundation
import CoreImage
import Photos
import PhotosUI
import SwiftUI
import UIKit
import RoweCore

// MARK: - Image Compression, Pre-Decoding & Dominant Hex Sampling

enum PinImageEncoder {
    static func makeAttachment(from image: UIImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.74) -> PinMediaAttachment? {
        let normalized = normalizeOrientation(image)
        let size = normalized.size
        guard size.width > 0, size.height > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(size.width, size.height))
        let targetSize = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            normalized.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        guard let jpegData = resized.jpegData(compressionQuality: quality) else { return nil }
        let hex = sampleDominantHex(from: resized)
        let att = PinMediaAttachment(
            imageBase64: jpegData.base64EncodedString(),
            width: Int(targetSize.width),
            height: Int(targetSize.height),
            dominantHex: hex
        )
        if let cg = resized.cgImage {
            PinDecodedImageCache.shared.store(cg, id: att.id, maxPixel: 960)
            PinDecodedImageCache.shared.store(cg, id: att.id, maxPixel: 320)
        }
        return att
    }

    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func sampleDominantHex(from image: UIImage) -> String? {
        guard let cgImage = image.cgImage else { return nil }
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

// MARK: - Camera & Photos Permission Manager (Proactive Preflight)

@MainActor
@Observable
final class PinMediaPermissionManager {
    static let shared = PinMediaPermissionManager()

    var cameraStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    var photoStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    func refreshStatuses() {
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func prefetchPermissionsIfNeeded() async {
        _ = await requestPhotosIfNeeded()
        _ = await requestCameraIfNeeded()
    }

    func requestCameraIfNeeded() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .video)
        cameraStatus = current
        if current == .authorized { return true }
        if current == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraStatus = granted ? .authorized : .denied
            return granted
        }
        return false
    }

    func requestPhotosIfNeeded() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photoStatus = current
        if current == .authorized || current == .limited { return true }
        if current == .notDetermined {
            let updated = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            photoStatus = updated
            return updated == .authorized || updated == .limited
        }
        return false
    }
}

// MARK: - Pure-SwiftUI Metal-Safe Live Camera Stream (Zero UIViewRepresentable -> Zero Yellow Shader Error!)

final class PinLiveCameraController: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.rowe.pinboard.camera", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.rowe.pinboard.camera.frames", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var isConfigured = false
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var captureCompletion: ((UIImage?) -> Void)?

    var onPreviewFrame: (@Sendable (CGImage) -> Void)?

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession()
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

    func capturePhoto(completion: @escaping @Sendable (UIImage?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured, self.session.isRunning else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.captureCompletion = completion
            let settings = AVCapturePhotoSettings()
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            if let conn = videoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if conn.isVideoRotationAngleSupported(90) {
                        conn.videoRotationAngle = 90
                    }
                }
            }
        }
        isConfigured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        // Smooth 30fps live preview inside the glass grid (< 0.4ms GPU downsample)
        guard now - lastFrameTimestamp >= (1.0 / 30.0) else { return }
        lastFrameTimestamp = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImg.extent
        guard extent.width > 1, extent.height > 1 else { return }

        // Center-crop square & scale to ~280px so the tile renders with zero wasted memory
        let side = min(extent.width, extent.height)
        let cropRect = CGRect(
            x: extent.midX - side * 0.5,
            y: extent.midY - side * 0.5,
            width: side,
            height: side
        )
        let scale = min(1.0, 280.0 / side)
        let cropped = ciImg
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY).scaledBy(x: scale, y: scale))
        let outRect = CGRect(x: 0, y: 0, width: (side * scale).rounded(), height: (side * scale).rounded())
        guard let cgImg = ciContext.createCGImage(cropped, from: outRect) else { return }
        onPreviewFrame?(cgImg)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let handler = captureCompletion
        captureCompletion = nil
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            DispatchQueue.main.async { handler?(nil) }
            return
        }
        DispatchQueue.main.async { handler?(image) }
    }
}

// MARK: - Recent Photos Loader (PHCachingImageManager w/ Prepared Bitmaps)

@MainActor
@Observable
final class PinRecentPhotosModel {
    struct AssetItem: Identifiable {
        let id: String
        let asset: PHAsset
    }

    var assets: [AssetItem] = []
    var thumbnails: [String: UIImage] = [:]
    private let imageManager = PHCachingImageManager()

    func loadRecentPhotos(limit: Int = 54) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var items: [AssetItem] = []
        items.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in
            items.append(AssetItem(id: asset.localIdentifier, asset: asset))
        }
        self.assets = items

        let thumbSize = CGSize(width: 260, height: 260)
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .opportunistic
        reqOpts.resizeMode = .fast
        reqOpts.isNetworkAccessAllowed = true

        imageManager.startCachingImages(
            for: items.map(\.asset),
            targetSize: thumbSize,
            contentMode: .aspectFill,
            options: reqOpts
        )

        for item in items {
            let assetId = item.id
            imageManager.requestImage(
                for: item.asset,
                targetSize: thumbSize,
                contentMode: .aspectFill,
                options: reqOpts
            ) { [weak self] img, _ in
                guard let img else { return }
                let prepared = img.preparingForDisplay() ?? img
                Task { @MainActor [weak self] in
                    self?.thumbnails[assetId] = prepared
                }
            }
        }
    }

    func loadFullAttachment(for asset: PHAsset) async -> PinMediaAttachment? {
        await withCheckedContinuation { continuation in
            let reqOpts = PHImageRequestOptions()
            reqOpts.deliveryMode = .highQualityFormat
            reqOpts.resizeMode = .fast
            reqOpts.isNetworkAccessAllowed = true
            var resumed = false
            imageManager.requestImage(
                for: asset,
                targetSize: CGSize(width: 1280, height: 1280),
                contentMode: .aspectFit,
                options: reqOpts
            ) { img, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !isDegraded, !resumed else { return }
                resumed = true
                if let img {
                    let encoded = PinImageEncoder.makeAttachment(from: img)
                    continuation.resume(returning: encoded)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Full Edge-to-Edge Refracting Camera + Photos Inside the Same Bubble

struct IOSPinMediaCameraBubble: View {
    @Binding var attachments: [PinMediaAttachment]
    let resolvedAccent: Color
    let onAccentForeground: Color
    let cornerRadius: CGFloat
    let meniscusIntensity: Double
    let sloshVelocity: Double
    var onDone: () -> Void

    @State private var permissions = PinMediaPermissionManager.shared
    @State private var photosModel = PinRecentPhotosModel()
    @State private var cameraController = PinLiveCameraController()
    @State private var livePreviewCGImage: CGImage? = nil
    @State private var selectedAssetIds: [String] = []
    @State private var fullLibraryItems: [PhotosPickerItem] = []
    @State private var isImporting: Bool = false
    @State private var isCapturingShutter: Bool = false
    @State private var hasClipboardImage: Bool = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // Full edge-to-edge (0pt inset) pure-SwiftUI Camera + Photo Grid refracted by pinInteriorMeniscus!
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 2) {
                        cameraTile
                        if hasClipboardImage {
                            clipboardTile
                        }
                        ForEach(photosModel.assets) { item in
                            photoCell(for: item)
                        }
                    }
                    .padding(.bottom, 58)
                }
                .scrollIndicators(.hidden)
                .compositingGroup()
                .modifier(PureSwiftUIMeniscusEffect(
                    size: geo.size,
                    cornerRadius: cornerRadius,
                    intensity: meniscusIntensity,
                    sloshVelocity: sloshVelocity
                ))

                bottomControlsBar
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task {
            hasClipboardImage = UIPasteboard.general.hasImages
            cameraController.onPreviewFrame = { cgImg in
                Task { @MainActor in
                    livePreviewCGImage = cgImg
                }
            }
            let camOK = await permissions.requestCameraIfNeeded()
            if camOK {
                cameraController.start()
            }
            let photosOK = await permissions.requestPhotosIfNeeded()
            if photosOK {
                photosModel.loadRecentPhotos()
            }
        }
        .onChange(of: fullLibraryItems) { _, items in
            guard !items.isEmpty else { return }
            isImporting = true
            Task { @MainActor in
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImg = UIImage(data: data),
                       let att = PinImageEncoder.makeAttachment(from: uiImg) {
                        attachments.append(att)
                    }
                }
                fullLibraryItems = []
                isImporting = false
                IOSHaptics.shared.playPinTickArmed()
                onDone()
            }
        }
        .onDisappear {
            cameraController.onPreviewFrame = nil
            cameraController.stop()
        }
    }

    private var cameraTile: some View {
        ZStack {
            if permissions.cameraStatus == .authorized {
                if let cgImg = livePreviewCGImage {
                    Image(decorative: cgImg, scale: 1.0, orientation: .up)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.black.opacity(0.75)
                    Image(systemName: "camera.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }

                VStack {
                    Spacer()
                    Circle()
                        .fill(.white.opacity(isCapturingShutter ? 0.50 : 0.94))
                        .frame(width: 30, height: 30)
                        .overlay(
                            Circle()
                                .stroke(.black.opacity(0.28), lineWidth: 1.6)
                                .padding(3)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                        .padding(.bottom, 8)
                }
            } else if permissions.cameraStatus == .denied || permissions.cameraStatus == .restricted {
                Color.primary.opacity(0.09)
                VStack(spacing: 4) {
                    Image(systemName: "camera.badge.ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Allow Camera")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            } else {
                Color.primary.opacity(0.08)
                VStack(spacing: 4) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Camera")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            if permissions.cameraStatus == .denied || permissions.cameraStatus == .restricted {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                return
            }
            guard permissions.cameraStatus == .authorized, !isCapturingShutter else { return }
            isCapturingShutter = true
            IOSHaptics.shared.snap()
            cameraController.capturePhoto { captured in
                Task { @MainActor in
                    isCapturingShutter = false
                    if let captured, let att = PinImageEncoder.makeAttachment(from: captured) {
                        attachments.append(att)
                        IOSHaptics.shared.playPinTickArmed()
                        onDone()
                    }
                }
            }
        }
    }

    private var clipboardTile: some View {
        ZStack {
            Color.primary.opacity(0.10)
            VStack(spacing: 4) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Paste")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            if let img = UIPasteboard.general.image, let att = PinImageEncoder.makeAttachment(from: img) {
                attachments.append(att)
                IOSHaptics.shared.playPinTickArmed()
                onDone()
            }
        }
    }

    private func photoCell(for item: PinRecentPhotosModel.AssetItem) -> some View {
        let selectionIndex = selectedAssetIds.firstIndex(of: item.id)
        let isSelected = selectionIndex != nil
        return ZStack(alignment: .topTrailing) {
            if let thumb = photosModel.thumbnails[item.id] {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            } else {
                Color.primary.opacity(0.07)
            }

            if isSelected {
                Color.black.opacity(0.16)
            }

            if let idx = selectionIndex {
                Text("\(idx + 1)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(onAccentForeground)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(resolvedAccent))
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                    .padding(6)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            IOSHaptics.shared.toggle()
            if let idx = selectedAssetIds.firstIndex(of: item.id) {
                selectedAssetIds.remove(at: idx)
            } else {
                selectedAssetIds.append(item.id)
            }
        }
    }

    private var bottomControlsBar: some View {
        HStack(spacing: 10) {
            PhotosPicker(
                selection: $fullLibraryItems,
                maxSelectionCount: 12,
                matching: .images
            ) {
                HStack(spacing: 5) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Albums")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
            }

            Spacer()

            Button {
                confirmSelectedPhotos()
            } label: {
                HStack(spacing: 5) {
                    if isImporting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                        if !selectedAssetIds.isEmpty {
                            Text("\(selectedAssetIds.count)")
                                .font(.system(size: 13, weight: .bold))
                        }
                    }
                }
                .foregroundStyle(onAccentForeground)
                .padding(.horizontal, selectedAssetIds.isEmpty ? 12 : 14)
                .frame(height: 38)
                .background(Capsule().fill(resolvedAccent))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            }
            .buttonStyle(RowePressScaleStyle())
            .disabled(isImporting)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func confirmSelectedPhotos() {
        guard !selectedAssetIds.isEmpty else {
            IOSHaptics.shared.tap()
            onDone()
            return
        }
        isImporting = true
        let chosenAssets = selectedAssetIds.compactMap { id in
            photosModel.assets.first(where: { $0.id == id })?.asset
        }
        Task { @MainActor in
            for asset in chosenAssets {
                if let att = await photosModel.loadFullAttachment(for: asset) {
                    attachments.append(att)
                }
            }
            isImporting = false
            IOSHaptics.shared.playPinTickArmed()
            onDone()
        }
    }
}

/// Applies `ShaderLibrary.pinInteriorMeniscus` ONLY to 100% pure-SwiftUI subtrees (zero UIViewRepresentable).
struct PureSwiftUIMeniscusEffect: ViewModifier {
    let size: CGSize
    let cornerRadius: CGFloat
    let intensity: Double
    let sloshVelocity: Double

    @ViewBuilder
    func body(content: Content) -> some View {
        if intensity > 0.005, size.width > 20, size.height > 20 {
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
