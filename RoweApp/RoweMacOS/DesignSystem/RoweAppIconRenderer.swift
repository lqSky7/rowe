import AppKit
import SwiftUI
import RoweCore

enum RoweIconVariant: Int, CaseIterable, Identifiable {
    case obsidian = 0
    case ivory = 1
    case blush = 2
    case slate = 3
    case legacyLight = 4
    case legacyDark = 5

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .obsidian: "Obsidian"
        case .ivory: "Ivory"
        case .blush: "Blush"
        case .slate: "Slate"
        case .legacyLight: "Rowe Legacy Light"
        case .legacyDark: "Rowe Legacy Dark"
        }
    }

    var shortLabel: String {
        switch self {
        case .obsidian: "Obsidian"
        case .ivory: "Ivory"
        case .blush: "Blush"
        case .slate: "Slate"
        case .legacyLight: "Legacy Light"
        case .legacyDark: "Legacy Dark"
        }
    }

    var isLegacy: Bool {
        self == .legacyLight || self == .legacyDark
    }

    static var currentCases: [RoweIconVariant] {
        [.obsidian, .ivory, .blush, .slate]
    }

    static var legacyCases: [RoweIconVariant] {
        [.legacyLight, .legacyDark]
    }
}

/// Exact geometric vector trace of the new Rowe architectural colonnade mark (normalized 0...1 square).
struct RoweMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s / 2.0
        let oy = rect.midY - s / 2.0

        func pt(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            CGPoint(x: ox + u * s, y: oy + v * s)
        }

        let c1T: CGFloat = 0.172
        let c1B: CGFloat = 0.258
        let c1XL: CGFloat = 0.135
        let c1R: CGFloat = 0.082

        let c2T: CGFloat = 0.294
        let c2B: CGFloat = 0.379
        let c2XL: CGFloat = 0.213
        let c2R: CGFloat = 0.082

        let chYTop: CGFloat = 0.4255
        let chYBeak: CGFloat = 0.5000
        let chWCap: CGFloat = 0.1348
        let chWShaft: CGFloat = 0.0426
        let chR: CGFloat = 0.0426
        let chXRs: [CGFloat] = [0.9716, 0.8014, 0.6312, 0.4610]

        var path = Path()
        path.move(to: pt(0, 0))
        path.addLine(to: pt(1, 0))

        // Top horizontal cutout
        path.addLine(to: pt(1, c1T))
        path.addLine(to: pt(c1XL, c1T))
        path.addLine(to: pt(c1XL, c1B - c1R))
        path.addArc(
            center: pt(c1XL + c1R, c1B - c1R),
            radius: c1R * s,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addLine(to: pt(1, c1B))

        // Second horizontal cutout
        path.addLine(to: pt(1, c2T))
        path.addLine(to: pt(c2XL, c2T))
        path.addLine(to: pt(c2XL, c2B - c2R))
        path.addArc(
            center: pt(c2XL + c2R, c2B - c2R),
            radius: c2R * s,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addLine(to: pt(1, c2B))

        // Right edge down to bottom-right
        path.addLine(to: pt(1, 1))

        // Four architectural colonnade channels (right-to-left)
        for xR in chXRs {
            let xL = xR - chWCap
            let xSL = xR - chWShaft
            path.addLine(to: pt(xR, 1))
            path.addLine(to: pt(xR, chYTop + chR))
            path.addArc(
                center: pt(xR - chR, chYTop + chR),
                radius: chR * s,
                startAngle: .degrees(0),
                endAngle: .degrees(-90),
                clockwise: true
            )
            path.addLine(to: pt(xL, chYTop))
            path.addLine(to: pt(xL, chYBeak))
            path.addLine(to: pt(xSL - chR, chYBeak))
            path.addArc(
                center: pt(xSL - chR, chYBeak + chR),
                radius: chR * s,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: pt(xSL, 1))
        }

        path.addLine(to: pt(0, 1))
        path.closeSubpath()
        return path
    }
}

