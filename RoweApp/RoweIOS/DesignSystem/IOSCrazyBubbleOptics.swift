import SwiftUI
import UIKit

// MARK: - Shared Optical Shell & Magnified Glyph Lens for CrazyTask & Crazy Pinboard Composers

/// Renders the physical 3D glass shell around a morphing liquid glass bubble:
/// - Touch-down & reverse-dock luminous 3-band caustic crescent arc (harmonized with app accent)
/// - Crisp dark refractive meniscus hairline + bright inner top-leading specular crescent lip
/// - Subtle prismatic bevel whisper while optically active (fading cleanly when settled for typing legibility)
struct CrazyBubbleGlassShellOverlay: View {
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let opticalPower: Double
    let frostProgress: Double
    let causticProgress: Double
    let causticDirection: CGPoint
    let accentColor: Color
    let isDark: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool

    private static let haloPadding: CGFloat = 24

    private var accentRGBA: (Float, Float, Float, Float) {
        let ui = UIColor(accentColor)
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let resolved = ui.resolvedColor(with: traits)
        var r: CGFloat = 0.2
        var g: CGFloat = 0.5
        var b: CGFloat = 1.0
        var a: CGFloat = 1.0
        if !resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var w: CGFloat = 0.5
            if resolved.getWhite(&w, alpha: &a) {
                r = w; g = w; b = w
            }
        }
        return (Float(r), Float(g), Float(b), Float(a))
    }

    var body: some View {
        if reduceTransparency {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(isDark ? 0.22 : 0.16),
                    lineWidth: 1.0
                )
                .frame(width: width, height: height)
                .allowsHitTesting(false)
        } else {
            let pad = Self.haloPadding
            let canvasW = width + pad * 2
            let canvasH = height + pad * 2
            let rgba = accentRGBA
            let effectiveOptical = reduceMotion ? opticalPower * 0.42 : opticalPower
            let effectiveCaustic = reduceMotion ? causticProgress * 0.50 : causticProgress
            let shaderActive = effectiveOptical > 0.004 || frostProgress > 0.004 || effectiveCaustic > 0.004

            Color.clear
                .frame(width: canvasW, height: canvasH)
                .colorEffect(
                    ShaderLibrary.crazyBubbleGlassShell(
                        .float2(Float(canvasW), Float(canvasH)),
                        .float(Float(pad)),
                        .float(Float(cornerRadius)),
                        .float(Float(effectiveOptical)),
                        .float(Float(frostProgress)),
                        .float(Float(effectiveCaustic)),
                        .float2(Float(causticDirection.x), Float(causticDirection.y)),
                        .float4(rgba.0, rgba.1, rgba.2, rgba.3),
                        .float(isDark ? 1.0 : 0.0)
                    ),
                    isEnabled: shaderActive
                )
                .allowsHitTesting(false)
        }
    }
}

/// Pure-SwiftUI magnified `+` / `pin.fill` glyph rendered BEHIND the high-IOR spherical Metal lens
/// (`crazyBubbleOpticalGlyphLens`) for live 1:1 finger-scrubbed magnification, Snell/TIR rim folding,
/// and 5-band spectral chromatic dispersion with zero main-thread snapshot overhead.
struct CrazyBubbleOpticalGlyphView: View {
    let systemName: String
    let basePointSize: CGFloat
    let bubbleSize: CGSize
    let cornerRadius: CGFloat
    let isResting: Bool
    let isTouching: Bool
    let dragProgress: Double
    let parallaxOffset: CGSize
    let cornerOffset: CGFloat
    let opticalPower: Double
    let dispersion: Double
    let isDark: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool

    var body: some View {
        let clampedProgress = min(1.0, max(0.0, dragProgress))
        let smoothDrag = clampedProgress * clampedProgress * (3.0 - 2.0 * clampedProgress)

        // 1:1 finger-scrubbed magnification behind the optical dome:
        // Rest = 1.0x, touch-down = 1.14x subtle wake-up swell, pull-up = 1.0x -> 2.15x crystal magnification!
        let touchBoost: CGFloat = (isResting && isTouching) ? 0.14 : 0.0
        let dragMag: CGFloat = isResting ? 0.0 : CGFloat(1.15 * smoothDrag)
        let glyphScale: CGFloat = 1.0 + touchBoost + dragMag

        let activeFontSize: CGFloat = isResting
            ? basePointSize
            : max(18, min(basePointSize + 4, min(bubbleSize.width, bubbleSize.height) * 0.40))

        // Optical power & dispersion ramp cleanly with touch-down and drag progress (0 at untouched rest)
        let activePower: Double = {
            if reduceMotion || reduceTransparency { return 0 }
            if isResting {
                return isTouching ? 0.34 : 0.0
            }
            return min(1.18, max(0.42, opticalPower) * (0.62 + 0.56 * smoothDrag))
        }()

        let activeDispersion: Double = {
            if reduceMotion || reduceTransparency { return 0 }
            if isResting {
                return isTouching ? 0.28 : 0.0
            }
            return min(1.18, max(0.38, dispersion) * (0.58 + 0.64 * smoothDrag))
        }()

        let offsetX = (isResting ? cornerOffset : 0) + (isResting ? 0 : parallaxOffset.width)
        let offsetY = (isResting ? cornerOffset : 0) + (isResting ? 0 : parallaxOffset.height)

        let rawGlyph = ZStack {
            RoweIcon(systemName, size: 15)
                .font(.system(size: activeFontSize, weight: .semibold))
                .foregroundStyle(.primary)
                .scaleEffect(glyphScale)
                .offset(x: offsetX, y: offsetY)
        }
        .frame(width: max(24, bubbleSize.width), height: max(24, bubbleSize.height))

        let lensEnabled = activePower > 0.005 || activeDispersion > 0.005

        rawGlyph
            .compositingGroup()
            .layerEffect(
                ShaderLibrary.crazyBubbleOpticalGlyphLens(
                    .float2(Float(max(24, bubbleSize.width)), Float(max(24, bubbleSize.height))),
                    .float(Float(cornerRadius)),
                    .float(Float(activePower)),
                    .float(Float(activeDispersion)),
                    .float(isDark ? 1.0 : 0.0)
                ),
                maxSampleOffset: CGSize(width: 80, height: 80),
                isEnabled: lensEnabled
            )
    }
}

/// Settled composer legibility material:
/// - Light Mode uses `.thinMaterial` for richer frosted pearl legibility & daylight contrast
/// - Dark Mode uses `.ultraThinMaterial` for sleek translucent depth
/// - Reduce Transparency uses high-contrast solid system surfaces
struct CrazyBubbleSettledMaterialFill: View {
    let cornerRadius: CGFloat
    let opacity: Double
    let isDark: Bool
    let reduceTransparency: Bool

    var body: some View {
        if opacity <= 0.002 && !reduceTransparency {
            EmptyView()
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            if reduceTransparency {
                shape
                    .fill(isDark ? Color(uiColor: .secondarySystemBackground) : Color(uiColor: .systemBackground))
                    .opacity(max(0.92, opacity))
            } else if isDark {
                shape
                    .fill(.ultraThinMaterial)
                    .opacity(opacity)
            } else {
                shape
                    .fill(.thinMaterial)
                    .opacity(opacity)
            }
        }
    }
}
