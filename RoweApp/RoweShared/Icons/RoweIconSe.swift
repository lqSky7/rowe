import Compression
import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Compare successive actual view inputs, not an event stream per visible icon.
struct RoweIconInteraction<Pack: Equatable>: Equatable {
    enum Response: Equatable { case unchanged, play, rest }
    let pack: Pack
    let symbol: String
    let trigger: Int
    let active: Bool
    let allowed: Bool

    func response(to previous: Self) -> Response {
        // A recycled row, returning foreground scene or re-enabled motion
        // must not replay an old gesture. Deselecting takes precedence over
        // a changed trigger/label in the very same SwiftUI transaction.
        guard previous.allowed, allowed, pack == previous.pack,
              !(previous.active && !active) else { return .rest }
        if trigger != previous.trigger || (!previous.active && active) { return .play }
        return symbol == previous.symbol ? .unchanged : .rest
    }
}

/// The bundle is generated from the *released*, provenance-gated iconSe SVGs.
/// Every page is one authored pose (including its real stroke weights and path geometry).
/// The renderer is main-actor isolated; Quartz documents never cross a thread.
@MainActor
enum RoweIconSe {
    private struct Manifest: Decodable {
        let version: Int
        let fps: Int
        let duration: Int
        let aliases: [String: Alias]
        let glyphs: [String: Master]

