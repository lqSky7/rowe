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
    static let defaultValue: IconPackChoice = .iconSe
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

    static func iconSeSize(_ size: CGFloat) -> CGFloat {
        #if os(macOS)
        return size * 1.26
        #else
        return size * 1.12
        #endif
    }

    public var body: some View {
        if activePack == .iconSe, let entry = RoweIconSe.resolve(systemName, size: Self.iconSeSize(size)) {
            RoweIconSeArtwork(entry:entry, size:Self.iconSeSize(size), frame:0, fallback:systemName)
        } else if let styleKey = activePack.runeStyleKey,
           let glyph = RoweRuneIconCatalog.glyph(forSystemName: systemName, styleKey: styleKey) {
            #if os(macOS)
            let effectiveSize = size * 1.26
            if let nsImg = RoweIconRenderer.nsImage(
                systemName: systemName,
                styleKey: styleKey,
                glyph: glyph,
                size: effectiveSize,
                weight: weight
            ) {
                Image(nsImage: nsImg)
                    .renderingMode(glyph.isMulticolor ? .original : .template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: effectiveSize, height: effectiveSize)
                    .accessibilityHidden(true)
            } else {
                RuneGlyphCanvas(glyph: glyph, size: effectiveSize, weight: weight)
                    .frame(width: effectiveSize, height: effectiveSize)
                    .accessibilityHidden(true)
            }
            #elseif canImport(UIKit)
            let effectiveSize = size * 1.12
            if let uiImg = RoweIconRenderer.cachedUIImage(
                systemName: systemName,
                styleKey: styleKey,
                glyph: glyph,
                size: effectiveSize,
                weight: weight
            ) {
                Image(uiImage: uiImg)
                    .renderingMode(glyph.isMulticolor ? .original : .template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: effectiveSize, height: effectiveSize)
                    .accessibilityHidden(true)
            } else {
                RuneGlyphCanvas(glyph: glyph, size: effectiveSize, weight: weight)
                    .frame(width: effectiveSize, height: effectiveSize)
                    .accessibilityHidden(true)
            }
            #else
            let effectiveSize = size * 1.12
            RuneGlyphCanvas(glyph: glyph, size: effectiveSize, weight: weight)
                .frame(width: effectiveSize, height: effectiveSize)
                .accessibilityHidden(true)
            #endif
        } else {
            #if os(macOS)
            let sfSize = size * 1.16
            #else
            let sfSize = size
            #endif
            Image(systemName: systemName)
                .font(.system(size: sfSize, weight: weight))
        }
    }
}

private struct RuneGlyphCanvas: View {
    let glyph: RuneSVGGlyph
    let size: CGFloat
    let weight: Font.Weight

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
                ctx.fill(path, with:.foreground, style:fillStyle)
            }
        }
    }
}

// MARK: - Platform Image Renderer (High-DPI Template / Original Images for macOS & iOS)

public enum RoweIconRenderer {
    private static func renderCGImage(
        glyph: RuneSVGGlyph,
        size: CGFloat,
        scaleFactor: CGFloat
    ) -> CGImage? {
        let safeSize = max(1.0, size)
        let px = max(1, Int(ceil(safeSize * scaleFactor)))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        cg.interpolationQuality = .high

        let sx = CGFloat(px) / safeSize
        cg.translateBy(x: 0, y: CGFloat(px))
        cg.scaleBy(x: sx, y: -sx)

        let vw = max(1.0, CGFloat(glyph.width))
        let vh = max(1.0, CGFloat(glyph.height))
        let scale = min(safeSize / vw, safeSize / vh)
        let dx = (safeSize - vw * scale) * 0.5
        let dy = (safeSize - vh * scale) * 0.5
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)

