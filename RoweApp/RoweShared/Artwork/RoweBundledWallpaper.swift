import SwiftUI
import ImageIO

/// Immutable pixel data. The decoder actor never transfers mutable UIKit/AppKit images.
private final class WallpaperRaster: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

private struct WallpaperRequest: Hashable, Sendable {
    let name: String
    let maxPixels: Int

    var isBundledImage: Bool {
        (name.hasPrefix("wp_") || name.hasPrefix("RowePlate")) &&
            name.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
}

private actor WallpaperDecoder {
    static let shared = WallpaperDecoder()
    private let cache = NSCache<NSString, WallpaperRaster>()

    init() {
        cache.totalCostLimit = 32 * 1_024 * 1_024
        cache.countLimit = 48
    }

    func pixels(_ request: WallpaperRequest) -> WallpaperRaster? {
        guard request.isBundledImage, !Task.isCancelled else { return nil }
        let key = "\(request.name).\(request.maxPixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = Bundle.main.url(forResource: request.name, withExtension: "jpg", subdirectory: "Wallpapers")
                ?? Bundle.main.url(forResource: request.name, withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: request.maxPixels,
                  kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let raster = WallpaperRaster(image)
        cache.setObject(raster, forKey: key, cost: image.bytesPerRow * image.height)
        return raster
    }
}

/// No display link, filter, network or per-frame geometry work. Dark stock uses
/// a neutral ink wash over the same decoded print; the text sits on opaque paper.
struct RoweBundledWallpaper<Fallback: View>: View {
    let name: String
    let fullSize: Bool
    private let fallback: () -> Fallback

    init(name: String, fullSize: Bool, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.name = name
        self.fullSize = fullSize
        self.fallback = fallback
    }

    @Environment(\.colorScheme) private var scheme
    @State private var displayed: (request: WallpaperRequest, raster: WallpaperRaster)?
    private var request: WallpaperRequest { WallpaperRequest(name: name, maxPixels: fullSize ? 1920 : 448) }

    var body: some View {
        let key = request
        ZStack {
            if let displayed, displayed.request == key {
                GeometryReader { geo in
                    Image(decorative: displayed.raster.image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                fallback()
            }
            if scheme == .dark, name.hasPrefix("RowePlate") {
                // Preserve the engraved lines of the already-dark Observatory plate.
                Color.black.opacity(name == "RowePlateObservatory" ? 0.12 : 0.48)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: key) {
            guard key.isBundledImage else { displayed = nil; return }
            let raster = await WallpaperDecoder.shared.pixels(key)
            guard !Task.isCancelled else { return }
            displayed = raster.map { (key, $0) }
        }
    }
}
