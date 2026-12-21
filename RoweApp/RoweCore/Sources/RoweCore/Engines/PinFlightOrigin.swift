import Foundation

/// Geometry shared by the clipping aperture and the single transform on a
/// connected pin presentation. All inputs are expressed in the board's space.
public struct PinFlightOrigin: Sendable {
    public let card: CGRect
    public let visible: CGRect

    public init?(card: CGRect, viewport: CGRect) {
        guard !card.isNull, !viewport.isNull, card.width > 0, card.height > 0,
              card.width.isFinite, card.height.isFinite else { return nil }
        let visible = card.intersection(viewport)
        guard !visible.isNull, visible.width > 1, visible.height > 1 else { return nil }
        self.card = card
        self.visible = visible
    }

    /// Fill the clipped source without ever applying separate x/y scales.
    public func scale(for size: CGSize) -> CGFloat {
        max(0.001, max(visible.width / max(1, size.width), visible.height / max(1, size.height)))
    }

    public func pose(for size: CGSize, in board: CGSize, progress: CGFloat)
        -> (scale: CGFloat, translation: CGPoint) {
        // Travel (but not clipping) may overshoot when settling or reversing.
        let remaining = 1 - progress
        let s = max(0.001, 1 + (scale(for: size) - 1) * remaining)
        let x = (1 - s) * size.width / 2 + (visible.midX - board.width / 2) * remaining
        let y = (1 - s) * size.height / 2 + (visible.midY - board.height / 2) * remaining
        return (s, CGPoint(x: x, y: y))
    }

    public func aperture(in rect: CGRect, progress: CGFloat) -> (rect: CGRect, radius: CGFloat) {
        let t = min(1, max(0, progress))
        let s = scale(for: rect.size)
        let w = visible.width / s * (1 - t) + rect.width * t
        let h = visible.height / s * (1 - t) + rect.height * t
        let r = 16 / s * (1 - t) + 28 * t
        return (CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h), r)
    }
}
