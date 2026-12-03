import AVFoundation
import Photos
import SwiftUI
import UIKit
import RoweCore

// MARK: - Image Compression & Dominant Hex Sampling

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
        return PinMediaAttachment(
            imageBase64: jpegData.base64EncodedString(),
            width: Int(targetSize.width),
            height: Int(targetSize.height),
            dominantHex: hex
        )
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

// MARK: - Camera & Photos Permission Manager

@MainActor
@Observable
final class PinMediaPermissionManager {
    var cameraStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    var photoStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    func refreshStatuses() {
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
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

// MARK: - Background-Queued Live Camera Session

final class PinLiveCameraController: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.rowe.pinboard.camera", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private var isConfigured = false
    private var captureCompletion: ((UIImage?) -> Void)?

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
              session.canAddInput(input),
              session.canAddOutput(photoOutput) else {
            return
        }
        session.addInput(input)
        session.addOutput(photoOutput)
        isConfigured = true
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

private struct PinCameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: - Recent Photos Loader (PHCachingImageManager)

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

    func loadRecentPhotos(limit: Int = 48) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        let fetched = PHAsset.fetchAssets(with: .image, options: options)
        var items: [AssetItem] = []
        fetched.enumerateObjects { asset, _, _ in
            items.append(AssetItem(id: asset.localIdentifier, asset: asset))
        }
        self.assets = items

        let thumbSize = CGSize(width: 240, height: 240)
        let reqOpts = PHImageRequestOptions()
        reqOpts.deliveryMode = .opportunistic
        reqOpts.resizeMode = .fast
        reqOpts.isNetworkAccessAllowed = true

        for item in items {
            let assetId = item.id
            imageManager.requestImage(
                for: item.asset,
                targetSize: thumbSize,
                contentMode: .aspectFill,
                options: reqOpts
            ) { [weak self] img, _ in
                guard let img else { return }
                Task { @MainActor [weak self] in
                    self?.thumbnails[assetId] = img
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
                    continuation.resume(returning: PinImageEncoder.makeAttachment(from: img))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Edge-to-Edge Live Camera + Photos Grid Inside Morphed Bubble

struct IOSPinMediaCameraBubble: View {
    @Binding var attachments: [PinMediaAttachment]
    var onDone: () -> Void

    @State private var permissions = PinMediaPermissionManager()
    @State private var photosModel = PinRecentPhotosModel()
    @State private var cameraController = PinLiveCameraController()
    @State private var selectedAssetIds: [String] = []
    @State private var isImporting: Bool = false
    @State private var isCapturingShutter: Bool = false
    @State private var hasClipboardImage: Bool = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 4) {
                    cameraTile
                    if hasClipboardImage {
                        clipboardTile
                    }
                    ForEach(photosModel.assets) { item in
                        photoCell(for: item)
                    }
                }
                .padding(6)
                .padding(.bottom, 54)
            }
            .scrollIndicators(.hidden)

            bottomOverlayBar
        }
        .task {
            hasClipboardImage = UIPasteboard.general.hasImages
            let camOK = await permissions.requestCameraIfNeeded()
            if camOK {
                cameraController.start()
            }
            let photosOK = await permissions.requestPhotosIfNeeded()
            if photosOK {
                photosModel.loadRecentPhotos()
            }
        }
        .onDisappear {
            cameraController.stop()
        }
    }

    private var cameraTile: some View {
        ZStack {
            if permissions.cameraStatus == .authorized {
                PinCameraPreviewRepresentable(session: cameraController.session)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Circle()
                            .fill(.white.opacity(isCapturingShutter ? 0.55 : 0.92))
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .stroke(.black.opacity(0.25), lineWidth: 1.5)
                                    .padding(3)
                            )
                        Spacer()
                    }
                    .padding(.bottom, 8)
                }
            } else {
                Color.primary.opacity(0.08)
                VStack(spacing: 4) {
                    Image(systemName: "camera")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Camera")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            guard permissions.cameraStatus == .authorized, !isCapturingShutter else { return }
            isCapturingShutter = true
            IOSHaptics.shared.snap()
            cameraController.capturePhoto { captured in
                Task { @MainActor in
                    isCapturingShutter = false
                    if let captured, let att = PinImageEncoder.makeAttachment(from: captured) {
                        attachments.append(att)
                        IOSHaptics.shared.playPinTickArmed()
                    }
                }
            }
        }
    }

    private var clipboardTile: some View {
        ZStack {
            Color.primary.opacity(0.08)
            VStack(spacing: 4) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Paste")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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

            if let idx = selectionIndex {
                Text("\(idx + 1)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.accentColor))
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                    .padding(5)
            }
        }
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            IOSHaptics.shared.toggle()
            if let idx = selectedAssetIds.firstIndex(of: item.id) {
                selectedAssetIds.remove(at: idx)
            } else {
                selectedAssetIds.append(item.id)
            }
        }
    }

    private var bottomOverlayBar: some View {
        HStack(spacing: 10) {
            Button {
                IOSHaptics.shared.tap()
                onDone()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(RowePressScaleStyle())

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
                .foregroundStyle(.white)
                .padding(.horizontal, selectedAssetIds.isEmpty ? 11 : 14)
                .frame(height: 36)
                .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(RowePressScaleStyle())
            .disabled(isImporting)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func confirmSelectedPhotos() {
        guard !selectedAssetIds.isEmpty else {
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
