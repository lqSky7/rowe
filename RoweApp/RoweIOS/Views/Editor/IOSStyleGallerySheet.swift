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
/// - Hub grid: pure monochrome 30° isometric vector illustrations for Text Color, Font, Cover, Backdrop, Paper, Styles, Separators
/// - Single-sheet smooth resizing with minimal right->left spring + blur-fade on inner content only
/// - Backdrop subview: 4-mode segmented bar, 11 color swatches + rainbow picker, Immersive / Faded effect, Remove Wallpaper
/// - Style Gallery subview: Search (auto-expands detent to .large) + 2-column visual style cards
struct IOSStyleGallerySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: WorkspaceStore
    private var displayStyle: DocumentStyle { document.style.resolved(forDarkAppearance: colorScheme == .dark) }
    let document: RoweDocument
    @Binding var preferredHeight: CGFloat
    @Binding var selectedDetent: PresentationDetent

    @State private var page: IOSStyleSheetPage = .hub
    @State private var isNavigatingForward: Bool = true
    @State private var editionShelf: EditionShelf = .all
    @State private var styleSearch: String = ""
    @State private var backdropEffectFaded: Bool = false
    @State private var customColor: Color = .accentColor
    @State private var isSyncingInitialCustomColor: Bool = true
    @State private var pickedCoverItem: PhotosPickerItem?
    @State private var showBackdropPhotoPicker: Bool = false
    @FocusState private var isStyleSearchFocused: Bool

    private var reduceMotion: Bool { systemReduceMotion || store.settings.reduceAnimations }
    private var pageAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : .spring(.rowePanel(duration: 0.34))
    }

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

    static let allDetents: Set<PresentationDetent> = [
        .height(276), .height(316), .height(360), .height(428), .height(478), .height(482), .height(492), .height(576), .large
    ]

    private func detentHeight(for target: IOSStyleSheetPage) -> CGFloat {
        switch target {
        case .hub: 478
        case .textColor: 276
        case .paper: 360
        case .font: 478
        case .separators: 492
        case .backdrop:
            (document.style.customBackdropBase64 != nil || document.style.coverImageName != nil) ? 482 : 428
        case .styles: 576
        }
    }

    private var contentTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let insertOffset: CGFloat = isNavigatingForward ? 26 : -26
        let removeOffset: CGFloat = isNavigatingForward ? -20 : 20
        return .asymmetric(
            insertion: .modifier(
                active: IOSStyleSlideBlurModifier(offsetX: insertOffset, blur: 5, opacity: 0),
                identity: IOSStyleSlideBlurModifier(offsetX: 0, blur: 0, opacity: 1)
            ),
            removal: .modifier(
                active: IOSStyleSlideBlurModifier(offsetX: removeOffset, blur: 4, opacity: 0),
                identity: IOSStyleSlideBlurModifier(offsetX: 0, blur: 0, opacity: 1)
            )
        )
    }

    private func navigateTo(_ target: IOSStyleSheetPage) {
        isNavigatingForward = (target != .hub)
        let h = detentHeight(for: target)
        withAnimation(reduceMotion ? nil : pageAnimation) {
            page = target
            preferredHeight = h
            selectedDetent = .height(h)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                switch page {
                case .hub:
                    hubGridView
                        .id(IOSStyleSheetPage.hub)
                        .transition(contentTransition)
                case .backdrop:
                    backdropEditorView
                        .id(IOSStyleSheetPage.backdrop)
                        .transition(contentTransition)
                case .styles:
                    styleGalleryView
                        .id(IOSStyleSheetPage.styles)
                        .transition(contentTransition)
                case .font:
                    ScrollView { fontPickerView }
                        .id(IOSStyleSheetPage.font)
                        .transition(contentTransition)
                case .textColor:
                    textColorPickerView
                        .id(IOSStyleSheetPage.textColor)
                        .transition(contentTransition)
                case .paper:
                    paperPickerView
                        .id(IOSStyleSheetPage.paper)
                        .transition(contentTransition)
                case .separators:
                    separatorsPickerView
                        .id(IOSStyleSheetPage.separators)
                        .transition(contentTransition)
                }
            }
            .clipped()
            .animation(pageAnimation, value: page)
        }
        .padding(.top, 22)
        .photosPicker(isPresented: $showBackdropPhotoPicker, selection: $pickedCoverItem, matching: .images, photoLibrary: .shared())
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

    // MARK: - 1. Main Style Hub (Expressive, Distinct, Tactile Preview Tiles)

    private var hubGridView: some View {
        let activeTextInk: Color = displayStyle.safeTextColorHex.map(Color.init(hex:)) ?? .primary
        let activePaperColor: Color = displayStyle.documentColorHex.map(Color.init(hex:))
            ?? (colorScheme == .dark ? Color(hex: "#262830") : Color(hex: "#FAF6EE"))
        let activeBackdropColors: [Color] = {
            if !document.style.backdropColorsHex.isEmpty {
                let mapped = displayStyle.backdropColorsHex.map(Color.init(hex:))
                return mapped.count >= 2 ? mapped : [mapped[0], mapped[0].opacity(0.65)]
            }
            return [Color(hex: "#F5CBA7"), Color(hex: "#C5B4FF")]
        }()

        return VStack(spacing: 12) {
            HStack {
                Text("Document Style")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                Button {
                    IOSHaptics.shared.tap()
                    dismiss()
                } label: {
                    RoweIcon("xmark", size: 12, weight: .bold)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .accessibilityLabel("Close document style")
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
                    VStack(spacing: 8) {
                        ZStack {
                            HStack(spacing: -5) {
                                Circle().fill(Color(hex: "#FF6D00")).frame(width: 15, height: 15)
                                Circle().fill(Color(hex: "#4A90E2")).frame(width: 15, height: 15)
                                Circle().fill(Color(hex: "#00BFA5")).frame(width: 15, height: 15)
                                Circle().fill(Color(hex: "#C5B4FF")).frame(width: 15, height: 15)
                            }
                            .offset(y: 17)
                            .opacity(0.92)

                            RoweIcon("pencil.tip", size: 28, weight: .semibold)
                                .foregroundStyle(activeTextInk)
                                .rotationEffect(.degrees(-14))
                                .offset(y: -6)
                        }
                        .frame(height: 52)
                        Text("Text Color")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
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
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(document.style.fontFamily.rawValue)
                                .font(IOSTheme.font(for: .title, family: document.style.fontFamily, isBold: true))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("Font")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .frame(width: 64, height: 64)
                                .rotationEffect(.degrees(6))
                            Text("Aa")
                                .font(IOSTheme.font(for: .title, family: document.style.fontFamily, isBold: true))
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(.primary)
                                .rotationEffect(.degrees(-4))
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(tileBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())
            }

            // Row 2: Cover + Backdrop + Paper
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickedCoverItem, matching: .images, photoLibrary: .shared()) {
                    VStack(spacing: 8) {
                        ZStack {
                            if let b64 = document.style.customBackdropBase64 {
                                PinCachedCGImageView(
                                    attachmentId: "style-backdrop-\(document.id)-\(b64.count)-\(b64.prefix(16))",
                                    base64: b64,
                                    maxPixel: 200,
                                    contentMode: .fill
                                )
                            } else if let cover = document.style.coverImageName {
                                IOSCoverArtwork(artworkName: cover)
                            } else {
                                LinearGradient(
                                    colors: [Color(hex: "#FFB38A"), Color(hex: "#FF7B89"), Color(hex: "#6B5CE7")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                RoweIcon("photo.fill", size: 20, weight: .semibold)
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                        .frame(width: 56, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.white.opacity(0.24), lineWidth: 0.9)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)

                        Text("Cover")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .background(IOSStyleTileBackground())
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(RowePressScaleStyle())

                Button {
                    IOSHaptics.shared.tap()
                    navigateTo(.backdrop)
                } label: {
                    VStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: activeBackdropColors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 56, height: 48)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(activePaperColor)
                                .frame(width: 28, height: 34)
                                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                        }
                        Text("Backdrop")
                            .font(.system(size: 13.5, weight: .medium))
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
                    navigateTo(.paper)
                } label: {
                    VStack(spacing: 8) {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(activePaperColor)
                                .frame(width: 44, height: 50)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                            Rectangle()
                                .fill(Color(hex: "#E57373").opacity(0.55))
                                .frame(width: 1.2, height: 44)
                                .padding(.leading, 10)
                            VStack(spacing: 6) {
                                ForEach(0..<4, id: \.self) { idx in
                                    Capsule()
                                        .fill(Color.primary.opacity(0.25))
                                        .frame(width: idx == 3 ? 16 : 24, height: 1.8)
                                }
                            }
                            .padding(.leading, 14)
                        }
                        .rotationEffect(.degrees(-4))
                        Text("Paper")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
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
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Styles")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(ThemePreset.named(document.style.themeId)?.name ?? "Custom")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(LinearGradient(colors: [Color(hex: "#F5CBA7"), Color(hex: "#F4B400")], startPoint: .top, endPoint: .bottom))
                                .frame(width: 34, height: 46)
                                .rotationEffect(.degrees(-14))
                                .offset(x: -16, y: 4)
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(LinearGradient(colors: [Color(hex: "#4A90E2"), Color(hex: "#6B5CE7")], startPoint: .top, endPoint: .bottom))
                                .frame(width: 34, height: 46)
                                .rotationEffect(.degrees(13))
                                .offset(x: 16, y: 4)
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(LinearGradient(colors: [Color(hex: "#00BFA5"), Color(hex: "#045D44")], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 36, height: 50)
                                .overlay(
                                    VStack(spacing: 4) {
                                        Capsule().fill(.white.opacity(0.85)).frame(width: 18, height: 3)
                                        Capsule().fill(.white.opacity(0.55)).frame(width: 14, height: 2.5)
                                    }
                                )
                                .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                        }
                        .frame(width: 74, height: 60)
                    }
                    .padding(.horizontal, 16)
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
                    VStack(spacing: 8) {
                        VStack(spacing: 8) {
                            HStack(spacing: 5) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Circle().fill(Color.primary.opacity(0.65)).frame(width: 4, height: 4)
                                }
                            }
                            IOSDoodleSeparatorView(color: .primary.opacity(0.85))
                                .frame(width: 68, height: 10)
                            IOSWashiSeparatorView(patternId: document.style.washiPatternId ?? "peachy_peach", height: 12)
                                .frame(width: 68)
                        }
                        .frame(height: 50)
                        Text("Separators")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.primary)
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
                RoweIcon("circle.slash", size: 15).tag(BackdropKind.none)
                RoweIcon("square.inset.filled", size: 15).tag(BackdropKind.solid)
                RoweIcon("rectangle.fill.on.rectangle.fill", size: 15).tag(BackdropKind.gradient)
                RoweIcon("photo", size: 15).tag(BackdropKind.sketch)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)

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
                    RoweIcon("eyedropper", size: 13, weight: .semibold)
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
                    IOSPackLabel(title: Text("Remove Wallpaper"), symbol: "trash")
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
            editionShelf.includes($0) && (styleSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(styleSearch))
        }
        return VStack(spacing: 12) {
            subviewHeader("Style Gallery", showReset: false) {}
                .padding(.horizontal, 18)

            HStack(spacing: 8) {
                RoweIcon("magnifyingglass", size: 14)
                    .foregroundStyle(.secondary)
                TextField("Search", text: $styleSearch)
                    .focused($isStyleSearchFocused)
                    .font(.system(size: 15))
                if !styleSearch.isEmpty {
                    Button {
                        styleSearch = ""
                    } label: {
                        RoweIcon("xmark.circle.fill", size: 14)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear style search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
            .padding(.horizontal, 18)

            Picker("Theme collection", selection: $editionShelf) {
                ForEach(EditionShelf.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(presets.isEmpty ? "NO MATCHING STYLES" : "ROWE STYLES · \(presets.count)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                        ForEach(presets) { preset in
                            let selected = document.style.themeId == preset.id
                            let swatch = preset.style.resolved(forDarkAppearance: colorScheme == .dark)
                            Button {
                                IOSHaptics.shared.tap()
                                store.updateDocumentStyle(docId: document.id) { $0 = preset.style }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack {
                                        if let cover = swatch.coverImageName {
                                            IOSCoverArtwork(artworkName: cover)
                                        } else if !swatch.backdropColorsHex.isEmpty {
                                            LinearGradient(colors: swatch.backdropColorsHex.map(Color.init(hex:)), startPoint: .topLeading, endPoint: .bottomTrailing)
                                        } else {
                                            Color(uiColor: .secondarySystemBackground)
                                        }

                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(swatch.documentColorHex.map(Color.init(hex:)) ?? Color(uiColor: .systemBackground))
                                            .frame(width: 82, height: 108)
                                            .overlay { RowePaperPatternOverlay(pattern: swatch.paperPattern, inkColor: swatch.safeTextColorHex.map(Color.init(hex:)) ?? .primary, spacing: 7) }
                                            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                                            .overlay(alignment: .topLeading) {
                                                Text(preset.name)
                                                    .font(IOSTheme.specimenFont(swatch.fontFamily, size: 11, weight: .bold))
                                                    .foregroundStyle(swatch.safeTextColorHex.map(Color.init(hex:)) ?? .primary)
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
                                RoweIcon("checkmark", size: 12, weight: .bold).foregroundStyle(Color.accentColor)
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
        let previewPaper: Color = displayStyle.documentColorHex.map(Color.init(hex:)) ?? Color(uiColor: .secondarySystemBackground)
        let previewInk: Color = displayStyle.safeTextColorHex.map(Color.init(hex:)) ?? .primary

        return VStack(alignment: .leading, spacing: 14) {
            subviewHeader("Paper & Pattern", showReset: true) {
                store.updateDocumentStyle(docId: document.id) {
                    $0.documentColorHex = nil
                    $0.textColorHex = nil
                    $0.paperPattern = .none
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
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
                            .frame(height: 44)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: isSelected ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(RowePressScaleStyle())
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("PATTERN")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(PaperPattern.allCases, id: \.self) { pattern in
                        let active = document.style.paperPattern == pattern
                        Button {
                            IOSHaptics.shared.tap()
                            store.updateDocumentStyle(docId: document.id) { $0.paperPattern = pattern }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(previewPaper)
                                    RowePaperPatternOverlay(pattern: pattern, inkColor: previewInk, spacing: 10, opacityBoost: 1.9)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .frame(height: 42)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.16), lineWidth: active ? 2.2 : 0.9)
                                )
                                Text(pattern.rawValue)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? Color.accentColor : .secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(RowePressScaleStyle())
                    }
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
                            RoweIcon("checkmark", size: 12, weight: .bold)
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
        IOSStyleTileBackground()
    }

    private func subviewHeader(_ title: String, showReset: Bool, onReset: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button {
                IOSHaptics.shared.tap()
                navigateTo(.hub)
            } label: {
                RoweIcon("chevron.left", size: 14, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .accessibilityLabel("Back to styles")
            .buttonStyle(RowePressScaleStyle())

            Text(title)
                .font(.system(size: 18, weight: .bold))

            Spacer()

            if showReset {
                Button {
                    IOSHaptics.shared.tap()
                    onReset()
                } label: {
                    RoweIcon("arrow.counterclockwise", size: 14, weight: .medium)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Reset style")
                .buttonStyle(RowePressScaleStyle())
            }

            Button {
                IOSHaptics.shared.tap()
                dismiss()
            } label: {
                RoweIcon("xmark", size: 12, weight: .bold)
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .accessibilityLabel("Close document style")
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

private struct IOSStyleTileBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color.primary.opacity(0.075))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
    }
}

private struct IOSStyleSlideBlurModifier: ViewModifier {
    let offsetX: CGFloat
    let blur: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

// MARK: - Static 30° Isometric Monochrome Vector Illustrations for Style Hub Tiles

private enum IOSStyleIsoTileKind {
    case textColor
    case font
    case cover
    case backdrop
    case paper
    case styles
    case separators
}

private struct IOSStyleIsoTileArt: View {
    @Environment(\.colorScheme) private var colorScheme
    let kind: IOSStyleIsoTileKind

    private let cos30: CGFloat = 0.8660254037844386
    private let sin30: CGFloat = 0.5

    var body: some View {
        Canvas { ctx, size in
            let ink = colorScheme == .dark ? Color(white: 0.94) : Color(white: 0.09)
            let surface = colorScheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.145) : Color.white
            let unit = min(size.width, size.height) / 64.0
            let cx = size.width * 0.5
            let cy = size.height * 0.56
            let lw: CGFloat = 1.35
            let thin: CGFloat = 1.0

            func pt(_ u: CGFloat, _ v: CGFloat, _ z: CGFloat = 0) -> CGPoint {
                CGPoint(
                    x: cx + (u - v) * cos30 * unit,
                    y: cy + (u + v) * sin30 * unit - z * unit
                )
            }

            func plate(_ u0: CGFloat, _ v0: CGFloat, _ u1: CGFloat, _ v1: CGFloat, z: CGFloat) -> Path {
                var p = Path()
                p.move(to: pt(u0, v0, z))
                p.addLine(to: pt(u1, v0, z))
                p.addLine(to: pt(u1, v1, z))
                p.addLine(to: pt(u0, v1, z))
                p.closeSubpath()
                return p
            }

            func slab(_ u0: CGFloat, _ v0: CGFloat, _ u1: CGFloat, _ v1: CGFloat, zb: CGFloat, zt: CGFloat, solidLeft: Bool = true) {
                var rightWall = Path()
                rightWall.move(to: pt(u1, v0, zt))
                rightWall.addLine(to: pt(u1, v1, zt))
                rightWall.addLine(to: pt(u1, v1, zb))
                rightWall.addLine(to: pt(u1, v0, zb))
                rightWall.closeSubpath()
                ctx.fill(rightWall, with: .color(surface))
                ctx.stroke(rightWall, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineJoin: .round))

                var leftWall = Path()
                leftWall.move(to: pt(u0, v1, zt))
                leftWall.addLine(to: pt(u1, v1, zt))
                leftWall.addLine(to: pt(u1, v1, zb))
                leftWall.addLine(to: pt(u0, v1, zb))
                leftWall.closeSubpath()
                ctx.fill(leftWall, with: .color(solidLeft ? ink : surface))
                ctx.stroke(leftWall, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineJoin: .round))

                let top = plate(u0, v0, u1, v1, z: zt)
                ctx.fill(top, with: .color(surface))
                ctx.stroke(top, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineJoin: .round))
            }

            switch kind {
            case .textColor:
                // Isometric inkwell slab + angled nib / droplet
                slab(-16, -14, 16, 14, zb: -9, zt: -3, solidLeft: true)
                var aGlyph = Path()
                aGlyph.move(to: pt(-6, 6, -3))
                aGlyph.addLine(to: pt(0, -7, -3))
                aGlyph.addLine(to: pt(6, 6, -3))
                aGlyph.move(to: pt(-3.5, 1.5, -3))
                aGlyph.addLine(to: pt(3.5, 1.5, -3))
                ctx.stroke(aGlyph, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))
                let drop = plate(-4, -4, 4, 4, z: 11)
                ctx.fill(drop, with: .color(ink))

            case .font:
                // Isometric typography letterpress blocks ("Aa")
                slab(-20, -14, 2, 12, zb: -10, zt: 2, solidLeft: true)
                slab(4, -10, 22, 14, zb: -10, zt: -2, solidLeft: false)
                var bigA = Path()
                bigA.move(to: pt(-14, 5, 2))
                bigA.addLine(to: pt(-9, -7, 2))
                bigA.addLine(to: pt(-4, 5, 2))
                bigA.move(to: pt(-12, 1, 2))
                bigA.addLine(to: pt(-6, 1, 2))
                ctx.stroke(bigA, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.15, lineCap: .round, lineJoin: .round))
                var lines = Path()
                lines.move(to: pt(9, -3, -2)); lines.addLine(to: pt(17, -3, -2))
                lines.move(to: pt(9, 4, -2)); lines.addLine(to: pt(15, 4, -2))
                ctx.stroke(lines, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thin, lineCap: .round))

            case .cover:
                // Isometric framed landscape photo slab
                slab(-18, -14, 18, 14, zb: -9, zt: -3, solidLeft: true)
                var hills = Path()
                hills.move(to: pt(-12, 8, -3))
                hills.addLine(to: pt(-4, -4, -3))
                hills.addLine(to: pt(2, 2, -3))
                hills.addLine(to: pt(9, -6, -3))
                hills.addLine(to: pt(13, 8, -3))
                ctx.stroke(hills, with: .color(ink), style: StrokeStyle(lineWidth: thin * 1.15, lineCap: .round, lineJoin: .round))
                let sun = pt(-9, -7, -3)
                ctx.fill(Path(ellipseIn: CGRect(x: sun.x - 2, y: sun.y - 2, width: 4, height: 4)), with: .color(ink))

            case .backdrop:
                // Isometric layered horizon / backdrop planes
                slab(-18, -14, 18, 14, zb: -10, zt: -5, solidLeft: true)
                let mid = plate(-14, -10, 14, 10, z: 3)
                ctx.fill(mid, with: .color(surface))
                ctx.stroke(mid, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineJoin: .round))
                let top = plate(-10, -7, 10, 7, z: 11)
                ctx.stroke(top, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: thin, dash: [2.5, 2.5]))

            case .paper:
                // Isometric ruled stationery sheet with folded corner accent
                slab(-16, -16, 16, 16, zb: -9, zt: -3, solidLeft: true)
                var ruled = Path()
                for v: CGFloat in [-8, -2, 4, 10] {
                    ruled.move(to: pt(-10, v, -3))
                    ruled.addLine(to: pt(v == 10 ? 4 : 10, v, -3))
                }
                ctx.stroke(ruled, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: thin, lineCap: .round))

            case .styles:
                // Fan of 3 stacked isometric theme cards
                slab(-20, -14, 14, 12, zb: -11, zt: -7, solidLeft: true)
                slab(-14, -12, 18, 14, zb: -4, zt: 0, solidLeft: false)
                slab(-8, -10, 22, 14, zb: 3, zt: 7, solidLeft: true)
                var badge = Path()
                badge.move(to: pt(-2, -3, 7)); badge.addLine(to: pt(12, -3, 7))
                badge.move(to: pt(-2, 4, 7)); badge.addLine(to: pt(8, 4, 7))
                ctx.stroke(badge, with: .color(ink), style: StrokeStyle(lineWidth: thin * 1.15, lineCap: .round))

            case .separators:
                // Isometric page with 3 tiered divider bars (dashed, medium, bold)
                slab(-18, -15, 18, 15, zb: -9, zt: -3, solidLeft: true)
                var d1 = Path()
                d1.move(to: pt(-11, -7, -3)); d1.addLine(to: pt(11, -7, -3))
                ctx.stroke(d1, with: .color(ink.opacity(0.6)), style: StrokeStyle(lineWidth: thin, lineCap: .round, dash: [2.2, 2.4]))
                var d2 = Path()
                d2.move(to: pt(-11, 0, -3)); d2.addLine(to: pt(11, 0, -3))
                ctx.stroke(d2, with: .color(ink), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                var d3 = Path()
                d3.move(to: pt(-11, 7, -3)); d3.addLine(to: pt(11, 7, -3))
                ctx.stroke(d3, with: .color(ink), style: StrokeStyle(lineWidth: lw * 1.75, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
