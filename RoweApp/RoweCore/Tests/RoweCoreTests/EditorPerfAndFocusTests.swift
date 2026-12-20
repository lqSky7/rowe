import Foundation
import CoreGraphics
import Testing
@testable import RoweCore

@Suite("Editor Performance & iOS Focus/Scroll Coordination")
struct EditorPerfAndFocusTests {

    @Test("RoweImageDimensionProbe parses PNG, GIF, and JPEG headers without full pixel decode")
    func testImageDimensionProbe() {
        // Minimal 1x1 PNG header (IHDR: width=640, height=480)
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
                        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
        png.append(contentsOf: [0x00, 0x00, 0x02, 0x80]) // 640
        png.append(contentsOf: [0x00, 0x00, 0x01, 0xE0]) // 480
        png.append(contentsOf: [0x08, 0x02, 0x00, 0x00, 0x00])
        let pngSize = RoweImageDimensionProbe.probeBase64(png.base64EncodedString())
        #expect(pngSize == CGSize(width: 640, height: 480))

        // Minimal GIF89a header (width=320, height=200)
        let gif = Data([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x40, 0x01, 0xC8, 0x00, 0x00, 0x00])
        let gifSize = RoweImageDimensionProbe.probeBase64(gif.base64EncodedString())
        #expect(gifSize == CGSize(width: 320, height: 200))

        // Minimal JPEG SOF0 header (width=1280, height=720)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x02, 0xD0, 0x05, 0x00, 0x03, 0x01, 0x22, 0x00])
        let jpegSize = RoweImageDimensionProbe.probeBase64(jpeg.base64EncodedString())
        #expect(jpegSize == CGSize(width: 1280, height: 720))
    }

    @Test("IOSEditorFocusScrollCoordinator defers focus until positioned and preserves caret + scroll offset")
    func testIOSFocusScrollCoordinator() {
        var coord = IOSEditorFocusScrollCoordinator()
        coord.requestFocus(caretOffset: 42)
        #expect(coord.pendingFocusOnAttach == true)
        #expect(coord.pendingCaretOffset == 42)

        // Cannot focus before window attach or layout
        #expect(coord.canAcquireFocus(hasWindow: false, isEditable: true, boundsSize: CGSize(width: 320, height: 40)) == false)
        #expect(coord.canAcquireFocus(hasWindow: true, isEditable: true, boundsSize: .zero) == false)
        #expect(coord.canAcquireFocus(hasWindow: true, isEditable: true, boundsSize: CGSize(width: 320, height: 40)) == true)

        // Consumes exact caret offset
        let caret = coord.consumePendingCaretOffset(textLength: 100)
        #expect(caret == 42)
        #expect(coord.pendingFocusOnAttach == false)
        #expect(coord.pendingCaretOffset == nil)

        // Preserves scroll offset if UIKit jumped to (0, 0)
        #expect(IOSEditorFocusScrollCoordinator.preservedScrollOffsetY(savedY: 1840, currentY: 0) == 1840)
        #expect(IOSEditorFocusScrollCoordinator.preservedScrollOffsetY(savedY: 1840, currentY: 1841) == nil)
    }

    @Test("IOSEditorFocusScrollCoordinator.clearPendingFocus resets focus and caret so layout passes cannot snap caret")
    func testIOSFocusScrollCoordinatorClearPendingFocus() {
        var coord = IOSEditorFocusScrollCoordinator()
        coord.requestFocus(caretOffset: 17)
        #expect(coord.pendingFocusOnAttach == true)
        #expect(coord.pendingCaretOffset == 17)

        coord.clearPendingFocus()
        #expect(coord.pendingFocusOnAttach == false)
        #expect(coord.pendingCaretOffset == nil)
    }

    @Test("macOS & iOS editor regression invariants prevent scroll-up jumps, click jumps, broken page breaks, and line-wrap bugs")
    func testEditorRegressionInvariants() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let roweAppRoot = testFileURL
            .deletingLastPathComponent() // RoweCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RoweCore
            .deletingLastPathComponent() // RoweApp

        let macEditorSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweMacOS/Views/Editor/DocumentEditorView.swift"), encoding: .utf8)
        let macBlockRowSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweMacOS/Views/Editor/BlockRowView.swift"), encoding: .utf8)
        let macTextViewSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweMacOS/Views/Editor/RoweBlockTextView.swift"), encoding: .utf8)
        let macCodeViewSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweMacOS/Views/Editor/RoweCodeTextView.swift"), encoding: .utf8)
        let iosEditorSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweIOS/Views/Editor/IOSDocumentEditorView.swift"), encoding: .utf8)

