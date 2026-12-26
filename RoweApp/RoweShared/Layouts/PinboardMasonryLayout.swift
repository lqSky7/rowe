import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

// MARK: - Staggered Masonry Layout (Cached Single-Pass 120Hz SwiftUI Layout)

public struct PinboardMasonryLayout: Layout {
    public struct MasonryCache {
        var cachedWidth: CGFloat = -1
        var cachedColumns: Int = 0
        var cachedSpacing: CGFloat = 0
        var cachedCount: Int = -1
        var cachedFingerprint: Int = 0
        var frames: [CGRect] = []
        var totalHeight: CGFloat = 0
    }

    public var columns: Int
    public var spacing: CGFloat
    public var layoutFingerprint: Int

    public init(columns: Int = 2, spacing: CGFloat = 12, layoutFingerprint: Int = 0) {
        self.columns = max(1, columns)
        self.spacing = spacing
        self.layoutFingerprint = layoutFingerprint
    }

    public func makeCache(subviews: Subviews) -> MasonryCache {
        MasonryCache()
    }

    public func updateCache(_ cache: inout MasonryCache, subviews: Subviews) {
        // Preserve cached frames during scroll/hover/chrome updates when layout inputs haven't changed.
        if cache.cachedColumns != max(1, columns) ||
           abs(cache.cachedSpacing - spacing) >= 0.1 ||
           cache.cachedCount != subviews.count ||
           cache.cachedFingerprint != layoutFingerprint {
            cache.cachedWidth = -1
        }
    }

    private func computeIfNeeded(totalWidth: CGFloat, subviews: Subviews, cache: inout MasonryCache) {
        let colCount = max(1, columns)
        if abs(cache.cachedWidth - totalWidth) < 0.5,
           cache.cachedColumns == colCount,
           abs(cache.cachedSpacing - spacing) < 0.1,
           cache.cachedCount == subviews.count,
           cache.cachedFingerprint == layoutFingerprint,
           cache.frames.count == subviews.count {
            return
        }

        let colWidth = max(40, (totalWidth - spacing * CGFloat(colCount - 1)) / CGFloat(colCount))
        var colHeights = Array(repeating: CGFloat(0), count: colCount)
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for subview in subviews {
            var shortestIdx = 0
            var shortestH = colHeights[0]
            for idx in 1..<colCount where colHeights[idx] < shortestH - 0.5 {
                shortestH = colHeights[idx]
                shortestIdx = idx
            }
            let fitted = subview.sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
            let yOffset = shortestH > 0 ? shortestH + spacing : 0
            let x = CGFloat(shortestIdx) * (colWidth + spacing)
            let rect = CGRect(x: x, y: yOffset, width: colWidth, height: max(1, fitted.height))
            frames.append(rect)
            colHeights[shortestIdx] = yOffset + rect.height
        }

        cache.cachedWidth = totalWidth
        cache.cachedColumns = colCount
        cache.cachedSpacing = spacing
        cache.cachedCount = subviews.count
        cache.cachedFingerprint = layoutFingerprint
        cache.frames = frames
        cache.totalHeight = colHeights.max() ?? 0
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout MasonryCache) -> CGSize {
        let totalWidth = max(80, proposal.width ?? 360)
        computeIfNeeded(totalWidth: totalWidth, subviews: subviews, cache: &cache)
        return CGSize(width: totalWidth, height: cache.totalHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout MasonryCache) {
        computeIfNeeded(totalWidth: max(80, bounds.width), subviews: subviews, cache: &cache)
        for (idx, subview) in subviews.enumerated() where idx < cache.frames.count {
            let local = cache.frames[idx]
            subview.place(
                at: CGPoint(x: bounds.minX + local.minX, y: bounds.minY + local.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: local.width, height: local.height)
            )
        }
    }
}

// MARK: - Zero-Hitch Off-Main-Thread Decoded Bitmap Cache (120Hz Scroll Ready)

public final class PinDecodedImageCache: @unchecked Sendable {
    public static let shared = PinDecodedImageCache()

    private final class CGImageBox {
        let cgImage: CGImage
        init(_ cgImage: CGImage) { self.cgImage = cgImage }
    }

    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        #if os(macOS)
        c.countLimit = 400
        c.totalCostLimit = 256 * 1024 * 1024
        #else
        c.countLimit = 220
        c.totalCostLimit = 96 * 1024 * 1024
        #endif
        return c
    }()

