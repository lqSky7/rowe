import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import RoweCore

/// No window, activation, screen capture, or mouse event. NSHostingMenu uses
/// the same real SwiftUI -> NSMenuItem bridge as the app's context menus.
@main
@MainActor
struct MacIconPackMenuSmoke {
    struct Failure: LocalizedError {
        let detail: String
        var errorDescription: String? { detail }
        init(_ message: String) { detail = message }
    }

    struct Alpha: Equatable {
        let width: Int, height: Int
        let bytes: [UInt8]
        var hasInk: Bool { bytes.contains { $0 > 16 } }
    }

    struct MenuContents: View {
        let pack: IconPackChoice
        let reference: Bool
        var body: some View {
            Group {
                Button {} label: { command("Complete task", symbol: "checkmark") }
                Button {} label: { command("Find", symbol: "magnifyingglass") }
            }.environment(\.roweIconPack, pack)
        }
        @ViewBuilder private func command(_ title: String, symbol: String) -> some View {
            if !reference {
                RoweMacIconLabel(Text(title), icon: symbol)
            } else if pack == .sfSymbols {
                Label(title, systemImage: symbol)
            } else if let rest = RoweIconRenderer.nsImage(systemName: symbol, size: 13, pack: pack) {
                Label { Text(title) } icon: { Image(nsImage: rest) }
            }
        }
    }

    static func main() throws {
        _ = NSApplication.shared
        guard Bundle.main.url(forResource: "RoweIconSe", withExtension: "bundle") != nil else {
            throw Failure("Missing the iconSe resources in the built app's copy.")
        }

        let actual = NSHostingMenu(rootView: MenuContents(pack: .sfSymbols, reference: false))
        let reference = NSHostingMenu(rootView: MenuContents(pack: .sfSymbols, reference: true))
        var verifiedItems = 0
        var distinctPackInk = Set<Data>()
        for pack in [IconPackChoice.sfSymbols, .iconSe, .mingcuteFill] {
            actual.rootView = MenuContents(pack: pack, reference: false)
            reference.rootView = MenuContents(pack: pack, reference: true)
            actual.update()
            reference.update()
            try check(actual.items.map(\.title) == ["Complete task", "Find"],
                      "\(pack.rawValue): native menu lost a command title or row")
            for (title, symbol) in [("Complete task", "checkmark"), ("Find", "magnifyingglass")] {
                guard let item = actual.item(withTitle: title), let expected = reference.item(withTitle: title),
                      let a = item.image, let b = expected.image else {
                    throw Failure("\(pack.rawValue): \(title) did not expose a native menu image (including reference)")
                }
                let am = try mask(a), bm = try mask(b)
                try check(am.hasInk && am == bm, "\(pack.rawValue): \(title) menu image differs from its direct Label reference")
                if symbol == "checkmark" { distinctPackInk.insert(Data(am.bytes)) }
                if pack != .sfSymbols {
                    for pt in [CGFloat(13), 22] {
                        if pack == .iconSe {
                            try check(RoweIconSe.resolve(symbol, size: pt) != nil, "\(symbol) silently fell through to SF")
                        }
                        guard let rest = RoweIconRenderer.nsImage(systemName: symbol, size: pt, pack: pack) else {
                            throw Failure("\(pack.rawValue): \(symbol) has no rest artwork")
                        }
                        try check(rest.isTemplate && rest.size == CGSize(width: pt, height: pt),
                                  "\(pack.rawValue): \(symbol) missing template or wrong point size (\(rest.size), wanted \(pt))")
                        try check(try mask(rest).hasInk, "\(pack.rawValue): \(symbol) has a transparent rest image")
                    }
                }
                verifiedItems += 1
            }
        }
        try check(distinctPackInk.count == 3, "The three packs did not produce three distinct checkmarks.")

        // Comparing a custom menu with a direct custom Label can miss a PDF
        // that is mirrored in BOTH. These reference arrows come from the OS.
        try verifyDirectionalArtwork()

        // The Mac's two formerly native-only lock controls retain exact SF
        // optics instead of inheriting the scale adjustment of general RoweIcon.
        for pt in [CGFloat(13.5), 24] {
            for key in ["lock.fill", "lock.open.fill", "lock.open"] {
                for scale in [CGFloat(1), 2] {
                    let native = try render(Image(systemName: key).font(.system(size: pt, weight: .semibold)), scale: scale)
                    let migrated = try render(RoweMacLockIndicator(name: key, size: pt, reduceMotion: true)
                        .environment(\.roweIconPack, .sfSymbols), scale: scale)
                    try check(native.hasInk && native == migrated, "SF \(key) changed at \(pt) pt, \(scale)x")
                }
            }
        }
        print("PASS: \(verifiedItems) real menu rows on 3 packs; template resources at 13/22pt; unchanged 1x/2x SF locks.")
    }

