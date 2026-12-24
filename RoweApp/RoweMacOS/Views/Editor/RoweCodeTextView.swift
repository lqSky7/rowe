import AppKit
import SwiftUI
import RoweCore

/// Native AppKit monospaced code editor with live pastel syntax highlighting
/// that adapts legibly to both light paper and dark paper.
struct RoweCodeTextView: NSViewRepresentable {
    let code: String
    let language: String
    let isLightPaper: Bool
    let baseInkColor: NSColor
    var onCodeChange: (String) -> Void
    var onFocusGained: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> CodeNSTextView {
        let tv = CodeNSTextView()
        tv.delegate = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainerInset = NSSize(width: 2, height: 4)
        tv.textContainer?.lineFragmentPadding = 2
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .vertical)

        context.coordinator.syncFromModel(tv, force: true)
        return tv
    }

    func updateNSView(_ tv: CodeNSTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncFromModel(tv, force: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RoweCodeTextView
        private var isSyncing = false
        private var lastSignature = ""
        private var pendingCommitWork: DispatchWorkItem?
        private var pendingCode: String?

        private static let regularFont = NSFont.monospacedSystemFont(ofSize: 12.8, weight: .regular)
        private static let mediumFont = NSFont.monospacedSystemFont(ofSize: 12.8, weight: .medium)
        private static let italicFont = NSFontManager.shared.convert(
            NSFont.monospacedSystemFont(ofSize: 12.8, weight: .regular),
            toHaveTrait: .italicFontMask
        )
        private static let sharedParagraphStyle: NSParagraphStyle = {
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = 1.32
            return p
        }()
        private static let lightColors: [SyntaxTokenKind: NSColor] = [
            .keyword: NSColor(hex: "#7A5FA8"),
            .typeName: NSColor(hex: "#3E7699"),
            .string: NSColor(hex: "#448264"),
            .number: NSColor(hex: "#B56B45"),
            .comment: NSColor(hex: "#7D8590"),
            .attribute: NSColor(hex: "#B05B78"),
            .functionCall: NSColor(hex: "#4B7A8C")
        ]
        private static let darkColors: [SyntaxTokenKind: NSColor] = [
            .keyword: NSColor(hex: "#C8B8F4"),
            .typeName: NSColor(hex: "#A5D0F5"),
            .string: NSColor(hex: "#AEE2C6"),
            .number: NSColor(hex: "#F6C29F"),
            .comment: NSColor(hex: "#8E99A8"),
            .attribute: NSColor(hex: "#F2B1C8"),
            .functionCall: NSColor(hex: "#B2DDE4")
        ]

        init(parent: RoweCodeTextView) {
            self.parent = parent
        }

        private var signature: String {
            "\(parent.code.hashValue)|\(parent.language)|\(parent.isLightPaper)|\(parent.baseInkColor.description)"
        }

        func flushPendingCode() {
            pendingCommitWork?.cancel()
            pendingCommitWork = nil
            if let pending = pendingCode {
                pendingCode = nil
                parent.onCodeChange(pending)
            }
        }

        func syncFromModel(_ tv: CodeNSTextView, force: Bool) {
            // Never overwrite an active unsaved debounced keystroke with stale model text.
            if pendingCode != nil && !force { return }
            let sig = signature
            guard force || sig != lastSignature else { return }
            lastSignature = sig
            isSyncing = true
            defer { isSyncing = false }

            let savedRange = tv.selectedRange()
            let attributed = Self.highlightedAttributedString(
                code: parent.code,
                language: parent.language,
                isLightPaper: parent.isLightPaper,
                baseInk: parent.baseInkColor
            )
            tv.textStorage?.setAttributedString(attributed)
            tv.typingAttributes = Self.baseAttributes(baseInk: parent.baseInkColor)
            tv.insertionPointColor = parent.baseInkColor

            let maxLen = (parent.code as NSString).length
            let loc = min(savedRange.location, maxLen)
            let len = min(savedRange.length, max(0, maxLen - loc))
            tv.setSelectedRange(NSRange(location: loc, length: len))
            tv.invalidateIntrinsicContentSize()
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.onFocusGained()
        }

        func textDidEndEditing(_ notification: Notification) {
            flushPendingCode()
        }

        func textDidChange(_ notification: Notification) {
            guard !isSyncing, let tv = notification.object as? CodeNSTextView else { return }
            let newCode = tv.string
            pendingCode = newCode
            pendingCommitWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let code = self.pendingCode else { return }
                self.pendingCode = nil
                self.pendingCommitWork = nil
                self.parent.onCodeChange(code)
            }
            pendingCommitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)

            // Apply pastel highlights in-place on textStorage (preserving native NSTextView undo & avoiding full storage replacement)
            isSyncing = true
            if let storage = tv.textStorage {
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.setAttributes(Self.baseAttributes(baseInk: parent.baseInkColor), range: fullRange)
                Self.applySyntaxAttributes(
                    to: storage,
                    code: newCode,
                    language: parent.language,
                    isLightPaper: parent.isLightPaper
                )
                storage.endEditing()
            }
            tv.typingAttributes = Self.baseAttributes(baseInk: parent.baseInkColor)
            lastSignature = "\(newCode.hashValue)|\(parent.language)|\(parent.isLightPaper)|\(parent.baseInkColor.description)"
            isSyncing = false
            tv.invalidateIntrinsicContentSize()
        }

        private static func baseAttributes(baseInk: NSColor) -> [NSAttributedString.Key: Any] {
            [
                .font: regularFont,
                .foregroundColor: baseInk,
                .paragraphStyle: sharedParagraphStyle
            ]
        }

        private static func pastelColor(for kind: SyntaxTokenKind, isLightPaper: Bool) -> NSColor {
            (isLightPaper ? lightColors[kind] : darkColors[kind]) ?? .labelColor
        }

        private static func applySyntaxAttributes(
            to storage: NSMutableAttributedString,
            code: String,
            language: String,
            isLightPaper: Bool
        ) {
            let tokens = RoweSyntaxHighlighter.tokenize(code, language: language)
            let storageLen = storage.length
            for token in tokens {
                guard token.range.location >= 0, token.range.location + token.range.length <= storageLen else { continue }
                storage.addAttribute(.foregroundColor, value: pastelColor(for: token.kind, isLightPaper: isLightPaper), range: token.range)
                if token.kind == .comment {
                    storage.addAttribute(.font, value: italicFont, range: token.range)
                } else if token.kind == .keyword {
                    storage.addAttribute(.font, value: mediumFont, range: token.range)
                }
            }
        }

        private static func highlightedAttributedString(
            code: String,
            language: String,
            isLightPaper: Bool,
            baseInk: NSColor
        ) -> NSAttributedString {
            let result = NSMutableAttributedString(string: code, attributes: baseAttributes(baseInk: baseInk))
            applySyntaxAttributes(to: result, code: code, language: language, isLightPaper: isLightPaper)
            return result
        }
    }
}

final class CodeNSTextView: NSTextView {
    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else {
            return super.intrinsicContentSize
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        return NSSize(width: NSView.noIntrinsicMetric, height: max(58, ceil(used.height + textContainerInset.height * 2 + 4)))
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        if changed { invalidateIntrinsicContentSize() }
    }

    override func scrollRangeToVisible(_ range: NSRange) {}
    override func scrollToVisible(_ rect: NSRect) -> Bool { false }
}