    private let inFlightLock = NSLock()
    private var inFlightTasks: [String: Task<CGImage?, Never>] = [:]

    private init() {}

    public func cachedCGImage(id: String, maxPixel: Int = 960) -> CGImage? {
        let key = "\(id)-\(maxPixel)" as NSString
        return cache.object(forKey: key)?.cgImage
    }

    public func store(_ cgImage: CGImage, id: String, maxPixel: Int = 960) {
        let key = "\(id)-\(maxPixel)" as NSString
        let cost = cgImage.bytesPerRow * cgImage.height
        cache.setObject(CGImageBox(cgImage), forKey: key, cost: max(1024, cost))
    }

    private var privacyGeneration: UInt64 = 0

    /// Conversion is uncommon. Purge both warmed images and pre-conversion work without
    /// retaining a document-to-image registry for every normal pin.
    public func invalidateForDocumentPrivacy() {
        inFlightLock.withLock {
            privacyGeneration &+= 1
            inFlightTasks.values.forEach { $0.cancel() }
            inFlightTasks.removeAll()
            cache.removeAllObjects()
        }
    }

    public static func decodePrivateThumbnail(base64: String, maxPixel: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            decodeThumbnail(base64: base64, maxPixel: maxPixel)
        }.value
    }

    private static func decodeThumbnail(base64: String, maxPixel: Int) -> CGImage? {
                guard let data = Data(base64Encoded: base64) else { return nil as CGImage? }
                let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts as CFDictionary) else { return nil }
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(128, maxPixel)
                ]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary)

    }

    public func decodeIfNeeded(id: String, base64: String, maxPixel: Int = 960) async -> CGImage? {
        if let hit = cachedCGImage(id: id, maxPixel: maxPixel) {
            return hit
        }
        let key = "\(id)-\(maxPixel)"
        let (task, generation): (Task<CGImage?, Never>, UInt64) = {
            inFlightLock.lock()
            defer { inFlightLock.unlock() }
            if let existing = inFlightTasks[key] {
                return (existing, privacyGeneration)
            }
            let created = Task.detached(priority: .userInitiated) {
                Self.decodeThumbnail(base64: base64, maxPixel: maxPixel)
            }
            inFlightTasks[key] = created
            return (created, privacyGeneration)
        }()

        let decoded = await task.value
        return inFlightLock.withLock {
            guard generation == privacyGeneration else { return nil }
            inFlightTasks.removeValue(forKey: key)
            if let decoded { store(decoded, id: id, maxPixel: maxPixel) }
            return decoded
        }
    }
}

/// Pure SwiftUI `Image(decorative:)` view backed by `PinDecodedImageCache`.
/// Safe inside Metal `.layerEffect` (zero UIKit/AppKit `UIViewRepresentable` wrappers) and zero main-thread JPEG decode!
public struct PinCachedCGImageView: View {
    public let attachmentId: String
    public let base64: String
    public let dominantHex: String?
    public var maxPixel: Int = 960
    public let previewPixel: Int?
    public var contentMode: ContentMode = .fill

    @State private var decoded: (key: String, image: CGImage)?
    private var requestKey: String { "\(attachmentId)-\(maxPixel)" }

    public init(
        attachmentId: String,
        base64: String,
        dominantHex: String? = nil,
        maxPixel: Int = 960,
        previewPixel: Int? = nil,
        contentMode: ContentMode = .fill
    ) {
        self.attachmentId = attachmentId
        self.base64 = base64
        self.dominantHex = dominantHex
        self.maxPixel = maxPixel
        self.previewPixel = previewPixel
        self.contentMode = contentMode
    }

    public var body: some View {
        let cache = PinDecodedImageCache.shared
        let key = requestKey
        // The masonry thumbnail is already decoded when opening a pin. Keep it
        // on screen until its detail decode arrives, never the previous page's photo.
        let image = (decoded?.key == key ? decoded?.image : nil)
            ?? cache.cachedCGImage(id: attachmentId, maxPixel: maxPixel)
            ?? previewPixel.flatMap { cache.cachedCGImage(id: attachmentId, maxPixel: $0) }
        ZStack {
            if let image {
                Image(decorative: image, scale: 1.0, orientation: .up)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(Color.primary.opacity(0.07))
            }
        }
        .task(id: key) {
            if let result = await cache.decodeIfNeeded(id: attachmentId, base64: base64, maxPixel: maxPixel),
               !Task.isCancelled {
                decoded = (key, result)
            }
        }
    }
}

