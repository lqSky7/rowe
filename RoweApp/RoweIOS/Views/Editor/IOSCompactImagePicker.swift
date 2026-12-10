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

/// Compact Liquid Glass inline PhotosPicker popover with seamless expand-to-full-screen cover,
/// modeled directly after the user's CompactImagePicker design.
struct IOSCompactImagePicker<Label: View, S: InsettableShape>: View {
    var maxWidth: CGFloat = 320
    var clipShape: S
    @Binding var isPresented: Bool
    @ViewBuilder var label: Label
    var onSelection: (PhotosPickerItem) -> Void

    @State private var selection: PhotosPickerItem?
    @State private var expandPicker: Bool = false
    @Namespace private var namespace

    var body: some View {
        label
            .clipShape(clipShape)
            .matchedTransitionSource(id: "P_SOURCE", in: namespace)
            .roweIOSGlass(in: clipShape, interactive: true)
            .popover(isPresented: $isPresented) {
                inlinePickerContent
                    .presentationCompactAdaptation(.popover)
                    .frame(width: maxWidth, height: 256)
                    .overlay(alignment: .topTrailing) {
                        expandButton
                            .padding(10)
                    }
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
                }
            }
            .onChange(of: selection) { _, newValue in
                guard let newValue else { return }
                onSelection(newValue)
                selection = nil
                expandPicker = false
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
    private var expandButton: some View {
        let btn = Button {
            IOSHaptics.shared.tap()
            expandPicker.toggle()
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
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

enum IOSImageEncoding {
    static func compressToBase64(_ image: UIImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.75) -> String? {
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
