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
