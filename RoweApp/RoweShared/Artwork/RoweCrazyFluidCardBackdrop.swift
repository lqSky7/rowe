import SwiftUI
import RoweCore

/// Checks whether a document has zero custom card styling (no custom paper color, cover, or backdrop),
/// making it eligible for the Crazy Random Card Preview fluid-marble look.
public extension RoweDocument {
    var isUnstyledForCardPreview: Bool {
        style.documentColorHex == nil
            && style.coverImageName == nil
            && style.backdropKind == .none
            && style.textColorHex == nil
    }
}

/// Lush, organic fluid-marble / liquid-silk backdrop for unstyled document card previews.
/// Deterministically assigns each card its own rich color palette and organic vortex swirl
/// from its stable `documentId` hash, rendering natively on GPU via `MeshGradient` + `Canvas`
/// across both iOS and macOS with zero `.metallib` runtime dependency.
public struct RoweCrazyFluidCardBackdrop: View {
    let seedKey: String
    let isDark: Bool

    public init(seedKey: String, isDark: Bool) {
        self.seedKey = seedKey
        self.isDark = isDark
    }

    private struct FluidPalette {
        let abyss: Color    // deepest swirl pocket
        let deep: Color     // rich anchor tone
        let mid: Color      // luminous silk body
        let bright: Color   // flowing liquid highlight
        let mist: Color     // soft atmospheric sheen
    }

    private static let palettes: [FluidPalette] = [
        // 0: Studio Cobalt (deep royal -> cerulean -> sky mist)
        FluidPalette(
            abyss: Color(hex: "#082568"),
            deep: Color(hex: "#0E42A8"),
            mid: Color(hex: "#1C7FE3"),
            bright: Color(hex: "#4CB3FA"),
            mist: Color(hex: "#8ED4FF")
        ),
        // 1: Writing Magenta (deep plum -> orchid -> lilac silk)
        FluidPalette(
            abyss: Color(hex: "#4D0F66"),
            deep: Color(hex: "#7E1F9C"),
            mid: Color(hex: "#B83ACA"),
            bright: Color(hex: "#DC6CE6"),
            mist: Color(hex: "#F2A8F5")
        ),
        // 2: Smoky Mauve (velvet taupe -> dusty lavender -> pearl)
        FluidPalette(
            abyss: Color(hex: "#4A3F54"),
            deep: Color(hex: "#6B5D75"),
            mid: Color(hex: "#8F809B"),
            bright: Color(hex: "#B5A7BF"),
            mist: Color(hex: "#D5CADC")
        ),
        // 3: Emerald Lagoon (deep pine -> jade -> seafoam silk)
        FluidPalette(
            abyss: Color(hex: "#073E3A"),
            deep: Color(hex: "#0D685E"),
            mid: Color(hex: "#1B9C8B"),
            bright: Color(hex: "#48C7B4"),
            mist: Color(hex: "#8EE5D8")
        ),
        // 4: Sunset Coral (burnt sienna -> vermilion -> peach glow)
        FluidPalette(
            abyss: Color(hex: "#6E1D1B"),
            deep: Color(hex: "#A83328"),
            mid: Color(hex: "#DB593E"),
            bright: Color(hex: "#F28B66"),
            mist: Color(hex: "#FFBEA3")
        ),
        // 5: Indigo Iris (midnight indigo -> periwinkle -> soft violet)
        FluidPalette(
            abyss: Color(hex: "#1C1A66"),
            deep: Color(hex: "#32359E"),
            mid: Color(hex: "#585ED6"),
            bright: Color(hex: "#868CF2"),
            mist: Color(hex: "#B8BEFF")
        ),
        // 6: Ocean Teal (abyssal slate -> pacific teal -> glacier)
        FluidPalette(
            abyss: Color(hex: "#0B3552"),
            deep: Color(hex: "#125E8A"),
            mid: Color(hex: "#2192BD"),
            bright: Color(hex: "#57C0E3"),
            mist: Color(hex: "#9CE0F5")
        ),
        // 7: Rose Berry (crimson wine -> raspberry -> blush)
        FluidPalette(
            abyss: Color(hex: "#5C1232"),
            deep: Color(hex: "#961E52"),
            mid: Color(hex: "#CC3B75"),
            bright: Color(hex: "#EA6FA0"),
            mist: Color(hex: "#F8AFCB")
        ),
        // 8: Amber Ochre (deep espresso -> copper -> warm honey)
        FluidPalette(
            abyss: Color(hex: "#5C2E0A"),
            deep: Color(hex: "#964E12"),
            mid: Color(hex: "#C9751E"),
            bright: Color(hex: "#E6A045"),
            mist: Color(hex: "#F7CB82")
        ),
        // 9: Forest Moss (deep cedar -> olive emerald -> sage mist)
        FluidPalette(
            abyss: Color(hex: "#183B22"),
            deep: Color(hex: "#286138"),
            mid: Color(hex: "#428E56"),
            bright: Color(hex: "#72B882"),
            mist: Color(hex: "#A8DAB2")
        ),
        // 10: Twilight Violet (obsidian purple -> royal amethyst -> wisteria)
        FluidPalette(
            abyss: Color(hex: "#2E1259"),
            deep: Color(hex: "#51248F"),
            mid: Color(hex: "#7B44C4"),
            bright: Color(hex: "#A572E6"),
            mist: Color(hex: "#CFB0F7")
        ),
        // 11: Arctic Slate (deep charcoal-blue -> steel -> ice)
        FluidPalette(
            abyss: Color(hex: "#1D2A3A"),
            deep: Color(hex: "#324963"),
            mid: Color(hex: "#4E6E91"),
            bright: Color(hex: "#799BBE"),
            mist: Color(hex: "#ADC8E3")
        )
    ]

