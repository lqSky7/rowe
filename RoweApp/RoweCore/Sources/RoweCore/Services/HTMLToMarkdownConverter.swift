import Foundation

/// Converts clipboard HTML (from browsers, Gemini, ChatGPT, Claude, Notion, Craft, Slack, etc.)
/// into clean canonical Markdown suitable for `MarkdownBlockParser.parseBlocks`.
public enum HTMLToMarkdownConverter {

    /// Converts an HTML string into canonical Markdown.
    /// Returns `nil` if the HTML produces no meaningful visible content.
    public static func convert(_ html: String) -> String? {
        guard !html.isEmpty else { return nil }

        // 1. Strip comments and non-content elements (head, style, script, svg, button, etc.)
        var cleaned = stripPattern(#"<!--[\s\S]*?-->"#, in: html)
        for tag in ["head", "style", "script", "noscript", "svg", "template", "button", "select", "textarea"] {
            cleaned = stripPattern("<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", in: cleaned)
        }

        // 2. Tokenize HTML into tags and text nodes
        let tokens = tokenize(cleaned)
        var parser = HTMLWalker(tokens: tokens)
        let markdown = parser.render()
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Tokenizer

    private enum Token {
        case openTag(name: String, attrs: [String: String], selfClosing: Bool)
        case closeTag(name: String)
        case text(String)
    }

    private static func tokenize(_ html: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(html)
        let n = chars.count
        var i = 0
        var textBuf = ""

        func flushText() {
            if !textBuf.isEmpty {
                tokens.append(.text(textBuf))
                textBuf = ""
            }
        }

        while i < n {
            if chars[i] == "<" {
                // Find closing '>' respecting quoted attribute values
                var j = i + 1
                var inQuote: Character? = nil
                while j < n {
                    let c = chars[j]
                    if let q = inQuote {
                        if c == q { inQuote = nil }
                    } else if c == "\"" || c == "'" {
                        inQuote = c
                    } else if c == ">" {
                        break
                    }
                    j += 1
                }
                if j < n && chars[j] == ">" {
                    flushText()
                    let rawTag = String(chars[(i + 1)..<j]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let tok = parseTag(rawTag) {
                        tokens.append(tok)
                    }
                    i = j + 1
                    continue
                }
            }
            textBuf.append(chars[i])
            i += 1
        }
        flushText()
        return tokens
    }

    private static func parseTag(_ raw: String) -> Token? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("!") || raw.hasPrefix("?") { return nil }
        if raw.hasPrefix("/") {
            let name = raw.dropFirst()
                .prefix(while: { !$0.isWhitespace && $0 != "/" })
                .lowercased()
            return name.isEmpty ? nil : .closeTag(name: name)
        }

        let selfClosing = raw.hasSuffix("/")
        let body = selfClosing ? String(raw.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) : raw
        let name = String(body.prefix(while: { !$0.isWhitespace && $0 != "/" })).lowercased()
        guard !name.isEmpty else { return nil }

        let attrString = String(body.dropFirst(name.count))
        let attrs = parseAttributes(attrString)
        let voidTags: Set<String> = ["br", "hr", "img", "input", "meta", "link", "col", "wbr"]
        return .openTag(name: name, attrs: attrs, selfClosing: selfClosing || voidTags.contains(name))
    }

    private static func parseAttributes(_ s: String) -> [String: String] {
        var result: [String: String] = [:]
        let chars = Array(s)
        let n = chars.count
        var i = 0

        while i < n {
            while i < n && chars[i].isWhitespace { i += 1 }
            guard i < n else { break }

            let keyStart = i
            while i < n && !chars[i].isWhitespace && chars[i] != "=" && chars[i] != "/" { i += 1 }
            let key = String(chars[keyStart..<i]).lowercased()
            guard !key.isEmpty else { i += 1; continue }

            while i < n && chars[i].isWhitespace { i += 1 }
            if i < n && chars[i] == "=" {
                i += 1
                while i < n && chars[i].isWhitespace { i += 1 }
                if i < n && (chars[i] == "\"" || chars[i] == "'") {
                    let quote = chars[i]
                    i += 1
                    let valStart = i
                    while i < n && chars[i] != quote { i += 1 }
                    let val = decodeEntities(String(chars[valStart..<i]))
                    result[key] = val
                    if i < n { i += 1 }
                } else {
                    let valStart = i
                    while i < n && !chars[i].isWhitespace { i += 1 }
                    result[key] = decodeEntities(String(chars[valStart..<i]))
                }
            } else {
                result[key] = ""
            }
        }
        return result
    }

    // MARK: - Stateful HTML -> Markdown Walker

    private struct ListContext {
        let isOrdered: Bool
        var counter: Int
    }

    private struct SpanStyle {
        var isBold: Bool = false
        var isItalic: Bool = false
        var isCode: Bool = false
        var isStrike: Bool = false
    }

    private struct HTMLWalker {
        let tokens: [Token]
        var out: String = ""

        var preDepth: Int = 0
        var preLanguage: String = ""
        var preBuffer: String = ""

        var codeDepth: Int = 0
        var blockquoteDepth: Int = 0
        var listStack: [ListContext] = []
        var spanStyleStack: [SpanStyle] = []
        var linkURLStack: [String?] = []
        var linkTextBuffers: [String] = []

        // Table state
        var inTable: Bool = false
        var tableRows: [[String]] = []
        var currentRow: [String] = []
        var inCell: Bool = false
        var cellBuffer: String = ""

        mutating func render() -> String {
            for token in tokens {
                switch token {
                case .text(let raw):
                    handleText(raw)
                case .openTag(let name, let attrs, let selfClosing):
                    handleOpenTag(name: name, attrs: attrs, selfClosing: selfClosing)
                case .closeTag(let name):
                    handleCloseTag(name: name)
                }
            }
            if preDepth > 0 {
                flushPreBlock()
            }
            if inTable {
                flushTable()
            }
            return collapseExcessiveBlankLines(out)
        }

        private mutating func appendOutput(_ s: String) {
            if !linkTextBuffers.isEmpty {
                linkTextBuffers[linkTextBuffers.count - 1].append(s)
            } else if inCell {
                cellBuffer.append(s)
            } else {
                out.append(s)
            }
        }

        private mutating func ensureLineBreak() {
            guard !inCell, linkTextBuffers.isEmpty else { return }
            if !out.isEmpty && !out.hasSuffix("\n") {
                out.append("\n")
            }
        }

        private mutating func ensureBlockBreak() {
            guard !inCell, linkTextBuffers.isEmpty else { return }
            if out.isEmpty { return }
            if out.hasSuffix("\n\n") { return }
            if out.hasSuffix("\n") {
                out.append("\n")
            } else {
                out.append("\n\n")
            }
        }

        private mutating func handleText(_ raw: String) {
            let decoded = decodeEntities(raw)
            if preDepth > 0 {
                preBuffer.append(decoded)
                return
            }
            // Collapse HTML source whitespace outside <pre>
            let normalized = collapseHTMLWhitespace(decoded)
            guard !normalized.isEmpty else { return }

            // Avoid leading space right after a newline or list/heading prefix
            if normalized == " " {
                let tail = currentTailChar()
                if tail == nil || tail == "\n" || tail == " " {
                    return
                }
            }
            appendOutput(normalized)
        }

        private func currentTailChar() -> Character? {
            if let lastLink = linkTextBuffers.last { return lastLink.last }
            if inCell { return cellBuffer.last }
            return out.last
        }

        private mutating func handleOpenTag(name: String, attrs: [String: String], selfClosing: Bool) {
            // Inside <pre>: only preserve line breaks & detect language on nested <code>
            if preDepth > 0 {
                switch name {
                case "pre":
                    preDepth += 1
                case "code":
                    if preLanguage.isEmpty, let lang = extractLanguage(from: attrs) {
                        preLanguage = lang
                    }
                case "br":
                    preBuffer.append("\n")
                case "div", "p", "tr", "li":
                    if !preBuffer.isEmpty && !preBuffer.hasSuffix("\n") {
                        preBuffer.append("\n")
                    }
                default:
                    break
                }
                return
            }

            switch name {
            case "pre":
                ensureBlockBreak()
                preDepth = 1
                preLanguage = extractLanguage(from: attrs) ?? ""
                preBuffer = ""

            case "code":
                if !selfClosing {
                    codeDepth += 1
                    if codeDepth == 1 { appendOutput("`") }
                }

            case "h1", "h2", "h3", "h4", "h5", "h6":
                ensureBlockBreak()
                let level = Int(String(name.dropFirst())) ?? 1
                appendOutput(String(repeating: "#", count: level) + " ")

            case "p":
                if !inCell && listStack.isEmpty {
                    ensureBlockBreak()
                } else if !listStack.isEmpty && currentTailChar() != nil && currentTailChar() != "\n" && currentTailChar() != " " {
                    ensureLineBreak()
                }
                if blockquoteDepth > 0 && (out.isEmpty || out.hasSuffix("\n")) {
                    appendOutput("> ")
                }

            case "div", "section", "article", "header", "footer", "main":
                if !inCell {
                    // Check if div itself is styled as a code block or just a structural wrapper
                    if let cls = attrs["class"]?.lowercased(),
                       (cls.contains("code-block-header") || cls.contains("copy-code") || cls.contains("code-header")) {
                        // Ignore noisy header labels when possible
                        break
                    }
                    ensureLineBreak()
                }

            case "br":
                if inCell {
                    appendOutput(" ")
                } else {
                    appendOutput("\n")
                }

            case "hr":
                ensureBlockBreak()
                appendOutput("---\n\n")

            case "blockquote":
                ensureBlockBreak()
                blockquoteDepth += 1
                appendOutput("> ")

            case "ul":
                if listStack.isEmpty { ensureBlockBreak() } else { ensureLineBreak() }
                listStack.append(ListContext(isOrdered: false, counter: 0))

            case "ol":
                if listStack.isEmpty { ensureBlockBreak() } else { ensureLineBreak() }
                let start = attrs["start"].flatMap(Int.init) ?? 1
                listStack.append(ListContext(isOrdered: true, counter: start - 1))

            case "li":
                ensureLineBreak()
                let depth = max(0, listStack.count - 1)
                let indent = String(repeating: "  ", count: depth)
                if !listStack.isEmpty {
                    if listStack[listStack.count - 1].isOrdered {
                        listStack[listStack.count - 1].counter += 1
                        let num = listStack[listStack.count - 1].counter
                        appendOutput("\(indent)\(num). ")
                    } else {
                        appendOutput("\(indent)- ")
                    }
                } else {
                    appendOutput("- ")
                }

            case "input":
                if attrs["type"]?.lowercased() == "checkbox" {
                    let checked = attrs["checked"] != nil
                    appendOutput(checked ? "[x] " : "[ ] ")
                }

            case "strong", "b":
                if !selfClosing { appendOutput("**") }

            case "em", "i":
                if !selfClosing { appendOutput("*") }

            case "del", "s", "strike":
                if !selfClosing { appendOutput("~~") }

            case "mark":
                if !selfClosing { appendOutput("==") }

            case "span":
                if !selfClosing {
                    let style = parseInlineCSS(attrs["style"] ?? "")
                    spanStyleStack.append(style)
                    if style.isCode { appendOutput("`") }
                    else {
                        if style.isBold { appendOutput("**") }
                        if style.isItalic { appendOutput("*") }
                        if style.isStrike { appendOutput("~~") }
                    }
                }

            case "a":
                if !selfClosing {
                    let href = attrs["href"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let validHref = (href?.isEmpty == false && !(href!.lowercased().hasPrefix("javascript:"))) ? href : nil
                    linkURLStack.append(validHref)
                    linkTextBuffers.append("")
                }

            case "table":
                ensureBlockBreak()
                inTable = true
                tableRows = []

            case "tr":
                if inTable { currentRow = [] }

            case "th", "td":
                if inTable {
                    inCell = true
                    cellBuffer = ""
                }

            default:
                break
            }
        }

        private mutating func handleCloseTag(name: String) {
            if preDepth > 0 {
                if name == "pre" {
                    preDepth -= 1
                    if preDepth == 0 {
                        flushPreBlock()
                    }
                } else if name == "div" || name == "p" || name == "tr" || name == "li" {
                    if !preBuffer.isEmpty && !preBuffer.hasSuffix("\n") {
                        preBuffer.append("\n")
                    }
                }
                return
            }

            switch name {
            case "code":
                if codeDepth > 0 {
                    if codeDepth == 1 { appendOutput("`") }
                    codeDepth -= 1
                }

            case "h1", "h2", "h3", "h4", "h5", "h6":
                ensureBlockBreak()

            case "p":
                if !inCell && listStack.isEmpty {
                    ensureBlockBreak()
                } else if !inCell {
                    ensureLineBreak()
                }

            case "div", "section", "article", "header", "footer", "main":
                if !inCell { ensureLineBreak() }

            case "blockquote":
                blockquoteDepth = max(0, blockquoteDepth - 1)
                ensureBlockBreak()

            case "ul", "ol":
                if !listStack.isEmpty { listStack.removeLast() }
                if listStack.isEmpty { ensureBlockBreak() } else { ensureLineBreak() }

            case "li":
                ensureLineBreak()

            case "strong", "b":
                appendOutput("**")

            case "em", "i":
                appendOutput("*")

            case "del", "s", "strike":
                appendOutput("~~")

            case "mark":
                appendOutput("==")

            case "span":
                if let style = spanStyleStack.popLast() {
                    if style.isCode { appendOutput("`") }
                    else {
                        if style.isStrike { appendOutput("~~") }
                        if style.isItalic { appendOutput("*") }
                        if style.isBold { appendOutput("**") }
                    }
                }

            case "a":
                if let label = linkTextBuffers.popLast(), let hrefOpt = linkURLStack.popLast() {
                    let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let href = hrefOpt, !cleanLabel.isEmpty {
                        appendOutput("[\(cleanLabel)](\(href))")
                    } else {
                        appendOutput(cleanLabel)
                    }
                }

            case "th", "td":
                if inTable && inCell {
                    let cleanCell = cellBuffer
                        .replacingOccurrences(of: "|", with: "\\|")
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    currentRow.append(cleanCell)
                    cellBuffer = ""
                    inCell = false
                }

            case "tr":
                if inTable && !currentRow.isEmpty {
                    tableRows.append(currentRow)
                    currentRow = []
                }

            case "table":
                if inTable {
                    flushTable()
                }

            default:
                break
            }
        }

        private mutating func flushPreBlock() {
            var lines = preBuffer
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
            while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                lines.removeFirst()
            }
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                lines.removeLast()
            }
            let body = lines.joined(separator: "\n")
            let lang = preLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            ensureBlockBreak()
            out.append("```\(lang)\n\(body)\n```\n\n")
            preBuffer = ""
            preLanguage = ""
        }

        private mutating func flushTable() {
            defer {
                inTable = false
                tableRows = []
                currentRow = []
                inCell = false
                cellBuffer = ""
            }
            guard !tableRows.isEmpty else { return }
            let cols = max(1, tableRows.map(\.count).max() ?? 1)
            let normalized = tableRows.map { row -> [String] in
                if row.count >= cols { return Array(row.prefix(cols)) }
                return row + Array(repeating: "", count: cols - row.count)
            }
            ensureBlockBreak()
            out.append("| " + normalized[0].joined(separator: " | ") + " |\n")
            out.append("| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |\n")
            for row in normalized.dropFirst() {
                out.append("| " + row.joined(separator: " | ") + " |\n")
            }
            out.append("\n")
        }

        private func parseInlineCSS(_ style: String) -> SpanStyle {
            var s = SpanStyle()
            guard !style.isEmpty else { return s }
            let lower = style.lowercased()
            if lower.contains("font-weight:bold") || lower.contains("font-weight: bold") ||
               lower.contains("font-weight:700") || lower.contains("font-weight: 700") ||
               lower.contains("font-weight:600") || lower.contains("font-weight: 600") {
                s.isBold = true
            }
            if lower.contains("font-style:italic") || lower.contains("font-style: italic") {
                s.isItalic = true
            }
            if lower.contains("line-through") {
                s.isStrike = true
            }
            if lower.contains("font-family") &&
               (lower.contains("mono") || lower.contains("menlo") || lower.contains("consolas") || lower.contains("courier") || lower.contains("fira code") || lower.contains("jetbrains")) {
                s.isCode = true
            }
            return s
        }

        private func extractLanguage(from attrs: [String: String]) -> String? {
            if let dataLang = attrs["data-language"] ?? attrs["data-lang"], !dataLang.isEmpty {
                return dataLang.lowercased()
            }
            if let cls = attrs["class"] {
                for part in cls.split(whereSeparator: { $0.isWhitespace }) {
                    let lower = part.lowercased()
                    if lower.hasPrefix("language-") {
                        let lang = String(lower.dropFirst("language-".count))
                        if !lang.isEmpty { return lang }
                    } else if lower.hasPrefix("lang-") {
                        let lang = String(lower.dropFirst("lang-".count))
                        if !lang.isEmpty { return lang }
                    }
                }
            }
            return nil
        }

        private func collapseHTMLWhitespace(_ text: String) -> String {
            var result = ""
            var lastWasSpace = false
            for ch in text {
                if ch == "\n" || ch == "\r" || ch == "\t" || ch == " " {
                    if !lastWasSpace {
                        result.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    result.append(ch)
                    lastWasSpace = false
                }
            }
            return result
        }

        private func collapseExcessiveBlankLines(_ s: String) -> String {
            // Keep fenced code blocks untouched; collapse 3+ newlines outside fences to 2
            var result: [String] = []
            var inFence = false
            var emptyRun = 0
            for line in s.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    inFence.toggle()
                    emptyRun = 0
                    result.append(line)
                    continue
                }
                if inFence {
                    result.append(line)
                    continue
                }
                if trimmed.isEmpty {
                    emptyRun += 1
                    if emptyRun <= 1 {
                        result.append("")
                    }
                } else {
                    emptyRun = 0
                    result.append(line)
                }
            }
            return result.joined(separator: "\n")
        }
    }

