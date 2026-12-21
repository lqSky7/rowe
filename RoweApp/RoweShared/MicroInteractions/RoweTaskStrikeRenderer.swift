import SwiftUI

/// Draws SwiftUI's laid-out text once. Only the strike changes, never its glyphs, wrapping, or width.
struct RoweStrikeRenderer: TextRenderer {
    var progress: CGFloat
    var color: Color
    var fallbackDirection: LayoutDirection
    var displayScale: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // Common resting state: no measurements or paths for uncompleted rows.
        let fraction = min(1, max(0, progress))
        if fraction <= 0 {
            for line in layout { context.draw(line) }
            return
        }
        let width = layout.reduce(CGFloat.zero) { $0 + $1.typographicBounds.rect.width }
        var remaining = width * fraction
        for line in layout {
            context.draw(line)
            let bounds = line.typographicBounds
            let rect = bounds.rect
            let amount = min(rect.width, max(0, remaining))
            remaining -= rect.width
            guard amount > 0, rect.height > 0 else { continue }
            let rtl = (line.first?.layoutDirection ?? fallbackDirection) == .rightToLeft
            let scale = max(1, displayScale)
            let thickness = max(1, (rect.height * 0.055 * scale).rounded()) / scale
            let y = ((rect.minY + bounds.ascent * 0.70) * scale).rounded() / scale
            let stroke = CGRect(x: rtl ? rect.maxX - amount : rect.minX, y: y,
                                width: amount, height: thickness)
            context.fill(Path(stroke), with: .color(color))
        }
    }
}
