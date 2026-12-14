import Foundation
import CoreGraphics

/// Pure, testable focus & scroll-preservation state machine for iOS block editing.
/// Prevents first-tap jumps to `(0, 0)` or unrelated scroll offsets when swapping a static
/// block view for an editable `UITextView`.
public struct IOSEditorFocusScrollCoordinator: Sendable, Equatable {
    public private(set) var pendingFocusOnAttach: Bool = false
    public private(set) var pendingCaretOffset: Int? = nil

    public init() {}

    public mutating func requestFocus(caretOffset: Int?) {
        pendingFocusOnAttach = true
        if let caretOffset {
            pendingCaretOffset = max(0, caretOffset)
        }
    }

    public mutating func clearPendingFocus() {
        pendingFocusOnAttach = false
        pendingCaretOffset = nil
    }

    /// Returns `true` only when the view is attached to a window, editable, and laid out with
    /// non-zero bounds inside its enclosing scroll view.
    public func canAcquireFocus(
        hasWindow: Bool,
        isEditable: Bool,
        boundsSize: CGSize
    ) -> Bool {
        hasWindow && isEditable && boundsSize.width >= 1 && boundsSize.height >= 1
    }

    /// Consumes and returns the preserved caret offset once focus is actually acquired.
    public mutating func consumePendingCaretOffset(textLength: Int) -> Int {
        let raw = pendingCaretOffset ?? textLength
        pendingFocusOnAttach = false
        pendingCaretOffset = nil
        return min(max(0, raw), max(0, textLength))
    }

    /// Computes whether the enclosing `UIScrollView.contentOffset.y` jumped unexpectedly
    /// during `becomeFirstResponder()` and returns the corrected offset to restore.
    public static func preservedScrollOffsetY(
        savedY: CGFloat,
        currentY: CGFloat,
        tolerance: CGFloat = 2.0
    ) -> CGFloat? {
        abs(currentY - savedY) > tolerance ? savedY : nil
    }
}
