import SwiftUI
import RoweCore

/// The parent owns the menu. Bloub and the dots form one accessible label.
struct RoweMoreArtwork: View {
    let store: WorkspaceStore
    let label: String
    var size: CGFloat = 44

    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.scenePhase) private var phase
    @State private var hovering = false

    private var quiet: Bool {
        systemReduced || store.settings.reduceAnimations || phase != .active
    }

    var body: some View {
        let side = min(38, size)
        VStack(spacing: 0) {
            HStack(spacing: side * 0.07) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(.primary)
                        .frame(width: side * 0.115, height: side * 0.115)
                        .offset(y: hovering && !quiet ? -2 : 0)
                        .animation(quiet ? nil : .spring(response: 0.24, dampingFraction: 0.6)
                            .delay(Double(index) * 0.045), value: hovering)
                }
            }
            .frame(height: side * 0.18)
            Group {
                if let id = store.wornAchievementID {
                    RoweAchievementArtwork(badgeID: id, size: side * 0.81, isUnlocked: true)
                        .rotationEffect(.degrees(hovering && !quiet ? -10 : 0))
                        .animation(quiet ? nil : .bouncy, value: hovering)
                } else {
                    BloubMascotView(state: .idle, expression: .curious, shape: .pebble,
                                    color: Color(roweMicroHex: "FFB84D"), size: side,
                                    frozenAt: hovering && !quiet ? nil : BloubStateId.idle.previewPoseTime,
                                    reducedMotion: quiet, interactive: false)
                }
            }
            .frame(width: side, height: side * 0.82)
        }
        .allowsHitTesting(false)
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}
