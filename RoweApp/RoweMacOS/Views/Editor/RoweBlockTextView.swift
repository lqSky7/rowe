import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RoweCore

/// Native AppKit TextKit block editor implementing Craft's v2-editor-spec:
/// - UTF-16 inline attributed runs (bold, italic, strike, code, highlight, link, #tag)
/// - Live Markdown prefix triggers (# , ## , ### , - , * , + , [] , [x] , > , 1. , ---, ```)
/// - Live inline delimiter triggers (**bold**, *italic*, `code`, ~~strike~~, ==highlight==, [label](url))
/// - Auto-pairing selection wrap, Shift+Return soft break, Return block split
/// - Offset-0 Backspace 5-step precedence & end Forward Delete
/// - First/last visual line Arrow Up/Down jumping with sticky desiredCaretX
/// - Cmd+A two-stage escalation & Esc escalation to blockSelection
struct RoweBlockTextView: NSViewRepresentable {
    let block: Block
    let fontFamily: FontFamily
    let textColor: NSColor
    let isStruckCompletedTask: Bool
    let isActiveBlock: Bool
    let caretRequest: BlockCaretRequest?

    var onContentChange: (_ content: String, _ runs: [TextRunAttributes], _ caretOffset: Int) -> Void
    var onSelectionRangeChange: (_ utf16Offset: Int, _ utf16Length: Int) -> Void
    var onFocusGained: () -> Void
    var onReturnSplit: (_ utf16Offset: Int) -> Void
    var onCmdReturn: () -> Void
    var onBackspaceAtStart: () -> Void
    var onForwardDeleteAtEnd: () -> Void
    var onIndent: (_ delta: Int) -> Void
    var onMoveVertical: (_ direction: Int, _ desiredX: Double, _ extendSelection: Bool) -> Void
    var onEscalateSelectAll: () -> Void
    var onEscapeToBlockSelection: () -> Void
    var onOpenSlashMenu: (_ caretRectInWindow: CGRect?) -> Void
    var onApplyPrefixTransform: (_ transform: BlockPrefixTransform) -> Void
    var onPasteContent: (_ utf16Offset: Int, _ selectionLength: Int, _ text: String, _ html: String?) -> Void
    var onPasteImage: (_ image: NSImage) -> Void = { _ in }
    var onRegisterPendingFlush: ((() -> Void)?) -> Void = { _ in }

    enum BlockPrefixTransform {
        case textStyle(BlockTextStyle)
        case listStyle(BlockListStyle, checked: Bool, number: Int?)
        case decoration(BlockDecoration)
        case separator
        case codeBlock
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> RoweNSTextView {
        let textView = RoweNSTextView()
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator
        textView.blockTextStyle = block.textStyle
        textView.drawsBackground = false
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false // Undo managed at document-snapshot level by WorkspaceStore
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)

        context.coordinator.syncFromModel(textView: textView, block: block, force: true)
        return textView
    }

    func updateNSView(_ textView: RoweNSTextView, context: Context) {
        context.coordinator.parent = self
        textView.blockTextStyle = block.textStyle
        context.coordinator.syncFromModel(textView: textView, block: block, force: false)

        if let req = caretRequest, req.blockId == block.id, context.coordinator.lastHandledRequestId != req.id {
            context.coordinator.lastHandledRequestId = req.id
            DispatchQueue.main.async {
                context.coordinator.applyCaretRequest(req, to: textView)
            }
        }
    }

    static func dismantleNSView(_ nsView: RoweNSTextView, coordinator: Coordinator) {
        coordinator.flushPendingCommitIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RoweNSTextView, context: Context) -> CGSize? {
        guard let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 else {
            return nil
        }
        let height = nsView.measuredHeight(forWidth: proposedWidth)
        return CGSize(width: proposedWidth, height: height)
    }

    static func lineHeightMultiple(for style: BlockTextStyle) -> CGFloat {
        style == .body ? 1.25 : 1.15
    }

    static func computeMeasuredHeight(
        usedHeight: CGFloat,
        font: NSFont?,
        textStyle: BlockTextStyle,
        insetHeight: CGFloat = 2
    ) -> CGFloat {
        let f = font ?? NSFont.systemFont(ofSize: CraftTheme.bodyFontSize)
        let lineMult = lineHeightMultiple(for: textStyle)
        let singleLine = (f.ascender - f.descender + f.leading) * lineMult
        return ceil(max(singleLine, usedHeight) + insetHeight * 2)
    }

    // MARK: - Lightweight Display Rendering & Click Hit-Testing for Inactive Blocks

    @MainActor
    private static var displayStringCache: [Int: AttributedString] = [:]

    @MainActor
    static func cachedDisplayAttributedString(
        for block: Block,
        fontFamily: FontFamily,
        textColor: NSColor,
        isStruckCompletedTask: Bool
    ) -> AttributedString {
        var hasher = Hasher()
        hasher.combine(block.id)
        hasher.combine(block.content)
        hasher.combine(block.runs)
        hasher.combine(block.textStyle)
        hasher.combine(block.alignment)
        hasher.combine(block.isBold)
        hasher.combine(block.isItalic)
        hasher.combine(block.isStrikethrough)
        hasher.combine(block.isInlineCode)
        hasher.combine(fontFamily)
        hasher.combine(textColor.hash)
        hasher.combine(isStruckCompletedTask)
        let key = hasher.finalize()

        if let cached = displayStringCache[key] {
            return cached
        }
        let nsAttr = buildSharedAttributedString(
            for: block,
            fontFamily: fontFamily,
            textColor: textColor,
            isStruckCompletedTask: isStruckCompletedTask,
            strikeFraction: isStruckCompletedTask ? 1.0 : 0.0,
            omitParagraphStyle: true
        )
        let swiftAttr = toSwiftUIAttributedString(nsAttr)
        if displayStringCache.count > 1200 {
            displayStringCache.removeAll(keepingCapacity: true)
        }
        displayStringCache[key] = swiftAttr
        return swiftAttr
    }

    /// Converts an NSAttributedString to native SwiftUI AttributedString attributes (`\.font`, `\.foregroundColor`, etc.)
    /// so SwiftUI `Text` measures line wrapping with the exact rendered font instead of falling back to 13pt system body.
    private static func toSwiftUIAttributedString(_ nsAttr: NSAttributedString) -> AttributedString {
        var out = AttributedString(nsAttr.string)
        let fullRange = NSRange(location: 0, length: nsAttr.length)
        let nsString = nsAttr.string as NSString
        nsAttr.enumerateAttributes(in: fullRange, options: []) { attrs, nsRange, _ in
            guard let stringRange = Range(nsRange, in: nsAttr.string),
                  let lower = AttributedString.Index(stringRange.lowerBound, within: out),
                  let upper = AttributedString.Index(stringRange.upperBound, within: out) else {
                _ = nsString
                return
            }
            let swiftRange = lower..<upper
            if let nsFont = attrs[.font] as? NSFont {
                out[swiftRange].font = Font(nsFont)
            }
            if let fg = attrs[.foregroundColor] as? NSColor {
                out[swiftRange].foregroundColor = Color(nsColor: fg)
            }
            if let bg = attrs[.backgroundColor] as? NSColor {
                out[swiftRange].backgroundColor = Color(nsColor: bg)
            }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                out[swiftRange].strikethroughStyle = .single
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 {
                out[swiftRange].underlineStyle = .single
            }
            if let url = attrs[.link] as? URL {
                out[swiftRange].link = url
            }
        }
        return out
    }

