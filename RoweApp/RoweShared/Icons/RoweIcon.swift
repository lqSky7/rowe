import CoreGraphics
import Foundation
import SwiftUI
import RoweCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Environment Key

private struct RoweIconPackKey: EnvironmentKey {
    static let defaultValue: IconPackChoice = .sfSymbols
}

public extension EnvironmentValues {
    var roweIconPack: IconPackChoice {
        get { self[RoweIconPackKey.self] }
        set { self[RoweIconPackKey.self] = newValue }
    }
}

// MARK: - Cached SVG Path Parser (M/L/H/V/C/S/Q/T/A/Z)

public enum RuneSVGPathParser {
    private final class BoxedPath: NSObject {
        let path: CGPath
        init(_ path: CGPath) { self.path = path }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, BoxedPath> = {
        let c = NSCache<NSString, BoxedPath>()
        c.countLimit = 4096
        return c
    }()

    public static func cgPath(from d: String) -> CGPath {
        let key = d as NSString
        if let cached = cache.object(forKey: key) {
            return cached.path
        }
        let built = parse(d)
        cache.setObject(BoxedPath(built), forKey: key)
        return built
    }

    private static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        let chars = Array(d.utf8)
        let n = chars.count
        var i = 0

        func skipSep() {
            while i < n {
                let c = chars[i]
                if c == 32 || c == 9 || c == 10 || c == 13 || c == 44 { i += 1 } else { break }
            }
        }

