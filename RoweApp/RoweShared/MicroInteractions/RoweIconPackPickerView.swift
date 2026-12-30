import SwiftUI
import RoweCore

// MARK: - Shared Icon Pack Picker Grid (macOS & iOS Settings)

public struct RoweIconPackPickerView: View {
    @Binding var selection: IconPackChoice
    let accentColor: Color
    var onSelect: ((IconPackChoice) -> Void)? = nil

    private let previewSymbols = ["house.fill", "books.vertical.fill", "pin.fill", "checklist", "calendar"]

    public init(
        selection: Binding<IconPackChoice>,
        accentColor: Color,
        onSelect: ((IconPackChoice) -> Void)? = nil
    ) {
        self._selection = selection
        self.accentColor = accentColor
        self.onSelect = onSelect
    }

    public var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
            ForEach(IconPackChoice.allCases) { pack in
                let isSelected = selection == pack
                RoweIconActionButton(action: {
                    selection = pack
                    onSelect?(pack)
                }) { activation in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            ForEach(previewSymbols, id: \.self) { sym in
                                // Preview one representative authored timeline rather
                                // than inflating five multi-page documents on one tap.
                                Group {
                                    if pack == .iconSe, sym == previewSymbols.first {
                                        RoweKineticIcon(sym, size: 16, weight: .semibold,
                                                        trigger: activation, authoredOnly: true)
                                    } else {
                                        RoweIcon(sym, size: 16, weight: .semibold, pack: pack)
                                    }
                                }
                                .foregroundStyle(isSelected ? accentColor : .primary)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(height: 26)

                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pack.label)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(pack.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if isSelected {
                                RoweIcon("checkmark.circle.fill", size: 16, weight: .semibold, pack: pack)
                                    .foregroundStyle(accentColor)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isSelected ? accentColor.opacity(0.11) : Color.primary.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                        lineWidth: isSelected ? 1.4 : 0.75
                                    )
                            )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .environment(\.roweIconPack, pack)
                .buttonStyle(.plain)
            }
        }
    }
}
