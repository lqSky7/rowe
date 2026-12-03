import SwiftUI

/// Generously padded, hover-highlighted capsule button for macOS floating selection bars.
struct MacSelectionBarButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .primary
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isHovered ? 0.11 : 0.0))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