// The workspace photo is reused in toolbars, Home and Settings. Use exact source
// identity (two different JPEGs can have the same length and header). Do not hash
// or decode the payload in a view body or while animating the sync pulse.
private actor WorkspaceAvatarDecoder {
    static let shared = WorkspaceAvatarDecoder()
    private let images: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 16
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    func image(for payload: String) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = payload as NSString
        if let image = images.object(forKey: key) { return image }
        guard let bytes = Data(base64Encoded: payload),
              let source = CGImageSourceCreateWithData(bytes as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { return nil }
        images.setObject(image, forKey: key, cost: payload.utf8.count + image.bytesPerRow * image.height)
        return image
    }
}

struct WorkspaceAvatarImage<Fallback: View>: View {
    let payload: String?
    @ViewBuilder let fallback: () -> Fallback
    @State private var decoded: (source: String, image: CGImage)?

    var body: some View {
        Group {
            if let decoded, decoded.source == payload {
                Image(decorative: decoded.image, scale: 1, orientation: .up)
                    .resizable().aspectRatio(contentMode: .fill)
            } else {
                fallback()
            }
        }
        .task(id: payload) {
            guard let payload, !payload.isEmpty else { decoded = nil; return }
            let image = await WorkspaceAvatarDecoder.shared.image(for: payload)
            guard !Task.isCancelled else { return }
            decoded = image.map { (payload, $0) }
        }
    }
}

// MARK: - Coupled VectorArithmetic Lens Metrics & Empirical SpringBoard Physics

/// Packs all 8 optical & geometric bubble parameters into a single `SIMD8<Double>`
/// so SwiftUI's `.interpolatingSpring` drives position, size, corner radius, optical
/// refraction power, chromatic dispersion, and background blur in one unified physical system.
public struct PinBubbleLensMetrics: Equatable, VectorArithmetic, Sendable {
    // [0]: x, [1]: y, [2]: halfW, [3]: halfH, [4]: cornerRadius, [5]: power, [6]: dispersion, [7]: backdropBlur
    public var values: SIMD8<Double>

    public init(
        x: Double = 0,
        y: Double = 0,
        halfW: Double = 25,
        halfH: Double = 25,
        cornerRadius: Double = 25,
        power: Double = 0.56,
        dispersion: Double = 0.40,
        backdropBlur: Double = 0
    ) {
        self.values = SIMD8<Double>(x, y, halfW, halfH, cornerRadius, power, dispersion, backdropBlur)
    }

    public init(values: SIMD8<Double>) {
        self.values = values
    }

    public var x: CGFloat { CGFloat(values[0]) }
    public var y: CGFloat { CGFloat(values[1]) }
    public var halfW: CGFloat { CGFloat(max(8, values[2])) }
    public var halfH: CGFloat { CGFloat(max(8, values[3])) }
    public var cornerRadius: CGFloat { CGFloat(max(4, min(values[4], min(max(8, values[2]), max(8, values[3]))))) }
    public var power: Double { min(max(values[5], 0), 1.35) }
    public var dispersion: Double { min(max(values[6], 0), 1.35) }
    public var backdropBlur: CGFloat { CGFloat(min(max(0, values[7]), 16)) }

    public var width: CGFloat { halfW * 2 }
    public var height: CGFloat { halfH * 2 }
    public var center: CGPoint { CGPoint(x: x, y: y) }

    public static var zero: PinBubbleLensMetrics {
        PinBubbleLensMetrics(values: .zero)
    }

    public var magnitudeSquared: Double {
        var sum = 0.0
        for i in 0..<8 {
            sum += values[i] * values[i]
        }
        return sum
    }

    public mutating func scale(by rhs: Double) {
        values *= rhs
    }

    public static func + (lhs: PinBubbleLensMetrics, rhs: PinBubbleLensMetrics) -> PinBubbleLensMetrics {
        PinBubbleLensMetrics(values: lhs.values + rhs.values)
    }

    public static func - (lhs: PinBubbleLensMetrics, rhs: PinBubbleLensMetrics) -> PinBubbleLensMetrics {
        PinBubbleLensMetrics(values: lhs.values - rhs.values)
    }
}

