import SwiftUI
import RoweCore

// MARK: - RoweKineticIcon (Kitesmotion Multi-Part Spring-Snap Icons)

/// A kinetic icon that animates its sub-parts independently with a 3-stage
/// anticipation -> overshoot -> settle "spring-snap" pulse when triggered.
/// Automatically falls back to whole-glyph elastic squash-and-snap when a
/// colored/custom icon pack (such as Pastel) is active.
public struct RoweKineticIcon: View {
    @Environment(\.roweIconPack) private var iconPack

    public let systemName: String
    public var size: CGFloat
    public var weight: Font.Weight
    public var trigger: Int
    public var isActive: Bool
    public var reduceMotion: Bool

    @State private var phase: CGFloat = 0 // -0.35 (anticipation) -> +1.0 (overshoot) -> 0.0 (settle)
    @State private var animTask: Task<Void, Never>?

    public init(
        _ systemName: String,
        size: CGFloat = 16,
        weight: Font.Weight = .medium,
        trigger: Int = 0,
        isActive: Bool = false,
        reduceMotion: Bool = false
    ) {
        self.systemName = systemName
        self.size = size
        self.weight = weight
        self.trigger = trigger
        self.isActive = isActive
        self.reduceMotion = reduceMotion
    }

    private var strokeWidth: CGFloat {
        let base = max(1.25, size * 0.115)
        switch weight {
        case .bold, .heavy, .black: return base * 1.25
        case .semibold: return base * 1.12
        case .light, .thin, .ultraLight: return base * 0.85
        default: return base
        }
    }

    private var supportsMultiPartVector: Bool {
        guard !iconPack.isColored else { return false }
        switch systemName {
        case "arrow.down.to.line", "square.and.arrow.down",
             "arrow.up.left.and.arrow.down.right",
             "doc.on.doc", "photo.on.rectangle",
             "magnifyingglass", "folder", "trash",
             "gearshape", "textformat", "paintbrush",
             "bell", "speaker.wave.2", "speaker.wave.2.fill",
             "iphone.radiowaves.left.and.right", "hand.tap",
             "checkmark", "xmark", "sidebar.left",
             "pin", "pin.fill":
            return true
        default:
            return false
        }
    }