    private var seedHash: UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in seedKey.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    private func unit(_ shift: UInt64) -> Float {
        let bits = (seedHash >> shift) & 0xFF
        return Float(bits) / 255.0
    }

    public var body: some View {
        let h = seedHash
        let palette = Self.palettes[Int(h % UInt64(Self.palettes.count))]

        // Deterministic organic warp offsets for the 4x4 mesh interior points
        let dx1 = (unit(8) - 0.5) * 0.22
        let dy1 = (unit(16) - 0.5) * 0.22
        let dx2 = (unit(24) - 0.5) * 0.24
        let dy2 = (unit(32) - 0.5) * 0.22
        let dx3 = (unit(40) - 0.5) * 0.22
        let dy3 = (unit(48) - 0.5) * 0.20

        let points: [SIMD2<Float>] = [
            SIMD2(0.0, 0.0), SIMD2(0.35 + dx1 * 0.4, 0.0), SIMD2(0.68 + dx2 * 0.4, 0.0), SIMD2(1.0, 0.0),
            SIMD2(0.0, 0.34 + dy1 * 0.4), SIMD2(0.34 + dx1, 0.36 + dy1), SIMD2(0.68 + dx2, 0.32 + dy2), SIMD2(1.0, 0.36 + dy2 * 0.4),
            SIMD2(0.0, 0.68 + dy3 * 0.4), SIMD2(0.32 - dx2 * 0.8, 0.68 + dy3), SIMD2(0.66 + dx3, 0.66 - dy1 * 0.8), SIMD2(1.0, 0.68 - dy3 * 0.4),
            SIMD2(0.0, 1.0), SIMD2(0.34 + dx3 * 0.4, 1.0), SIMD2(0.68 - dx1 * 0.4, 1.0), SIMD2(1.0, 1.0)
        ]

        let colors: [Color] = [
            palette.deep,   palette.abyss,  palette.deep,   palette.abyss,
            palette.deep,   palette.bright, palette.abyss,  palette.mid,
            palette.abyss,  palette.mid,    palette.bright, palette.deep,
            palette.deep,   palette.bright, palette.mist,   palette.mid
        ]

        let vortexX = CGFloat(0.56 + (unit(12) - 0.5) * 0.28)
        let vortexY = CGFloat(0.42 + (unit(20) - 0.5) * 0.24)
        let ribbonOffset = CGFloat((unit(28) - 0.5) * 0.26)
        let flipX = (h & 1) == 1

        ZStack {
            MeshGradient(width: 4, height: 4, points: points, colors: colors)

            // Organic fluid-marble currents + signature vortex pocket (drawn in GPU-cached Canvas)
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                // Luminous flowing silk current sweeping diagonally
                var silkPath = Path()
                silkPath.move(to: CGPoint(x: -w * 0.15, y: h * (0.72 + ribbonOffset)))
                silkPath.addCurve(
                    to: CGPoint(x: w * 1.15, y: h * (0.28 - ribbonOffset)),
                    control1: CGPoint(x: w * 0.28, y: h * (0.24 + ribbonOffset)),
                    control2: CGPoint(x: w * 0.72, y: h * (0.86 - ribbonOffset))
                )
                ctx.addFilter(.blur(radius: max(18, min(w, h) * 0.15)))
                ctx.stroke(
                    silkPath,
                    with: .linearGradient(
                        Gradient(colors: [palette.bright.opacity(0.62), palette.mist.opacity(0.48), palette.bright.opacity(0.24)]),
                        startPoint: CGPoint(x: 0, y: h),
                        endPoint: CGPoint(x: w, y: 0)
                    ),
                    style: StrokeStyle(lineWidth: max(28, min(w, h) * 0.24), lineCap: .round)
                )

                // Deep liquid vortex eye (like the Studio cobalt swirl pocket)
                let eyeW = w * 0.36
                let eyeH = h * 0.30
                let eyeRect = CGRect(
                    x: w * vortexX - eyeW * 0.5,
                    y: h * vortexY - eyeH * 0.5,
                    width: eyeW,
                    height: eyeH
                )
                ctx.fill(
                    Path(ellipseIn: eyeRect),
                    with: .color(palette.abyss.opacity(0.76))
                )

                // Secondary bright fluid crest tucked beside the vortex
                let crestRect = CGRect(
                    x: w * (1.0 - vortexX) - w * 0.24,
                    y: h * (vortexY + 0.22) - h * 0.16,
                    width: w * 0.52,
                    height: h * 0.32
                )
                ctx.fill(
                    Path(ellipseIn: crestRect),
                    with: .color(palette.mist.opacity(0.36))
                )
            }
            .scaleEffect(x: flipX ? -1 : 1, y: 1)

            // Subtle top-to-bottom legibility glaze so white title & snippet text are crisp on every palette
            LinearGradient(
                colors: [
                    Color.black.opacity(isDark ? 0.24 : 0.18),
                    Color.black.opacity(0.06),
                    Color.black.opacity(isDark ? 0.28 : 0.20)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .drawingGroup()
    }
}
