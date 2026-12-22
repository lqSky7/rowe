import Foundation

/// Platform-independent interaction geometry shared by the iOS and macOS badge cabinet.
/// Distances use points. A negative drag opens the bottom drawer.
public enum BadgeCabinetGeometry {
    public static func phase(open: Bool, drag: CGFloat, travel: CGFloat, reduced: Bool) -> CGFloat {
        let origin: CGFloat = open ? 1 : 0
        return max(0, min(1, origin - (reduced ? 0 : drag / max(1, travel))))
    }

    /// Smoothstep handoff gives the finger linear control over the surface
    /// while artwork eases to and from its anchors with zero endpoint velocity.
    public static func flightFraction(_ phase: CGFloat) -> CGFloat {
        let t = max(0, min(1, phase))
        return t * t * (3 - 2 * t)
    }

    // The moving thumbnail must already coincide with the carousel image when
    // the latter first becomes visible, in either direction of travel.
    private static let handoff: CGFloat = 0.70

    /// Controls and detailed copy fade in near the end, and follow the same
    /// curve in reverse when an expanded sheet is slowly dragged down.
    public static func detailsFraction(_ phase: CGFloat) -> CGFloat {
        flightFraction((phase - handoff) / (1 - handoff))
    }

    /// Fade the rest of the row early to clear the path for the enlarged stickers.
    public static func projectedStickerOpacity(phase: CGFloat, reveal: CGFloat,
                                               sourceVisible: Bool, hasHero: Bool) -> CGFloat {
        let t = flightFraction(phase / 0.46)
        let source: CGFloat = sourceVisible ? 1 : 0
        let destination: CGFloat = hasHero ? 1 : 0
        return (source + (destination - source) * t) * (1 - max(0, min(1, reveal)))
    }

    public static func settledOpen(open: Bool, dy: CGFloat, projected: CGFloat, travel: CGFloat) -> Bool {
        let d = open ? dy : -dy, estimate = open ? projected : -projected
        let threshold = min(112, max(1, travel) * 0.36)
        // A reversal before lift should not commit a fling in the wrong direction.
        if estimate < -8 { return open }
        return d > threshold || (d > 25 && estimate > threshold) ? !open : open
    }

    public static func squareSide(_ width: CGFloat, _ height: CGFloat) -> CGFloat {
        max(1, min(width, height))
    }

    /// Non-overlapping hit rectangles for the irregular book. The spaces between
    /// neighboring targets are intentional, including across mirrored spreads.
    public static func bookSlot(index: Int, width: CGFloat) -> CGRect {
        let placements: [(x: CGFloat, y: CGFloat, side: CGFloat)] = [
            (0.15, 0.15, 0.23), (0.83, 0.16, 0.25), (0.49, 0.46, 0.40),
            (0.15, 0.79, 0.23), (0.84, 0.78, 0.255)
        ]
        let i = max(0, index), w = max(1, width)
        let slot = placements[i % 5], spread = i / 5
        let x = spread.isMultiple(of: 2) ? slot.x : 1 - slot.x
        let side = max(44, min(w * slot.side, 215))
        return CGRect(x: x * w - side / 2, y: (CGFloat(spread) * 0.98 + slot.y) * w - side / 2,
                      width: side, height: side)
    }

    public static func projectsDrag(open: Bool, gallery: Bool, pull: CGFloat, reduced: Bool) -> Bool {
        !reduced && pull != 0 && (!open || !gallery)
    }

    public static func filmstripMetrics(_ viewport: CGSize) -> (side: CGFloat, pitch: CGFloat) {
        let side = min(max(44, viewport.height * 0.76), max(88, viewport.width * 0.58))
        return (side, min(viewport.width * 0.435, side * 0.99))
    }

    /// Maps a real thumbnail center into the measured destination filmstrip.
    /// If the destination has not appeared, keep the real thumb in place.
    public static func flight(source: CGRect, film: CGRect?, item: Int, selected: Int, count: Int,
                              phase: CGFloat, reduced: Bool) -> (box: CGRect, angle: CGFloat) {
        guard !reduced, let film, film.width > 0, film.height > 0 else { return (source, 0) }
        let metrics = filmstripMetrics(film.size)
        let target = pose(item: item, selected: selected, count: count, drag: 0, pitch: metrics.pitch,
                          height: film.height, reduced: false)
        let t = flightFraction(phase / handoff)
        let side = source.width + (metrics.side * target.scale - source.width) * t
        let x = source.midX + (film.midX + target.x - source.midX) * t
        let y = source.midY + (film.midY + target.y - source.midY) * t
        return (CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side), target.angle * t)
    }

    public struct Pose {
        public let x, y, scale, angle: CGFloat
    }

    public static func pose(item: Int, selected: Int, count: Int, drag: CGFloat,
                            pitch: CGFloat, height: CGFloat, reduced: Bool) -> Pose {
        let raw: CGFloat = reduced ? 0 : drag / max(pitch, 1)
        let edge = (selected == 0 && raw > 0) || (selected == count - 1 && raw < 0)
        let p = CGFloat(item - selected) + max(-1, min(1, raw)) * (edge ? 0.2 : 1)
        let depth = min(1, abs(p))
        return Pose(x: p * pitch, y: (depth * 0.32 - 0.08) * height,
                    scale: 1 - depth * 0.43, angle: reduced ? 0 : max(-1, min(1, p)) * 11)
    }
}
