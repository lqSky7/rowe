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
    nonisolated(unsafe) private let imageManager = PHCachingImageManager()

    deinit {
        imageManager.stopCachingImagesForAllAssets()
    }

    func stopCaching() {
        imageManager.stopCachingImagesForAllAssets()
    }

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

// MARK: - Native Camera Sheet (Launched ONLY on Explicit Camera Button Click)

private struct PinSystemCameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: PinSystemCameraPicker
        init(parent: PinSystemCameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onCapture(image)
            } else {
                parent.onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

// MARK: - Full Edge-to-Edge Native Inline Photos Picker + On-Click Camera

struct IOSPinMediaCameraBubble: View {
    @Binding var attachments: [PinMediaAttachment]
    let resolvedAccent: Color
    let onAccentForeground: Color
    let cornerRadius: CGFloat
    let meniscusIntensity: Double
    let sloshVelocity: Double
    var onDone: () -> Void

    @State private var permissions = PinMediaPermissionManager.shared
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var isImporting: Bool = false
    @State private var showSystemCamera: Bool = false
    @State private var hasClipboardImage: Bool = false

    var body: some View {
        ZStack {
            // Native inline PhotosPicker rendered edge-to-edge WITHOUT Metal `.layerEffect`
            // (Metal layerEffect over ScrollView/PhotosPicker causes blank rendering on iOS 26).
            // `.continuous` updates `pickedItems` immediately as photos are tapped so our
            // floating Tick button can confirm multi-photo selection cleanly.
            PhotosPicker(
                "",
                selection: $pickedItems,
                maxSelectionCount: 8,
                selectionBehavior: .continuous,
                matching: .images,
                photoLibrary: .shared()
            )
            .photosPickerStyle(.inline)
            .photosPickerDisabledCapabilities(.collectionNavigation)
            .photosPickerAccessoryVisibility(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            if isImporting {
                ZStack {
                    Color.black.opacity(0.28)
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.15)
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        .overlay(alignment: .topLeading) {
            floatingIconButton(systemImage: "chevron.left") {
                IOSHaptics.shared.tap()
                pickedItems = []
                onDone()
            }
            .padding(10)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                if hasClipboardImage {
                    floatingIconButton(systemImage: "doc.on.clipboard") {
                        if let img = UIPasteboard.general.image,
                           let att = PinImageEncoder.makeAttachment(from: img) {
                            attachments.append(att)
                            IOSHaptics.shared.playPinTickArmed()
                            onDone()
                        }
                    }
                }

                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    floatingIconButton(systemImage: "camera.fill") {
                        IOSHaptics.shared.tap()
                        Task { @MainActor in
                            let granted = await permissions.requestCameraIfNeeded()
                            if granted {
                                showSystemCamera = true
                            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                                await UIApplication.shared.open(url)
                            }
                        }
                    }
                }
            }
            .padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            if !pickedItems.isEmpty && !isImporting {
                Button {
                    confirmSelectedPhotos()
                } label: {
                    HStack(spacing: 5) {
                        RoweIcon("checkmark", size: 14.5, weight: .bold)
                        if pickedItems.count > 1 {
                            Text("\(pickedItems.count)")
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(onAccentForeground)
                    .padding(.horizontal, pickedItems.count > 1 ? 14 : 0)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(RowePressScaleStyle())
                .roweIOSGlassCapsule(interactive: true, tint: resolvedAccent.opacity(0.88))
                .padding(14)
                .transition(.scale(scale: 0.72).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.80), value: pickedItems.count)
        .onAppear {
            hasClipboardImage = UIPasteboard.general.hasImages
        }
        .onChange(of: pickedItems.count) { oldCount, newCount in
            if newCount != oldCount && newCount > 0 {
                IOSHaptics.shared.tap()
            }
        }
        .fullScreenCover(isPresented: $showSystemCamera) {
            PinSystemCameraPicker(
                onCapture: { captured in
                    showSystemCamera = false
                    if let att = PinImageEncoder.makeAttachment(from: captured) {
                        attachments.append(att)
                        IOSHaptics.shared.playPinTickArmed()
                        onDone()
                    }
                },
                onCancel: {
                    showSystemCamera = false
                }
            )
            .ignoresSafeArea()
        }
    }

    private func confirmSelectedPhotos() {
        let itemsToImport = pickedItems
        guard !itemsToImport.isEmpty, !isImporting else { return }
        isImporting = true
        Task { @MainActor in
            for item in itemsToImport {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let uiImg = UIImage(data: data),
                   let att = PinImageEncoder.makeAttachment(from: uiImg) {
                    attachments.append(att)
                }
            }
            pickedItems = []
            isImporting = false
            IOSHaptics.shared.playPinTickArmed()
            onDone()
        }
    }

    @ViewBuilder
    private func floatingIconButton(systemImage: String, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            RoweIcon(systemImage, size: 13.5, weight: .semibold)
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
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
