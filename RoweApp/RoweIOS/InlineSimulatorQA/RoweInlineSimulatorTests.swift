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
        let scale: CGFloat
        let cropOriginInView: CGPoint
        let ink: [Bool]
        func dark(_ x: Int, _ y: Int) -> Bool { ink[y * width + x] }
        func pixelX(_ x: CGFloat) -> CGFloat { (x - cropOriginInView.x) * scale }
    }

    @MainActor
    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    @MainActor
    private func capture(_ view: UIView, name: String) throws -> Raster {
        view.layoutIfNeeded()
        let window = try XCTUnwrap(view.window)
        let scale = window.windowScene?.screen.scale ?? window.traitCollection.displayScale
        XCTAssertEqual(scale, 3, accuracy: 0.001, "Use actual 3x simulator display, matching production inline raster scale")
        XCTAssertTrue(window.isKeyWindow && !window.isHidden)
        // The original isolated drawHierarchy snapshot of the transparent
        // native UIView was uniformly black (all three actual fixture PNGs).
        // Capture the real visible window composition, cropped to this view's
        // coordinates, without changing production background/transparency.
        let region = view.convert(view.bounds, to: window)
        let pixelMinX = floor(region.minX * scale), pixelMinY = floor(region.minY * scale)
        let pixelMaxX = ceil(region.maxX * scale), pixelMaxY = ceil(region.maxY * scale)
        let width = Int(pixelMaxX - pixelMinX), height = Int(pixelMaxY - pixelMinY)
        guard width > 0 && height > 0 else { throw NSError(domain: "RoweInlineQA.emptyCapture", code: 1) }
        let crop = CGRect(x: pixelMinX / scale, y: pixelMinY / scale,
                          width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let cropOrigin = view.convert(crop.origin, from: window)
        let surfaceSize = crop.size
        XCTAssertTrue(window.bounds.contains(region))
        print("[INLINE DIAG] physical window crop \(name) original=\(region) aligned=\(crop) scale=\(scale) pixels=\(width)x\(height)")
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: surfaceSize, format: format)
        var recorded = false
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: surfaceSize))
            context.cgContext.saveGState()
            context.cgContext.translateBy(x: -crop.minX, y: -crop.minY)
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
                context.fill(CGRect(origin: .zero, size: surfaceSize))
                context.cgContext.translateBy(x: -cropOrigin.x, y: -cropOrigin.y)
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
        XCTAssertEqual(pixels.width, width)
        XCTAssertEqual(pixels.height, height)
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
        let minimum = Int(10 * scale * scale)
        XCTAssertGreaterThanOrEqual(dark, minimum, "Visible foreground capture must contain real ink: \(name)")
        XCTAssertGreaterThanOrEqual(white, max(minimum, width * height / 5), "Capture must contain a visible white background, not a uniform black mask: \(name)")
        return Raster(width: width, height: height, scale: scale, cropOriginInView: cropOrigin, ink: ink)
    }

    /// Match the independent real 3x typesetter capture against actual 3x
    /// window pixels, without resizing, flipping or changing the 0.70 IoU gate.
    /// Pixel translations now resolve a 1/3-point subpixel phase.
    private func overlap(_ raster: Raster, reference: Raster, attachment: CGRect) -> Double {
        guard raster.scale == reference.scale else { return 0 }
        let scale = raster.scale
        var points: [(Int, Int)] = []
        for y in 0..<reference.height {
            for x in 0..<reference.width where reference.dark(x, y) { points.append((x, y)) }
        }
        guard points.count >= Int(30 * scale * scale),
              let left = points.map({ $0.0 }).min(), let right = points.map({ $0.0 }).max(),
              let top = points.map({ $0.1 }).min(), let bottom = points.map({ $0.1 }).max() else { return 0 }
        let w = right - left + 1, h = bottom - top + 1
        let mask = points.map { ($0.0 - left, $0.1 - top) }
        let padding = Int(3 * scale)
        let lo = max(0, Int(floor(raster.pixelX(attachment.minX))) - padding)
        let hi = min(raster.width - w, Int(ceil(raster.pixelX(attachment.maxX))) - w + padding)
        guard CGFloat(w) > 40 * scale, CGFloat(h) >= 7 * scale, hi >= lo, raster.height >= h else { return 0 }

        // Integral counts compute the identical binary-mask union without
        // visiting every blank pixel in every candidate rectangle.
        let stride = raster.width + 1
        var integral = Array(repeating: 0, count: (raster.height + 1) * stride)
        for y in 0..<raster.height {
            var row = 0
            for x in 0..<raster.width {
                if raster.dark(x, y) { row += 1 }
                integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + row
            }
        }
        var best = 0.0, bestX = -1, bestY = -1
        for y in 0...(raster.height - h) {
            for x in lo...hi {
                var shared = 0
                for (dx, dy) in mask where raster.dark(x + dx, y + dy) { shared += 1 }
                let actualCount = integral[(y + h) * stride + x + w] - integral[y * stride + x + w] -
                    integral[(y + h) * stride + x] + integral[y * stride + x]
                let union = mask.count + actualCount - shared
                if union > 0 {
                    let score = Double(shared) / Double(union)
                    if score > best { best = score; bestX = x; bestY = y }
                }
            }
        }
        print("[INLINE DIAG] physical glyph comparison template=\(w)x\(h) px ink=\(mask.count), ROI x=\(lo)...\(hi), best=\(best) xy=(\(bestX),\(bestY))")
        return best
    }

    @MainActor
    private func diagnoseNativeMetrics(_ native: RoweIOSStaticTextUIView, font: UIFont, math: RoweInlineMathLayoutSnapshot.Glyph,
                                       first: RoweInlineMathLayoutSnapshot.Glyph, last: RoweInlineMathLayoutSnapshot.Glyph) -> CGRect? {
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
            return nil
        }
        manager.ensureLayout(for: container)
        for (name, glyph) in [("first", first), ("math", math), ("last", last)] {
            let range = manager.glyphRange(forCharacterRange: NSRange(location: glyph.displayedCharacter, length: 1), actualCharacterRange: nil)
            if range.length > 0 {
                print("[INLINE DIAG] \(name) native glyphRange=\(range) location=\(manager.location(forGlyphAt: range.location)) lineUsed=\(manager.lineFragmentUsedRect(forGlyphAt: range.location, effectiveRange: nil)) nativeRect=\(manager.boundingRect(forGlyphRange: range, in: container))")
            }
        }
        let range = manager.glyphRange(forCharacterRange: NSRange(location: math.displayedCharacter, length: 1), actualCharacterRange: nil)
        var effective: CGRect?
        if range.length > 0 {
            let position = manager.location(forGlyphAt: range.location)
            let line = manager.lineFragmentRect(forGlyphAt: range.location, effectiveRange: nil)
            let bounds = attachment.attachmentBounds(for: container, proposedLineFragment: line, glyphPosition: position, characterIndex: math.displayedCharacter)
            effective = bounds
            print("[INLINE DIAG] actual attachment rawBounds=\(attachment.bounds), effectiveBounds=\(bounds), container=\(container.size), padding=\(container.lineFragmentPadding), glyphPosition=\(position), line=\(line)")
        }
        if let image = attachment.image {
            print("[INLINE DIAG] actual attachment imagePoints=\(image.size) scale=\(image.scale) pixels=\(image.cgImage?.width ?? -1)x\(image.cgImage?.height ?? -1) orientation=\(image.imageOrientation.rawValue)")
            let output = XCTAttachment(image: image)
            output.name = "actual-UIKit-text-attachment-bitmap"
            output.lifetime = .keepAlways
            add(output)
        }
        return effective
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
        let effectiveBounds = try XCTUnwrap(diagnoseNativeMetrics(native, font: font, math: math, first: first, last: last))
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

        let scale = window.windowScene?.screen.scale ?? window.traitCollection.displayScale
        // Independent SwiftUI host, same mathematical font, environment and
        // vertical padding as the inline renderer, at the real 3x screen scale.
        let reference = UIHostingController(rootView: RoweMathView(latex: "a^2+2ab+b^2", fontSize: font.pointSize, inkColor: .primary)
            .padding(.vertical, 1).fixedSize().environment(\.colorScheme, .light).environment(\.displayScale, scale))
        controller.addChild(reference)
        reference.view.contentScaleFactor = scale
        reference.view.layer.contentsScale = scale
        let proposed = reference.sizeThatFits(in: CGSize(width: 320, height: 100))
        // Match both actual attachment screen pixel phases. UIKit's anchor is
        // baseline minus attachment-bounds.y; its image extends upward by its
        // height. These offsets come from native layout, never from fitted ink.
        let mathWindowOrigin = native.convert(CGPoint(x: math.rect.minX + effectiveBounds.origin.x,
                                                      y: math.baselineY - effectiveBounds.origin.y - effectiveBounds.height), to: window)
        let phaseX = mathWindowOrigin.x - floor(mathWindowOrigin.x * scale) / scale
        let phaseY = mathWindowOrigin.y - floor(mathWindowOrigin.y * scale) / scale
        reference.view.frame = CGRect(origin: CGPoint(x: 8 + phaseX, y: 220 + phaseY), size: proposed)
        reference.view.backgroundColor = .white
        controller.view.addSubview(reference.view)
        reference.didMove(toParent: controller)
        reference.view.contentScaleFactor = scale
        reference.view.layer.contentsScale = scale
        await settle()
        XCTAssertTrue(reference.view.window === window)
        let canonical = try capture(reference.view, name: "independent-UIKit-math-reference")
        let score = overlap(rendered, reference: canonical, attachment: math.rect)
        print("UIKit independent mathematical glyph overlap=\(score)")
        XCTAssertGreaterThanOrEqual(score, 0.70)
        reference.willMove(toParent: nil)
        reference.view.removeFromSuperview()
        reference.removeFromParent()

        let other = try await mount(Block(documentId: "inline-qa", content: #"Before $\frac{1}{2}$ after"#), width: wide)
        let otherMath = try XCTUnwrap(other.glyphs.first { $0.isAttachment })
        let otherRaster = try capture(native, name: "actual-inline-fraction-negative")
        XCTAssertGreaterThan(otherMath.rect.height, 4)
        var alternativeInk = 0
        let x0 = max(0, Int(floor(otherRaster.pixelX(otherMath.rect.minX))))
        let x1 = min(otherRaster.width, Int(ceil(otherRaster.pixelX(otherMath.rect.maxX))))
        if x1 > x0 {
            for y in 0..<otherRaster.height {
                for x in x0..<x1 where otherRaster.dark(x, y) { alternativeInk += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(alternativeInk, Int(10 * otherRaster.scale * otherRaster.scale))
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