    @MainActor
    static func characterIndex(
        at localPoint: CGPoint,
        width: CGFloat,
        block: Block,
        fontFamily: FontFamily,
        textColor: NSColor,
        isStruckCompletedTask: Bool
    ) -> Int {
        let len = (block.content as NSString).length
        guard len > 0, width > 4 else { return 0 }
        let nsAttr = buildSharedAttributedString(
            for: block,
            fontFamily: fontFamily,
            textColor: textColor,
            isStruckCompletedTask: isStruckCompletedTask,
            strikeFraction: isStruckCompletedTask ? 1.0 : 0.0,
            useSwiftUILineSpacing: true
        )
        let storage = NSTextStorage(attributedString: nsAttr)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(20, width), height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 2
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        let pt = NSPoint(x: max(0, localPoint.x), y: max(0, localPoint.y - 2))
        var fraction: CGFloat = 0
        let glyphIdx = layoutManager.glyphIndex(for: pt, in: container, fractionOfDistanceThroughGlyph: &fraction)
        var charIdx = layoutManager.characterIndexForGlyph(at: glyphIdx)
        if fraction > 0.5 && charIdx < len {
            charIdx += 1
        }
        return max(0, min(charIdx, len))
    }

    static func buildSharedAttributedString(
        for block: Block,
        fontFamily: FontFamily,
        textColor: NSColor,
        isStruckCompletedTask: Bool,
        strikeFraction: Double = 1.0,
        omitParagraphStyle: Bool = false,
        useSwiftUILineSpacing: Bool = false
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        if useSwiftUILineSpacing {
            paragraph.lineSpacing = block.textStyle == .body ? 4 : 3
        } else {
            paragraph.lineHeightMultiple = lineHeightMultiple(for: block.textStyle)
        }
        switch block.alignment {
        case .leading: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        case .justified: paragraph.alignment = .justified
        }

        let font = CraftTheme.nsFont(
            for: block.textStyle,
            family: fontFamily,
            isBold: block.isBold,
            isItalic: block.isItalic,
            isCode: block.isInlineCode
        )
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isStruckCompletedTask ? textColor.withAlphaComponent(0.5) : textColor
        ]
        if !omitParagraphStyle {
            baseAttrs[.paragraphStyle] = paragraph
        }
        if block.isStrikethrough {
            baseAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if block.isInlineCode {
            baseAttrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08)
        }

        let result = NSMutableAttributedString(string: block.content, attributes: baseAttrs)
        let utf16Len = result.length