        func isCmd(_ c: UInt8) -> Bool {
            (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
        }

        func readNumber() -> CGFloat? {
            skipSep()
            guard i < n else { return nil }
            let start = i
            if chars[i] == 43 || chars[i] == 45 { i += 1 } // + or -
            var hasDot = false
            var hasDigit = false
            while i < n {
                let c = chars[i]
                if c >= 48 && c <= 57 {
                    hasDigit = true
                    i += 1
                } else if c == 46 && !hasDot {
                    hasDot = true
                    i += 1
                } else {
                    break
                }
            }
            if hasDigit, i < n, (chars[i] == 101 || chars[i] == 69) { // e/E
                let expPos = i
                i += 1
                if i < n && (chars[i] == 43 || chars[i] == 45) { i += 1 }
                var expDigit = false
                while i < n && chars[i] >= 48 && chars[i] <= 57 {
                    expDigit = true
                    i += 1
                }
                if !expDigit { i = expPos }
            }
            guard hasDigit else {
                i = start
                return nil
            }
            let str = String(decoding: chars[start..<i], as: UTF8.self)
            return Double(str).map { CGFloat($0) }
        }

        func readFlag() -> Bool? {
            skipSep()
            guard i < n else { return nil }
            if chars[i] == 48 { i += 1; return false }
            if chars[i] == 49 { i += 1; return true }
            return nil
        }

        var cur = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastControl = CGPoint.zero
        var lastCmd: UInt8 = 0
        var cmd: UInt8 = 0

        while true {
            skipSep()
            guard i < n else { break }
            if isCmd(chars[i]) {
                cmd = chars[i]
                i += 1
            } else if cmd == 0 {
                break
            }

            switch cmd {
            case 77, 109: // M, m
                guard let x = readNumber(), let y = readNumber() else { break }
                let pt = cmd == 109 ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                cur = pt
                subpathStart = pt
                lastControl = pt
                lastCmd = cmd
                cmd = (cmd == 109) ? 108 : 76 // subsequent pairs are l/L
            case 76, 108: // L, l
                guard let x = readNumber(), let y = readNumber() else { break }
                let pt = cmd == 108 ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                cur = pt
                lastControl = pt
                lastCmd = cmd
            case 72, 104: // H, h
                guard let x = readNumber() else { break }
                let pt = CGPoint(x: cmd == 104 ? cur.x + x : x, y: cur.y)
                path.addLine(to: pt)
                cur = pt
                lastControl = pt
                lastCmd = cmd
            case 86, 118: // V, v
                guard let y = readNumber() else { break }
                let pt = CGPoint(x: cur.x, y: cmd == 118 ? cur.y + y : y)
                path.addLine(to: pt)
                cur = pt
                lastControl = pt
                lastCmd = cmd
            case 67, 99: // C, c
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == 99)
                let c1 = rel ? CGPoint(x: cur.x + x1, y: cur.y + y1) : CGPoint(x: x1, y: y1)
                let c2 = rel ? CGPoint(x: cur.x + x2, y: cur.y + y2) : CGPoint(x: x2, y: y2)
                let pt = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, control1: c1, control2: c2)
                cur = pt
                lastControl = c2
                lastCmd = cmd
            case 83, 115: // S, s
                guard let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == 115)
                let c1: CGPoint
                if lastCmd == 67 || lastCmd == 99 || lastCmd == 83 || lastCmd == 115 {
                    c1 = CGPoint(x: 2 * cur.x - lastControl.x, y: 2 * cur.y - lastControl.y)
                } else {
                    c1 = cur
                }
                let c2 = rel ? CGPoint(x: cur.x + x2, y: cur.y + y2) : CGPoint(x: x2, y: y2)
                let pt = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, control1: c1, control2: c2)
                cur = pt
                lastControl = c2
                lastCmd = cmd
            case 81, 113: // Q, q
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == 113)
                let c1 = rel ? CGPoint(x: cur.x + x1, y: cur.y + y1) : CGPoint(x: x1, y: y1)
                let pt = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, control: c1)
                cur = pt
                lastControl = c1
                lastCmd = cmd
            case 84, 116: // T, t
                guard let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == 116)
                let c1: CGPoint
                if lastCmd == 81 || lastCmd == 113 || lastCmd == 84 || lastCmd == 116 {
                    c1 = CGPoint(x: 2 * cur.x - lastControl.x, y: 2 * cur.y - lastControl.y)
                } else {
                    c1 = cur
                }
                let pt = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, control: c1)
                cur = pt
                lastControl = c1
                lastCmd = cmd
            case 65, 97: // A, a (elliptical arc)
                guard let rxIn = readNumber(), let ryIn = readNumber(),
                      let xRotDeg = readNumber(),
                      let largeArc = readFlag(), let sweep = readFlag(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = (cmd == 97)
                let endPt = rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
                addSVGArc(to: path, from: cur, to: endPt, rx: abs(rxIn), ry: abs(ryIn), xAxisRotationDeg: xRotDeg, largeArc: largeArc, sweep: sweep)
                cur = endPt
                lastControl = endPt
                lastCmd = cmd
            case 90, 122: // Z, z
                path.closeSubpath()
                cur = subpathStart
                lastControl = subpathStart
                lastCmd = cmd
                cmd = 0
            default:
                cmd = 0
            }
        }
        return path
    }

    private static func addSVGArc(
        to path: CGMutablePath,
        from p1: CGPoint,
        to p2: CGPoint,
        rx rxIn: CGFloat,
        ry ryIn: CGFloat,
        xAxisRotationDeg: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        guard rxIn > 0.0001, ryIn > 0.0001, p1 != p2 else {
            path.addLine(to: p2)
            return
        }
        let phi = xAxisRotationDeg * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (p1.x - p2.x) / 2.0
        let dy2 = (p1.y - p2.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rx = rxIn
        var ry = ryIn
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let s = sqrt(lambda)
            rx *= s
            ry *= s
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let coef = (largeArc == sweep ? -1.0 : 1.0) * (den > 0 ? sqrt(num / den) : 0)
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2.0

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            let clamped = max(-1.0, min(1.0, len > 0 ? dot / len : 1.0))
            let sign: CGFloat = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
            return sign * acos(clamped)
        }

        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var dTheta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        else if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / CGFloat(segments)
        let t = (4.0 / 3.0) * tan(delta / 4.0)

        for seg in 0..<segments {
            let a1 = theta1 + CGFloat(seg) * delta
            let a2 = a1 + delta
            let cos1 = cos(a1), sin1 = sin(a1)
            let cos2 = cos(a2), sin2 = sin(a2)

            let e1x = cos1 - t * sin1
            let e1y = sin1 + t * cos1
            let e2x = cos2 + t * sin2
            let e2y = sin2 - t * cos2

            func mapPt(_ ux: CGFloat, _ uy: CGFloat) -> CGPoint {
                let x = rx * ux
                let y = ry * uy
                return CGPoint(x: cosPhi * x - sinPhi * y + cx, y: sinPhi * x + cosPhi * y + cy)
            }

            path.addCurve(to: mapPt(cos2, sin2), control1: mapPt(e1x, e1y), control2: mapPt(e2x, e2y))
        }
    }
}