public enum PinSpringBoardPhysics {
    /// Apple WWDC "Designing Fluid Interfaces" UIScrollView deceleration rate for crisp gesture projection.
    public static let springBoardDecelerationRate: CGFloat = 0.990

    /// Exponential moving average filter for 120Hz ProMotion digitizer velocity samples so stretch never jitters.
    public static func smoothVelocity(instantaneous: CGSize, previous: CGSize, alpha: CGFloat = 0.62) -> CGSize {
        if previous == .zero { return instantaneous }
        return CGSize(
            width: alpha * instantaneous.width + (1.0 - alpha) * previous.width,
            height: alpha * instantaneous.height + (1.0 - alpha) * previous.height
        )
    }

    /// Projects resting coordinate under fluid momentum: `x + (v / 1000) * d / (1 - d)`.
    public static func project(value: CGFloat, velocity: CGFloat, decelerationRate: CGFloat = springBoardDecelerationRate) -> CGFloat {
        let factor = decelerationRate / max(0.0001, 1.0 - decelerationRate)
        return value + (velocity / 1000.0) * factor
    }

    /// Determines whether an upward pull from the resting bubble commits to opening the Pin Composer.
    public static func shouldCommitOpen(
        startY: CGFloat,
        currentY: CGFloat,
        targetY: CGFloat,
        velocityY: CGFloat
    ) -> Bool {
        let travel = max(80.0, startY - targetY)
        let progress = (startY - currentY) / travel
        let projectedY = project(value: currentY, velocity: velocityY)
        return progress > 0.36 || (progress > 0.09 && projectedY < targetY + travel * 0.28)
    }

    /// Determines whether an upward swipe on the open Pin Composer commits to launching the Pin onto the board.
    public static func shouldCommitLaunch(
        translationY: CGFloat,
        velocityY: CGFloat
    ) -> Bool {
        let projectedDeltaY = project(value: translationY, velocity: velocityY)
        return translationY < -48 || projectedDeltaY < -145
    }

    /// Derives an empirically exact 2nd-order damped harmonic oscillator `.interpolatingSpring`
    /// seeded with the finger's true remaining-distance velocity `v0 = v_along / remainingDistance`.
    /// Every swipe speed produces a distinct, deterministic SpringBoard trajectory and settle bounce!
    public static func velocityCoupledSpring(
        from currentPoint: CGPoint,
        to targetPoint: CGPoint,
        velocity: CGSize,
        reduceMotion: Bool
    ) -> (animation: Animation, speedNorm: Double) {
        if reduceMotion {
            return (.easeInOut(duration: 0.16), 0.35)
        }
        let dx = Double(targetPoint.x - currentPoint.x)
        let dy = Double(targetPoint.y - currentPoint.y)
        let dist = max(32.0, hypot(dx, dy))

        let ux = dx / dist
        let uy = dy / dist
        let alongSpeed = max(0.0, Double(velocity.width) * ux + Double(velocity.height) * uy)
        let totalSpeed = hypot(Double(velocity.width), Double(velocity.height))
        let speedNorm = min(max(totalSpeed / 2200.0, 0.0), 1.0)

        // Exact unit-space initialVelocity expected by SwiftUI's interpolatingSpring
        let v0 = min(max(alongSpeed / dist, 0.12), 5.0)

        // Slow placement -> calm near-critically-damped settle (zeta = 0.85, Tr = 0.38s).
        // Fast flick -> lively SpringBoard expansion bounce (zeta = 0.66, Tr = 0.29s).
        let response = 0.38 - 0.09 * speedNorm
        let dampingFraction = 0.85 - 0.19 * speedNorm
        let omega = (2.0 * .pi) / response
        let stiffness = omega * omega
        let damping = 2.0 * dampingFraction * omega

        let spring = Animation.interpolatingSpring(
            mass: 1.0,
            stiffness: stiffness,
            damping: damping,
            initialVelocity: v0
        )
        return (spring, speedNorm)
    }

