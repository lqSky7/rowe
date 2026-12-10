import PhotosUI
import SwiftUI
import UIKit
import RoweCore

private enum IOSQuickAddPinMode: Equatable {
    case compose
    case photoPicker
}

/// Standard floating Liquid Glass Pinboard Composer matching `IOSQuickAddTaskCard`:
/// - Takes text, links, and multi-photo input
/// - Morphs smoothly into an edge-to-edge inline `PhotosPicker` (matching `IOSCompactImagePicker`)
/// - Swipe-down or × dismisses cleanly
struct IOSQuickAddPinCard: View {
    @Environment(\.colorScheme) private var systemColorScheme
    @Bindable var store: WorkspaceStore
    var immediateFocus: Bool = true
    var onClose: () -> Void

    @State private var text: String = ""
    @State private var attachments: [PinMediaAttachment] = []
    @State private var mode: IOSQuickAddPinMode = .compose
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var expandPhotoPicker: Bool = false
    @State private var undoStack: [String] = []
    @State private var redoStack: [String] = []
    @State private var isApplyingHistory = false
    @FocusState private var isFocused: Bool
    @Namespace private var photoExpandNS

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private var isDarkMode: Bool {
        switch store.settings.appearanceMode {
        case .system: systemColorScheme == .dark
        case .light: false
        case .dark: true
        }
    }

