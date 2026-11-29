import PhotosUI
import SwiftUI
import UIKit
import RoweCore

private enum IOSStyleSheetPage: Equatable {
    case hub
    case textColor
    case font
    case backdrop
    case paper
    case styles
    case separators
}

/// Craft-inspired floating Liquid Glass Style Hub:
/// - Hub grid: Text Color + Font, Cover + Backdrop + Paper, Styles + Separators
/// - Backdrop subview: 4-mode segmented bar, 11 color swatches + rainbow picker, Immersive / Faded effect, Remove Wallpaper
/// - Style Gallery subview: Search (auto-expands detent to .large) + 2-column visual style cards
struct IOSStyleGallerySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    let document: RoweDocument
    @Binding var preferredHeight: CGFloat
    @Binding var selectedDetent: PresentationDetent

    @State private var page: IOSStyleSheetPage = .hub
    @State private var styleSearch: String = ""
    @State private var backdropEffectFaded: Bool = false
    @State private var customColor: Color = .accentColor
    @State private var isSyncingInitialCustomColor: Bool = true
    @State private var pickedCoverItem: PhotosPickerItem?
    @State private var showBackdropPhotoPicker: Bool = false
    @FocusState private var isStyleSearchFocused: Bool

    private var reduceMotion: Bool { store.settings.reduceAnimations }

    private let paletteHexes: [String] = [
        "#F5CBA7", "#F4B400", "#4A90E2", "#1D4ED8", "#00BFA5", "#045D44",
        "#0277BD", "#FF6D00", "#D50000", "#F8BBD0", "#C5B4FF"
    ]

    private let paperHexes: [String] = [
        "#FFFFFF", "#FAF6EE", "#F5EFE6", "#EEF4F8", "#EFF5F0",
        "#1C1E26", "#151C28", "#201C1B", "#18181B", "#12142A"
    ]

    private let washiPatterns: [(id: String, name: String)] = [
        ("peachy_peach", "Peachy"),
        ("groovy_water", "Groovy"),
        ("childhood_clouds", "Clouds"),
        ("botanical_ink", "Botanical"),
        ("sage_linen", "Sage")
    ]

    private var fadedTargetHex: String {
        if let docHex = document.style.documentColorHex {
            return docHex
        }
        return colorScheme == .dark ? "#1C1E26" : "#FFFFFF"
    }

    private func detentHeight(for target: IOSStyleSheetPage) -> CGFloat {
        switch target {
        case .hub: 436
        case .textColor: 236
        case .paper: 236
        case .font: 280
        case .separators: 452
        case .backdrop:
            (document.style.customBackdropBase64 != nil || document.style.coverImageName != nil) ? 444 : 392
        case .styles: 540
        }
    }

    private func navigateTo(_ target: IOSStyleSheetPage) {
        withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
            page = target
            let h = detentHeight(for: target)
            preferredHeight = h
            selectedDetent = .height(h)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch page {
                case .hub:
                    hubGridView
                        .transition(.roweUnblur)
                case .backdrop:
                    backdropEditorView
                        .transition(.roweUnblur)
                case .styles:
                    styleGalleryView
                        .transition(.roweUnblur)
                case .font:
                    fontPickerView
                        .transition(.roweUnblur)
                case .textColor:
                    textColorPickerView
                        .transition(.roweUnblur)
                case .paper:
                    paperPickerView
                        .transition(.roweUnblur)
                case .separators:
                    separatorsPickerView
                        .transition(.roweUnblur)
                }
            }
            .animation(IOSTheme.craftSpring(reduceMotion: reduceMotion), value: page)
        }
        .padding(.top, 14)
        .photosPicker(isPresented: $showBackdropPhotoPicker, selection: $pickedCoverItem, matching: .images)
        .onAppear {
            isSyncingInitialCustomColor = true
            backdropEffectFaded = (document.style.backdropKind == .gradient)
            if let firstHex = document.style.backdropColorsHex.first {
                customColor = Color(hex: firstHex)
            }
            let h = detentHeight(for: page)
            preferredHeight = h
            selectedDetent = .height(h)
            DispatchQueue.main.async {
                isSyncingInitialCustomColor = false
            }
        }
        .onChange(of: customColor) { _, newColor in
            guard !isSyncingInitialCustomColor else { return }
            let hex = Self.hexString(from: newColor)
            let fadeEnd = fadedTargetHex
            store.updateDocumentStyle(docId: document.id) {
                $0.backdropKind = backdropEffectFaded ? .gradient : .solid
                $0.backdropColorsHex = backdropEffectFaded ? [hex, fadeEnd] : [hex]
                $0.coverImageName = nil
                $0.customBackdropBase64 = nil
            }
        }
        .onChange(of: isStyleSearchFocused) { _, focused in
            if focused {
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    selectedDetent = .large
                }
            }
        }
        .onChange(of: styleSearch) { _, query in
            if !query.isEmpty && selectedDetent != .large {
                withAnimation(IOSTheme.craftSpring(reduceMotion: reduceMotion)) {
                    selectedDetent = .large
                }
            }
        }
        .onChange(of: pickedCoverItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let compressed = Self.downscaleAndCompressJPEG(data, maxDimension: 1600, quality: 0.78) {
                    await MainActor.run {
                        store.updateDocumentStyle(docId: document.id) {
                            $0.customBackdropBase64 = compressed.base64EncodedString()
                            $0.coverImageName = nil
                            $0.backdropKind = .sketch
                        }
                        let h = detentHeight(for: page)
                        preferredHeight = h
                    }
                }
            }
        }
    }

    // MARK: - 1. Main Style Hub

    private var hubGridView: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Document Style")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(RowePressScaleStyle())
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 2)

            // Row 1: Text Color (1/3) + Font (2/3)
            HStack(spacing: 12) {
                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.textColor)
                } label: {
                    ZStack(alignment: .bottom) {
                        VStack {
                            Spacer()
                            Text("Text Color")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.85))
                            Spacer()
                        }
                        Image(systemName: "pencil.tip")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(document.style.safeTextColorHex.map(Color.init(hex:)) ?? .primary)
                            .offset(y: 6)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())
                .frame(width: 116)

                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.font)
                } label: {
                    VStack(spacing: 4) {
                        Text(document.style.fontFamily.rawValue)
                            .font(IOSTheme.font(for: .title, family: document.style.fontFamily, isBold: true))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("Font")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())
            }

            // Row 2: Cover + Backdrop + Paper
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickedCoverItem, matching: .images) {
                    VStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.10))
                            .frame(height: 44)
                            .overlay(
                                Image(systemName: document.style.customBackdropBase64 != nil ? "photo.fill" : "photo")
                                    .font(.system(size: 18))
                                    .foregroundStyle(document.style.customBackdropBase64 != nil ? Color.accentColor : .secondary)
                            )
                            .padding(.horizontal, 12)
                        Text("Cover")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.backdrop)
                } label: {
                    VStack(spacing: 8) {
                        Text("Backdrop")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.top, 12)
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(backdropSwatchFill)
                            .frame(height: 62)
                            .padding(.horizontal, 12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 112, alignment: .top)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.paper)
                } label: {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 9) {
                            ForEach(0..<6, id: \.self) { _ in
                                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
                            }
                        }
                        .padding(.top, 30)

                        Text("Paper")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(12)

                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Image(systemName: "doc.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(Color.primary.opacity(0.18))
                                    .padding(10)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())
            }

            // Row 3: Styles (2/3) + Separators (1/3)
            HStack(spacing: 12) {
                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.styles)
                } label: {
                    HStack(alignment: .top) {
                        Text("Styles")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.top, 14)
                            .padding(.leading, 14)
                        Spacer()
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(hex: "#F6C8B8"))
                                .frame(width: 68, height: 84)
                                .rotationEffect(.degrees(7))
                                .offset(x: 16, y: 12)
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(hex: "#D5ECFA"))
                                .frame(width: 68, height: 84)
                                .rotationEffect(.degrees(3))
                                .offset(x: 8, y: 10)
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemBackground))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                                )
                                .overlay(alignment: .topLeading) {
                                    Text(ThemePreset.builtInPresets.first(where: { $0.id == document.style.themeId })?.name ?? "Original")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.primary)
                                        .padding(8)
                                }
                                .frame(width: 72, height: 86)
                                .offset(x: -4, y: 12)
                        }
                        .padding(.trailing, 18)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.separators)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Separators")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.top, 14)
                            .padding(.horizontal, 12)
                        Spacer()
                        VStack(spacing: 8) {
                            Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(Color.primary.opacity(0.35)).frame(height: 1)
                            Rectangle().fill(Color.primary.opacity(0.45)).frame(height: 2)
                            Rectangle().fill(Color.primary.opacity(0.65)).frame(height: 3.5)
                        }
                        .padding(.bottom, 14)
                    }
                    .frame(width: 116, height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
    }

    // MARK: - 2. Backdrop Subview

    private var backdropEditorView: some View {
        let hasWallpaper = document.style.customBackdropBase64 != nil || document.style.coverImageName != nil
        return VStack(alignment: .leading, spacing: 16) {
            subviewHeader("Backdrop", showReset: true) {
                store.updateDocumentStyle(docId: document.id) {
                    $0.backdropKind = .none
                    $0.backdropColorsHex = []
                    $0.coverImageName = nil
                    $0.customBackdropBase64 = nil
                }
                backdropEffectFaded = false
            }

            // Native segmented control: None | Solid | Gradient | Image
            Picker("Backdrop Mode", selection: Binding(
                get: { document.style.backdropKind },
                set: { newKind in
                    IOSHaptics.shared.toggle()
                    if newKind == .sketch {
                        showBackdropPhotoPicker = true
                    } else {
                        backdropEffectFaded = (newKind == .gradient)
                        let fadeEnd = fadedTargetHex
                        store.updateDocumentStyle(docId: document.id) {
                            $0.backdropKind = newKind
                            $0.coverImageName = nil
                            $0.customBackdropBase64 = nil
                            if newKind == .solid {
                                let first = $0.backdropColorsHex.first ?? "#F5CBA7"
                                $0.backdropColorsHex = [first]
                            } else if newKind == .gradient {
                                let first = $0.backdropColorsHex.first ?? "#F5CBA7"
                                $0.backdropColorsHex = [first, fadeEnd]
                            } else if newKind == .none {
                                $0.backdropColorsHex = []
                            }
                        }
                    }
                }
            )) {
                Image(systemName: "circle.slash").tag(BackdropKind.none)
                Image(systemName: "square.inset.filled").tag(BackdropKind.solid)
                Image(systemName: "rectangle.fill.on.rectangle.fill").tag(BackdropKind.gradient)
                Image(systemName: "photo").tag(BackdropKind.sketch)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)

            // 12 color swatches (2 rows x 6 cols, last is rainbow ColorPicker)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                ForEach(paletteHexes, id: \.self) { hex in
                    let isSelected = document.style.backdropColorsHex.first?.uppercased() == hex.uppercased()
                    Button {
                        IOSHaptics.shared.tap()
                        let fadeEnd = fadedTargetHex
                        store.updateDocumentStyle(docId: document.id) {
                            $0.backdropKind = backdropEffectFaded ? .gradient : .solid
                            $0.backdropColorsHex = backdropEffectFaded ? [hex, fadeEnd] : [hex]
                            $0.coverImageName = nil
                            $0.customBackdropBase64 = nil
                        }
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 44, height: 44)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color(uiColor: .systemBackground), lineWidth: isSelected ? 3 : 0)
                                    .padding(3)
                            )
                    }
                    .buttonStyle(RowePressScaleStyle())
                }

                // Rainbow wheel custom picker
                ZStack {
                    Circle()
                        .strokeBorder(
                            AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center),
                            lineWidth: 3.5
                        )
                        .frame(width: 44, height: 44)
                    ColorPicker("", selection: $customColor, supportsOpacity: false)
                        .labelsHidden()
                        .scaleEffect(1.2)
                        .opacity(0.02)
                    Image(systemName: "eyedropper")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .allowsHitTesting(false)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("EFFECT")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    effectPill("Immersive", active: !backdropEffectFaded) {
                        backdropEffectFaded = false
                        let first = document.style.backdropColorsHex.first ?? "#F5CBA7"
                        store.updateDocumentStyle(docId: document.id) {
                            $0.backdropKind = .solid
                            $0.backdropColorsHex = [first]
                            $0.coverImageName = nil
                            $0.customBackdropBase64 = nil
                        }
                    }
                    effectPill("Faded", active: backdropEffectFaded) {
                        backdropEffectFaded = true
                        let first = document.style.backdropColorsHex.first ?? "#F5CBA7"
                        let fadeEnd = fadedTargetHex
                        store.updateDocumentStyle(docId: document.id) {
                            $0.backdropKind = .gradient
                            $0.backdropColorsHex = [first, fadeEnd]
                            $0.coverImageName = nil
                            $0.customBackdropBase64 = nil
                        }
                    }
                }
            }

            if hasWallpaper {
                Button(role: .destructive) {
                    IOSHaptics.shared.destructive()
                    store.updateDocumentStyle(docId: document.id) {
                        $0.customBackdropBase64 = nil
                        $0.coverImageName = nil
                        if $0.backdropKind == .sketch {
                            $0.backdropKind = .none
                        }
                    }
                    let h = detentHeight(for: .backdrop)
                    preferredHeight = h
                } label: {
                    Label("Remove Wallpaper", systemImage: "trash")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red.opacity(0.12)))
                }
                .buttonStyle(RowePressScaleStyle())
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
    }

    // MARK: - 3. Style Gallery Subview

    private var styleGalleryView: some View {
        let presets = ThemePreset.builtInPresets.filter {
            styleSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(styleSearch)
        }
        return VStack(spacing: 12) {
            subviewHeader("Style Gallery", showReset: false) {}
                .padding(.horizontal, 18)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                TextField("Search", text: $styleSearch)
                    .focused($isStyleSearchFocused)
                    .font(.system(size: 15))
                if !styleSearch.isEmpty {
                    Button {
                        styleSearch = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
            .padding(.horizontal, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("ROWE STYLES")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                        ForEach(presets) { preset in
                            let selected = document.style.themeId == preset.id
                            Button {
                                IOSHaptics.shared.tap()
                                store.updateDocumentStyle(docId: document.id) { $0 = preset.style }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack {
                                        if let cover = preset.style.coverImageName {
                                            IOSCoverArtwork(artworkName: cover)
                                        } else {
                                            Color(uiColor: .secondarySystemBackground)
                                        }

                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(preset.style.documentColorHex.map(Color.init(hex:)) ?? Color(uiColor: .systemBackground))
                                            .frame(width: 82, height: 108)
                                            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                                            .overlay(alignment: .topLeading) {
                                                Text(preset.name)
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(preset.style.safeTextColorHex.map(Color.init(hex:)) ?? .primary)
                                                    .padding(8)
                                            }
                                    }
                                    .frame(height: 152)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 0.75)
                                    )

                                    Text(preset.name)
                                        .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                }
                            }
                            .buttonStyle(RowePressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    // MARK: - 4. Font, Text Color, Paper, Separators Subviews

    private var fontPickerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            subviewHeader("Font", showReset: false) {}
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(FontFamily.allCases, id: \.self) { fam in
                    let active = document.style.fontFamily == fam
                    Button {
                        IOSHaptics.shared.tap()
                        store.updateDocumentStyle(docId: document.id) { $0.fontFamily = fam }
                    } label: {
                        HStack {
                            Text(fam.badgeLabel)
                                .font(IOSTheme.font(for: .heading, family: fam, isBold: true))
                                .frame(width: 34)
                            Text(fam.rawValue)
                                .font(.system(size: 15, weight: active ? .semibold : .regular))
                            Spacer()
                            if active {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
    }

    private var textColorPickerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            subviewHeader("Text Color", showReset: true) {
                store.updateDocumentStyle(docId: document.id) { $0.textColorHex = nil }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 14) {
                ForEach(BlockColor.allCases, id: \.self) { c in
                    let isSelected = (c == .primary && document.style.textColorHex == nil)
                        || (c != .primary && document.style.textColorHex?.uppercased() == c.hex.uppercased())
                    Button {
                        IOSHaptics.shared.tap()
                        store.updateDocumentStyle(docId: document.id) {
                            $0.textColorHex = (c == .primary) ? nil : c.hex
                        }
                    } label: {
                        Circle()
                            .fill(c == .primary ? Color.primary : Color(hex: c.hex))
                            .frame(width: 40, height: 40)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color(uiColor: .systemBackground), lineWidth: isSelected ? 3 : 0)
                                    .padding(3)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
                            )
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
    }

    private var paperPickerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            subviewHeader("Paper Color", showReset: true) {
                store.updateDocumentStyle(docId: document.id) {
                    $0.documentColorHex = nil
                    $0.textColorHex = nil
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                ForEach(paperHexes, id: \.self) { hex in
                    let isSelected = document.style.documentColorHex?.uppercased() == hex.uppercased()
                    Button {
                        IOSHaptics.shared.tap()
                        let isLight = DocumentStyle.isHexLight(hex)
                        store.updateDocumentStyle(docId: document.id) {
                            $0.documentColorHex = hex
                            $0.textColorHex = isLight ? "#1F2225" : "#F2F3F5"
                        }
                    } label: {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(hex: hex))
                            .frame(height: 46)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: isSelected ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
    }

    private var separatorsPickerView: some View {
        let activePattern = document.style.washiPatternId ?? "peachy_peach"
        return VStack(alignment: .leading, spacing: 12) {
            subviewHeader("Separators", showReset: false) {}

            ForEach([SeparatorStyle.regular, .strong, .dotted, .doodle, .washi], id: \.self) { style in
                let active = document.style.separatorStyle == style
                Button {
                    IOSHaptics.shared.tap()
                    store.updateDocumentStyle(docId: document.id) { $0.separatorStyle = style }
                } label: {
                    HStack(spacing: 12) {
                        Text(style.rawValue)
                            .font(.system(size: 14.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .frame(width: 78, alignment: .leading)

                        separatorPreview(for: style, washiId: activePattern)
                            .frame(maxWidth: .infinity)

                        if active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(RowePressScaleStyle())
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("WASHI TAPE PATTERN")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(washiPatterns, id: \.id) { pattern in
                        let isSelected = activePattern == pattern.id && document.style.separatorStyle == .washi
                        Button {
                            IOSHaptics.shared.tap()
                            store.updateDocumentStyle(docId: document.id) {
                                $0.separatorStyle = .washi
                                $0.washiPatternId = pattern.id
                            }
                        } label: {
                            VStack(spacing: 4) {
                                IOSWashiSeparatorView(patternId: pattern.id, height: 18)
                                    .frame(maxWidth: .infinity)
                                Text(pattern.name)
                                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
    }

    @ViewBuilder
    private func separatorPreview(for style: SeparatorStyle, washiId: String) -> some View {
        switch style {
        case .strong:
            Rectangle().fill(Color.primary.opacity(0.55)).frame(height: 2.5)
        case .dotted:
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Color.primary.opacity(0.5)).frame(width: 4, height: 4)
                }
            }
        case .doodle:
            IOSDoodleSeparatorView(color: .primary)
        case .washi:
            IOSWashiSeparatorView(patternId: washiId, height: 16)
        default:
            Rectangle().fill(Color.primary.opacity(0.32)).frame(height: 1.5)
        }
    }

    // MARK: - Helpers

    private var tileBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color.primary.opacity(0.075))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
    }

    private var backdropSwatchFill: Color {
        if let hex = document.style.backdropColorsHex.first {
            return Color(hex: hex)
        }
        return Color.primary.opacity(0.18)
    }

    private func subviewHeader(_ title: String, showReset: Bool, onReset: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button {
                IOSHaptics.shared.tap()
                navigateTo(.hub)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(RowePressScaleStyle())

            Text(title)
                .font(.system(size: 18, weight: .bold))

            Spacer()

            if showReset {
                Button {
                    IOSHaptics.shared.tap()
                    onReset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(RowePressScaleStyle())
            }

            Button {
                IOSHaptics.shared.tap()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(RowePressScaleStyle())
        }
    }

    private func effectPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            IOSHaptics.shared.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 14.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Capsule()
                        .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07))
                )
        }
        .buttonStyle(RowePressScaleStyle())
    }

    private static func hexString(from color: Color) -> String {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = Int(round(max(0, min(1, r)) * 255))
        let gi = Int(round(max(0, min(1, g)) * 255))
        let bi = Int(round(max(0, min(1, b)) * 255))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    private static func downscaleAndCompressJPEG(_ data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let longest = max(size.width, size.height)
        let finalImage: UIImage
        if longest > maxDimension && longest > 0 {
            let scale = maxDimension / longest
            let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            finalImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            finalImage = image
        }
        return finalImage.jpegData(compressionQuality: quality) ?? data
    }
}
