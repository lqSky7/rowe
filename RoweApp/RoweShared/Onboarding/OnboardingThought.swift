import SwiftUI

private struct ThoughtOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        p.move(to: point(0.16, 0.15))
        func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
            p.addCurve(to: point(x, y), control1: point(a, b), control2: point(c, d))
        }
        curve(0.42, 0.08, 0.20, 0.02, 0.33, 0.00)
        curve(0.72, 0.10, 0.5, -0.03, 0.65, -0.01)
        curve(0.91, 0.24, 0.81, 0.04, 0.9, 0.11)
        curve(0.91, 0.77, 1.03, 0.31, 1.02, 0.69)
        curve(0.67, 0.91, 0.88, 0.95, 0.76, 1.0)
        curve(0.35, 0.93, 0.6, 1.02, 0.44, 1.02)
        curve(0.09, 0.78, 0.22, 1.03, 0.12, 0.95)
        curve(0.16, 0.15, -0.05, 0.66, -0.01, 0.16)
        p.closeSubpath()
        return p
    }
}

struct OnboardingThought: View {
    let title: String
    let summary: String
    let scene: RoweIsometricKind
    let calm: Bool
    @State private var index = 0
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private var thoughts: [String] {
        let details: [String]
        switch scene {
        case .welcome:
            details = ["A page holds blocks. Each block can be text, a task or an attachment.",
                       "Quick Open searches page titles and the text inside blocks."]
        case .documents:
            details = ["Type / on a new line to choose a block type.",
                       "A nested page has its own title and blocks. Open it from its parent page."]
        case .vaultLock:
            details = ["A PIN locks the note itself. You can keep other pages open.",
                       "Use your note PIN when Rowe asks you to unlock the page."]
        case .pinboardEmpty:
            details = ["Quick Open matches text inside blocks as well as page titles.",
                       "Change the accent color in Settings to update selection highlights."]
        case .spaceStats:
            details = ["Open the badge gallery to check the requirements for each badge.",
                       "Select an earned badge to wear it on your profile."]
        case .focusPatterns:
            #if os(macOS)
            details = ["Full Disk Access lets the importer scan local Craft files.",
                       "You can review access in System Settings under Privacy & Security."]
            #else
            details = ["Screen Time access powers task suggestions.",
                       "Notification permission lets Rowe deliver reminders when the app is closed."]
            #endif
        case .craftMacImport:
            details = ["The importer reads Craft files on your Mac.",
                       "Sign in to the same Rowe account on both devices to sync imported pages."]
        case .globalSearch:
            #if os(macOS)
            details = ["Press ⌘K to search the current page and then the workspace.",
                       "Press ⌘L to create a task in Tasks or a pin in Pins."]
            #else
            details = ["Scroll to the top first. Pull past the top edge to expand search.",
                       "Release to open Quick Open, then search for text inside a block."]
            #endif
        default:
            details = ["Use the same account on your Mac and iPhone.",
                       "Changes to your pages sync when you reconnect."]
        }
        return [summary] + details
    }

    @ViewBuilder private func glass<S: Shape>(_ shape: S) -> some View {
        if opaque {
            shape.fill(.background).overlay(shape.stroke(.primary.opacity(0.15)))
        } else if #available(iOS 26, macOS 26, *) {
            shape.fill(.primary.opacity(0.045))
                .glassEffect(.regular, in: shape)
                .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .primary.opacity(0.09), .white.opacity(0.22)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: .black.opacity(0.08), radius: 7, y: 4)
        } else {
            shape.fill(.regularMaterial).overlay(shape.stroke(.primary.opacity(0.12)))
        }
    }

    var body: some View {
        Button {
            withAnimation(calm ? nil : .snappy(duration: 0.34)) {
                index = (index + 1) % thoughts.count
            }
        } label: {
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(thoughts[index])
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                HStack(spacing: 5) {
                    ForEach(thoughts.indices, id: \.self) { i in
                        Capsule().frame(width: i == index ? 14 : 5, height: 5)
                            .opacity(i == index ? 0.7 : 0.18)
                    }
                }
                .padding(.top, 4)
                .accessibilityHidden(true)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .frame(maxWidth: 440)
            .fixedSize(horizontal: false, vertical: true)
            .background { glass(ThoughtOutline()) }
            .overlay(alignment: .top) {
                glass(Circle()).frame(width: 10, height: 10).offset(x: -78, y: -26)
                glass(Circle()).frame(width: 18, height: 18).offset(x: -64, y: -14)
            }
            .padding(.top, 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .accessibilityValue("Tip \(index + 1) of \(thoughts.count)")
        .accessibilityHint("Show the next detail")
        .help("Show the next detail")
    }
}
