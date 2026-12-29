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
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var recorded = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            recorded = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(recorded, "Actual simulator view hierarchy must render")
        let output = XCTAttachment(image: image)
        output.name = name
        output.lifetime = .keepAlways
        add(output)
        let pixels = try XCTUnwrap(image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        var ink: [Bool] = []
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let luminance = (0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])) / 255
            ink.append(luminance < 0.66)
        }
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