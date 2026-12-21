import Foundation

/// Pure geometry used by the Mac sidebar, task flight, reorder target, and scale ruler.
public enum RoweDesktopMotion {
    public static func pageProgress(from page: Double, translation: Double, width: Double) -> Double {
        guard width.isFinite, width > 0, translation.isFinite else { return Double(page) }
        return min(1, max(0, Double(page) - translation / width))
    }

    public static func landingPage(start: Int, progress: Double, velocity: Double, width: Double, cancelled: Bool) -> Int {
        guard !cancelled, width > 0 else { return start }
        // Limit prediction so one noisy trackpad packet cannot throw the page across the window.
        let prediction = min(0.20, max(-0.20, velocity * 0.12 / width))
        return progress - prediction >= 0.5 ? 1 : 0
    }

    public static func spring(from: Double, to: Double, velocity: Double, elapsed: Double) -> Double {
        guard elapsed > 0 else { return from }
        guard elapsed < 0.42 else { return to }
        let displacement = from - to
        let initialVelocity = min(2, max(-2, velocity))
        let decay = 17.0, frequency = 15.0
        let value = to + exp(-decay * elapsed) *
            (displacement * cos(frequency * elapsed) +
             ((initialVelocity + decay * displacement) / frequency) * sin(frequency * elapsed))
        // A very slight rubber edge, never a second screen bounce.
        return min(1.015, max(-0.015, value))
    }

    public static func scale(at fraction: Double, snapped: Bool) -> Double {
        guard fraction.isFinite else { return 1 }
        let raw = 0.85 + min(1, max(0, fraction)) * 0.50
        return snapped ? (raw * 20).rounded() / 20 : raw
    }

    public static func insertsAfter(pointer: CGFloat, extent: CGFloat) -> Bool {
        extent > 0 && pointer >= extent * 0.5
    }

    public static func containsTarget(_ target: CGRect, viewport: CGRect) -> Bool {
        !target.isEmpty && !viewport.isEmpty && viewport.contains(target)
    }
}
