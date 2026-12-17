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
             "pin", "pin.fill",
             "star", "star.fill",
             "doc.text", "doc.plaintext", "doc.badge.plus",
             "books.vertical", "books.vertical.fill",
             "calendar",
             "checkmark.circle", "checkmark.square",
             "cloud", "number", "list.bullet", "paperclip":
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

        case "star", "star.fill":
            let isFilled = systemName == "star.fill"
            let starScale = 1.0 + max(0, phase) * 0.22
            var sCtx = ctx
            sCtx.translateBy(x: w * 0.5, y: h * 0.5)
            sCtx.rotate(by: .degrees(Double(phase) * 18.0))
            sCtx.scaleBy(x: starScale, y: starScale)
            sCtx.translateBy(x: -w * 0.5, y: -h * 0.5)

            var star = Path()
            let outerR = w * 0.36
            let innerR = w * 0.16
            for i in 0..<10 {
                let r = (i % 2 == 0) ? outerR : innerR
                let a = (CGFloat(i) * .pi / 5.0) - (.pi * 0.5)
                let pt = CGPoint(x: w * 0.5 + cos(a) * r, y: h * 0.52 + sin(a) * r)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath()
            if isFilled {
                sCtx.fill(star, with: ink)
            } else {
                sCtx.stroke(star, with: ink, style: style)
            }

            if phase > 0.1 {
                for corner in [0, 1, 2, 3] {
                    let a = (CGFloat(corner) * .pi * 0.5) + (.pi * 0.25)
                    var tick = Path()
                    let r1 = w * 0.40
                    let r2 = w * (0.46 + phase * 0.06)
                    tick.move(to: CGPoint(x: w * 0.5 + cos(a) * r1, y: h * 0.5 + sin(a) * r1))
                    tick.addLine(to: CGPoint(x: w * 0.5 + cos(a) * r2, y: h * 0.5 + sin(a) * r2))
                    ctx.stroke(tick, with: ink, style: StrokeStyle(lineWidth: lw * 0.85, lineCap: .round))
                }
            }

        case "doc.text", "doc.plaintext", "doc.badge.plus":
            let sheet = Path(roundedRect: CGRect(x: w * 0.20, y: h * 0.14, width: w * 0.60, height: h * 0.72), cornerRadius: w * 0.08)
            ctx.stroke(sheet, with: ink, style: style)
            for (idx, yFrac) in [CGFloat(0.36), 0.52, 0.68].enumerated() {
                let shift = phase * w * (0.08 - CGFloat(idx) * 0.015)
                var line = Path()
                line.move(to: CGPoint(x: w * 0.32 + shift, y: h * yFrac))
                line.addLine(to: CGPoint(x: w * (idx == 2 ? 0.58 : 0.68) + shift, y: h * yFrac))
                ctx.stroke(line, with: ink, style: style)
            }
            if systemName == "doc.badge.plus" {
                let plusScale = 1.0 + max(0, phase) * 0.28
                var pCtx = ctx
                pCtx.translateBy(x: w * 0.76, y: h * 0.76)
                pCtx.scaleBy(x: plusScale, y: plusScale)
                var plus = Path()
                plus.move(to: CGPoint(x: -w * 0.10, y: 0))
                plus.addLine(to: CGPoint(x: w * 0.10, y: 0))
                plus.move(to: CGPoint(x: 0, y: -h * 0.10))
                plus.addLine(to: CGPoint(x: 0, y: h * 0.10))
                pCtx.stroke(plus, with: ink, style: style)
            }

        case "books.vertical", "books.vertical.fill":
            let b1 = Path(roundedRect: CGRect(x: w * 0.16, y: h * 0.18, width: w * 0.18, height: h * 0.64), cornerRadius: w * 0.04)
            let b2 = Path(roundedRect: CGRect(x: w * 0.38, y: h * 0.24, width: w * 0.18, height: h * 0.58), cornerRadius: w * 0.04)
            ctx.stroke(b1, with: ink, style: style)
            ctx.stroke(b2, with: ink, style: style)

            var b3Ctx = ctx
            b3Ctx.translateBy(x: w * 0.60, y: h * 0.82)
            b3Ctx.rotate(by: .degrees(Double(phase) * 14.0))
            let b3 = Path(roundedRect: CGRect(x: 0, y: -h * 0.62, width: w * 0.18, height: h * 0.62), cornerRadius: w * 0.04)
            b3Ctx.stroke(b3, with: ink, style: style)

        case "calendar":
            let body = Path(roundedRect: CGRect(x: w * 0.16, y: h * 0.22, width: w * 0.68, height: h * 0.62), cornerRadius: w * 0.10)
            ctx.stroke(body, with: ink, style: style)
            let ringBounce = -phase * h * 0.08
            var header = Path()
            header.move(to: CGPoint(x: w * 0.16, y: h * 0.40))
            header.addLine(to: CGPoint(x: w * 0.84, y: h * 0.40))
            header.move(to: CGPoint(x: w * 0.34, y: h * 0.12 + ringBounce))
            header.addLine(to: CGPoint(x: w * 0.34, y: h * 0.26 + ringBounce))
            header.move(to: CGPoint(x: w * 0.66, y: h * 0.12 + ringBounce))
            header.addLine(to: CGPoint(x: w * 0.66, y: h * 0.26 + ringBounce))
            ctx.stroke(header, with: ink, style: style)

        case "checkmark.circle", "checkmark.square":
            let outerScale = 1.0 - 0.06 * phase
            var oCtx = ctx
            oCtx.translateBy(x: w * 0.5, y: h * 0.5)
            oCtx.scaleBy(x: outerScale, y: outerScale)
            oCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            let outer = systemName == "checkmark.circle"
                ? Path(ellipseIn: CGRect(x: w * 0.14, y: h * 0.14, width: w * 0.72, height: h * 0.72))
                : Path(roundedRect: CGRect(x: w * 0.14, y: h * 0.14, width: w * 0.72, height: h * 0.72), cornerRadius: w * 0.14)
            oCtx.stroke(outer, with: ink, style: style)

            let chkScale = 1.0 + max(0, phase) * 0.20
            var cCtx = ctx
            cCtx.translateBy(x: w * 0.5, y: h * 0.5)
            cCtx.scaleBy(x: chkScale, y: chkScale)
            cCtx.translateBy(x: -w * 0.5, y: -h * 0.5)
            var chk = Path()
            chk.move(to: CGPoint(x: w * 0.32, y: h * 0.52))
            chk.addLine(to: CGPoint(x: w * 0.45, y: h * 0.65))
            chk.addLine(to: CGPoint(x: w * 0.69, y: h * 0.36))
            cCtx.stroke(chk, with: ink, style: style)

        case "cloud":
            let dy = -phase * h * 0.10
            var cl = Path()
            cl.move(to: CGPoint(x: w * 0.28, y: h * 0.70 + dy))
            cl.addLine(to: CGPoint(x: w * 0.72, y: h * 0.70 + dy))
            cl.addCurve(to: CGPoint(x: w * 0.74, y: h * 0.44 + dy), control1: CGPoint(x: w * 0.86, y: h * 0.70 + dy), control2: CGPoint(x: w * 0.86, y: h * 0.44 + dy))
            cl.addCurve(to: CGPoint(x: w * 0.34, y: h * 0.36 + dy), control1: CGPoint(x: w * 0.70, y: h * 0.22 + dy), control2: CGPoint(x: w * 0.38, y: h * 0.20 + dy))
            cl.addCurve(to: CGPoint(x: w * 0.28, y: h * 0.70 + dy), control1: CGPoint(x: w * 0.14, y: h * 0.40 + dy), control2: CGPoint(x: w * 0.14, y: h * 0.70 + dy))
            ctx.stroke(cl, with: ink, style: style)

        case "number":
            let hShift = phase * w * 0.08
            let vShift = -phase * w * 0.08
            var hLines = Path()
            hLines.move(to: CGPoint(x: w * 0.18 + hShift, y: h * 0.38))
            hLines.addLine(to: CGPoint(x: w * 0.82 + hShift, y: h * 0.38))
            hLines.move(to: CGPoint(x: w * 0.14 + hShift, y: h * 0.62))
            hLines.addLine(to: CGPoint(x: w * 0.78 + hShift, y: h * 0.62))
            ctx.stroke(hLines, with: ink, style: style)

            var vLines = Path()
            vLines.move(to: CGPoint(x: w * 0.40 + vShift, y: h * 0.18))
            vLines.addLine(to: CGPoint(x: w * 0.32 + vShift, y: h * 0.82))
            vLines.move(to: CGPoint(x: w * 0.68 + vShift, y: h * 0.18))
            vLines.addLine(to: CGPoint(x: w * 0.60 + vShift, y: h * 0.82))
            ctx.stroke(vLines, with: ink, style: style)

        case "list.bullet":
            let lineShift = phase * w * 0.09
            for yFrac in [CGFloat(0.28), 0.50, 0.72] {
                let dot = Path(ellipseIn: CGRect(x: w * 0.16, y: h * yFrac - lw * 0.65, width: lw * 1.3, height: lw * 1.3))
                ctx.fill(dot, with: ink)
                var line = Path()
                line.move(to: CGPoint(x: w * 0.34 + lineShift, y: h * yFrac))
                line.addLine(to: CGPoint(x: w * 0.84 + lineShift, y: h * yFrac))
                ctx.stroke(line, with: ink, style: style)
            }

        case "paperclip":
            var pCtx = ctx
            pCtx.translateBy(x: w * 0.5, y: h * 0.24)
            pCtx.rotate(by: .degrees(Double(phase) * 15.0))
            pCtx.translateBy(x: -w * 0.5, y: -h * 0.24)
            var clip = Path()
            clip.move(to: CGPoint(x: w * 0.62, y: h * 0.32))
            clip.addLine(to: CGPoint(x: w * 0.62, y: h * 0.66))
            clip.addArc(center: CGPoint(x: w * 0.50, y: h * 0.66), radius: w * 0.12, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            clip.addLine(to: CGPoint(x: w * 0.38, y: h * 0.28))
            clip.addArc(center: CGPoint(x: w * 0.46, y: h * 0.28), radius: w * 0.08, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            clip.addLine(to: CGPoint(x: w * 0.54, y: h * 0.58))
            pCtx.stroke(clip, with: ink, style: style)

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