// MARK: - SwiftUI Icon View (SF Symbols or Rune Icons)

public struct RoweIcon: View {
    @Environment(\.roweIconPack) private var envPack

    public let systemName: String
    public var size: CGFloat
    public var weight: Font.Weight
    public var packOverride: IconPackChoice?

    public init(
        _ systemName: String,
        size: CGFloat = 16,
        weight: Font.Weight = .medium,
        pack: IconPackChoice? = nil
    ) {
        self.systemName = systemName
        self.size = size
        self.weight = weight
        self.packOverride = pack
    }

    private var activePack: IconPackChoice {
        packOverride ?? envPack
    }

    public var body: some View {
        if let styleKey = activePack.runeStyleKey,
           let glyph = RoweRuneIconCatalog.glyph(forSystemName: systemName, styleKey: styleKey) {
            let effectiveSize = activePack.isColored ? size * 1.28 : size * 1.12
            RuneGlyphCanvas(glyph: glyph, size: effectiveSize, weight: weight)
                .frame(width: effectiveSize, height: effectiveSize)
                .accessibilityHidden(true)
        } else {
            Image(systemName: systemName)
                .font(.system(size: size, weight: weight))
        }
    }
}

private struct RuneGlyphCanvas: View {
    let glyph: RuneSVGGlyph
    let size: CGFloat
    let weight: Font.Weight

    private var strokeMultiplier: CGFloat {
        switch weight {
        case .ultraLight, .thin, .light: return 0.86
        case .regular: return 0.94
        case .medium: return 1.0
        case .semibold: return 1.08
        case .bold, .heavy, .black: return 1.16
        default: return 1.0
        }
    }