        struct Alias: Decodable {
            let slug: String
            let degrees: Int
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                slug = try c.decode(String.self); degrees = try c.decode(Int.self)
            }
        }
        struct Master: Decodable {
            let compact: String, standard: String, large: String, frames: Int
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                compact = try c.decode(String.self); standard = try c.decode(String.self)
                large = try c.decode(String.self); frames = try c.decode(Int.self)
            }
            func id(size: CGFloat) -> String {
                if size <= 20 { return compact }
                if size < 36 { return standard }
                return large
            }
        }
    }
    // A monotonic one-shot timeline. A missing sample means restore the exact
    // resting asset and remove the clock, never hold a last or synthetic pose.
    static let playbackMilliseconds = 1400
    static let playbackFramesPerSecond = 60
    static func playbackFrame(elapsed: TimeInterval, frames: Int) -> Int? {
        guard frames > 1, elapsed.isFinite, elapsed >= 0,
              elapsed < Double(playbackMilliseconds) / 1000 else { return nil }
        return min(frames - 1, Int((elapsed * Double(playbackFramesPerSecond)).rounded(.down)))
    }

    struct Entry {
        let id: String, degrees: Int, frames: Int
    }
    final class Planes {
        let ink: CGImage
        let pigment: CGImage?
        let silhouette: CGImage
        init(_ ink: CGImage, _ pigment: CGImage?, _ silhouette: CGImage) {
            self.ink = ink; self.pigment = pigment; self.silhouette = silhouette
        }
        var cost: Int {
            ink.bytesPerRow * ink.height
              + (pigment.map { $0.bytesPerRow * $0.height } ?? 0)
              + (pigment != nil ? silhouette.bytesPerRow * silhouette.height : 0)
        }
    }
    private final class Document { let pdf: CGPDFDocument; init(_ pdf: CGPDFDocument) { self.pdf = pdf } }

    #if ROWE_TRANSITION_TEST
    // Probe-only: attribute actual native raster work to the measured scroll
    // samples. The normal app has neither counters nor timing calls.
    struct TransitionRasterWork {
        var requests = 0
        var misses = 0
        var motionMisses = 0
        var missSeconds = 0.0
    }
    private(set) static var transitionRasterWork = TransitionRasterWork()
    #endif

    private static let root = Bundle.main.url(forResource: "RoweIconSe", withExtension: "bundle")
    private static let manifest: Manifest? = {
        guard let u = root?.appendingPathComponent("catalog.json"),
              let data = try? Data(contentsOf: u),
              let m = try? JSONDecoder().decode(Manifest.self, from: data),
              m.version == 1, m.fps == playbackFramesPerSecond, m.duration == playbackMilliseconds else { return nil }
        return m
    }()
    private static let docs: NSCache<NSString, Document> = {
        let c = NSCache<NSString, Document>(); c.countLimit = 128; c.totalCostLimit = 8 * 1024 * 1024; return c
    }()
    private static let images: NSCache<NSString, Planes> = {
        let c = NSCache<NSString, Planes>(); c.countLimit = 512; c.totalCostLimit = 12 * 1024 * 1024
        return c
    }()
    static func resolve(_ systemName: String, size: CGFloat) -> Entry? {
        let key = systemName.hasSuffix(".fill") ? String(systemName.dropLast(5)) : systemName
        guard size.isFinite, size > 0, let m = manifest, let a = m.aliases[key],
              let master = m.glyphs[a.slug] else { return nil }
        return Entry(id: master.id(size: size), degrees: a.degrees, frames: master.frames)
    }
    private static func document(_ id: String, animated: Bool) -> CGPDFDocument? {
        let key = (id + (animated ? ":motion" : ":rest")) as NSString
        if let hit = docs.object(forKey: key) { return hit.pdf }
        guard let root else { return nil }
        if !animated {
            let url = root.appendingPathComponent("rest").appendingPathComponent(id).appendingPathExtension("pdf")
            guard let data = try? Data(contentsOf:url,options:.mappedIfSafe),
                  let provider = CGDataProvider(data:data as CFData), let pdf = CGPDFDocument(provider) else { return nil }
            docs.setObject(Document(pdf),forKey:key,cost:data.count)
            return pdf
        }
        let url = root.appendingPathComponent("motion").appendingPathComponent(id).appendingPathExtension("rpdf")
        guard let compressed = try? Data(contentsOf:url,options:.mappedIfSafe), compressed.count > 8,
              compressed.prefix(4).elementsEqual([0x52,0x49,0x53,0x31]) else { return nil }
        let size = (0..<4).reduce(0) { $0 | (Int(compressed[4+$1]) << (8*$1)) }
        guard size > 0, size <= 12 * 1024 * 1024 else { return nil }
        var restored = Data(count:size)
        let wrote = restored.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) -> Int in
            compressed.withUnsafeBytes { (src:UnsafeRawBufferPointer) -> Int in
                guard let a = dst.bindMemory(to:UInt8.self).baseAddress,
                      let b = src.bindMemory(to:UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(a,size,b.advanced(by:8),src.count-8,nil,COMPRESSION_ZLIB)
            }
        }
        guard wrote == size, let provider = CGDataProvider(data:restored as CFData),
              let pdf = CGPDFDocument(provider) else { return nil }
        docs.setObject(Document(pdf),forKey:key,cost:size)
        return pdf
    }
    private static func image(_ pixels: [UInt8], _ n: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n*4,
                       space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue |
                            CGBitmapInfo.byteOrder32Big.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    private static func rotated(_ input: CGImage, degrees: Int) -> CGImage? {
        if degrees == 0 { return input }
        let n = input.width
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let mid = CGFloat(n) / 2
        c.interpolationQuality = .high; c.translateBy(x: mid, y: mid)
        c.rotate(by: -CGFloat(degrees) * .pi / 180)
        c.draw(input, in: CGRect(x: -mid, y: -mid, width: CGFloat(n), height: CGFloat(n)))
        return c.makeImage()
    }
    /// Render on demand only. The source has an 8/24-em negative-space margin for
    /// overshoot; at rest UIKit/AppKit receive a crop with the requested optical footprint.
    static func planes(_ e: Entry, size: CGFloat, scale: CGFloat, frame: Int, padded: Bool) -> Planes? {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return nil }
        // Source PDFs retain the vectors. Bound pathological caller sizes without affecting normal UI.
        let unit = max(1, min(100, Int(ceil(min(300, size * min(4, scale)) / 3))))
        let n = 5 * unit, out = padded ? n : 3 * unit, offset = padded ? 0 : unit
        let f = max(0, min(e.frames - 1, frame))
        let key = "\(e.id)|\(e.degrees)|\(unit)|\(f)|\(padded)" as NSString
        #if ROWE_TRANSITION_TEST
        transitionRasterWork.requests += 1
        #endif
        if let hit = images.object(forKey: key) { return hit }
        #if ROWE_TRANSITION_TEST
        let rasterBegan = ProcessInfo.processInfo.systemUptime
        transitionRasterWork.misses += 1
        if f > 0 { transitionRasterWork.motionMisses += 1 }
        defer { transitionRasterWork.missSeconds += ProcessInfo.processInfo.systemUptime - rasterBegan }
        #endif
        guard let pdf = document(e.id, animated:f>0), let page = pdf.page(at: f>0 ? f+1 : 1),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bits = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let row = n * 3 * 4
        var raw = [UInt8](repeating: 0, count: row*n)
        let drawn: Bool = raw.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data: buffer.baseAddress, width: n*3, height: n, bitsPerComponent: 8,
                                    bytesPerRow: row, space: cs, bitmapInfo: bits) else { return false }
            c.interpolationQuality = .high
            let box = page.getBoxRect(.mediaBox)
            guard box.width > 0, box.height > 0 else { return false }
            c.scaleBy(x: CGFloat(n*3) / box.width, y: CGFloat(n) / box.height)
            c.translateBy(x: -box.minX, y: -box.minY)
            c.drawPDFPage(page)
            return true
        }
        guard drawn else { return nil }
        var ink = [UInt8](repeating: 0, count: out*out*4)
        var pigment = ink, silhouette = ink, hasPigment = false
        raw.withUnsafeBufferPointer { src in
            for y in 0..<out { for x in 0..<out {
                let i=(y+offset)*row+(x+offset)*4, k=(y*out+x)*4
                // Per pixel, premultiplied output = fixed pigment + w*hostInk + s*background.
                // Ink/paper are neutral probes. A real surface-colored cutout is transparent,
                // even over photos, coloured selections, gradients and glass.
                let r = Int(src[i]), g = Int(src[i+1]), b = Int(src[i+2])
                let blackSum = r+g+b
                let whiteInk = (Int(src[i+n*4])+Int(src[i+n*4+1])+Int(src[i+n*4+2])-blackSum+1)/3
                let exposed = (Int(src[i+2*n*4])+Int(src[i+2*n*4+1])+Int(src[i+2*n*4+2])-blackSum+1)/3
                // At fractional backing scales a PDF plate's outside edge may
                // have fractional coverage. Missing page is transparent, not
                // icon pigment (otherwise a one-pixel line flashes at the
                // bottom of some padded motion frames, well outside the art).
                let plateCoverage = Int(src[i+3])
                let a = max(0, min(plateCoverage, plateCoverage-exposed))
                let w = max(0, min(a, whiteInk)), p = a-w
                let coverage = p == 255 ? 0 : min(255, (w*255+(255-p)/2)/(255-p))
                ink[k+3] = UInt8(coverage)
                silhouette[k+3] = UInt8(a)
                if p > 0 {
                    // Premultiplied RGB is already stored in the black/black print plate.
                    pigment[k] = UInt8(min(p,r)); pigment[k+1] = UInt8(min(p,g))
                    pigment[k+2] = UInt8(min(p,b)); pigment[k+3] = UInt8(p)
                    hasPigment = true
                }
            }}
        }
        guard let i = image(ink,out).flatMap({ rotated($0,degrees:e.degrees) }) else { return nil }
        let overlay = hasPigment ? image(pigment,out).flatMap { rotated($0,degrees:e.degrees) } : nil
        let template = hasPigment ? image(silhouette,out).flatMap { rotated($0,degrees:e.degrees) } : i
        guard !hasPigment || overlay != nil, let template else { return nil }
        let result = Planes(i, overlay, template); images.setObject(result, forKey:key, cost:result.cost)
        return result
    }
}

@MainActor
struct RoweIconSeArtwork: View {
    @Environment(\.displayScale) private var scale
    let entry: RoweIconSe.Entry, size: CGFloat, frame: Int
    let fallback: String
    var body: some View {
        // Overlay can extend into the surrounding control. It never expands that control's
        // layout, hit-test area, or accessibility tree.
        Color.clear.frame(width:size,height:size).overlay {
            if let planes = RoweIconSe.planes(entry,size:size,scale:max(1,scale),frame:frame,padded:frame != 0) {
                let extent = frame == 0 ? size : (size*5/3)
                ZStack {
                    Image(decorative: planes.ink,scale:1,orientation:.up)
                        .renderingMode(.template).resizable().interpolation(.high)
                    if let pigment = planes.pigment {
                        Image(decorative:pigment,scale:1,orientation:.up)
                            .renderingMode(.original).resizable().interpolation(.high)
                    }
                }.frame(width:extent,height:extent)
            } else {
                Image(systemName:fallback).font(.system(size:size))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