        if utf16Len > 0 && strikeFraction > 0 && (isStruckCompletedTask || strikeFraction < 1.0) {
            let struckLen = min(utf16Len, max(0, Int((Double(utf16Len) * strikeFraction).rounded())))
            if struckLen > 0 {
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: struckLen))
            }
        }

        for run in block.runs {
            let loc = max(0, min(run.location, utf16Len))
            let len = max(0, min(run.length, utf16Len - loc))
            guard len > 0 else { continue }
            let range = NSRange(location: loc, length: len)

            if run.isBold || run.isItalic || run.isCode {
                let runFont = CraftTheme.nsFont(
                    for: block.textStyle,
                    family: fontFamily,
                    isBold: block.isBold || run.isBold,
                    isItalic: block.isItalic || run.isItalic,
                    isCode: block.isInlineCode || run.isCode
                )
                result.addAttribute(.font, value: runFont, range: range)
            }

            if run.isStrikethrough {
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if run.isCode {
                result.addAttribute(.backgroundColor, value: NSColor.labelColor.withAlphaComponent(0.09), range: range)
            }
            if let hlHex = run.highlightColor {
                result.addAttribute(.backgroundColor, value: NSColor(hex: hlHex).withAlphaComponent(0.32), range: range)
            }
            if let colorHex = run.textColorHex {
                result.addAttribute(.foregroundColor, value: NSColor(hex: colorHex), range: range)
            }
            if let urlStr = run.linkURL, let url = URL(string: urlStr) {
                result.addAttribute(.link, value: url, range: range)
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }

        if utf16Len > 1 && block.content.contains("#"),
           let regex = Coordinator.hashtagRegex {
            let matches = regex.matches(in: block.content, range: NSRange(location: 0, length: utf16Len))
            for m in matches {
                result.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: m.range)
                result.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.11), range: m.range)
            }
        }

        return result
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RoweBlockTextView
        var isApplyingModelSync = false
        var lastHandledRequestId: UUID?
        var lastStyleSignature: Int = 0
        var lastStruckState: Bool
        var strikeSweepTask: Task<Void, Never>?
        var stickyDesiredX: CGFloat?
        private var pendingCommitWork: DispatchWorkItem?
        private var pendingEdit: (blockId: String, content: String, runs: [TextRunAttributes], caret: Int)?
        private var lastWasEmpty: Bool = false

        static let hashtagRegex = try? NSRegularExpression(pattern: #"(?<!#)(?<=^|\s|\p{P})#([A-Za-z0-9_/\-]+)(?=\s|\p{P}|$)"#)

        private struct CompiledInlineRule {
            let regex: NSRegularExpression
            let apply: @Sendable (inout TextRunAttributes, NSTextCheckingResult, NSString) -> String
        }

        private static let inlineMarkdownRules: [CompiledInlineRule] = {
            let specs: [(String, @Sendable (inout TextRunAttributes, NSTextCheckingResult, NSString) -> String)] = [
                (#"\*\*([^\s*](?:[^*\n]{0,500}[^\s*])?)\*\*$"#, { run, m, s in
                    run.isBold = true
                    return s.substring(with: m.range(at: 1))
                }),
                (#"(?<!\*)\*([^\s*](?:[^*\n]{0,500}[^\s*])?)\*$"#, { run, m, s in
                    run.isItalic = true
                    return s.substring(with: m.range(at: 1))
                }),
                (#"`([^`\n]{1,500})`$"#, { run, m, s in
                    run.isCode = true
                    return s.substring(with: m.range(at: 1))
                }),
                (#"~~([^\s~](?:[^~\n]{0,500}[^\s~])?)~~$"#, { run, m, s in
                    run.isStrikethrough = true
                    return s.substring(with: m.range(at: 1))
                }),
                (#"(?:==|::)([^\s=:](?:[^=:\n]{0,500}[^\s=:])?)(?:==|::)$"#, { run, m, s in
                    run.highlightColor = "#DFC370"
                    return s.substring(with: m.range(at: 1))
                }),
                (#"\[([^\[\]\n]{1,300})\]\(([^)\s]{1,600})\)$"#, { run, m, s in
                    run.linkURL = s.substring(with: m.range(at: 2))
                    return s.substring(with: m.range(at: 1))
                })
            ]
            return specs.compactMap { pattern, fn in
                guard let rx = try? NSRegularExpression(pattern: pattern) else { return nil }
                return CompiledInlineRule(regex: rx, apply: fn)
            }
        }()

        private static let inlineDelimiterClosingChars: Set<unichar> = [
            42,  // '*'
            96,  // '`'
            126, // '~'
            61,  // '='
            58,  // ':'
            41   // ')'
        ]

        init(parent: RoweBlockTextView) {
            self.parent = parent
            self.lastStruckState = parent.isStruckCompletedTask
        }

        private func styleOnlySignature(for block: Block) -> Int {
            var hasher = Hasher()
            hasher.combine(block.runs)
            hasher.combine(block.textStyle)
            hasher.combine(block.alignment)
            hasher.combine(block.isBold)
            hasher.combine(block.isItalic)
            hasher.combine(block.isStrikethrough)
            hasher.combine(block.isInlineCode)
            hasher.combine(parent.fontFamily)
            hasher.combine(parent.textColor.hash)
            hasher.combine(parent.isStruckCompletedTask)
            return hasher.finalize()
        }

        func flushPendingCommitIfNeeded() {
            pendingCommitWork?.cancel()
            pendingCommitWork = nil
            guard let edit = pendingEdit else { return }
            pendingEdit = nil
            parent.onRegisterPendingFlush(nil)
            if edit.blockId == parent.block.id {
                parent.onContentChange(edit.content, edit.runs, edit.caret)
            }
        }

        private func scheduleDebouncedCommit(content: String, runs: [TextRunAttributes], caret: Int) {
            pendingEdit = (parent.block.id, content, runs, caret)
            parent.onRegisterPendingFlush { [weak self] in
                self?.flushPendingCommitIfNeeded()
            }
            pendingCommitWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingCommitIfNeeded()
            }
            pendingCommitWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }

        func syncFromModel(textView: RoweNSTextView, block: Block, force: Bool) {
            // Never interrupt active IME / dead-key composition
            if !force && textView.hasMarkedText() { return }
            // Never overwrite an uncommitted local keystroke burst with a slightly older store snapshot
            if !force, let pending = pendingEdit, pending.blockId == block.id {
                return
            }

            let styleSig = styleOnlySignature(for: block)
            let textMatches = (textView.string == block.content)
            let styleMatches = (styleSig == lastStyleSignature)

            // Fast path during active typing: AppKit already inserted the glyph natively;
            // skip rebuilding NSTextStorage, resetting selection, and re-measuring layout!
            if !force && textMatches && styleMatches {
                if block.content.contains("#") {
                    refreshHashtagAttributesInPlace(in: textView, block: block)
                }
                return
            }
            lastStyleSignature = styleSig
            lastWasEmpty = block.content.isEmpty

            let strikeChanged = !force && (lastStruckState != parent.isStruckCompletedTask)
            lastStruckState = parent.isStruckCompletedTask

            isApplyingModelSync = true
            defer { isApplyingModelSync = false }

            let savedRange = textView.selectedRange()
            let attributed = buildAttributedString(for: block, strikeFraction: strikeChanged ? (parent.isStruckCompletedTask ? 0.0 : 1.0) : (parent.isStruckCompletedTask ? 1.0 : 0.0))
            textView.textStorage?.setAttributedString(attributed)

            if strikeChanged {
                animateStrikeSweep(in: textView, block: block, to: parent.isStruckCompletedTask ? 1.0 : 0.0)
            }
            textView.typingAttributes = baseTypingAttributes(for: block)
            textView.insertionPointColor = parent.textColor

            let maxLen = (block.content as NSString).length
            let clampedLoc = min(savedRange.location, maxLen)
            let clampedLen = min(savedRange.length, max(0, maxLen - clampedLoc))
            if textView.selectedRange() != NSRange(location: clampedLoc, length: clampedLen) {
                textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
            }
            textView.invalidateHeightIfNeeded()
        }

        private func refreshHashtagAttributesInPlace(in textView: RoweNSTextView, block: Block) {
            guard let storage = textView.textStorage, let regex = Self.hashtagRegex else { return }
            let utf16Len = storage.length
            guard utf16Len > 1 else { return }
            isApplyingModelSync = true
            defer { isApplyingModelSync = false }
            storage.beginEditing()
            let matches = regex.matches(in: block.content, range: NSRange(location: 0, length: utf16Len))
            for m in matches {
                storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: m.range)
                storage.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.11), range: m.range)
            }
            storage.endEditing()
        }

        func applyCaretRequest(_ req: BlockCaretRequest, to textView: RoweNSTextView) {
            let enclosingScroll = textView.enclosingScrollView
            let savedOrigin = enclosingScroll?.contentView.bounds.origin
            textView.window?.makeFirstResponder(textView)
            let len = (textView.string as NSString).length
            if req.selectAll {
                textView.setSelectedRange(NSRange(location: 0, length: len))
            } else if let offset = req.utf16Offset {
                let clamped = max(0, min(offset, len))
                textView.setSelectedRange(NSRange(location: clamped, length: 0))
                stickyDesiredX = nil
            } else if let desiredX = req.desiredX, let lm = textView.layoutManager, let tc = textView.textContainer {
                lm.ensureLayout(for: tc)
                let used = lm.usedRect(for: tc)
                let targetY: CGFloat = req.fromBottom ? max(2, used.height - 6) : 6
                let pt = NSPoint(x: max(0, CGFloat(desiredX)), y: targetY)
                let idx = textView.characterIndexForInsertion(at: pt)
                textView.setSelectedRange(NSRange(location: min(idx, len), length: 0))
                stickyDesiredX = CGFloat(desiredX)
            } else {
                textView.setSelectedRange(NSRange(location: len, length: 0))
            }
            if let sv = enclosingScroll, let savedOrigin,
               abs(sv.contentView.bounds.origin.y - savedOrigin.y) > 2 {
                sv.contentView.scroll(to: savedOrigin)
                sv.reflectScrolledClipView(sv.contentView)
            }
        }

        func baseTypingAttributes(for block: Block) -> [NSAttributedString.Key: Any] {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = RoweBlockTextView.lineHeightMultiple(for: block.textStyle)
            switch block.alignment {
            case .leading: paragraph.alignment = .left
            case .center: paragraph.alignment = .center
            case .trailing: paragraph.alignment = .right
            case .justified: paragraph.alignment = .justified
            }

            let font = CraftTheme.nsFont(
                for: block.textStyle,
                family: parent.fontFamily,
                isBold: block.isBold,
                isItalic: block.isItalic,
                isCode: block.isInlineCode
            )
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: parent.isStruckCompletedTask ? parent.textColor.withAlphaComponent(0.5) : parent.textColor,
                .paragraphStyle: paragraph
            ]
            if block.isStrikethrough {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if block.isInlineCode {
                attrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08)
            }
            return attrs
        }

        private func animateStrikeSweep(in textView: RoweNSTextView, block: Block, to target: Double) {
            strikeSweepTask?.cancel()
            let start = target == 1.0 ? 0.0 : 1.0
            let steps = 14
            strikeSweepTask = Task { @MainActor [weak self, weak textView] in
                for step in 1...steps {
                    try? await Task.sleep(nanoseconds: 15_000_000)
                    guard !Task.isCancelled, let self, let tv = textView else { return }
                    let t = Double(step) / Double(steps)
                    let eased = 1.0 - pow(1.0 - t, 3.0)
                    let frac = start + (target - start) * eased
                    let saved = tv.selectedRange()
                    self.isApplyingModelSync = true
                    tv.textStorage?.setAttributedString(self.buildAttributedString(for: block, strikeFraction: frac))
                    tv.setSelectedRange(saved)
                    self.isApplyingModelSync = false
                }
            }
        }

        func buildAttributedString(for block: Block, strikeFraction: Double = 1.0) -> NSAttributedString {
            let baseAttrs = baseTypingAttributes(for: block)
            let result = NSMutableAttributedString(string: block.content, attributes: baseAttrs)
            let utf16Len = result.length

            if utf16Len > 0 && strikeFraction > 0 && (parent.isStruckCompletedTask || strikeFraction < 1.0) {
                let struckLen = min(utf16Len, max(0, Int((Double(utf16Len) * strikeFraction).rounded())))
                if struckLen > 0 {
                    result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: struckLen))
                }
            }

            for run in block.runs {
                let loc = max(0, min(run.location, utf16Len))
                let len = max(0, min(run.length, utf16Len - loc))
                guard len > 0 else { continue }
                let range = NSRange(location: loc, length: len)

                if run.isBold || run.isItalic || run.isCode {
                    let runFont = CraftTheme.nsFont(
                        for: block.textStyle,
                        family: parent.fontFamily,
                        isBold: block.isBold || run.isBold,
                        isItalic: block.isItalic || run.isItalic,
                        isCode: block.isInlineCode || run.isCode
                    )
                    result.addAttribute(.font, value: runFont, range: range)
                }

                if run.isStrikethrough {
                    result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                }
                if run.isCode {
                    result.addAttribute(.backgroundColor, value: NSColor.labelColor.withAlphaComponent(0.09), range: range)
                }
                if let hlHex = run.highlightColor {
                    result.addAttribute(.backgroundColor, value: NSColor(hex: hlHex).withAlphaComponent(0.32), range: range)
                }
                if let colorHex = run.textColorHex {
                    result.addAttribute(.foregroundColor, value: NSColor(hex: colorHex), range: range)
                }
                if let urlStr = run.linkURL, let url = URL(string: urlStr) {
                    result.addAttribute(.link, value: url, range: range)
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                }
            }

            if utf16Len > 1 && block.content.contains("#"),
               let regex = Self.hashtagRegex {
                let matches = regex.matches(in: block.content, range: NSRange(location: 0, length: utf16Len))
                for m in matches {
                    result.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: m.range)
                    result.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.11), range: m.range)
                }
            }

            return result
        }

        // MARK: - NSTextViewDelegate

        func textDidBeginEditing(_ notification: Notification) {
            parent.onFocusGained()
        }

        func textDidEndEditing(_ notification: Notification) {
            flushPendingCommitIfNeeded()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingModelSync, let tv = notification.object as? NSTextView else { return }
            let r = tv.selectedRange()
            parent.onSelectionRangeChange(r.location, r.length)
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            guard let replacement = replacementString else { return true }

            // Smart arrow: "->" -> "→"
            if replacement == ">" && affectedCharRange.length == 0 && affectedCharRange.location >= 1 {
                let ns = textView.string as NSString
                if affectedCharRange.location <= ns.length && ns.character(at: affectedCharRange.location - 1) == 45 {
                    let replaceRange = NSRange(location: affectedCharRange.location - 1, length: 1)
                    let updated = ns.replacingCharacters(in: replaceRange, with: "→")
                    let adjustedRuns = adjustRunsForEdit(parent.block.runs, range: replaceRange, replacementUTF16Len: 1)
                    let newCaret = affectedCharRange.location
                    parent.onContentChange(updated, adjustedRuns, newCaret)
                    DispatchQueue.main.async {
                        textView.setSelectedRange(NSRange(location: newCaret, length: 0))
                    }
                    return false
                }
            }

            // Multi-line or Markdown paste -> parse into structured blocks in one undo step (Spec 04 §4.2)
            if replacement.count > 1 && MarkdownBlockParser.containsMarkdownSyntax(replacement) {
                parent.onPasteContent(affectedCharRange.location, affectedCharRange.length, replacement, nil)
                return false
            }

            // Auto-pairing wrap on non-empty selection (Spec 02 §3.3)
            if affectedCharRange.length > 0 && replacement.count == 1 {
                let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`"]
                if let closing = pairs[replacement] {
                    let ns = textView.string as NSString
                    let selected = ns.substring(with: affectedCharRange)
                    let wrapped = replacement + selected + closing
                    let updated = ns.replacingCharacters(in: affectedCharRange, with: wrapped)
                    let adjustedRuns = adjustRunsForEdit(parent.block.runs, range: affectedCharRange, replacementUTF16Len: wrapped.utf16.count)
                    parent.onContentChange(updated, adjustedRuns, affectedCharRange.location + 1)
                    DispatchQueue.main.async {
                        textView.setSelectedRange(NSRange(location: affectedCharRange.location + 1, length: affectedCharRange.length))
                    }
                    return false
                }
            }

            // Block prefix triggers on Space (Spec 02 §3.1) — only check near the start of the block
            if replacement == " " && affectedCharRange.length == 0 && affectedCharRange.location <= 6 {
                let ns = textView.string as NSString
                let prefix = ns.substring(to: affectedCharRange.location)
                if let transform = matchBlockPrefix(prefix) {
                    let remainder = ns.substring(from: affectedCharRange.location)
                    let (_, shiftedRuns) = TextRunAttributes.split(parent.block.runs, at: affectedCharRange.location, totalLength: ns.length)
                    parent.onContentChange(remainder, shiftedRuns, 0)
                    parent.onApplyPrefixTransform(transform)
                    return false
                }
            }

            // "---" separator trigger (Spec 02 §3.1)
            if replacement == "-" && affectedCharRange.length == 0 && affectedCharRange.location == 2 {
                let ns = textView.string as NSString
                if ns.length == 2 && ns.isEqual(to: "--") {
                    parent.onContentChange("", [], 0)
                    parent.onApplyPrefixTransform(.separator)
                    return false
                }
            }

            // "```" code block trigger (Spec 02 §3.1)
            if replacement == "`" && affectedCharRange.length == 0 && affectedCharRange.location == 2 {
                let ns = textView.string as NSString
                if ns.length == 2 && ns.isEqual(to: "``") {
                    parent.onContentChange("", [], 0)
                    parent.onApplyPrefixTransform(.codeBlock)
                    return false
                }
            }

            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingModelSync, let tv = notification.object as? RoweNSTextView else { return }
            let newText = tv.string
            let caret = tv.selectedRange().location
            stickyDesiredX = nil

            let existingRuns = pendingEdit?.runs ?? parent.block.runs

            // Check live inline markdown delimiters (Spec 02 §3.2) — fast-exits on non-delimiter chars
            if let (transformedText, updatedRuns, newCaret) = applyInlineMarkdownIfMatched(text: newText, existingRuns: existingRuns, caretOffset: caret) {
                pendingCommitWork?.cancel()
                pendingCommitWork = nil
                pendingEdit = nil
                parent.onRegisterPendingFlush(nil)
                lastWasEmpty = transformedText.isEmpty
                parent.onContentChange(transformedText, updatedRuns, newCaret)
                DispatchQueue.main.async {
                    tv.setSelectedRange(NSRange(location: newCaret, length: 0))
                    tv.typingAttributes = self.baseTypingAttributes(for: self.parent.block)
                }
            } else {
                let normalized = existingRuns.isEmpty
                    ? []
                    : TextRunAttributes.normalize(existingRuns, utf16Length: newText.utf16.count)
                let nowEmpty = newText.isEmpty
                let emptyToggled = (nowEmpty != lastWasEmpty)
                lastWasEmpty = nowEmpty

                // Slash menu trigger check
                var openedSlash = false
                if caret > 0 {
                    let ns = newText as NSString
                    if caret <= ns.length && ns.character(at: caret - 1) == 47 { // '/'
                        let isAtStart = (caret == 1)
                        let afterSpace = caret >= 2 && ns.substring(with: NSRange(location: caret - 2, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        if isAtStart || afterSpace {
                            openedSlash = true
                        }
                    }
                }

                // Commit immediately only on empty toggle or trailing slash command; coalesce rapid
                // typing (including LaTeX `$` formulas) so large docs stay 120fps without re-diffing every keystroke.
                if emptyToggled || openedSlash {
                    pendingCommitWork?.cancel()
                    pendingCommitWork = nil
                    pendingEdit = nil
                    parent.onRegisterPendingFlush(nil)
                    parent.onContentChange(newText, normalized, caret)
                } else {
                    if newText.contains("#") {
                        refreshHashtagAttributesInPlace(in: tv, block: Block(documentId: parent.block.documentId, content: newText))
                    }
                    scheduleDebouncedCommit(content: newText, runs: normalized, caret: caret)
                }

                if openedSlash {
                    parent.onOpenSlashMenu(tv.caretRectInWindow())
                }
                return
            }

            // Trigger Slash Menu if user typed '/' at offset 0 or right after whitespace (Spec 03 §1.2)
            if caret > 0 {
                let ns = newText as NSString
                if caret <= ns.length && ns.character(at: caret - 1) == 47 { // '/'
                    let isAtStart = (caret == 1)
                    let afterSpace = caret >= 2 && ns.substring(with: NSRange(location: caret - 2, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if isAtStart || afterSpace {
                        parent.onOpenSlashMenu(tv.caretRectInWindow())
                    }
                }
            }
        }

        // MARK: - Inline Formatting Shortcuts (Cmd+B / Cmd+I / Cmd+Shift+X / Cmd+E / Cmd+Shift+H)

        func toggleInlineStyle(_ kind: InlineFormatKind, in textView: NSTextView) {
            let sel = textView.selectedRange()
            guard sel.length > 0 else { return }
            var runs = parent.block.runs
            let hasAll = runs.contains { r in
                r.location <= sel.location && r.upperBound >= (sel.location + sel.length) && kind.isSet(in: r)
            }
            var newRun = TextRunAttributes(location: sel.location, length: sel.length)
            kind.apply(!hasAll, to: &newRun)
            if !hasAll {
                runs.append(newRun)
            } else {
                runs = runs.map { r in
                    var copy = r
                    if r.location < sel.location + sel.length && r.upperBound > sel.location {
                        kind.apply(false, to: &copy)
                    }
                    return copy
                }
            }
            let normalized = TextRunAttributes.normalize(runs, utf16Length: (textView.string as NSString).length)
            parent.onContentChange(textView.string, normalized, sel.location)
        }

        enum InlineFormatKind {
            case bold, italic, strikethrough, code, highlight

            func isSet(in run: TextRunAttributes) -> Bool {
                switch self {
                case .bold: run.isBold
                case .italic: run.isItalic
                case .strikethrough: run.isStrikethrough
                case .code: run.isCode
                case .highlight: run.highlightColor != nil
                }
            }

            func apply(_ enabled: Bool, to run: inout TextRunAttributes) {
                switch self {
                case .bold: run.isBold = enabled
                case .italic: run.isItalic = enabled
                case .strikethrough: run.isStrikethrough = enabled
                case .code: run.isCode = enabled
                case .highlight: run.highlightColor = enabled ? "#DFC370" : nil
                }
            }
        }

        // MARK: - Prefix & Inline Markdown Matching

        private func matchBlockPrefix(_ prefix: String) -> BlockPrefixTransform? {
            switch prefix {
            case "#": return .textStyle(.title)
            case "##": return .textStyle(.subtitle)
            case "###": return .textStyle(.heading)
            case "####": return .textStyle(.strong)
            case "-", "*": return .listStyle(.bullet, checked: false, number: nil)
            case "+": return .listStyle(.toggle, checked: false, number: nil)
            case "[]", "[ ]", "-[]", "- []", "- [ ]": return .listStyle(.todo, checked: false, number: nil)
            case "[x]", "[X]", "-[x]", "- [x]": return .listStyle(.todo, checked: true, number: nil)
            case ">", "|": return .decoration(.focus)
            default:
                if prefix.hasSuffix("."), let num = Int(prefix.dropLast()), num >= 0 {
                    return .listStyle(.numbered, checked: false, number: num)
                }
                return nil
            }
        }

        private func applyInlineMarkdownIfMatched(text: String, existingRuns: [TextRunAttributes], caretOffset: Int) -> (String, [TextRunAttributes], Int)? {
            let ns = text as NSString
            guard caretOffset > 2, caretOffset <= ns.length else { return nil }
            let lastChar = ns.character(at: caretOffset - 1)
            guard Self.inlineDelimiterClosingChars.contains(lastChar) else { return nil }

            // Bound lookback window to 1024 UTF-16 units so huge paragraphs never scan from 0
            let windowStart = max(0, caretOffset - 1024)
            let windowLen = caretOffset - windowStart
            let windowStr = ns.substring(with: NSRange(location: windowStart, length: windowLen))
            let windowNS = windowStr as NSString

            for rule in Self.inlineMarkdownRules {
                guard let match = rule.regex.firstMatch(in: windowStr, range: NSRange(location: 0, length: windowNS.length)) else {
                    continue
                }
                let globalMatchRange = NSRange(location: windowStart + match.range.location, length: match.range.length)
                var newRun = TextRunAttributes(location: globalMatchRange.location, length: 0)
                let inner = rule.apply(&newRun, match, windowNS)
                newRun.length = (inner as NSString).length

                let replaced = ns.replacingCharacters(in: globalMatchRange, with: inner)
                var runs = adjustRunsForEdit(existingRuns, range: globalMatchRange, replacementUTF16Len: newRun.length)
                runs.append(newRun)
                let normalized = TextRunAttributes.normalize(runs, utf16Length: (replaced as NSString).length)
                let newCaret = globalMatchRange.location + newRun.length
                return (replaced, normalized, newCaret)
            }
            return nil
        }

        private func adjustRunsForEdit(_ runs: [TextRunAttributes], range: NSRange, replacementUTF16Len: Int) -> [TextRunAttributes] {
            guard !runs.isEmpty else { return [] }
            let delta = replacementUTF16Len - range.length
            return runs.compactMap { run in
                var copy = run
                if copy.upperBound <= range.location {
                    return copy
                } else if copy.location >= range.location + range.length {
                    copy.location += delta
                    return copy
                } else {
                    let newLen = max(0, range.location - copy.location)
                    if newLen == 0 { return nil }
                    copy.length = newLen
                    return copy
                }
            }
        }
    }
}

/// Custom NSTextView subclass with cached intrinsic height measurement and keyboard handlers.
final class RoweNSTextView: NSTextView {
    weak var coordinator: RoweBlockTextView.Coordinator?
    var blockTextStyle: BlockTextStyle = .body
    private var cachedHeight: CGFloat?
    private var cachedMeasuredWidth: CGFloat = -1

    func markHeightDirty() {
        cachedHeight = nil
        invalidateIntrinsicContentSize()
    }

    func invalidateHeightIfNeeded() {
        let prev = cachedHeight
        let w = bounds.width > 0 ? bounds.width : cachedMeasuredWidth
        cachedHeight = nil
        if w > 0 {
            let next = measuredHeight(forWidth: w)
            if let prev, abs(next - prev) < 0.5 {
                return
            }
        }
        invalidateIntrinsicContentSize()
    }

    // Prevent AppKit from fighting SwiftUI's outer NSScrollView clip bounds during typing/paste
    override func scrollRangeToVisible(_ range: NSRange) {}
    override func scrollToVisible(_ rect: NSRect) -> Bool { false }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.png, .tiff, .fileURL]
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) && Self.pasteboardContainsImage(NSPasteboard.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self {
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if mods == .command && event.charactersIgnoringModifiers?.lowercased() == "v" {
                if Self.pasteboardContainsImage(NSPasteboard.general) {
                    paste(nil)
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    static func pasteboardContainsImage(_ pb: NSPasteboard) -> Bool {
        // Check type metadata only (O(1)) — never read multi-MB PNG/TIFF payloads inside validateUserInterfaceItem.
        if pb.availableType(from: [.png, .tiff]) != nil {
            return true
        }
        if pb.availableType(from: [.fileURL]) != nil,
           let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
                    return true
                }
            }
        }
        return pb.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    static func extractImageFromPasteboard(_ pb: NSPasteboard) -> NSImage? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
                   let img = NSImage(contentsOf: url) {
                    return img
                }
            }
        }
        if let data = pb.data(forType: .png), let img = NSImage(data: data) { return img }
        if let data = pb.data(forType: .tiff), let img = NSImage(data: data) { return img }
        if let imgs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage], let first = imgs.first {
            return first
        }
        return nil
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let img = Self.extractImageFromPasteboard(pb), let coord = coordinator {
            coord.parent.onPasteImage(img)
            return
        }
        let htmlString: String? = {
            if let s = pb.string(forType: .html), !s.isEmpty { return s }
            if let d = pb.data(forType: .html), let s = String(data: d, encoding: .utf8), !s.isEmpty { return s }
            return nil
        }()
        let plainString = pb.string(forType: .string)

        let rtfMarkdown: String? = {
            guard htmlString == nil,
                  let rtfData = pb.data(forType: .rtf),
                  let attr = NSAttributedString(rtf: rtfData, documentAttributes: nil) else {
                return nil
            }
            return Self.attributedStringToMarkdown(attr)
        }()

        let shouldRouteRich =
            (htmlString != nil) ||
            (rtfMarkdown != nil) ||
            (plainString != nil && MarkdownBlockParser.containsMarkdownSyntax(plainString!))

        if shouldRouteRich, let coord = coordinator {
            let sel = selectedRange()
            coord.parent.onPasteContent(
                sel.location,
                sel.length,
                rtfMarkdown ?? plainString ?? "",
                htmlString
            )
            return
        }
        super.paste(sender)
    }

    private static func attributedStringToMarkdown(_ attr: NSAttributedString) -> String? {
        guard attr.length > 0 else { return nil }
        var out = ""
        let full = NSRange(location: 0, length: attr.length)
        var hasFormatting = false

        attr.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let piece = (attr.string as NSString).substring(with: range)
            guard !piece.isEmpty else { return }
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                out.append(piece)
                return
            }

            let font = attrs[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let isMono = traits.contains(.monoSpace) || (font?.fontName.lowercased().contains("mono") == true)
            let isBold = traits.contains(.bold)
            let isItalic = traits.contains(.italic)
            let isStrike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
            let link = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String)

            var formatted = piece
            if isMono {
                hasFormatting = true
                formatted = "`\(piece)`"
            } else {
                if isBold { hasFormatting = true; formatted = "**\(formatted)**" }
                if isItalic { hasFormatting = true; formatted = "*\(formatted)*" }
                if isStrike { hasFormatting = true; formatted = "~~\(formatted)~~" }
            }
            if let link, !link.isEmpty {
                hasFormatting = true
                formatted = "[\(formatted)](\(link))"
            }
            out.append(formatted)
        }
        return hasFormatting ? out : nil
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        if let cached = cachedHeight, width > 0, abs(width - cachedMeasuredWidth) < 0.5 {
            return cached
        }
        guard let lm = layoutManager, let tc = textContainer else {
            return 24
        }
        let targetWidth = max(20, width - textContainerInset.width * 2)
        if abs(tc.containerSize.width - targetWidth) > 0.5 {
            tc.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let effectiveFont = (typingAttributes[.font] as? NSFont) ?? font
        let height = RoweBlockTextView.computeMeasuredHeight(
            usedHeight: used.height,
            font: effectiveFont,
            textStyle: blockTextStyle,
            insetHeight: textContainerInset.height
        )
        cachedHeight = height
        cachedMeasuredWidth = width
        return height
    }

    override var intrinsicContentSize: NSSize {
        let currentWidth = bounds.width > 0 ? bounds.width : cachedMeasuredWidth
        if currentWidth > 0 {
            return NSSize(width: NSView.noIntrinsicMetric, height: measuredHeight(forWidth: currentWidth))
        }
        guard let lm = layoutManager, let tc = textContainer else {
            return super.intrinsicContentSize
        }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let effectiveFont = (typingAttributes[.font] as? NSFont) ?? font
        let height = RoweBlockTextView.computeMeasuredHeight(
            usedHeight: used.height,
            font: effectiveFont,
            textStyle: blockTextStyle,
            insetHeight: textContainerInset.height
        )
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateHeightIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            cachedHeight = nil
            cachedMeasuredWidth = -1
        }
    }

    func caretRectInWindow() -> CGRect? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        lm.ensureLayout(for: tc)
        let sel = selectedRange()
        let glyphRange = lm.glyphRange(forCharacterRange: NSRange(location: min(sel.location, (string as NSString).length), length: 0), actualCharacterRange: nil)
        var rect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
        if rect.height < 12 { rect.size.height = 18 }
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return convert(rect, to: nil)
    }

    private func caretXCoordinate() -> CGFloat {
        guard let lm = layoutManager, let tc = textContainer else { return 0 }
        lm.ensureLayout(for: tc)
        let sel = selectedRange()
        let len = (string as NSString).length
        guard len > 0 else { return 0 }
        let idx = min(sel.location, len)
        if idx == len {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 { return extra.minX }
            let g = lm.glyphIndexForCharacter(at: max(0, len - 1))
            let r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            return r.maxX
        }
        let g = lm.glyphIndexForCharacter(at: idx)
        let r = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
        return r.minX
    }

    private func isOnFirstVisualLine() -> Bool {
        guard let lm = layoutManager, let tc = textContainer else { return true }
        lm.ensureLayout(for: tc)
        let len = (string as NSString).length
        guard len > 0 else { return true }
        let sel = selectedRange()
        let firstLineRect = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        if sel.location >= len {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 { return abs(extra.minY - firstLineRect.minY) < 1 }
            let lastGlyph = lm.glyphIndexForCharacter(at: len - 1)
            let curRect = lm.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            return abs(curRect.minY - firstLineRect.minY) < 1
        }
        let g = lm.glyphIndexForCharacter(at: sel.location)
        let curRect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return abs(curRect.minY - firstLineRect.minY) < 1
    }

    private func isOnLastVisualLine() -> Bool {
        guard let lm = layoutManager, let tc = textContainer else { return true }
        lm.ensureLayout(for: tc)
        let len = (string as NSString).length
        guard len > 0 else { return true }
        let sel = selectedRange()
        let extra = lm.extraLineFragmentRect
        let lastLineMinY: CGFloat = extra.height > 0
            ? extra.minY
            : lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: len - 1), effectiveRange: nil).minY
        if sel.location >= len { return true }
        let g = lm.glyphIndexForCharacter(at: sel.location)
        let curRect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return abs(curRect.minY - lastLineMinY) < 1
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])

        if mods == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "b":
                coordinator?.toggleInlineStyle(.bold, in: self)
                return
            case "i":
                coordinator?.toggleInlineStyle(.italic, in: self)
                return
            case "e":
                coordinator?.toggleInlineStyle(.code, in: self)
                return
            case "a":
                let len = (string as NSString).length
                let sel = selectedRange()
                if len == 0 || sel.length == len {
                    window?.makeFirstResponder(nil)
                    coordinator?.parent.onEscalateSelectAll()
                } else {
                    setSelectedRange(NSRange(location: 0, length: len))
                }
                return
            default:
                break
            }
        }

        if mods == [.command, .shift], let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "x":
                coordinator?.toggleInlineStyle(.strikethrough, in: self)
                return
            case "h":
                coordinator?.toggleInlineStyle(.highlight, in: self)
                return
            default:
                break
            }
        }

        if mods == .command && (event.keyCode == 36 || event.keyCode == 76) {
            coordinator?.parent.onCmdReturn()
            return
        }

        if mods == .shift && (event.keyCode == 36 || event.keyCode == 76) {
            insertNewlineIgnoringFieldEditor(nil)
            return
        }

        if mods.isEmpty && (event.keyCode == 36 || event.keyCode == 76) {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            coordinator?.parent.onReturnSplit(selectedRange().location)
            return
        }

        if event.keyCode == 48 {
            if mods == .shift {
                coordinator?.parent.onIndent(-1)
                return
            } else if mods.isEmpty {
                coordinator?.parent.onIndent(1)
                return
            }
        }

        if event.keyCode == 53 && mods.isEmpty {
            window?.makeFirstResponder(nil)
            coordinator?.parent.onEscapeToBlockSelection()
            return
        }

        if event.keyCode == 51 && mods.isEmpty {
            let sel = selectedRange()
            if sel.location == 0 && sel.length == 0 {
                coordinator?.parent.onBackspaceAtStart()
                return
            }
        }

        if event.keyCode == 117 && mods.isEmpty {
            let sel = selectedRange()
            if sel.location == (string as NSString).length && sel.length == 0 {
                coordinator?.parent.onForwardDeleteAtEnd()
                return
            }
        }

        if event.keyCode == 126 && (mods.isEmpty || mods == .shift) {
            let x = coordinator?.stickyDesiredX ?? caretXCoordinate()
            coordinator?.stickyDesiredX = x
            if isOnFirstVisualLine() {
                coordinator?.parent.onMoveVertical(-1, Double(x), mods == .shift)
                return
            }
        }

        if event.keyCode == 125 && (mods.isEmpty || mods == .shift) {
            let x = coordinator?.stickyDesiredX ?? caretXCoordinate()
            coordinator?.stickyDesiredX = x
            if isOnLastVisualLine() {
                coordinator?.parent.onMoveVertical(1, Double(x), mods == .shift)
                return
            }
        }

        if event.keyCode == 123 || event.keyCode == 124 {
            coordinator?.stickyDesiredX = nil
        }

        super.keyDown(with: event)
    }
}