    /// Phase A: Upward swipe from resting bubble -> viscoelastic necking ("becomes smaller as stretched by finger speed").
    public static func viscoelasticDragFromResting(
        startCenter: CGPoint,
        targetCenter: CGPoint,
        fingerLocation: CGPoint,
        smoothedVelocity: CGSize,
        baseRadius: Double = 25.0
    ) -> PinBubbleLensMetrics {
        let travel = max(90.0, Double(startCenter.y - targetCenter.y))
        let rawP = Double(startCenter.y - fingerLocation.y) / travel
        let p = min(max(rawP, -0.08), 1.15)
        let posP = min(max(p, 0.0), 1.0)

        let speed = hypot(Double(smoothedVelocity.width), Double(smoothedVelocity.height))
        let speedNorm = min(max(speed / 2100.0, 0.0), 1.0)

        // Bell-shaped viscoelastic necking curve peaking mid-pull and beginning to bloom near the center!
        let pinch = sin(min(posP / 0.92, 1.0) * .pi)
        let minHalfW = 19.0 - 7.5 * speedNorm // Slow drag -> 19pt halfW (38pt); Fast whip -> 11.5pt halfW (23pt)!
        let halfW = baseRadius + (minHalfW - baseRadius) * pinch
        // Volume-conserving vertical elongation proportional to finger speed
        let stretchFactor = 1.0 + (0.14 + 0.34 * speedNorm) * pinch
        let halfH = max(14.0, halfW * stretchFactor)

        // Gently pull horizontally from bottom-right toward screen center as the bubble rises
        let centerPull = posP * posP * (3.0 - 2.0 * posP)
        let guidedX = Double(startCenter.x) + (Double(targetCenter.x) - Double(startCenter.x)) * (0.68 * centerPull)
        let lateralFollow = (Double(fingerLocation.x) - Double(startCenter.x)) * (0.44 * (1.0 - 0.45 * centerPull))
        let currentX = guidedX + lateralFollow
        let currentY = Double(fingerLocation.y)

        return PinBubbleLensMetrics(
            x: currentX,
            y: currentY,
            halfW: halfW,
            halfH: halfH,
            cornerRadius: min(halfW, halfH),
            power: 0.62 + 0.34 * posP,
            dispersion: 0.44 + 0.46 * speedNorm * pinch,
            backdropBlur: 0
        )
    }

    /// Phase D: Upward swipe on the open Pin Composer -> stretches & condenses the composer bubble toward launch!
    public static func viscoelasticLaunchDrag(
        composerMetrics: PinBubbleLensMetrics,
        translation: CGSize,
        smoothedVelocity: CGSize
    ) -> PinBubbleLensMetrics {
        let upDist = max(0.0, Double(-translation.height))
        let downDist = max(0.0, Double(translation.height))
        let speed = hypot(Double(smoothedVelocity.width), Double(smoothedVelocity.height))
        let speedNorm = min(max(speed / 2100.0, 0.0), 1.0)

        if upDist > 0 {
            let t = min(upDist / 180.0, 1.0)
            let smoothT = t * (2.0 - t)
            // Condenses width faster when swiped rapidly while stretching slightly vertically
            let targetHalfW = 46.0 - 12.0 * speedNorm
            let targetHalfH = 54.0 + 10.0 * speedNorm
            let curHalfW = Double(composerMetrics.halfW) + (targetHalfW - Double(composerMetrics.halfW)) * (smoothT * 0.78)
            let curHalfH = Double(composerMetrics.halfH) + (targetHalfH - Double(composerMetrics.halfH)) * (smoothT * 0.72)
            let curRadius = Double(composerMetrics.cornerRadius) + (min(curHalfW, curHalfH) - Double(composerMetrics.cornerRadius)) * smoothT
            return PinBubbleLensMetrics(
                x: Double(composerMetrics.x) + Double(translation.width) * 0.36,
                y: Double(composerMetrics.y) + Double(translation.height) * 0.86,
                halfW: curHalfW,
                halfH: curHalfH,
                cornerRadius: curRadius,
                power: 0.74 + 0.24 * smoothT,
                dispersion: 0.48 + 0.38 * (smoothT * (0.5 + 0.5 * speedNorm)),
                backdropBlur: 0
            )
        } else {
            // Downward tug toward resting dismiss
            let t = min(downDist / 200.0, 1.0)
            let shrink = 1.0 - 0.28 * t
            return PinBubbleLensMetrics(
                x: Double(composerMetrics.x) + Double(translation.width) * 0.24,
                y: Double(composerMetrics.y) + Double(translation.height) * 0.82,
                halfW: Double(composerMetrics.halfW) * shrink,
                halfH: Double(composerMetrics.halfH) * shrink,
                cornerRadius: Double(composerMetrics.cornerRadius),
                power: composerMetrics.power,
                dispersion: composerMetrics.dispersion,
                backdropBlur: 0
            )
        }
    }
}