    private var resolvedAccent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: isDarkMode))
    }

    private var hasReadyContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        ZStack {
            composeContent
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 16)
                .opacity(mode == .compose ? 1 : 0)
                .allowsHitTesting(mode == .compose)
                .accessibilityHidden(mode != .compose)

            if mode == .photoPicker {
                edgeToEdgePhotoPickerContent
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.84), value: mode)
        .fullScreenCover(isPresented: $expandPhotoPicker) {
            NavigationStack {
                PhotosPicker(
                    "",
                    selection: $selectedPhotoItems,
                    maxSelectionCount: 8,
                    matching: .images,
                    photoLibrary: .shared()
                )
                .photosPickerStyle(.inline)
                .navigationTitle("Photos")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { expandPhotoPicker = false }
                    }
                }
            }
            .navigationTransition(.zoom(sourceID: "pin-photo-expand", in: photoExpandNS))
        }
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let picked = newItems
            selectedPhotoItems = []
            Task {
                var added: [PinMediaAttachment] = []
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data),
                       let att = PinImageEncoder.makeAttachment(from: img) {
                        added.append(att)
                    }
                }
                guard !added.isEmpty else { return }
                await MainActor.run {
                    IOSHaptics.shared.tap()
                    attachments.append(contentsOf: added)
                    expandPhotoPicker = false
                    switchMode(to: .compose, refocusWhenCompose: true)
                }
            }
        }
        .onAppear {
            if immediateFocus && mode == .compose {
                isFocused = true
            }
        }
    }

    // MARK: - Mode 1: Standard Text + Image Pin Composer

    private var composeContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 13.5))
                        .foregroundStyle(resolvedAccent)
                    Text("New Pin")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    IOSHaptics.shared.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(RowePressScaleStyle())
            }

            TextField("Pin a thought, link, or photo…", text: $text, axis: .vertical)
                .focused($isFocused)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1...5)
                .submitLabel(.done)
                .onSubmit { saveAndClose() }
                .onChange(of: text) { oldValue, newValue in
                    guard !isApplyingHistory, oldValue != newValue else { return }
                    undoStack.append(oldValue)
                    if undoStack.count > 40 { undoStack.removeFirst() }
                    redoStack.removeAll()
                }

            if !attachments.isEmpty {
                attachedPhotosStrip
            }

            composerToolbar
        }
    }

    private var attachedPhotosStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { att in
                    ZStack(alignment: .topTrailing) {
                        PinCachedCGImageView(
                            attachmentId: "quick-pin-thumb-\(att.id)",
                            base64: att.imageBase64,
                            dominantHex: att.dominantHex,
                            maxPixel: 200,
                            contentMode: .fill
                        )
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            IOSHaptics.shared.tap()
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                attachments.removeAll { $0.id == att.id }
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(.black.opacity(0.68)))
                        }
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(height: 68)
    }

    private var composerToolbar: some View {
        HStack(spacing: 10) {
            Button {
                IOSHaptics.shared.tap()
                switchMode(to: .photoPicker)
            } label: {
                Image(systemName: attachments.isEmpty ? "photo.badge.plus" : "photo.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(attachments.isEmpty ? .secondary : resolvedAccent)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle().fill(attachments.isEmpty ? Color.primary.opacity(0.06) : resolvedAccent.opacity(0.15))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(RowePressScaleStyle())

            Button {
                pasteClipboardImage()
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(RowePressScaleStyle())

            Button {
                guard let prev = undoStack.popLast() else { return }
                IOSHaptics.shared.tap()
                isApplyingHistory = true
                redoStack.append(text)
                text = prev
                DispatchQueue.main.async { isApplyingHistory = false }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(undoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                    .frame(width: 28, height: 28)
            }
            .disabled(undoStack.isEmpty)
            .buttonStyle(RowePressScaleStyle())

            Button {
                guard let next = redoStack.popLast() else { return }
                IOSHaptics.shared.tap()
                isApplyingHistory = true
                undoStack.append(text)
                text = next
                DispatchQueue.main.async { isApplyingHistory = false }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(redoStack.isEmpty ? Color.secondary.opacity(0.35) : .primary)
                    .frame(width: 28, height: 28)
            }
            .disabled(redoStack.isEmpty)
            .buttonStyle(RowePressScaleStyle())

            Spacer()

            Button {
                saveAndClose()
            } label: {
                Text("Pin")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(store.settings.accentColor.prefersDarkForeground(isDark: isDarkMode) ? Color.black : .white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(resolvedAccent))
                    .opacity(hasReadyContent ? 1.0 : 0.55)
            }
            .buttonStyle(RowePressScaleStyle())
            .disabled(!hasReadyContent)
        }
    }

    // MARK: - Mode 2: Edge-to-Edge Inline Photo Picker (matching IOSCompactImagePicker)

    private var edgeToEdgePhotoPickerContent: some View {
        PhotosPicker(
            "",
            selection: $selectedPhotoItems,
            maxSelectionCount: 8,
            matching: .images,
            photoLibrary: .shared()
        )
        .photosPickerStyle(.inline)
        .photosPickerDisabledCapabilities(.collectionNavigation)
        .photosPickerAccessoryVisibility(.hidden)
        .frame(maxWidth: .infinity)
        .frame(height: 256)
        .overlay(alignment: .topLeading) {
            overlayCircleButton(systemImage: "chevron.left") {
                IOSHaptics.shared.tap()
                switchMode(to: .compose, refocusWhenCompose: true)
            }
            .padding(10)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                overlayCircleButton(systemImage: "doc.on.clipboard") {
                    pasteClipboardImage()
                    if !attachments.isEmpty {
                        switchMode(to: .compose, refocusWhenCompose: true)
                    }
                }
                overlayCircleButton(systemImage: "arrow.up.left.and.arrow.down.right") {
                    IOSHaptics.shared.tap()
                    expandPhotoPicker = true
                }
                .matchedTransitionSource(id: "pin-photo-expand", in: photoExpandNS)
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private func overlayCircleButton(systemImage: String, action: @escaping () -> Void) -> some View {
        let btn = Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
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

    private func switchMode(to target: IOSQuickAddPinMode, refocusWhenCompose: Bool = false) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.34, dampingFraction: 0.84)) {
            mode = target
        }
        if target == .photoPicker {
            Task { await IOSPhotoLibraryPermission.ensureAuthorized() }
        } else if target == .compose && refocusWhenCompose && !isFocused {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                isFocused = true
            }
        }
    }

    private func pasteClipboardImage() {
        if let img = UIPasteboard.general.image, let att = PinImageEncoder.makeAttachment(from: img) {
            IOSHaptics.shared.tap()
            attachments.append(att)
        } else if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            IOSHaptics.shared.tap()
            if text.isEmpty {
                text = str
            } else {
                text += "\n" + str
            }
        } else {
            IOSHaptics.shared.errorBuzz()
        }
    }

    private func saveAndClose() {
        guard hasReadyContent else { return }
        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
            _ = store.createPin(text: text, attachments: attachments)
        }
        IOSHaptics.shared.taskComplete()
        IOSKeyboard.dismiss()
        onClose()
    }
}