        // 1. macOS: No nested LazyVStack inside page segments; uses native O(visible) MacLazyPageScrollView
        #expect(!macEditorSrc.contains("LazyVStack("))
        #expect(!macEditorSrc.contains(".scrollPosition("))
        #expect(macEditorSrc.contains("MacLazyPageScrollView("))
        // 2. macOS: Page breaks preserve rounded paper cards & Remove Page Break button
        #expect(macEditorSrc.contains("splitIntoPageSegments("))
        #expect(macEditorSrc.contains("Remove Page Break"))
        // 3. macOS: Clicking a block or code block never jumps NSScrollView
        #expect(macTextViewSrc.contains("let savedOrigin = enclosingScroll?.contentView.bounds.origin"))
        #expect(macTextViewSrc.contains("override func scrollRangeToVisible(_ range: NSRange) {}"))
        #expect(macCodeViewSrc.contains("override func scrollRangeToVisible(_ range: NSRange) {}"))
        #expect(macCodeViewSrc.contains("override func scrollToVisible(_ rect: NSRect) -> Bool { false }"))
        // 4. macOS: No zero-width unconstrained TextKit containers; finite proposal width guards; resize height invalidation
        #expect(!macTextViewSrc.contains("containerSize = NSSize(width: 0,"))
        #expect(!macCodeViewSrc.contains("containerSize = NSSize(width: 0,"))
        #expect(macTextViewSrc.contains("if widthChanged {\n            cachedHeight = nil\n            cachedWidth = -1\n            invalidateIntrinsicContentSize()"))
        #expect(macBlockRowSrc.contains("if let pw = proposal.width, pw.isFinite, pw > 0"))
        // 5. iOS: No nested LazyVStack inside page segments; transparent top/bottom safe areas; cursor focus clearing; finite-width wrapping
        #expect(!iosEditorSrc.contains("LazyVStack(alignment: .leading, spacing: 1)"))
        #expect(!iosEditorSrc.contains(".clipShape(RoundedRectangle(cornerRadius: pinchCornerRadius"))
        #expect(iosEditorSrc.contains(".toolbarBackgroundVisibility(.hidden, for: .navigationBar)"))
        #expect(iosEditorSrc.contains(".iosEditorNoScrollEdgeEffect()"))
        #expect(iosEditorSrc.contains("focusCoordinator.clearPendingFocus()"))
        #expect(iosEditorSrc.contains("paragraph.lineBreakMode = containsLongUnbrokenToken(text) ? .byCharWrapping : .byWordWrapping"))
        #expect(iosEditorSrc.contains("paragraph.lineBreakStrategy = []"))
        #expect(iosEditorSrc.contains("w.isFinite, w > 0"))
        #expect(iosEditorSrc.contains("override var intrinsicContentSize: CGSize"))
    }

    @Test("AGENTS.md repo rules: full-stack parity and macOS/iOS UI control guidelines")
    func testRepoEngineeringRules() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let roweAppRoot = testFileURL
            .deletingLastPathComponent() // RoweCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RoweCore
            .deletingLastPathComponent() // RoweApp
        let repoRoot = roweAppRoot.deletingLastPathComponent()

        // Rule 1: Full-stack parity across ExportServiceActor, SearchIndexActor, and RoweServer MCP
        let exportSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweCore/Sources/RoweCore/Concurrency/ExportServiceActor.swift"), encoding: .utf8)
        let searchSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweCore/Sources/RoweCore/Concurrency/SearchIndexActor.swift"), encoding: .utf8)
        let mcpHandlerSrc = try String(contentsOf: repoRoot.appendingPathComponent("RoweServer/internal/httpapi/mcp_handler.go"), encoding: .utf8)
        for kind in ["image", "audio", "table", "code", "objectList"] {
            #expect(exportSrc.contains(".\(kind)"), "ExportServiceActor must handle BlockKind.\(kind)")
        }
        #expect(searchSrc.contains("matchesTier("))
        #expect(mcpHandlerSrc.contains("renderBlocksToMarkdown"))
        #expect(mcpHandlerSrc.contains("encodePayloadWithBlocks"))

        // Rule 5: macOS custom glass popup controls exist; iOS uses native Picker/Menu (not macOS custom glass popups)
        let glassSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweMacOS/DesignSystem/GlassComponents.swift"), encoding: .utf8)
        #expect(glassSrc.contains("struct RoweGlassMenuPicker"))
        #expect(glassSrc.contains("struct RoweGlassCircleMenu"))
        #expect(glassSrc.contains("struct RoweGlassActionMenu"))

        let iosEditorSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweIOS/Views/Editor/IOSDocumentEditorView.swift"), encoding: .utf8)
        #expect(!iosEditorSrc.contains("RoweGlassMenuPicker"))
        #expect(!iosEditorSrc.contains("RoweGlassCircleMenu"))
        #expect(!iosEditorSrc.contains("RoweGlassActionMenu"))
    }

    @Test("iOS phone-specific tests: touch targets, keyboard dismiss, rotation/split-screen width reflow, safe areas, and scroll bridge")
    func testIOSPhoneSpecificContractsAndBehavior() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let roweAppRoot = testFileURL
            .deletingLastPathComponent() // RoweCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RoweCore
            .deletingLastPathComponent() // RoweApp

        let iosEditorSrc = try String(contentsOf: roweAppRoot.appendingPathComponent("RoweIOS/Views/Editor/IOSDocumentEditorView.swift"), encoding: .utf8)

        // 1. Phone touch targets >= 44pt (bottom action bar height 46pt)
        #expect(iosEditorSrc.contains("let barHeight: CGFloat = 46"))
        // 2. Interactive keyboard dismissal while scrolling on phone
        #expect(iosEditorSrc.contains(".scrollDismissesKeyboard(.interactively)"))
        // 3. Interactive back-swipe tab bar reveal bridge
        #expect(iosEditorSrc.contains("IOSTabBarDismissRevealBridge()"))
        // 4. Scroll position bridge attaches on didMoveToWindow() inside ScrollView
        #expect(iosEditorSrc.contains("override func didMoveToWindow()"))
        #expect(iosEditorSrc.contains("final class BridgeUIView: UIView"))
        // 5. Both static and editable iOS text views support multi-line wrapping, immediate wrap-height commit, and horizontal container bounds
        #expect(iosEditorSrc.contains("tc.lineBreakMode = .byWordWrapping"))
        #expect(iosEditorSrc.contains("tc.maximumNumberOfLines = 0"))
        #expect(iosEditorSrc.contains("tc.widthTracksTextView = false"))
        #expect(iosEditorSrc.contains("resetHorizontalScroll()"))
        #expect(iosEditorSrc.contains("applyWrappingStyleForCurrentText()"))
        #expect(iosEditorSrc.contains("if heightChanged || emptyToggled"))
        #expect(iosEditorSrc.contains(".containerRelativeFrame(.horizontal)"))
        #expect(iosEditorSrc.contains("width: UIView.noIntrinsicMetric"))

        // 6. Behavioral phone-width focus/scroll/caret state machine checks across iPhone SE (375pt), iPhone 16 (393pt), Pro Max (430pt)
        for phoneWidth in [CGFloat(375), CGFloat(393), CGFloat(430)] {
            var coord = IOSEditorFocusScrollCoordinator()
            // Before UIKit lays out the swapped UITextView on phone, focus must be deferred
            coord.requestFocus(caretOffset: 12)
            #expect(!coord.canAcquireFocus(hasWindow: false, isEditable: true, boundsSize: CGSize(width: phoneWidth - 36, height: 28)))
            #expect(!coord.canAcquireFocus(hasWindow: true, isEditable: true, boundsSize: CGSize(width: phoneWidth - 36, height: 0)))
            #expect(coord.canAcquireFocus(hasWindow: true, isEditable: true, boundsSize: CGSize(width: phoneWidth - 36, height: 28)))

            // Consuming caret clamps to text length and clears pendingFocusOnAttach so typing never snaps cursor to 0
            let clamped = coord.consumePendingCaretOffset(textLength: 8)
            #expect(clamped == 8)
            #expect(coord.pendingFocusOnAttach == false)
            #expect(coord.pendingCaretOffset == nil)

            // Scroll jump guard catches UIKit jumping to top (0) or arbitrary offset when keyboard opens
            #expect(IOSEditorFocusScrollCoordinator.preservedScrollOffsetY(savedY: 2400, currentY: 0) == 2400)
            #expect(IOSEditorFocusScrollCoordinator.preservedScrollOffsetY(savedY: 2400, currentY: 120) == 2400)
            #expect(IOSEditorFocusScrollCoordinator.preservedScrollOffsetY(savedY: 2400, currentY: 2401.5) == nil)
        }
    }
}