    public var body: some View {
        Group {
            if supportsMultiPartVector {
                Canvas { ctx, canvasSize in
                    drawMultiPart(in: &ctx, size: canvasSize)
                }
                .frame(width: size, height: size)
            } else {
                // Whole-glyph elastic squash-and-snap fallback for colored/custom packs
                let dip = max(0, -phase)
                let pop = max(0, phase)
                let sx = 1.0 - 0.10 * dip + 0.14 * pop
                let sy = 1.0 + 0.10 * dip - 0.08 * pop
                RoweIcon(systemName, size: size, weight: weight)
                    .scaleEffect(x: sx, y: sy)
                    .rotationEffect(.degrees(Double(phase) * 6.0))
            }
        }
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, _ in
            firePulse()
        }
        .onChange(of: isActive) { _, active in
            if active { firePulse() }
        }
        .onDisappear {
            animTask?.cancel()
        }
    }

    private func firePulse() {
        animTask?.cancel()
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.10)) { phase = 0.35 }
            animTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) { phase = 0 }
            }
            return
        }

        withAnimation(.easeOut(duration: 0.07)) {
            phase = -0.35
        }
        animTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.52)) {
                phase = 1.0
            }
            try? await Task.sleep(nanoseconds: 130_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.62)) {
                phase = 0.0
            }
        }
    }

    // MARK: - Multi-Part Vector Choreography

    private func drawMultiPart(in ctx: inout GraphicsContext, size s: CGSize) {
        let w = s.width
        let h = s.height
        let lw = strokeWidth
        let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
        let ink = GraphicsContext.Shading.foreground

        switch systemName {
        case "arrow.down.to.line", "square.and.arrow.down":
            // Tray at bottom squashes slightly on impact; arrow anticipates up then plunges into tray
            let traySquash = max(0, phase) * h * 0.05
            var tray = Path()
            tray.move(to: CGPoint(x: w * 0.18, y: h * 0.64 + traySquash))
            tray.addLine(to: CGPoint(x: w * 0.18, y: h * 0.84 + traySquash * 0.5))
            tray.addQuadCurve(
                to: CGPoint(x: w * 0.28, y: h * 0.88 + traySquash * 0.5),
                control: CGPoint(x: w * 0.18, y: h * 0.88 + traySquash * 0.5)
            )
            tray.addLine(to: CGPoint(x: w * 0.72, y: h * 0.88 + traySquash * 0.5))
            tray.addQuadCurve(
                to: CGPoint(x: w * 0.82, y: h * 0.84 + traySquash * 0.5),
                control: CGPoint(x: w * 0.82, y: h * 0.88 + traySquash * 0.5)
            )
            tray.addLine(to: CGPoint(x: w * 0.82, y: h * 0.64 + traySquash))
            ctx.stroke(tray, with: ink, style: style)

            let arrowDY = phase * h * 0.14
            var arrow = Path()
            arrow.move(to: CGPoint(x: w * 0.50, y: h * 0.14 + arrowDY))
            arrow.addLine(to: CGPoint(x: w * 0.50, y: h * 0.64 + arrowDY))
            arrow.move(to: CGPoint(x: w * 0.32, y: h * 0.46 + arrowDY))
            arrow.addLine(to: CGPoint(x: w * 0.50, y: h * 0.65 + arrowDY))
            arrow.addLine(to: CGPoint(x: w * 0.68, y: h * 0.46 + arrowDY))
            ctx.stroke(arrow, with: ink, style: style)

        case "arrow.up.left.and.arrow.down.right":
            // Opposing diagonal arrows pull inward (-phase) then spring-snap outward (+phase)
            let d = phase * w * 0.11
            var topRight = Path()
            topRight.move(to: CGPoint(x: w * 0.56 + d, y: h * 0.44 - d))
            topRight.addLine(to: CGPoint(x: w * 0.82 + d, y: h * 0.18 - d))
            topRight.move(to: CGPoint(x: w * 0.62 + d, y: h * 0.18 - d))
            topRight.addLine(to: CGPoint(x: w * 0.82 + d, y: h * 0.18 - d))
            topRight.addLine(to: CGPoint(x: w * 0.82 + d, y: h * 0.38 - d))
            ctx.stroke(topRight, with: ink, style: style)

            var bottomLeft = Path()
            bottomLeft.move(to: CGPoint(x: w * 0.44 - d, y: h * 0.56 + d))
            bottomLeft.addLine(to: CGPoint(x: w * 0.18 - d, y: h * 0.82 + d))
            bottomLeft.move(to: CGPoint(x: w * 0.38 - d, y: h * 0.82 + d))
            bottomLeft.addLine(to: CGPoint(x: w * 0.18 - d, y: h * 0.82 + d))
            bottomLeft.addLine(to: CGPoint(x: w * 0.18 - d, y: h * 0.62 + d))
            ctx.stroke(bottomLeft, with: ink, style: style)

        case "doc.on.doc", "photo.on.rectangle":
            // Back sheet stays planted; front sheet lifts & slides diagonally
            let lift = phase * w * 0.10
            let back = Path(roundedRect: CGRect(x: w * 0.16, y: h * 0.14, width: w * 0.46, height: h * 0.56), cornerRadius: w * 0.08)
            ctx.stroke(back, with: ink, style: style)

            let front = Path(roundedRect: CGRect(x: w * 0.36 + lift, y: h * 0.30 - lift, width: w * 0.46, height: h * 0.56), cornerRadius: w * 0.08)
            ctx.stroke(front, with: ink, style: style)

        case "magnifyingglass":
            // Lens + handle tilts and pops
            let angle = Angle.degrees(Double(phase) * 12.0)
            var copy = ctx
            copy.translateBy(x: w * 0.45, y: h * 0.45)
            copy.rotate(by: angle)
            copy.translateBy(x: -w * 0.45, y: -h * 0.45)
            let r = w * 0.27 * (1.0 + phase * 0.08)
            let circle = Path(ellipseIn: CGRect(x: w * 0.42 - r, y: h * 0.42 - r, width: r * 2, height: r * 2))
            copy.stroke(circle, with: ink, style: style)
            var handle = Path()
            handle.move(to: CGPoint(x: w * 0.62, y: h * 0.62))
            handle.addLine(to: CGPoint(x: w * 0.84, y: h * 0.84))
            copy.stroke(handle, with: ink, style: style)

        case "folder":
            // Back tab anchored; front flap tilts open
            var back = Path()
            back.move(to: CGPoint(x: w * 0.14, y: h * 0.34))
            back.addLine(to: CGPoint(x: w * 0.14, y: h * 0.24))
            back.addLine(to: CGPoint(x: w * 0.42, y: h * 0.24))
            back.addLine(to: CGPoint(x: w * 0.50, y: h * 0.34))
            back.addLine(to: CGPoint(x: w * 0.86, y: h * 0.34))
            ctx.stroke(back, with: ink, style: style)

            let flapDip = phase * h * 0.07
            let front = Path(roundedRect: CGRect(x: w * 0.14, y: h * 0.34 + flapDip, width: w * 0.72, height: h * 0.48 - flapDip * 0.4), cornerRadius: w * 0.08)
            ctx.stroke(front, with: ink, style: style)

        case "trash":
            // Bin body steady; lid lifts & tilts
            let body = Path(roundedRect: CGRect(x: w * 0.24, y: h * 0.34, width: w * 0.52, height: h * 0.52), cornerRadius: w * 0.07)
            ctx.stroke(body, with: ink, style: style)

            var lidCtx = ctx
            let lidLift = max(0, phase) * h * 0.09
            lidCtx.translateBy(x: w * 0.20, y: h * 0.26 - lidLift)
            lidCtx.rotate(by: .degrees(Double(phase) * -14.0))
            var lid = Path()
            lid.move(to: CGPoint(x: 0, y: 0))
            lid.addLine(to: CGPoint(x: w * 0.60, y: 0))
            lid.move(to: CGPoint(x: w * 0.20, y: 0))
            lid.addLine(to: CGPoint(x: w * 0.20, y: -h * 0.09))
            lid.addLine(to: CGPoint(x: w * 0.40, y: -h * 0.09))
            lid.addLine(to: CGPoint(x: w * 0.40, y: 0))
            lidCtx.stroke(lid, with: ink, style: style)

        case "gearshape":
            var rotCtx = ctx
            rotCtx.translateBy(x: w * 0.5, y: h * 0.5)
            rotCtx.rotate(by: .degrees(Double(phase) * 38.0))
            rotCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            let ring = Path(ellipseIn: CGRect(x: w * 0.34, y: h * 0.34, width: w * 0.32, height: h * 0.32))
            rotCtx.stroke(ring, with: ink, style: style)
            for i in 0..<6 {
                let a = CGFloat(i) * (.pi / 3.0)
                var tooth = Path()
                tooth.move(to: CGPoint(x: w * 0.5 + cos(a) * w * 0.24, y: h * 0.5 + sin(a) * h * 0.24))
                tooth.addLine(to: CGPoint(x: w * 0.5 + cos(a) * w * 0.38, y: h * 0.5 + sin(a) * h * 0.38))
                rotCtx.stroke(tooth, with: ink, style: style)
            }

        case "bell":
            var bellCtx = ctx
            bellCtx.translateBy(x: w * 0.5, y: h * 0.18)
            bellCtx.rotate(by: .degrees(Double(phase) * 14.0))
            bellCtx.translateBy(x: -w * 0.5, y: -h * 0.18)
            var dome = Path()
            dome.move(to: CGPoint(x: w * 0.22, y: h * 0.72))
            dome.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.20),
                control1: CGPoint(x: w * 0.24, y: h * 0.36),
                control2: CGPoint(x: w * 0.34, y: h * 0.20)
            )
            dome.addCurve(
                to: CGPoint(x: w * 0.78, y: h * 0.72),
                control1: CGPoint(x: w * 0.66, y: h * 0.20),
                control2: CGPoint(x: w * 0.76, y: h * 0.36)
            )
            dome.closeSubpath()
            bellCtx.stroke(dome, with: ink, style: style)

            let clapperDX = -phase * w * 0.09
            let clapper = Path(ellipseIn: CGRect(x: w * 0.43 + clapperDX, y: h * 0.76, width: w * 0.14, height: h * 0.10))
            ctx.fill(clapper, with: ink)

        case "speaker.wave.2", "speaker.wave.2.fill":
            var cone = Path()
            cone.move(to: CGPoint(x: w * 0.16, y: h * 0.40))
            cone.addLine(to: CGPoint(x: w * 0.30, y: h * 0.40))
            cone.addLine(to: CGPoint(x: w * 0.48, y: h * 0.24))
            cone.addLine(to: CGPoint(x: w * 0.48, y: h * 0.76))
            cone.addLine(to: CGPoint(x: w * 0.30, y: h * 0.60))
            cone.addLine(to: CGPoint(x: w * 0.16, y: h * 0.60))
            cone.closeSubpath()
            ctx.stroke(cone, with: ink, style: style)

            let wavePush = max(0, phase) * w * 0.08
            for (idx, radius) in [w * 0.18, w * 0.31].enumerated() {
                var arc = Path()
                let r = radius + wavePush * CGFloat(idx + 1) * 0.6
                arc.addArc(
                    center: CGPoint(x: w * 0.48, y: h * 0.50),
                    radius: r,
                    startAngle: .degrees(-42),
                    endAngle: .degrees(42),
                    clockwise: false
                )
                ctx.stroke(arc, with: ink, style: style)
            }

        case "checkmark":
            let popScale = 1.0 + max(0, phase) * 0.18
            var chkCtx = ctx
            chkCtx.translateBy(x: w * 0.5, y: h * 0.5)
            chkCtx.scaleBy(x: popScale, y: popScale)
            chkCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            var p = Path()
            p.move(to: CGPoint(x: w * 0.20, y: h * 0.54))
            p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.76))
            p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.26))
            chkCtx.stroke(p, with: ink, style: style)

        case "xmark":
            let rot = Angle.degrees(Double(phase) * 14.0)
            var xCtx = ctx
            xCtx.translateBy(x: w * 0.5, y: h * 0.5)
            xCtx.rotate(by: rot)
            xCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            var p = Path()
            p.move(to: CGPoint(x: w * 0.24, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.76, y: h * 0.76))
            p.move(to: CGPoint(x: w * 0.76, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.24, y: h * 0.76))
            xCtx.stroke(p, with: ink, style: style)

        case "sidebar.left":
            let frame = Path(roundedRect: CGRect(x: w * 0.14, y: h * 0.20, width: w * 0.72, height: h * 0.60), cornerRadius: w * 0.10)
            ctx.stroke(frame, with: ink, style: style)
            let divDX = phase * w * 0.08
            var div = Path()
            div.move(to: CGPoint(x: w * 0.38 + divDX, y: h * 0.20))
            div.addLine(to: CGPoint(x: w * 0.38 + divDX, y: h * 0.80))
            ctx.stroke(div, with: ink, style: style)

        case "pin", "pin.fill":
            let plunge = phase * h * 0.10
            var p = Path()
            p.move(to: CGPoint(x: w * 0.34, y: h * 0.20 + plunge))
            p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.20 + plunge))
            p.move(to: CGPoint(x: w * 0.38, y: h * 0.20 + plunge))
            p.addLine(to: CGPoint(x: w * 0.32, y: h * 0.54 + plunge))
            p.addLine(to: CGPoint(x: w * 0.68, y: h * 0.54 + plunge))
            p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.20 + plunge))
            p.move(to: CGPoint(x: w * 0.50, y: h * 0.54 + plunge))
            p.addLine(to: CGPoint(x: w * 0.50, y: h * 0.86 + plunge * 0.4))
            ctx.stroke(p, with: ink, style: style)

        default:
            // Fallback for textformat / paintbrush / iphone.radiowaves.left.and.right / hand.tap
            let dip = max(0, -phase)
            let pop = max(0, phase)
            var tCtx = ctx
            tCtx.translateBy(x: w * 0.5, y: h * 0.5)
            tCtx.scaleBy(x: 1.0 - 0.10 * dip + 0.14 * pop, y: 1.0 + 0.10 * dip - 0.08 * pop)
            tCtx.rotate(by: .degrees(Double(phase) * 8.0))
            tCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            let resolved = tCtx.resolve(Image(systemName: systemName))
            tCtx.draw(resolved, at: CGPoint(x: w * 0.5, y: h * 0.5))
        }
    }
}
