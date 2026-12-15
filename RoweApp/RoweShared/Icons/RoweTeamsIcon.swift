import SwiftUI

/// Microsoft Teams brand palette & crisp vector icon shared across macOS and iOS.
public enum RoweTeamsBrand {
    /// Teams purple/indigo accent used for pinned Teams tasks and badges.
    /// Light: #6264A7 · Dark: #7B83EB
    public static func accentColor(isDark: Bool) -> Color {
        if isDark {
            return Color(red: 123.0 / 255.0, green: 131.0 / 255.0, blue: 235.0 / 255.0)
        } else {
            return Color(red: 98.0 / 255.0, green: 100.0 / 255.0, blue: 167.0 / 255.0)
        }
    }

    public static let tilePrimary = Color(red: 75.0 / 255.0, green: 83.0 / 255.0, blue: 188.0 / 255.0)
    public static let tileLight = Color(red: 98.0 / 255.0, green: 100.0 / 255.0, blue: 167.0 / 255.0)
    public static let silhouetteBack = Color(red: 123.0 / 255.0, green: 131.0 / 255.0, blue: 235.0 / 255.0)
    public static let silhouetteMid = Color(red: 80.0 / 255.0, green: 89.0 / 255.0, blue: 201.0 / 255.0)
}

/// Crisp pure-SwiftUI Microsoft Teams icon rendered directly after task checkboxes
/// for tasks synced from Microsoft Teams Assignments.
public struct RoweTeamsIcon: View {
    public var size: CGFloat

    public init(size: CGFloat = 15) {
        self.size = size
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            // Secondary right-most teammate silhouette
            VStack(spacing: size * 0.04) {
                Circle()
                    .fill(RoweTeamsBrand.silhouetteBack)
                    .frame(width: size * 0.25, height: size * 0.25)
                RoundedRectangle(cornerRadius: size * 0.14, style: .continuous)
                    .fill(RoweTeamsBrand.silhouetteBack)
                    .frame(width: size * 0.30, height: size * 0.36)
            }
            .offset(x: size * 0.68, y: size * 0.05)

            // Center-right teammate silhouette
            VStack(spacing: size * 0.04) {
                Circle()
                    .fill(RoweTeamsBrand.silhouetteMid)
                    .frame(width: size * 0.31, height: size * 0.31)
                RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                    .fill(RoweTeamsBrand.silhouetteMid)
                    .frame(width: size * 0.44, height: size * 0.46)
            }
            .offset(x: size * 0.40, y: size * 0.03)

            // Foreground Teams "T" rounded square tile
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.17, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [RoweTeamsBrand.tileLight, RoweTeamsBrand.tilePrimary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: .black.opacity(0.18), radius: size * 0.08, x: size * 0.04, y: size * 0.04)

                Text("T")
                    .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.62, height: size * 0.62)
            .offset(x: 0, y: size * 0.04)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Microsoft Teams")
    }
}