        cg.setFillColor(CGColor(srgbRed:0, green:0, blue:0, alpha:1))
        for spec in glyph.paths {
            let raw = RuneSVGPathParser.cgPath(from:spec.d)
            guard let path = raw.copy(using:[transform]) else { continue }
            cg.addPath(path)
            cg.fillPath(using:spec.eoFill ? .evenOdd : .winding)
        }
        return cg.makeImage()
    }

    #if canImport(AppKit)
    nonisolated(unsafe) private static let nsImageCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 512
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()

    public static func nsImage(
        systemName: String,
        styleKey: String,
        glyph: RuneSVGGlyph,
        size: CGFloat,
        weight: Font.Weight = .medium
    ) -> NSImage? {
        let quantized = Int((max(1.0, size) * 4.0).rounded())
        let key = "\(systemName)|\(styleKey)|\(quantized)" as NSString
        if let cached = nsImageCache.object(forKey: key) {
            return cached
        }
        guard let cgImg = renderCGImage(
            glyph: glyph,
            size: size,
            scaleFactor: 4.0
        ) else {
            return nil
        }
        let img = NSImage(cgImage: cgImg, size: NSSize(width: size, height: size))
        img.isTemplate = !glyph.isMulticolor
        nsImageCache.setObject(img, forKey: key, cost: max(512, cgImg.bytesPerRow * cgImg.height))
        return img
    }
    #endif

    #if canImport(UIKit)
    nonisolated(unsafe) private static let uiImageCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 512
        c.totalCostLimit = 8 * 1024 * 1024
        return c
    }()

    public static func cachedUIImage(
        systemName: String,
        styleKey: String,
        glyph: RuneSVGGlyph,
        size: CGFloat,
        weight: Font.Weight = .medium
    ) -> UIImage? {
        let quantized = Int((max(1.0, size) * 3.0).rounded())
        let key = "\(systemName)|\(styleKey)|\(quantized)" as NSString
        if let cached = uiImageCache.object(forKey: key) {
            return cached
        }
        let scaleFactor: CGFloat = 3.0
        guard let cgImg = renderCGImage(
            glyph: glyph,
            size: size,
            scaleFactor: scaleFactor
        ) else {
            return nil
        }
        let img = UIImage(cgImage: cgImg, scale: scaleFactor, orientation: .up)
            .withRenderingMode(glyph.isMulticolor ? .alwaysOriginal : .alwaysTemplate)
        uiImageCache.setObject(img, forKey: key, cost: max(512, cgImg.bytesPerRow * cgImg.height))
        return img
    }

    @MainActor
    public static func uiImage(systemName: String, size: CGFloat = 22, pack: IconPackChoice) -> UIImage? {
        if pack == .iconSe, let e = RoweIconSe.resolve(systemName,size:size),
           let p = RoweIconSe.planes(e,size:size,scale:UIScreen.main.scale,frame:0,padded:false) {
            // The host (including UITabBar) owns tint and selected/disabled contrast.
            let logicalScale = CGFloat(p.silhouette.width) / size
            return UIImage(cgImage:p.silhouette,scale:logicalScale,orientation:.up).withRenderingMode(.alwaysTemplate)
        }
        if let k = pack.runeStyleKey, let glyph = RoweRuneIconCatalog.glyph(forSystemName:systemName,styleKey:k) {
            return cachedUIImage(systemName:systemName, styleKey:k, glyph:glyph, size:size)
        }
        return UIImage(systemName:systemName)
    }

    /// Center the optical drawing in one fixed tab-item canvas. At 22pt this is
    /// 29.7pt (including clearance), not a different-sized image on every tick.
    /// Cropping to the unpadded rest rectangle would cut off the books' upward
    /// lift and the pin's diagonal overshoot. Never fit or trim individual poses.
    @MainActor
    private static func tabBarIconSeImage(systemName: String, size: CGFloat, selected: Bool,
                                          displayScale: CGFloat, frame: Int, requiresMotion: Bool) -> UIImage? {
        let optical = size * (selected ? 1.18 : 1.16)
        let viewport = size * 1.35
        guard viewport.isFinite, let entry = RoweIconSe.resolve(systemName, size: optical),
              (!requiresMotion || entry.frames > 1), (0..<entry.frames).contains(frame) else { return nil }
        // Page 84 is the end pose. Use the actual rest data at the endpoint
        // too, so completion/cancellation never leaves rasterization drift.
        let sample = frame == entry.frames - 1 ? 0 : frame
        guard let planes = RoweIconSe.planes(entry, size: optical, scale: displayScale, frame: sample, padded: true)
        else { return nil }
        let unit = planes.silhouette.width / 5
        let opticalPixels = unit * 3
        let extra = Int(ceil(CGFloat(opticalPixels) * ((viewport / optical - 1) / 2)))
        let inset = max(0, unit - extra)
        let side = planes.silhouette.width - 2 * inset
        let rect = CGRect(x: CGFloat(inset), y: CGFloat(inset), width: CGFloat(side), height: CGFloat(side))
        guard let cropped = planes.silhouette.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped, scale: CGFloat(side) / viewport, orientation: .up)
            .withRenderingMode(.alwaysTemplate)
    }

    /// A native control owns its clock, tint, selected state and exact original
    /// image. Ask for one frame at a time, not a decoded movie for each tab.
    @MainActor
    static func tabBarSelectedFrame(systemName: String, size: CGFloat = 22,
                                    displayScale: CGFloat, frame: Int) -> UIImage? {
        tabBarIconSeImage(systemName: systemName, size: size, selected: true,
                          displayScale: displayScale, frame: frame, requiresMotion: true)
    }

    @MainActor
    public static func tabBarImages(systemName: String, size: CGFloat = 22, pack: IconPackChoice,
                                    displayScale: CGFloat? = nil) -> (image: UIImage?, selectedImage: UIImage?) {
        if pack == .sfSymbols {
            let image = UIImage(systemName:systemName); return (image,image)
        }
        if pack == .iconSe {
            let scale = displayScale ?? UIScreen.main.scale
            if let normal = tabBarIconSeImage(systemName: systemName, size: size, selected: false,
                                              displayScale: scale, frame: 0, requiresMotion: false),
               let selected = tabBarIconSeImage(systemName: systemName, size: size, selected: true,
                                                displayScale: scale, frame: 0, requiresMotion: false) {
                return (normal, selected)
            }
        }
        return (uiImage(systemName:systemName,size:size*1.16,pack:pack),
                uiImage(systemName:systemName,size:size*1.18,pack:pack))
    }
    #endif
}