/// Zero-overhead static TextKit block renderer for inactive macOS blocks.
/// Uses the EXACT same `NSLayoutManager`, `NSTextContainer`, `lineFragmentPadding`, `textContainerInset`,
/// `paragraphStyle.lineHeightMultiple`, and height calculation as `RoweNSTextView`, eliminating 100% of
/// vertical/horizontal shift when entering or leaving inline editing while avoiding NSTextView overhead.
struct RoweStaticBlockTextView: NSViewRepresentable {
    @Environment(\.displayScale) private var displayScale
    let block: Block
    let fontFamily: FontFamily
    let textColor: NSColor
    let isStruckCompletedTask: Bool
    var inlineMath: [RoweMathReading.InlineEquation] = []
    var dark: Bool = false
    var onTapCharacterIndex: (Int) -> Void

    func makeNSView(context: Context) -> RoweStaticTextNSView {
        let v = RoweStaticTextNSView()
        v.onTapCharacterIndex = onTapCharacterIndex
        v.updateContent(
            block: block,
            fontFamily: fontFamily,
            textColor: textColor,
            isStruckCompletedTask: isStruckCompletedTask,
            inlineMath: inlineMath,
            dark: dark,
            displayScale: displayScale
        )
        return v
    }

    func updateNSView(_ nsView: RoweStaticTextNSView, context: Context) {
        nsView.onTapCharacterIndex = onTapCharacterIndex
        nsView.updateContent(
            block: block,
            fontFamily: fontFamily,
            textColor: textColor,
            isStruckCompletedTask: isStruckCompletedTask,
            inlineMath: inlineMath,
            dark: dark,
            displayScale: displayScale
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RoweStaticTextNSView, context: Context) -> CGSize? {
        guard let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 else {
            return nil
        }
        let h = nsView.measuredHeight(forWidth: proposedWidth)
        return CGSize(width: proposedWidth, height: h)
    }
}

final class RoweStaticTextNSView: NSView {
    nonisolated(unsafe) private static let sharedAttributedCache: NSCache<NSNumber, NSAttributedString> = {
        let c = NSCache<NSNumber, NSAttributedString>()
        c.countLimit = 1024
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()

    nonisolated(unsafe) private static let sharedHeightCache: NSCache<NSString, NSNumber> = {
        let c = NSCache<NSString, NSNumber>()
        c.countLimit = 2048
        return c
    }()

    private let textStorage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
    private let insetHeight: CGFloat = 2
    private var lastSignature: Int = 0
    private var blockTextStyle: BlockTextStyle = .body
    private var baseFont: NSFont = NSFont.systemFont(ofSize: CraftTheme.bodyFontSize)
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat?
    private var mouseDownPoint: NSPoint?
    private var inlineMap: RoweMathReading.OffsetMap?

    var onTapCharacterIndex: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        textContainer.lineFragmentPadding = 2
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
    }

