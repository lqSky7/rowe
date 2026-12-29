import XCTest
import UIKit
import SwiftUI
import RoweCore
@testable import RoweIOS

/// Hosted XCTest in a disposable XcodeGen simulator project, not a shipping entry.
final class RoweInlineSimulatorTests: XCTestCase {
    private struct Raster {
        let width: Int
        let height: Int
        let ink: [Bool]
        func dark(_ x: Int, _ y: Int) -> Bool { ink[y * width + x] }
    }

    @MainActor
    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    @MainActor
    private func capture(_ view: UIView, name: String) throws -> Raster {
        let width = Int(view.bounds.width.rounded(.down)), height = Int(view.bounds.height.rounded(.down))
        guard width > 0 && height > 0 else { throw NSError(domain: "RoweInlineQA.emptyCapture", code: 1) }
        view.layoutIfNeeded()
        let window = try XCTUnwrap(view.window)
        XCTAssertTrue(window.isKeyWindow && !window.isHidden)
        // The original isolated drawHierarchy snapshot of the transparent
        // native UIView was uniformly black (all three actual fixture PNGs).
        // Capture the real visible window composition, cropped to this view's
        // coordinates, without changing production background/transparency.
        let region = view.convert(view.bounds, to: window)
        print("[INLINE DIAG] visible window crop \(name) region=\(region) windowBounds=\(window.bounds)")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        var recorded = false
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: -region.minX, y: -region.minY)
            recorded = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            context.cgContext.restoreGState()
        }
        XCTAssertTrue(recorded, "Actual foreground simulator window hierarchy must render")
        if view is RoweIOSStaticTextUIView {
            // Extra diagnostic only: inspect the same mounted native layer
            // against white. Never substitute it for the actual screen crop.
            view.layer.displayIfNeeded()
            let layerImage = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                view.layer.render(in: context.cgContext)
            }
            let layerAttachment = XCTAttachment(image: layerImage)
            layerAttachment.name = name + "-native-layer-diagnostic"
            layerAttachment.lifetime = .keepAlways
            add(layerAttachment)
        }
        let output = XCTAttachment(image: image)
        output.name = name
        output.lifetime = .keepAlways
        add(output)
        let pixels = try XCTUnwrap(image.cgImage)
        print("[INLINE DIAG] capture \(name) viewBounds=\(view.bounds) viewScale=\(view.contentScaleFactor) imagePoints=\(image.size) imageScale=\(image.scale) pixels=\(pixels.width)x\(pixels.height) orientation=\(image.imageOrientation.rawValue)")
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        var ink: [Bool] = []
        var dark = 0, white = 0
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let luminance = (0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])) / 255
            let isDark = luminance < 0.66
            if isDark { dark += 1 }
            if luminance > 0.95 { white += 1 }
            ink.append(isDark)
        }
        print("[INLINE DIAG] capture \(name) dark=\(dark) white=\(white) pixels=\(width * height)")
        // All existing captures are positive visible ink fixtures. A uniformly
        // black or blank screenshot can never act as an equation or alternate.
        XCTAssertGreaterThanOrEqual(dark, 10, "Visible foreground capture must contain real ink: \(name)")
        XCTAssertGreaterThanOrEqual(white, 10, "Capture must contain a visible white background, not a uniform black mask: \(name)")
        return Raster(width: width, height: height, ink: ink)
    }

    private func overlap(_ raster: Raster, reference: Raster, attachment: CGRect) -> Double {
        var points: [(Int, Int)] = []
        for y in 0..<reference.height {
            for x in 0..<reference.width where reference.dark(x, y) { points.append((x, y)) }
        }
        guard points.count >= 30,
              let left = points.map({ $0.0 }).min(), let right = points.map({ $0.0 }).max(),
              let top = points.map({ $0.1 }).min(), let bottom = points.map({ $0.1 }).max() else { return 0 }
        let w = right - left + 1, h = bottom - top + 1
        let template = (top...bottom).flatMap { y in (left...right).map { x in reference.dark(x, y) } }
        let lo = max(0, Int(attachment.minX.rounded(.down)) - 3)
        let hi = min(raster.width - w, Int(attachment.maxX.rounded(.up)) - w + 3)
        guard w > 40, h >= 7, hi >= lo, raster.height >= h else { return 0 }
        var best = 0.0
        for y in 0...(raster.height - h) {
            for x in lo...hi {
                var shared = 0, union = 0
                for dy in 0..<h {
                    for dx in 0..<w {
                        let a = template[dy * w + dx], b = raster.dark(x + dx, y + dy)
                        if a || b { union += 1 }
                        if a && b { shared += 1 }
                    }
                }
                if union > 0 { best = max(best, Double(shared) / Double(union)) }
            }
        }
        return best
    }

    /// Diagnostic only: the original strict untransformed 0.70 match remains
    /// the sole acceptance predicate. These values distinguish raster flips,
    /// logical-size mismatch and placement; no transformed score can pass QA.
    private func diagnoseOverlap(_ raster: Raster, reference: Raster, attachment: CGRect) {
        func inkBounds(_ r: Raster, x0: Int, x1: Int) -> CGRect? {
            var left = r.width, right = -1, top = r.height, bottom = -1, count = 0
            guard x1 > x0 else { return nil }
            for y in 0..<r.height {
                for x in x0..<x1 where r.dark(x, y) {
                    left = min(left, x); right = max(right, x)
                    top = min(top, y); bottom = max(bottom, y); count += 1
                }
            }
            guard count > 0 else { return nil }
            print("[INLINE DIAG] dark ink count=\(count) xSearch=\(x0)..<\(x1)")
            return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        }
        let x0 = max(0, min(raster.width, Int(attachment.minX.rounded(.down))))
        let x1 = max(0, min(raster.width, Int(attachment.maxX.rounded(.up))))
        let actualBox = inkBounds(raster, x0: 0, x1: raster.width)
        let attachmentBox = inkBounds(raster, x0: x0, x1: x1)
        let referenceBox = inkBounds(reference, x0: 0, x1: reference.width)
        print("[INLINE DIAG] actualRaster=\(raster.width)x\(raster.height) allInk=\(String(describing: actualBox)); attachment=\(attachment) localInk=\(String(describing: attachmentBox)); referenceRaster=\(reference.width)x\(reference.height) ink=\(String(describing: referenceBox))")
        guard let referenceBox else { return }
        let rw = Int(referenceBox.width), rh = Int(referenceBox.height)
        let rx = Int(referenceBox.minX), ry = Int(referenceBox.minY)
        guard rw > 0, rh > 0 else { return }

        // Integral counts make the diagnostic union computation cheap;
        // still compare actual bitmap ink at every candidate translation.
        let stride = raster.width + 1
        var integral = Array(repeating: 0, count: (raster.height + 1) * stride)
        for y in 0..<raster.height {
            var row = 0
            for x in 0..<raster.width {
                if raster.dark(x, y) { row += 1 }
                integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + row
            }
        }
        func imageInkCount(x: Int, y: Int, w: Int, h: Int) -> Int {
            integral[(y + h) * stride + x + w] - integral[y * stride + x + w] -
                integral[(y + h) * stride + x] + integral[y * stride + x]
        }
        func bestMatch(scale: Double, flipX: Bool, flipY: Bool, fullWidth: Bool) -> (Double, Int, Int) {
            let w = max(1, Int((Double(rw) * scale).rounded()))
            let h = max(1, Int((Double(rh) * scale).rounded()))
            let start = fullWidth ? 0 : max(0, x0 - 12)
            let end = fullWidth ? raster.width - w : min(raster.width - w, x1 - w + 12)
            guard raster.height >= h, end >= start else { return (0, -1, -1) }
            var mask: [(Int, Int)] = []
            for dy in 0..<h {
                let sy = min(rh - 1, Int((Double(dy) + 0.5) * Double(rh) / Double(h)))
                let py = ry + (flipY ? rh - 1 - sy : sy)
                for dx in 0..<w {
                    let sx = min(rw - 1, Int((Double(dx) + 0.5) * Double(rw) / Double(w)))
                    let px = rx + (flipX ? rw - 1 - sx : sx)
                    if reference.dark(px, py) { mask.append((dx, dy)) }
                }
            }
            var best = 0.0, bx = -1, by = -1
            for y in 0...(raster.height - h) {
                for x in start...end {
                    var intersection = 0
                    for (dx, dy) in mask where raster.dark(x + dx, y + dy) { intersection += 1 }
                    let union = mask.count + imageInkCount(x: x, y: y, w: w, h: h) - intersection
                    if union > 0 {
                        let score = Double(intersection) / Double(union)
                        if score > best { best = score; bx = x; by = y }
                    }
                }
            }
            return (best, bx, by)
        }
        for fy in [false, true] {
            for fx in [false, true] {
                let result = bestMatch(scale: 1, flipX: fx, flipY: fy, fullWidth: true)
                print("[INLINE DIAG] full-row exact-size flipX=\(fx) flipY=\(fy) score=\(result.0) x=\(result.1) y=\(result.2)")
            }
        }
        var best = 0.0
        var description = "none"
        for scale in [0.50, 0.67, 0.75, 0.85, 0.95, 1.0, 1.05, 1.15, 1.25, 1.50, 2.0] {
            for fy in [false, true] {
                for fx in [false, true] {
                    let result = bestMatch(scale: scale, flipX: fx, flipY: fy, fullWidth: false)
                    if result.0 > best {
                        best = result.0
                        description = "scale=\(scale) flipX=\(fx) flipY=\(fy) x=\(result.1) y=\(result.2)"
                    }
                }
            }
        }
        print("[INLINE DIAG] best local diagnostic-only scaled/translated result=\(best) \(description)")
    }

    @MainActor
    private func diagnoseNativeMetrics(_ native: RoweIOSStaticTextUIView, font: UIFont, math: RoweInlineMathLayoutSnapshot.Glyph,
                                       first: RoweInlineMathLayoutSnapshot.Glyph, last: RoweInlineMathLayoutSnapshot.Glyph) {
        print("[INLINE DIAG] native font=\(font.fontName) size=\(font.pointSize) ascender=\(font.ascender) descender=\(font.descender) xHeight=\(font.xHeight) capHeight=\(font.capHeight) lineHeight=\(font.lineHeight) viewBounds=\(native.bounds)")
        print("[INLINE DIAG] first=\(first.rect), line=\(first.lineRect), locationY=\(first.baselineY); math=\(math.rect), line=\(math.lineRect), locationY=\(math.baselineY); last=\(last.rect), line=\(last.lineRect), locationY=\(last.baselineY)")
        // A fixture-only read of the production native view's actual TextKit
        // objects. Never build a second synthetic storage for these diagnostics.
        let mirror = Mirror(reflecting: native)
        func child(_ name: String) -> Any? { mirror.children.first { $0.label == name }?.value }
        guard let storage = child("textStorage") as? NSTextStorage,
              let manager = child("layoutManager") as? NSLayoutManager,
              let container = child("textContainer") as? NSTextContainer,
              let attachment = storage.attribute(.attachment, at: math.displayedCharacter, effectiveRange: nil) as? NSTextAttachment else {
            print("[INLINE DIAG] Actual TextKit objects not exposed to Swift Mirror; no synthetic replacement")
            return
        }
        manager.ensureLayout(for: container)
        for (name, glyph) in [("first", first), ("math", math), ("last", last)] {
            let range = manager.glyphRange(forCharacterRange: NSRange(location: glyph.displayedCharacter, length: 1), actualCharacterRange: nil)
            if range.length > 0 {
                print("[INLINE DIAG] \(name) native glyphRange=\(range) location=\(manager.location(forGlyphAt: range.location)) lineUsed=\(manager.lineFragmentUsedRect(forGlyphAt: range.location, effectiveRange: nil)) nativeRect=\(manager.boundingRect(forGlyphRange: range, in: container))")
            }
        }
        let range = manager.glyphRange(forCharacterRange: NSRange(location: math.displayedCharacter, length: 1), actualCharacterRange: nil)
        if range.length > 0 {
            let position = manager.location(forGlyphAt: range.location)
            let line = manager.lineFragmentRect(forGlyphAt: range.location, effectiveRange: nil)
            let bounds = attachment.attachmentBounds(for: container, proposedLineFragment: line, glyphPosition: position, characterIndex: math.displayedCharacter)
            print("[INLINE DIAG] actual attachment rawBounds=\(attachment.bounds), effectiveBounds=\(bounds), container=\(container.size), padding=\(container.lineFragmentPadding), glyphPosition=\(position), line=\(line)")
        }
        if let image = attachment.image {
            print("[INLINE DIAG] actual attachment imagePoints=\(image.size) scale=\(image.scale) pixels=\(image.cgImage?.width ?? -1)x\(image.cgImage?.height ?? -1) orientation=\(image.imageOrientation.rawValue)")
            let output = XCTAttachment(image: image)
            output.name = "actual-UIKit-text-attachment-bitmap"
            output.lifetime = .keepAlways
            add(output)
        }
    }

    @MainActor
    func testActualInlineEquationOnUIKitSimulator() async throws {
        // Actual foreground host scene, not a headless TextKit simulation.
        for _ in 0..<50 where !UIApplication.shared.connectedScenes.contains(where: { $0.activationState == .foregroundActive }) {
            await settle()
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive }))
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = .light
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 10)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        await settle()
        XCTAssertTrue(window.isKeyWindow && !window.isHidden)

        let family = DocumentStyle().fontFamily
        let font = IOSTheme.uiFont(for: .body, family: family, isBold: false, isItalic: false, isCode: false)
        let text = "Before $a^2+2ab+b^2$ after"
        let source = Block(documentId: "inline-qa", content: text)
        let native = RoweIOSStaticTextUIView(frame: .zero)
        controller.view.addSubview(native)
        func mount(_ block: Block, width: CGFloat, projected: Bool = true) async throws -> RoweInlineMathLayoutSnapshot {
            var inline: [RoweMathReading.InlineEquation] = []
            if projected, let rows = RoweMathReading.readingRows(in: block, canRender: RoweMathView.canRender) {
                XCTAssertEqual(rows.count, 1, "Fixture paragraph must be a single native text row")
                guard let first = rows.first, case .text(_, let terms) = first else {
                    throw NSError(domain: "RoweInlineQA.textRow", code: 1)
                }
                inline = terms
            }
            native.frame = CGRect(x: 8, y: 96, width: width, height: 100)
            native.update(block: block, fontFamily: family, font: font, inkColor: .label,
                          isStrikethrough: false, inlineMath: inline, dark: false)
            native.frame.size.height = native.measuredSize(forWidth: width).height
            native.setNeedsLayout()
            native.setNeedsDisplay()
            controller.view.layoutIfNeeded()
            await settle()
            XCTAssertTrue(native.window === window)
            return native.inlineMathLayoutSnapshot()
        }
        func glyph(_ offset: Int, _ s: RoweInlineMathLayoutSnapshot) throws -> RoweInlineMathLayoutSnapshot.Glyph {
            try XCTUnwrap(s.glyphs.first { $0.displayedCharacter == offset })
        }
        func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
        let wide = min(360, controller.view.bounds.width - 16)
        XCTAssertGreaterThan(wide, 250)
        let reading = try await mount(source, width: wide)
        let projection = "Before \u{FFFC} after"
        XCTAssertEqual(reading.displayedText, projection)
        XCTAssertEqual(reading.sourceLength, text.utf16.count)
        XCTAssertEqual(reading.glyphs.filter(\.isAttachment).count, 1)
        let first = try glyph(0, reading)
        let math = try glyph(("Before " as NSString).length, reading)
        let last = try glyph((projection as NSString).range(of: "after").location, reading)
        let mathSource = (text as NSString).range(of: "$a^2+2ab+b^2$")
        XCTAssertTrue(math.isAttachment)
        XCTAssertEqual(first.lineRect.minY, math.lineRect.minY, accuracy: 0.5)
        XCTAssertEqual(last.lineRect.minY, math.lineRect.minY, accuracy: 0.5)
        XCTAssertEqual(first.baselineY, last.baselineY, accuracy: 1)
        diagnoseNativeMetrics(native, font: font, math: math, first: first, last: last)
        XCTAssertEqual(first.baselineY, math.baselineY, accuracy: 1)
        XCTAssertLessThan(first.rect.minX, math.rect.minX)
        XCTAssertGreaterThanOrEqual(last.rect.minX, math.rect.maxX - 1)
        XCTAssertEqual(math.sourceOffset, mathSource.location + 1)
        XCTAssertEqual(native.sourceOffset(at: center(math.rect)), mathSource.location + 1)
        XCTAssertEqual(last.sourceOffset, (text as NSString).range(of: "after").location)
        var activated: Int?
        native.onTapCharacterIndex = { activated = $0 }
        XCTAssertTrue(native.accessibilityActivate(), "Native inline accessibility edit action must respond")
        XCTAssertEqual(activated, mathSource.location + 1)
        XCTAssertTrue(native.accessibilityLabel?.contains("Equation: a^2+2ab+b^2") == true)
        let rendered = try capture(native, name: "actual-inline-UIKit")

        let reference = UIHostingController(rootView: RoweMathView(latex: "a^2+2ab+b^2", fontSize: font.pointSize, inkColor: .primary))
        controller.addChild(reference)
        let proposed = reference.sizeThatFits(in: CGSize(width: 320, height: 100))
        reference.view.frame = CGRect(origin: CGPoint(x: 8, y: 220), size: proposed)
        reference.view.backgroundColor = .white
        controller.view.addSubview(reference.view)
        reference.didMove(toParent: controller)
        await settle()
        XCTAssertTrue(reference.view.window === window)
        let canonical = try capture(reference.view, name: "independent-UIKit-math-reference")
        let score = overlap(rendered, reference: canonical, attachment: math.rect)
        print("UIKit independent mathematical glyph overlap=\(score)")
        diagnoseOverlap(rendered, reference: canonical, attachment: math.rect)
        XCTAssertGreaterThanOrEqual(score, 0.70)
        reference.willMove(toParent: nil)
        reference.view.removeFromSuperview()
        reference.removeFromParent()

        let other = try await mount(Block(documentId: "inline-qa", content: #"Before $\frac{1}{2}$ after"#), width: wide)
        let otherMath = try XCTUnwrap(other.glyphs.first { $0.isAttachment })
        let otherRaster = try capture(native, name: "actual-inline-fraction-negative")
        XCTAssertGreaterThan(otherMath.rect.height, 4)
        var alternativeInk = 0
        let x0 = max(0, Int(otherMath.rect.minX.rounded(.down)))
        let x1 = min(otherRaster.width, Int(otherMath.rect.maxX.rounded(.up)))
        if x1 > x0 {
            for y in 0..<otherRaster.height {
                for x in x0..<x1 where otherRaster.dark(x, y) { alternativeInk += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(alternativeInk, 10)
        XCTAssertLessThan(overlap(otherRaster, reference: canonical, attachment: otherMath.rect), 0.70)

        let wrapped = try await mount(source, width: 145)
        let wrappedMath = try XCTUnwrap(wrapped.glyphs.first { $0.isAttachment })
        XCTAssertEqual(wrapped.displayedText, projection)
        XCTAssertEqual(wrapped.glyphs.filter(\.isAttachment).count, 1)
        XCTAssertGreaterThanOrEqual(Set(wrapped.glyphs.map { Int(($0.lineRect.minY * 2).rounded()) }).count, 2)
        XCTAssertLessThanOrEqual(wrappedMath.rect.maxX, native.bounds.maxX + 1)
        XCTAssertLessThanOrEqual(wrappedMath.rect.maxY, native.bounds.maxY + 2)
        XCTAssertEqual(native.sourceOffset(at: center(wrappedMath.rect)), mathSource.location + 1)
        _ = try capture(native, name: "actual-inline-UIKit-wrapped")

        let tall = try await mount(Block(documentId: "inline-qa", content: "Before $\\frac{1}{2}$ after\nnext"), width: wide)
        let tallMath = try XCTUnwrap(tall.glyphs.first { $0.isAttachment })
        let next = try glyph((tall.displayedText as NSString).range(of: "next").location, tall)
        XCTAssertGreaterThanOrEqual(next.lineRect.minY, tallMath.lineRect.maxY - 1)

        let emojiText = "👩🏽‍💻 $x$$y$ before 🧪 link"
        var rich = Block(documentId: "inline-qa", content: emojiText)
        let emojiNS = emojiText as NSString
        let link = emojiNS.range(of: "link")
        rich.runs = [TextRunAttributes(location: link.location, length: link.length, linkURL: "https://example.org")]
        let emoji = try await mount(rich, width: wide)
        let attachments = emoji.glyphs.filter(\.isAttachment)
        XCTAssertEqual(emoji.displayedText, "👩🏽‍💻 \u{FFFC}\u{FFFC} before 🧪 link")
        XCTAssertEqual(attachments.map(\.sourceOffset), [emojiNS.range(of: "$x$").location + 1, emojiNS.range(of: "$y$").location + 1])
        for item in attachments { XCTAssertEqual(native.sourceOffset(at: center(item.rect)), item.sourceOffset) }
        let end = try glyph((emoji.displayedText as NSString).range(of: "link").location, emoji)
        XCTAssertEqual(end.sourceOffset, link.location)

        let invalid = try await mount(Block(documentId: "inline-qa", content: "${}$"), width: wide)
        XCTAssertEqual(invalid.displayedText, "${}$")
        XCTAssertTrue(invalid.glyphs.allSatisfy { !$0.isAttachment })
        let literal = try await mount(source, width: wide, projected: false)
        XCTAssertEqual(literal.displayedText, text)
        XCTAssertTrue(literal.glyphs.allSatisfy { !$0.isAttachment })
        // Native reading view literal fallback, not a claim of exercising separate UITextView.
        let displayRows = try XCTUnwrap(RoweMathReading.readingRows(
            in: Block(documentId: "inline-qa", content: "Before $x$ then $$E=mc^2$$ after $y$")))
        XCTAssertEqual(displayRows.count, 3)
        if displayRows.count == 3, case .display(_, let latex, _) = displayRows[1] {
            XCTAssertEqual(latex, "E=mc^2")
        } else { XCTFail("Double-dollar equation must remain standalone") }
        print("PASS: real iOS simulator UIKit inline rendering, same-line geometry, wrapping, UTF-16 source hits, accessibility action and standalone projection")
    }
}