/// Smoothed vector geometry of the legacy Rowe ribbon-loop mark (normalized from 1000x750 viewBox).
struct RoweLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 1000.0, rect.height / 750.0)
        let dx = rect.midX - 500.0 * scale
        let dy = rect.midY - 375.0 * scale

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var path = Path()

        // Primary flowing ribbon curve (smoothed C1 cubic Beziers)
        path.move(to: pt(18, 292))
        path.addCurve(to: pt(62, 278), control1: pt(34, 282), control2: pt(48, 278))
        path.addCurve(to: pt(198, 382), control1: pt(114, 278), control2: pt(134, 382))
        path.addCurve(to: pt(446, 300), control1: pt(268, 382), control2: pt(356, 336))
        path.addCurve(to: pt(690, 232), control1: pt(536, 264), control2: pt(628, 232))
        path.addCurve(to: pt(780, 318), control1: pt(744, 232), control2: pt(780, 268))
        path.addCurve(to: pt(650, 460), control1: pt(780, 376), control2: pt(728, 424))
        path.addCurve(to: pt(286, 558), control1: pt(534, 514), control2: pt(392, 558))
        path.addCurve(to: pt(236, 510), control1: pt(252, 558), control2: pt(236, 538))
        path.addCurve(to: pt(478, 408), control1: pt(236, 456), control2: pt(354, 408))
        path.addCurve(to: pt(882, 490), control1: pt(628, 408), control2: pt(764, 490))
        path.addCurve(to: pt(984, 458), control1: pt(928, 490), control2: pt(960, 472))

        // Inner organic loop
        path.move(to: pt(400, 180))
        path.addCurve(to: pt(600, 342), control1: pt(454, 184), control2: pt(594, 246))
        path.addCurve(to: pt(484, 445), control1: pt(605, 402), control2: pt(548, 442))
        path.addCurve(to: pt(296, 276), control1: pt(414, 448), control2: pt(302, 374))
        path.addCurve(to: pt(400, 180), control1: pt(291, 212), control2: pt(344, 176))
        path.closeSubpath()

        return path
    }
}

struct RoweAppIconPreview: View {
    let variant: RoweIconVariant
    let accentHex: String
    let size: CGFloat

    var body: some View {
        let radius = size * 0.225
        let strokeWidth = max(1.6, size * 0.032)

        ZStack {
            backgroundSurface(radius: radius)

            if variant.isLegacy {
                RoweLogoShape()
                    .stroke(
                        markColor,
                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                    )
                    .padding(size * 0.11)
            } else {
                // Liquid Glass specular edge reflection backplate
                RoundedRectangle(cornerRadius: radius * 0.92, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(variant == .ivory ? 0.85 : 0.34),
                                Color.white.opacity(0.05),
                                Color.white.opacity(variant == .ivory ? 0.55 : 0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1.0, size * 0.022)
                    )
                    .padding(size * 0.028)

                RoweMarkShape()
                    .fill(markColor)
                    .shadow(color: Color.black.opacity(variant == .ivory ? 0.14 : 0.24), radius: size * 0.035, x: 0, y: size * 0.02)
                    .padding(size * 0.205)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(rimColor, lineWidth: max(0.75, size * 0.014))
        )
    }

    @ViewBuilder
    private func backgroundSurface(radius: CGFloat) -> some View {
        switch variant {
        case .obsidian:
            LinearGradient(
                colors: [Color(hex: "#25272C"), Color(hex: "#0C0D10")],
                startPoint: .top,
                endPoint: .bottom
            )
        case .ivory:
            LinearGradient(
                colors: [Color(hex: "#FDFCFA"), Color(hex: "#EAE8E3")],
                startPoint: .top,
                endPoint: .bottom
            )
        case .blush:
            LinearGradient(
                colors: [Color(hex: "#F9D1DF"), Color(hex: "#E8A7BF")],
                startPoint: .top,
                endPoint: .bottom
            )
        case .slate:
            LinearGradient(
                colors: [Color(hex: "#3F7788"), Color(hex: "#163C4B")],
                startPoint: .top,
                endPoint: .bottom
            )
        case .legacyLight:
            LinearGradient(
                colors: [Color(hex: "#FCFBF8"), Color(hex: "#E8E3D8")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .legacyDark:
            LinearGradient(
                colors: [Color(hex: "#282C34"), Color(hex: "#121418")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var markColor: Color {
        switch variant {
        case .obsidian, .blush, .slate: .white
        case .ivory: Color(hex: "#18191D")
        case .legacyLight: Color(hex: "#1A1B1E")
        case .legacyDark: Color(hex: "#F2F4F8")
        }
    }

    private var rimColor: Color {
        switch variant {
        case .ivory, .legacyLight: Color.black.opacity(0.09)
        case .blush: Color.white.opacity(0.32)
        case .obsidian, .slate, .legacyDark: Color.white.opacity(0.18)
        }
    }
}

@MainActor
enum RoweAppIconRenderer {
    static func applyDockIcon(variantIndex: Int, accentHex: String) {
        let variant = RoweIconVariant(rawValue: variantIndex) ?? .obsidian
        let view = RoweAppIconPreview(variant: variant, accentHex: accentHex, size: 512)
            .padding(44)
            .frame(width: 600, height: 600)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        if let nsImage = renderer.nsImage {
            NSApplication.shared.applicationIconImage = nsImage
        }
    }
}
