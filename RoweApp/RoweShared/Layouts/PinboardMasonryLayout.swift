import SwiftUI

// MARK: - Staggered Masonry Layout (Pure SwiftUI Layout Protocol for Gapless Spring Reflow)

public struct PinboardMasonryLayout: Layout {
    public var columns: Int
    public var spacing: CGFloat

    public init(columns: Int = 2, spacing: CGFloat = 12) {
        self.columns = max(1, columns)
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth = proposal.width ?? 360
        let colCount = max(1, columns)
        let colWidth = max(40, (totalWidth - spacing * CGFloat(colCount - 1)) / CGFloat(colCount))
        var colHeights = Array(repeating: CGFloat(0), count: colCount)

        for subview in subviews {
            let shortestIdx = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let fitted = subview.sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
            if colHeights[shortestIdx] > 0 {
                colHeights[shortestIdx] += spacing
            }
            colHeights[shortestIdx] += fitted.height
        }
        let maxHeight = colHeights.max() ?? 0
        return CGSize(width: totalWidth, height: maxHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let colCount = max(1, columns)
        let colWidth = max(40, (bounds.width - spacing * CGFloat(colCount - 1)) / CGFloat(colCount))
        var colHeights = Array(repeating: CGFloat(0), count: colCount)

        for subview in subviews {
            let shortestIdx = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let fitted = subview.sizeThatFits(ProposedViewSize(width: colWidth, height: nil))
            let yOffset = colHeights[shortestIdx] > 0 ? colHeights[shortestIdx] + spacing : 0
            let x = bounds.minX + CGFloat(shortestIdx) * (colWidth + spacing)
            let y = bounds.minY + yOffset
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: colWidth, height: fitted.height)
            )
            colHeights[shortestIdx] = yOffset + fitted.height
        }
    }
}

// MARK: - Coupled VectorArithmetic Lens Metrics for Liquid Glass Bubble Physics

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
        power: Double = 0.52,
        dispersion: Double = 0.38,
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
    public var cornerRadius: CGFloat { CGFloat(max(4, min(values[4], min(values[2], values[3])))) }
    public var power: Double { values[5] }
    public var dispersion: Double { values[6] }
    public var backdropBlur: CGFloat { CGFloat(max(0, values[7])) }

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

    /// Computes viscoelastic necking during upward drag: the faster the swipe, the narrower
    /// the bubble pinches horizontally while subtly stretching along the pull vector.
    public static func viscoelasticDrag(
        startCenter: CGPoint,
        targetCenter: CGPoint,
        fingerLocation: CGPoint,
        velocity: CGSize,
        baseRadius: Double = 25.0
    ) -> PinBubbleLensMetrics {
        let travel = max(80.0, Double(startCenter.y - targetCenter.y))
        let p = min(max(Double(startCenter.y - fingerLocation.y) / travel, 0.0), 1.15)
        let speed = hypot(Double(velocity.width), Double(velocity.height))
        let speedNorm = min(max(speed / 2200.0, 0.0), 1.0)
        let pinch = sin(min(p / 0.88, 1.0) * .pi)
        let targetPinchW = 19.0 + (12.5 - 19.0) * speedNorm
        let halfW = baseRadius + (targetPinchW - baseRadius) * pinch
        let halfH = halfW * (1.0 + 0.30 * speedNorm * pinch)

        let pullX = Double(startCenter.x) + (Double(targetCenter.x) - Double(startCenter.x)) * min(p, 1.0) * 0.42
        let clampedX = pullX + (Double(fingerLocation.x) - Double(startCenter.x)) * 0.38
        let blurT = min(max((p - 0.05) / 0.60, 0.0), 1.0)
        let smoothBlur = blurT * blurT * (3.0 - 2.0 * blurT)

        return PinBubbleLensMetrics(
            x: clampedX,
            y: Double(fingerLocation.y),
            halfW: halfW,
            halfH: halfH,
            cornerRadius: min(halfW, halfH),
            power: 0.56 + 0.34 * min(p, 1.0),
            dispersion: 0.42 + 0.48 * speedNorm * pinch,
            backdropBlur: 7.5 * smoothBlur
        )
    }
}