    private static func verifyDirectionalArtwork() throws {
        func artwork(_ key: String, native: Bool) throws -> Alpha {
            let image: NSImage?
            if native {
                image = NSImage(systemSymbolName: key, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 32, weight: .regular))
            } else {
                try check(RoweIconSe.resolve(key, size: 32) != nil, "Missing directional iconSe artwork for " + key)
                image = RoweIconRenderer.nsImage(systemName: key, size: 32, pack: .iconSe)
            }
            guard let image else { throw Failure("Cannot load directional reference for " + key) }
            return try mask(image)
        }

        func centroidOffset(_ m: Alpha, horizontal: Bool) throws -> Double {
            var lo = Int.max, hi = Int.min
            var weighted = 0.0, sum = 0.0
            for y in 0..<m.height { for x in 0..<m.width {
                let a = Int(m.bytes[y*m.width + x])
                guard a > 16 else { continue }
                let coordinate = horizontal ? x : y
                lo = min(lo, coordinate); hi = max(hi, coordinate)
                weighted += Double(coordinate * a); sum += Double(a)
            } }
            guard sum > 0, hi > lo else { throw Failure("Empty directional glyph in native raster") }
            return (weighted/sum - Double(lo + hi)/2) / Double(hi-lo)
        }

        for (first, second, horizontal) in [
            ("arrow.right", "arrow.left", true), ("arrow.down", "arrow.up", false)
        ] {
            let ideal = try centroidOffset(artwork(first, native: true), horizontal: horizontal)
                      - centroidOffset(artwork(second, native: true), horizontal: horizontal)
            let actual = try centroidOffset(artwork(first, native: false), horizontal: horizontal)
                       - centroidOffset(artwork(second, native: false), horizontal: horizontal)
            try check(abs(ideal) > 0.02 && abs(actual) > 0.02 && actual * ideal > 0,
                      "Mirrored or flat native direction pair: " + first + " versus " + second)
        }
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private static func render<V: View>(_ view: V, scale: CGFloat) throws -> Alpha {
        let renderer = ImageRenderer(content: view.foregroundStyle(.black).fixedSize()
            .padding(2).environment(\.colorScheme, .light).environment(\.displayScale, scale))
        renderer.scale = scale
        guard let cg = renderer.cgImage else { throw Failure("ImageRenderer did not render the native lock") }
        return try mask(cg)
    }

    private static func mask(_ image: NSImage) throws -> Alpha {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw Failure("NSImage has no raster representation")
        }
        return try mask(cg)
    }

    private static func mask(_ image: CGImage) throws -> Alpha {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 1024, h <= 1024,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = c.data?.assumingMemoryBound(to: UInt8.self) else { throw Failure("Invalid native bitmap") }
        let rect = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        c.clear(rect)
        c.draw(image, in: rect)
        var alpha = [UInt8]()
        alpha.reserveCapacity(w * h)
        for y in 0..<h { for x in 0..<w { alpha.append(data[y*c.bytesPerRow + x*4 + 3]) } }
        return Alpha(width: w, height: h, bytes: alpha)
    }
}
