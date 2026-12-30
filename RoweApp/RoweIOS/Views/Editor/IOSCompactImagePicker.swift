import AVFoundation
import CoreImage
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit

enum IOSPhotoLibraryPermission {
    /// Requests photo library authorization upfront when status is `.notDetermined`
    /// so inline PhotosPicker uses `.shared()` cleanly without repeated system prompts.
    static func ensureAuthorized() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
    }
}

// MARK: - Inline Metal-Safe Live Camera Controller (Pure SwiftUI CGImage Frames + One-Tap Capture)

final class IOSInlineCameraController: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.rowe.inline.camera.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.rowe.inline.camera.frames", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    private var isConfigured = false
    private var currentPosition: AVCaptureDevice.Position = .back
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var captureCompletion: ((UIImage?) -> Void)?

    var onPreviewFrame: (@Sendable (CGImage) -> Void)?

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession(position: self.currentPosition)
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

    func toggleCameraPosition() {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else { return }
            let next: AVCaptureDevice.Position = (self.currentPosition == .back) ? .front : .back
            guard let newDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: next),
                  let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                return
            }
            self.session.beginConfiguration()
            for existing in self.session.inputs {
                self.session.removeInput(existing)
            }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentPosition = next
                self.applyVideoConnectionOrientation(position: next)
            }
            self.session.commitConfiguration()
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
            if let conn = self.photoOutput.connection(with: .video) {
                if #available(iOS 17.0, *) {
                    if conn.isVideoRotationAngleSupported(90) {
                        conn.videoRotationAngle = 90
                    }
                }
                if conn.isVideoMirroringSupported {
                    conn.isVideoMirrored = (self.currentPosition == .front)
                }
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configureSession(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        session.sessionPreset = .photo
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }
        session.addInput(input)
        currentPosition = device.position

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
            applyVideoConnectionOrientation(position: currentPosition)
        }
        isConfigured = true
    }

    private func applyVideoConnectionOrientation(position: AVCaptureDevice.Position) {
        guard let conn = videoOutput.connection(with: .video) else { return }
        if #available(iOS 17.0, *) {
            if conn.isVideoRotationAngleSupported(90) {
                conn.videoRotationAngle = 90
            }
        }
        if conn.isVideoMirroringSupported {
            conn.isVideoMirrored = (position == .front)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrameTimestamp >= (1.0 / 30.0) else { return }
        lastFrameTimestamp = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImg.extent
        guard extent.width > 1, extent.height > 1 else { return }

        let maxSide = max(extent.width, extent.height)
        let scale = min(1.0, 640.0 / maxSide)
        let scaled = ciImg.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let outRect = CGRect(
            x: 0,
            y: 0,
            width: max(1, (extent.width * scale).rounded()),
            height: max(1, (extent.height * scale).rounded())
        )
        guard let cgImg = ciContext.createCGImage(scaled, from: outRect) else { return }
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

// MARK: - Reusable Inline Camera View (Fits Inside Any Small Image Expander)

struct IOSInlineCameraView: View {
    var onCapture: (UIImage) -> Void
    var onBack: () -> Void

    @State private var controller = IOSInlineCameraController()
    @State private var previewFrame: CGImage?
    @State private var permissionDenied: Bool = false
    @State private var isCapturing: Bool = false
    @State private var showShutterFlash: Bool = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if permissionDenied {
                    VStack(spacing: 10) {
                        RoweIcon("camera.fill", size: 24, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.75))
                        Text("Camera Access Required")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Button {
                            IOSHaptics.shared.tap()
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("Open Settings")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(.white))
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let frame = previewFrame {
                    Image(decorative: frame, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    ProgressView()
                        .tint(.white)
                }

                if showShutterFlash {
                    Color.white
                        .opacity(0.85)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .overlay(alignment: .topLeading) {
            inlineCameraIconButton(.back) {
                IOSHaptics.shared.tap()
                controller.stop()
                onBack()
            }
            .padding(10)
        }
        .overlay(alignment: .topTrailing) {
            if !permissionDenied {
                inlineCameraIconButton(.switchCamera) {
                    IOSHaptics.shared.tap()
                    controller.toggleCameraPosition()
                }
                .padding(10)
            }
        }
        .overlay(alignment: .bottom) {
            if !permissionDenied {
                Button {
                    triggerCapture()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(.white, lineWidth: 3)
                            .frame(width: 54, height: 54)
                        Circle()
                            .fill(.white)
                            .frame(width: 44, height: 44)
                            .scaleEffect(isCapturing ? 0.84 : 1.0)
                        if isCapturing {
                            ProgressView()
                                .tint(.black)
                                .scaleEffect(0.8)
                        }
                    }
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                    .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())
                .disabled(isCapturing)
                .padding(.bottom, 14)
                .accessibilityLabel("Capture Photo")
            }
        }
        .onAppear {
            controller.onPreviewFrame = { cg in
                Task { @MainActor in
                    previewFrame = cg
                }
            }
            Task { @MainActor in
                let granted = await PinMediaPermissionManager.shared.requestCameraIfNeeded()
                if granted {
                    permissionDenied = false
                    controller.start()
                } else {
                    permissionDenied = true
                }
            }
        }
        .onDisappear {
            controller.onPreviewFrame = nil
            controller.stop()
        }
    }

    private func triggerCapture() {
        guard !isCapturing else { return }
        isCapturing = true
        IOSHaptics.shared.snap()
        withAnimation(.easeOut(duration: 0.08)) {
            showShutterFlash = true
        }
        controller.capturePhoto { image in
            withAnimation(.easeOut(duration: 0.16)) {
                showShutterFlash = false
            }
            controller.stop()
            isCapturing = false
            if let image {
                onCapture(image)
            } else {
                IOSHaptics.shared.errorBuzz()
            }
        }
    }

    @ViewBuilder
    private func inlineCameraIconButton(_ item: IOSMediaIconAction, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            RoweIcon(item.symbol, size: 13, weight: .semibold)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel(Text(item.title))
        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
        }
    }
}

/// Compact Liquid Glass inline PhotosPicker popover with seamless inline camera & expand-to-full-screen cover,
/// modeled directly after the user's CompactImagePicker design.
struct IOSCompactImagePicker<Label: View, S: InsettableShape>: View {
    var maxWidth: CGFloat = 320
    var clipShape: S
    @Binding var isPresented: Bool
    @ViewBuilder var label: Label
    var onSelection: (PhotosPickerItem) -> Void
    var onCaptureImage: ((UIImage) -> Void)? = nil

    @State private var selection: PhotosPickerItem?
    @State private var expandPicker: Bool = false
    @State private var showInlineCamera: Bool = false
    @Namespace private var namespace

    var body: some View {
        label
            .clipShape(clipShape)
            .matchedTransitionSource(id: "P_SOURCE", in: namespace)
            .roweIOSGlass(in: clipShape, interactive: true)
            .popover(isPresented: $isPresented) {
                Group {
                    if showInlineCamera {
                        IOSInlineCameraView(
                            onCapture: { captured in
                                showInlineCamera = false
                                isPresented = false
                                onCaptureImage?(captured)
                            },
                            onBack: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    showInlineCamera = false
                                }
                            }
                        )
                    } else {
                        inlinePickerContent
                            .overlay(alignment: .topTrailing) {
                                HStack(spacing: 8) {
                                    if onCaptureImage != nil && UIImagePickerController.isSourceTypeAvailable(.camera) {
                                        cameraButton
                                    }
                                    expandButton
                                }
                                .padding(10)
                            }
                    }
                }
                .presentationCompactAdaptation(.popover)
                .frame(width: maxWidth, height: 256)
                .matchedTransitionSource(id: "P_C_SOURCE", in: namespace)
                .navigationTransition(.zoom(sourceID: "P_SOURCE", in: namespace))
                .fullScreenCover(isPresented: $expandPicker) {
                    NavigationStack {
                        PhotosPicker("", selection: $selection, matching: .images, photoLibrary: .shared())
                            .photosPickerStyle(.inline)
                            .navigationTitle("Photos")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("Done") { expandPicker = false }
                                }
                            }
                    }
                    .navigationTransition(.zoom(sourceID: "P_C_SOURCE", in: namespace))
                }
            }
            .onChange(of: isPresented) { _, presented in
                if presented {
                    Task { await IOSPhotoLibraryPermission.ensureAuthorized() }
                } else {
                    showInlineCamera = false
                }
            }
            .onChange(of: selection) { _, newValue in
                guard let newValue else { return }
                onSelection(newValue)
                selection = nil
                expandPicker = false
                showInlineCamera = false
                isPresented = false
            }
    }

    private var inlinePickerContent: some View {
        PhotosPicker("", selection: $selection, matching: .images, photoLibrary: .shared())
            .photosPickerStyle(.inline)
            .photosPickerDisabledCapabilities(.collectionNavigation)
            .photosPickerAccessoryVisibility(.hidden)
    }

    @ViewBuilder
    private var cameraButton: some View {
        let btn = Button {
            IOSHaptics.shared.tap()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                showInlineCamera = true
            }
        } label: {
            RoweIcon("camera.fill", size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .accessibilityLabel("Open camera")

        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
        }
    }

    @ViewBuilder
    private var expandButton: some View {
        let btn = Button {
            IOSHaptics.shared.tap()
            expandPicker.toggle()
        } label: {
            RoweIcon("arrow.up.left.and.arrow.down.right", size: 13, weight: .semibold)
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .accessibilityLabel("Expand photo picker")

        if #available(iOS 26.0, *) {
            btn.buttonStyle(.glass)
        } else {
            btn
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
        }
    }
}

enum IOSImageEncoding {
    nonisolated static func compressDataToBase64(_ data: Data, maxDimension: Int = 1280, quality: CGFloat = 0.75) -> String? {
        if let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return UIImage(cgImage: cg).jpegData(compressionQuality: quality)?.base64EncodedString()
            }
        }
        guard let img = UIImage(data: data) else { return nil }
        return compressToBase64(img, maxDimension: CGFloat(maxDimension), quality: quality)
    }

    nonisolated static func compressToBase64(_ image: UIImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.75) -> String? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let target = CGSize(width: max(1, round(orig.width * scale)), height: max(1, round(orig.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)?.base64EncodedString()
    }
}
