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
}
