import Foundation

/// Parses Markdown text into structured Rowe `Block`s with UTF-16 `TextRunAttributes`
/// (headings, fenced code blocks, horizontal rules, blockquotes, lists, todos, tables,
/// bold, italic, strikethrough, inline code, highlights, and links).
public enum MarkdownBlockParser {

    public static func containsMarkdownSyntax(_ text: String) -> Bool {
        if text.contains("\n") || text.contains("\r") { return true }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let blockPrefixes = ["# ", "## ", "### ", "#### ", "- ", "* ", "+ ", "• ", "◦ ", "▪ ", "▸ ", "‣ ", "> ", "```", "~~~", "---", "***", "- [ ] ", "- [x] "]
        if blockPrefixes.contains(where: { trimmed.hasPrefix($0) }) { return true }
        let inlineMarkers = ["**", "__", "~~", "==", "`", "]("]
        return inlineMarkers.contains(where: { text.contains($0) })
    }

    public static func parseBlocks(
        from markdown: String,
        documentId: String,
        extractFirstH1AsTitle: Bool = false
    ) -> (title: String?, blocks: [Block]) {
        let rawLines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var extractedTitle: String? = nil
        var blocks: [Block] = []
        var i = 0

        while i < rawLines.count {
            let line = rawLines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code block (```lang ... ``` or ~~~lang ... ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let langRaw = String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces)
                    .split(whereSeparator: { $0.isWhitespace })
                    .first
                    .map { String($0).lowercased() } ?? ""
                let baseIndent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                var codeLines: [String] = []
                i += 1
                while i < rawLines.count {
                    let candidate = rawLines[i]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        i += 1
                        break
                    }
                    // Strip common list-item indentation if fenced block was indented
                    if baseIndent > 0, candidate.prefix(baseIndent).allSatisfy({ $0 == " " || $0 == "\t" }) {
                        codeLines.append(String(candidate.dropFirst(baseIndent)))
                    } else {
                        codeLines.append(candidate)
                    }
                    i += 1
                }
                while codeLines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    codeLines.removeFirst()
                }
                while codeLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    codeLines.removeLast()
                }
                let codeContent = codeLines.joined(separator: "\n")
                let indent = min(baseIndent / 2, 6)
                blocks.append(Block(
                    documentId: documentId,
                    kind: .code,
                    content: codeContent,
                    indentLevel: indent,
                    codeLanguage: langRaw.isEmpty ? "auto" : langRaw
                ))
                continue
            }

            // 2. Skip blank lines (prevents weird empty block gaps between paragraphs/lists/code)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 3. Horizontal rule (---, ***, ___)
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(Block(documentId: documentId, kind: .line, content: "---"))
                i += 1
                continue
            }

            // 4. Markdown table (| col1 | col2 |)
            if trimmed.hasPrefix("|"), trimmed.hasSuffix("|"),
               i + 1 < rawLines.count,
               isMarkdownTableSeparator(rawLines[i + 1].trimmingCharacters(in: .whitespaces)) {
                var rows: [[TableCell]] = []
                let headerCells = splitTableRow(trimmed).map { TableCell(rawContent: parseInline($0).text) }
                rows.append(headerCells)
                i += 2 // skip header + separator
                while i < rawLines.count {
                    let rowTrimmed = rawLines[i].trimmingCharacters(in: .whitespaces)
                    guard rowTrimmed.hasPrefix("|"), rowTrimmed.contains("|") else { break }
                    let cells = splitTableRow(rowTrimmed).map { TableCell(rawContent: parseInline($0).text) }
                    rows.append(cells)
                    i += 1
                }
                let colCount = max(1, rows.map(\.count).max() ?? 1)
                let normalizedRows = rows.map { row -> [TableCell] in
                    if row.count == colCount { return row }
                    if row.count > colCount { return Array(row.prefix(colCount)) }
                    return row + Array(repeating: TableCell(), count: colCount - row.count)
                }
                var table = TableData(rows: normalizedRows.count, columns: colCount, hasHeaderRow: true)
                table.cells = normalizedRows
                blocks.append(Block(
                    documentId: documentId,
                    kind: .table,
                    content: "",
                    tableData: table
                ))
                continue
            }

            let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let indent = min(leadingSpaces / 2, 6)

            // 5. Headings
            if trimmed.hasPrefix("# ") && extractFirstH1AsTitle && extractedTitle == nil {
                extractedTitle = parseInline(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)).text
            } else if trimmed.hasPrefix("# ") {
                let parsed = parseInline(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                blocks.append(Block(documentId: documentId, content: parsed.text, runs: parsed.runs, textStyle: .title))
            } else if trimmed.hasPrefix("## ") {
                let parsed = parseInline(String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces))
                blocks.append(Block(documentId: documentId, content: parsed.text, runs: parsed.runs, textStyle: .subtitle))
            } else if trimmed.hasPrefix("### ") {
                let parsed = parseInline(String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces))
                blocks.append(Block(documentId: documentId, content: parsed.text, runs: parsed.runs, textStyle: .heading))
            } else if let h4Range = trimmed.range(of: #"^#{4,6}\s+"#, options: .regularExpression) {
                let parsed = parseInline(String(trimmed[h4Range.upperBound...]).trimmingCharacters(in: .whitespaces))
                blocks.append(Block(documentId: documentId, content: parsed.text, runs: parsed.runs, textStyle: .strong))
            }
            // 6. Blockquote
            else if trimmed.hasPrefix("> ") || trimmed == ">" {
                let raw = trimmed == ">" ? "" : String(trimmed.dropFirst(2))
                let parsed = parseInline(raw)
                blocks.append(Block(documentId: documentId, content: parsed.text, runs: parsed.runs, decoration: .focus))
            }
            // 7. Todos
            else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                let parsed = parseInline(String(trimmed.dropFirst(6)))
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    listStyle: .todo,
                    indentLevel: indent,
                    task: TaskMetadata(state: .pending)
                ))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ") {
                let parsed = parseInline(String(trimmed.dropFirst(6)))
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    listStyle: .todo,
                    indentLevel: indent,
                    task: TaskMetadata(state: .completed, checkedDate: Date())
                ))
            } else if trimmed.hasPrefix("- [-] ") || trimmed.hasPrefix("* [-] ") {
                let parsed = parseInline(String(trimmed.dropFirst(6)))
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    listStyle: .todo,
                    indentLevel: indent,
                    task: TaskMetadata(state: .canceled, checkedDate: Date())
                ))
            }
            // 8. Bullet lists (Markdown -, *, + and Unicode bullets •, ◦, ▪, ▸, ‣)
            else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") ||
                    trimmed.hasPrefix("• ") || trimmed.hasPrefix("◦ ") || trimmed.hasPrefix("▪ ") ||
                    trimmed.hasPrefix("▸ ") || trimmed.hasPrefix("‣ ") {
                let isNestedGlyph = trimmed.hasPrefix("◦ ") || trimmed.hasPrefix("▪ ")
                let effectiveIndent = (isNestedGlyph && indent == 0) ? 1 : indent
                let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let parsed = parseInline(body)
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    listStyle: .bullet,
                    indentLevel: effectiveIndent
                ))
            }
            // 9. Numbered lists
            else if let dotRange = trimmed.range(of: #"^(\d+)\.\s+"#, options: .regularExpression) {
                let numStr = trimmed[trimmed.startIndex..<dotRange.upperBound].split(separator: ".").first.map(String.init)
                let num = numStr.flatMap(Int.init)
                let parsed = parseInline(String(trimmed[dotRange.upperBound...]))
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    listStyle: .numbered,
                    userDefinedListNumber: num,
                    indentLevel: indent
                ))
            }
            // 10. Plain paragraph
            else {
                let parsed = parseInline(trimmed)
                blocks.append(Block(
                    documentId: documentId,
                    content: parsed.text,
                    runs: parsed.runs,
                    indentLevel: indent
                ))
            }

            i += 1
        }

        return (extractedTitle, blocks)
    }

    /// Parses inline Markdown spans left-to-right into plain text + UTF-16 `TextRunAttributes`:
    /// `` `code` ``, `[label](url)`, `**bold**`, `__bold__`, `~~strike~~`, `==highlight==`, `*italic*`, `_italic_`.
    public static func parseInline(_ input: String) -> (text: String, runs: [TextRunAttributes]) {
        guard !input.isEmpty else { return ("", []) }

        var output = ""
        var runs: [TextRunAttributes] = []
        var cursor = input.startIndex

        func appendPlain(_ s: Substring) {
            output.append(contentsOf: s)
        }

        while cursor < input.endIndex {
            let ch = input[cursor]

            // 1. Inline code: `...`
            if ch == "`" {
                let afterOpen = input.index(after: cursor)
                if let closeIdx = input[afterOpen...].firstIndex(of: "`"), closeIdx > afterOpen {
                    let inner = input[afterOpen..<closeIdx]
                    let utf16Start = output.utf16.count
                    output.append(contentsOf: inner)
                    let utf16Len = output.utf16.count - utf16Start
                    if utf16Len > 0 {
                        runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, isCode: true))
                    }
                    cursor = input.index(after: closeIdx)
                    continue
                }
            }

            // 2. Link: [label](url)
            if ch == "[" {
                let afterBracket = input.index(after: cursor)
                if let closeBracket = input[afterBracket...].firstIndex(of: "]") {
                    let afterClose = input.index(after: closeBracket)
                    if afterClose < input.endIndex && input[afterClose] == "(" {
                        let urlStart = input.index(after: afterClose)
                        if let closeParen = input[urlStart...].firstIndex(of: ")"), closeParen > urlStart {
                            let rawLabel = String(input[afterBracket..<closeBracket])
                            let url = String(input[urlStart..<closeParen]).trimmingCharacters(in: .whitespaces)
                            let innerParsed = parseInline(rawLabel)
                            let utf16Start = output.utf16.count
                            output.append(innerParsed.text)
                            let utf16Len = output.utf16.count - utf16Start
                            if utf16Len > 0 {
                                runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, linkURL: url))
                                for var r in innerParsed.runs {
                                    r.location += utf16Start
                                    r.linkURL = url
                                    runs.append(r)
                                }
                            }
                            cursor = input.index(after: closeParen)
                            continue
                        }
                    }
                }
            }

            // 3. Bold: **...** or __...__
            if (ch == "*" || ch == "_"),
               let next = input.index(cursor, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex,
               input[next] == ch {
                let delim = String([ch, ch])
                let afterOpen = input.index(after: next)
                if afterOpen < input.endIndex,
                   let closeRange = input.range(of: delim, range: afterOpen..<input.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let rawInner = String(input[afterOpen..<closeRange.lowerBound])
                    if !rawInner.trimmingCharacters(in: .whitespaces).isEmpty {
                        let innerParsed = parseInline(rawInner)
                        let utf16Start = output.utf16.count
                        output.append(innerParsed.text)
                        let utf16Len = output.utf16.count - utf16Start
                        if utf16Len > 0 {
                            if innerParsed.runs.isEmpty {
                                runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, isBold: true))
                            } else {
                                // Overlay bold across the whole range + keep nested styles (e.g. code/italic)
                                runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, isBold: true))
                                for var r in innerParsed.runs {
                                    r.location += utf16Start
                                    r.isBold = true
                                    runs.append(r)
                                }
                            }
                        }
                        cursor = closeRange.upperBound
                        continue
                    }
                }
            }

            // 4. Strikethrough: ~~...~~
            if ch == "~",
               let next = input.index(cursor, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex,
               input[next] == "~" {
                let afterOpen = input.index(after: next)
                if afterOpen < input.endIndex,
                   let closeRange = input.range(of: "~~", range: afterOpen..<input.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let rawInner = String(input[afterOpen..<closeRange.lowerBound])
                    let innerParsed = parseInline(rawInner)
                    let utf16Start = output.utf16.count
                    output.append(innerParsed.text)
                    let utf16Len = output.utf16.count - utf16Start
                    if utf16Len > 0 {
                        runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, isStrikethrough: true))
                        for var r in innerParsed.runs {
                            r.location += utf16Start
                            r.isStrikethrough = true
                            runs.append(r)
                        }
                    }
                    cursor = closeRange.upperBound
                    continue
                }
            }

            // 5. Highlight: ==...==
            if ch == "=",
               let next = input.index(cursor, offsetBy: 1, limitedBy: input.endIndex),
               next < input.endIndex,
               input[next] == "=" {
                let afterOpen = input.index(after: next)
                if afterOpen < input.endIndex,
                   let closeRange = input.range(of: "==", range: afterOpen..<input.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let rawInner = String(input[afterOpen..<closeRange.lowerBound])
                    let innerParsed = parseInline(rawInner)
                    let utf16Start = output.utf16.count
                    output.append(innerParsed.text)
                    let utf16Len = output.utf16.count - utf16Start
                    if utf16Len > 0 {
                        runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, highlightColor: "#DFC370"))
                        for var r in innerParsed.runs {
                            r.location += utf16Start
                            r.highlightColor = "#DFC370"
                            runs.append(r)
                        }
                    }
                    cursor = closeRange.upperBound
                    continue
                }
            }

            // 6. Italic: *...* or _..._ (avoid snake_case underscores inside words)
            if ch == "*" || ch == "_" {
                let isWordCharBefore: Bool = {
                    guard cursor > input.startIndex else { return false }
                    let prev = input[input.index(before: cursor)]
                    return prev.isLetter || prev.isNumber
                }()
                if !(ch == "_" && isWordCharBefore) {
                    let afterOpen = input.index(after: cursor)
                    if afterOpen < input.endIndex && !input[afterOpen].isWhitespace {
                        if let closeIdx = findClosingSingleDelimiter(ch, in: input, from: afterOpen) {
                            let rawInner = String(input[afterOpen..<closeIdx])
                            let innerParsed = parseInline(rawInner)
                            let utf16Start = output.utf16.count
                            output.append(innerParsed.text)
                            let utf16Len = output.utf16.count - utf16Start
                            if utf16Len > 0 {
                                runs.append(TextRunAttributes(location: utf16Start, length: utf16Len, isItalic: true))
                                for var r in innerParsed.runs {
                                    r.location += utf16Start
                                    r.isItalic = true
                                    runs.append(r)
                                }
                            }
                            cursor = input.index(after: closeIdx)
                            continue
                        }
                    }
                }
            }

            // Plain character
            appendPlain(input[cursor...cursor])
            cursor = input.index(after: cursor)
        }

        return (output, TextRunAttributes.normalize(runs, utf16Length: output.utf16.count))
    }

    private static func findClosingSingleDelimiter(_ delim: Character, in s: String, from start: String.Index) -> String.Index? {
        var idx = start
        while idx < s.endIndex {
            if s[idx] == delim {
                let next = s.index(after: idx)
                // Ignore ** or __
                if next < s.endIndex && s[next] == delim {
                    idx = s.index(after: next)
                    continue
                }
                let prev = s[s.index(before: idx)]
                if !prev.isWhitespace {
                    if delim == "_" && next < s.endIndex && (s[next].isLetter || s[next].isNumber) {
                        idx = next
                        continue
                    }
                    return idx
                }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func isMarkdownTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("|") else { return false }
        let stripped = trimmed
            .replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty && trimmed.contains("-")
    }

    private static func splitTableRow(_ trimmed: String) -> [String] {
        var s = trimmed
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