    private static func swiftUIColor(hex24: UInt32) -> Color {
        let r = Double((hex24 >> 16) & 0xFF) / 255.0
        let g = Double((hex24 >> 8) & 0xFF) / 255.0
        let b = Double(hex24 & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    var body: some View {
        Canvas { ctx, canvasSize in
            let vw = max(1.0, CGFloat(glyph.width))
            let vh = max(1.0, CGFloat(glyph.height))
            let scale = min(canvasSize.width / vw, canvasSize.height / vh)
            let dx = (canvasSize.width - vw * scale) * 0.5
            let dy = (canvasSize.height - vh * scale) * 0.5
            let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)

            for spec in glyph.paths {
                let rawCG = RuneSVGPathParser.cgPath(from: spec.d)
                guard let transformed = rawCG.copy(using: [transform]) else { continue }
                let path = Path(transformed)
                let fillStyle = FillStyle(eoFill: spec.eoFill)
                if let hex = spec.fillHex {
                    ctx.fill(path, with: .color(Self.swiftUIColor(hex24: hex)), style: fillStyle)
                    continue
                }
                switch spec.role {
                case 2: // primaryFill
                    ctx.fill(path, with: .foreground, style: fillStyle)
                case 3: // softFill (duotone body)
                    var softCtx = ctx
                    softCtx.opacity = 0.22
                    softCtx.fill(path, with: .foreground, style: fillStyle)
                case 1: // secondaryStroke
                    var duoCtx = ctx
                    duoCtx.opacity = 0.42
                    let lw = max(1.0, CGFloat(spec.strokeWidth) * scale * strokeMultiplier)
                    duoCtx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                default: // 0: primaryStroke
                    let lw = max(1.0, CGFloat(spec.strokeWidth) * scale * strokeMultiplier)
                    ctx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

// MARK: - Platform Image Renderer (for UITabBarItem / AppKit menus)

public enum RoweIconRenderer {
    #if canImport(UIKit)
    private static func uiColor(hex24: UInt32) -> UIColor {
        let r = CGFloat((hex24 >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex24 >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex24 & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    @MainActor
    private static func renderGlyph(_ glyph: RuneSVGGlyph, size: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let canvasSize = CGSize(width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let vw = max(1.0, CGFloat(glyph.width))
            let vh = max(1.0, CGFloat(glyph.height))
            let scale = min(canvasSize.width / vw, canvasSize.height / vh)
            let dx = (canvasSize.width - vw * scale) * 0.5
            let dy = (canvasSize.height - vh * scale) * 0.5
            let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)

            cg.setLineCap(.round)
            cg.setLineJoin(.round)

            for spec in glyph.paths {
                let rawCG = RuneSVGPathParser.cgPath(from: spec.d)
                guard let transformed = rawCG.copy(using: [transform]) else { continue }
                cg.saveGState()
                cg.addPath(transformed)
                if let hex = spec.fillHex {
                    cg.setFillColor(uiColor(hex24: hex).cgColor)
                    cg.fillPath(using: spec.eoFill ? .evenOdd : .winding)
                    cg.restoreGState()
                    continue
                }
                switch spec.role {
                case 2:
                    cg.setFillColor(UIColor.label.cgColor)
                    cg.fillPath(using: spec.eoFill ? .evenOdd : .winding)
                case 3:
                    cg.setFillColor(UIColor.label.withAlphaComponent(0.24).cgColor)
                    cg.fillPath(using: spec.eoFill ? .evenOdd : .winding)
                case 1:
                    cg.setStrokeColor(UIColor.label.withAlphaComponent(0.45).cgColor)
                    cg.setLineWidth(max(1.1, CGFloat(spec.strokeWidth) * scale))
                    cg.strokePath()
                default:
                    cg.setStrokeColor(UIColor.label.cgColor)
                    cg.setLineWidth(max(1.1, CGFloat(spec.strokeWidth) * scale))
                    cg.strokePath()
                }
                cg.restoreGState()
            }
        }
        return img.withRenderingMode(glyph.isMulticolor ? .alwaysOriginal : .alwaysTemplate)
    }

    @MainActor
    public static func uiImage(systemName: String, size: CGFloat = 22, pack: IconPackChoice) -> UIImage? {
        guard let styleKey = pack.runeStyleKey,
              let glyph = RoweRuneIconCatalog.glyph(forSystemName: systemName, styleKey: styleKey) else {
            return UIImage(systemName: systemName)
        }
        return renderGlyph(glyph, size: size)
    }

    /// Returns (unselectedImage, selectedImage) for iOS UITabBarItem.
    /// When Pastel is active, unselected tabs render as crisp MingCute monochrome outlines
    /// and the active tab renders in flat pastel color (.alwaysOriginal).
    @MainActor
    public static func tabBarImages(systemName: String, size: CGFloat = 22, pack: IconPackChoice) -> (image: UIImage?, selectedImage: UIImage?) {
        guard let activeStyleKey = pack.runeStyleKey else {
            let sf = UIImage(systemName: systemName)
            return (sf, sf)
        }
        let inactiveStyleKey = (pack == .pastel || pack == .mingcuteFill || pack == .mingcuteDuotone)
            ? "mingcute_line"
            : activeStyleKey
        let inactiveSize = size * 1.16
        let activeSize = pack.isColored ? size * 1.32 : size * 1.18
        let inactiveImg = RoweRuneIconCatalog.glyph(forSystemName: systemName, styleKey: inactiveStyleKey)
            .map { renderGlyph($0, size: inactiveSize) } ?? UIImage(systemName: systemName)
        let activeImg = RoweRuneIconCatalog.glyph(forSystemName: systemName, styleKey: activeStyleKey)
            .map { renderGlyph($0, size: activeSize) } ?? inactiveImg
        return (inactiveImg, activeImg)
    }
    #endif
}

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
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 10) {
            ForEach(IconPackChoice.allCases) { pack in
                let isSelected = selection == pack
                Button {
                    selection = pack
                    onSelect?(pack)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            ForEach(previewSymbols, id: \.self) { sym in
                                RoweIcon(sym, size: 19, weight: .semibold, pack: pack)
                                    .foregroundStyle(isSelected ? accentColor : .primary)
                            }
                            Spacer(minLength: 0)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(pack.label)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(pack.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