    func updateContent(
        block: Block,
        fontFamily: FontFamily,
        textColor: NSColor,
        isStruckCompletedTask: Bool,
        inlineMath: [RoweMathReading.InlineEquation] = [],
        dark: Bool = false,
        displayScale: CGFloat? = nil
    ) {
        var hasher = Hasher()
        hasher.combine(block.content)
        hasher.combine(block.runs)
        hasher.combine(block.textStyle)
        hasher.combine(block.alignment)
        hasher.combine(block.isBold)
        hasher.combine(block.isItalic)
        hasher.combine(block.isStrikethrough)
        hasher.combine(block.isInlineCode)
        hasher.combine(fontFamily)
        hasher.combine(textColor.hash)
        hasher.combine(isStruckCompletedTask)
        if !inlineMath.isEmpty {
            hasher.combine(inlineMath)
            hasher.combine(dark)
            hasher.combine(displayScale)
        }
        let sig = hasher.finalize()
        guard sig != lastSignature else { return }
        lastSignature = sig
        blockTextStyle = block.textStyle
        baseFont = CraftTheme.nsFont(
            for: block.textStyle,
            family: fontFamily,
            isBold: block.isBold,
            isItalic: block.isItalic,
            isCode: block.isInlineCode
        )

        let sigKey = NSNumber(value: sig)
        let attributed: NSAttributedString
        if let hit = Self.sharedAttributedCache.object(forKey: sigKey) {
            attributed = hit
        } else {
            let base = RoweBlockTextView.buildSharedAttributedString(
                for: block,
                fontFamily: fontFamily,
                textColor: textColor,
                isStruckCompletedTask: isStruckCompletedTask,
                strikeFraction: isStruckCompletedTask ? 1.0 : 0.0,
                omitParagraphStyle: false,
                useSwiftUILineSpacing: false
            )
            attributed = RoweInlineMathText.project(base, inline: inlineMath, dark: dark, displayScale: displayScale)
            Self.sharedAttributedCache.setObject(attributed, forKey: sigKey, cost: inlineMath.isEmpty ? 0 : RoweInlineMathText.cacheCost(attributed))
        }
        let previousInline = inlineMap != nil
        let map = inlineMath.isEmpty ? nil : RoweInlineMathText.map(in: attributed, sourceLength: block.content.utf16.count)
        inlineMap = map?.entries.isEmpty == false ? map : nil
        if let inlineMap {
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(RoweInlineMathText.accessibilityLabel(source: block.content, map: inlineMap))
            setAccessibilityHelp("Edit text and equations")
        } else if previousInline {
            setAccessibilityElement(false)
            setAccessibilityLabel(nil)
            setAccessibilityHelp(nil)
        }
        let prevHeight = cachedHeight
        textStorage.setAttributedString(attributed)
        cachedHeight = nil
        if bounds.width > 0 {
            let nextH = measuredHeight(forWidth: bounds.width)
            if prevHeight == nil || abs(nextH - (prevHeight ?? 0)) >= 0.5 {
                invalidateIntrinsicContentSize()
            }
        } else {
            invalidateIntrinsicContentSize()
        }
        needsDisplay = true
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        if let h = cachedHeight, width > 0, abs(width - cachedWidth) < 0.5 {
            return h
        }
        let roundedW = Int(round(width))
        let hKey = "\(lastSignature)-\(roundedW)" as NSString
        if width > 0, let hit = Self.sharedHeightCache.object(forKey: hKey) {
            let h = CGFloat(hit.doubleValue)
            cachedWidth = width
            cachedHeight = h
            return h
        }
        let targetWidth = max(20, width)
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let h = RoweBlockTextView.computeMeasuredHeight(
            usedHeight: used.height,
            font: baseFont,
            textStyle: blockTextStyle,
            insetHeight: insetHeight
        )
        cachedWidth = width
        cachedHeight = h
        if width > 0 {
            Self.sharedHeightCache.setObject(NSNumber(value: Double(h)), forKey: hKey)
        }
        return h
    }