    // MARK: - Helpers

    private static let regexCacheLock = NSLock()
    nonisolated(unsafe) private static var regexCache: [String: NSRegularExpression] = [:]
    private static let numericEntityRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#)

    private static func stripPattern(_ pattern: String, in input: String) -> String {
        let regex: NSRegularExpression? = {
            regexCacheLock.lock()
            defer { regexCacheLock.unlock() }
            if let hit = regexCache[pattern] { return hit }
            guard let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            regexCache[pattern] = compiled
            return compiled
        }()
        guard let regex else { return input }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }

    private static func decodeEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var s = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&bull;", with: "•")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rsquo;", with: "’")

        // Decode numeric entities &#NNN; and &#xHHH;
        guard s.contains("&#"),
              let regex = Self.numericEntityRegex else {
            return s
        }
        let ns = s as NSString
        let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let codeStr = ns.substring(with: match.range(at: 1))
            let scalarVal: UInt32? = codeStr.hasPrefix("x") || codeStr.hasPrefix("X")
                ? UInt32(codeStr.dropFirst(), radix: 16)
                : UInt32(codeStr, radix: 10)
            if let val = scalarVal, let scalar = UnicodeScalar(val) {
                s = (s as NSString).replacingCharacters(in: match.range, with: String(scalar))
            }
        }
        return s
    }
}
