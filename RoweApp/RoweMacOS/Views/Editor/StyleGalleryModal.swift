import SwiftUI
import RoweCore

struct StyleGalleryModal: View {
    @Environment(\.colorScheme) private var colorScheme
    let selectedThemeId: String
    var onSelect: (ThemePreset) -> Void
    var onClose: () -> Void

    @State private var editionShelf: EditionShelf = .all
    @State private var query: String = ""

    private var filteredPresets: [ThemePreset] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ThemePreset.builtInPresets.filter { editionShelf.includes($0) && (q.isEmpty || $0.name.lowercased().contains(q)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Style Gallery")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    HapticsManager.shared.tap()
                    onClose()
                } label: {
                    RoweIcon("xmark.circle.fill", size: 18)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text("Close style gallery"))
                .buttonStyle(.plain)
            }

            Divider().opacity(0.3)

            HStack(spacing: 8) {
                RoweIcon("magnifyingglass", size: 15)
                    .foregroundStyle(.secondary)
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

            Picker("Theme collection", selection: $editionShelf) {
                ForEach(EditionShelf.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(filteredPresets.isEmpty ? "NO MATCHING STYLES" : "ROWE’S STYLES · \(filteredPresets.count)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 18) {
                    ForEach(filteredPresets) { preset in
                        let isSelected = preset.id == selectedThemeId
                        let swatch = preset.style.resolved(forDarkAppearance: colorScheme == .dark)
                        Button {
                            HapticsManager.shared.tap()
                            onSelect(preset)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    presetBackdrop(swatch)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(isSelected ? Color.primary : Color.clear, lineWidth: 2)
                                        )

                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(swatch.documentColorHex.map(Color.init(hex:)) ?? Color(nsColor: .textBackgroundColor))
                                        .frame(width: 82, height: 112)
                                        .overlay { RowePaperPatternOverlay(pattern: swatch.paperPattern, inkColor: swatch.safeTextColorHex.map(Color.init(hex:)) ?? .primary, spacing: 7) }
                                        .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                                        .overlay(alignment: .topLeading) {
                                            Text(preset.name)
                                                .font(CraftTheme.specimenFont(swatch.fontFamily, size: 10.5, weight: .bold))
                                                .foregroundStyle(swatch.safeTextColorHex.map(Color.init(hex:)) ?? .primary)
                                                .padding(8)
                                        }
                                }
                                .frame(height: 168)

                                Text(preset.name)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .padding(20)
        .frame(width: 560, height: 600)
        .roweGlassRoundedRect(radius: 20)
    }

    @ViewBuilder
    private func presetBackdrop(_ style: DocumentStyle) -> some View {
        if let cover = style.coverImageName {
            CraftCoverArtwork(artworkName: cover)
        } else if style.backdropColorsHex.count >= 2 {
            LinearGradient(
                colors: style.backdropColorsHex.map(Color.init(hex:)),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            Color.primary.opacity(0.08)
        }
    }
}