    override var intrinsicContentSize: NSSize {
        let w = bounds.width > 0 ? bounds.width : cachedWidth
        if w > 0 {
            return NSSize(width: NSView.noIntrinsicMetric, height: measuredHeight(forWidth: w))
        }
        return NSSize(width: NSView.noIntrinsicMetric, height: RoweBlockTextView.computeMeasuredHeight(usedHeight: 0, font: baseFont, textStyle: blockTextStyle, insetHeight: insetHeight))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            cachedHeight = nil
            cachedWidth = -1
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard textStorage.length > 0 else { return }
        let targetWidth = max(20, bounds.width)
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        guard glyphRange.length > 0 else { return }
        let origin = NSPoint(x: 0, y: insetHeight)
        layoutManager.drawBackground(forGlyphRange: glyphRange, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
    }

    private func prepareInlineLayout() {
        let targetWidth = max(20, bounds.width > 0 ? bounds.width :
            (cachedWidth > 0 ? cachedWidth : textContainer.containerSize.width))
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
    }

    /// Actual glyph hit in view coordinates, mapped back to the raw buffer.
    func sourceOffset(at point: CGPoint) -> Int {
        prepareInlineLayout()
        return RoweInlineMathText.sourceOffset(at: CGPoint(x: max(0, point.x), y: max(0, point.y - insetHeight)),
                                               storage: textStorage, manager: layoutManager, container: textContainer,
                                               map: inlineMap)
    }

    func inlineMathLayoutSnapshot() -> RoweInlineMathLayoutSnapshot {
        prepareInlineLayout()
        return RoweInlineMathText.snapshot(storage: textStorage, manager: layoutManager, container: textContainer,
                                           origin: CGPoint(x: 0, y: insetHeight), map: inlineMap)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let offset = inlineMap?.entries.first?.equation.editOffset, let callback = onTapCharacterIndex else {
            return super.accessibilityPerformPress()
        }
        callback(offset)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let upPoint = convert(event.locationInWindow, from: nil)
        defer { mouseDownPoint = nil }
        if let down = mouseDownPoint, hypot(upPoint.x - down.x, upPoint.y - down.y) > 6 {
            super.mouseUp(with: event)
            return
        }
        let len = textStorage.length
        if len == 0 {
            onTapCharacterIndex?(0)
            return
        }
        let targetWidth = max(20, bounds.width)
        if abs(textContainer.containerSize.width - targetWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let containerPt = NSPoint(x: max(0, upPoint.x), y: max(0, upPoint.y - insetHeight))
        var fraction: CGFloat = 0
        let glyphIdx = layoutManager.glyphIndex(for: containerPt, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        let charIdx = glyphIdx < layoutManager.numberOfGlyphs ? layoutManager.characterIndexForGlyph(at: glyphIdx) : len
        if event.modifierFlags.contains(.command),
           charIdx < len,
           let url = textStorage.attribute(.link, at: charIdx, effectiveRange: nil) as? URL {
            NSWorkspace.shared.open(url)
            return
        }
        onTapCharacterIndex?(sourceOffset(at: upPoint))
    }
}