public extension RoweIconRenderer {
    #if canImport(AppKit) && !canImport(UIKit)
    @MainActor
    static func nsImage(systemName: String, size: CGFloat = 22, pack: IconPackChoice) -> NSImage? {
        if pack == .iconSe, let e = RoweIconSe.resolve(systemName,size:size),
           let p = RoweIconSe.planes(e,size:size,scale:3,frame:0,padded:false) {
            let image = NSImage(cgImage:p.silhouette,size:NSSize(width:size,height:size))
            image.isTemplate = true
            return image
        }
        if let k = pack.runeStyleKey, let glyph = RoweRuneIconCatalog.glyph(forSystemName:systemName,styleKey:k) {
            return nsImage(systemName:systemName,styleKey:k,glyph:glyph,size:size)
        }
        return NSImage(systemSymbolName:systemName,accessibilityDescription:nil)
    }
    #endif
    @MainActor
    static func swiftUIImage(systemName: String, size: CGFloat = 22, pack: IconPackChoice) -> Image? {
        if pack == .sfSymbols { return Image(systemName:systemName) }
        #if canImport(UIKit)
        return uiImage(systemName:systemName,size:size,pack:pack).map { Image(uiImage:$0).renderingMode(.template) }
        #elseif canImport(AppKit)
        return nsImage(systemName:systemName,size:size,pack:pack).map { Image(nsImage:$0).renderingMode(.template) }
        #else
        return Image(systemName:systemName)
        #endif
    }
}
