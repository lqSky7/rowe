import Foundation

/// Read-only projection of the original UTF-16 editor buffer. Never persist a slice.
public enum RoweMathReading {
    public enum Segment: Equatable, Identifiable, Sendable {
        case prose(NSRange)
        case equation(NSRange, latex: String, editOffset: Int)

        public var range: NSRange {
            switch self {
            case .prose(let range), .equation(let range, _, _): return range
            }
        }
        public var id: Int { range.location }
    }

    /// Math ranges relative to one native text row; a single U+FFFC attachment
    /// replaces the original source only in the inactive view's attributed text.
    public struct InlineEquation: Hashable, Sendable {
        public let range: NSRange
        public let latex: String
        public let editOffset: Int

        public init(range: NSRange, latex: String, editOffset: Int) {
            self.range = range
            self.latex = latex
            self.editOffset = editOffset
        }
    }

    public enum ReadingRow: Equatable, Identifiable, Sendable {
        case text(NSRange, inline: [InlineEquation])
        case display(NSRange, latex: String, editOffset: Int)

        public var range: NSRange {
            switch self {
            case .text(let range, _), .display(let range, _, _): return range
            }
        }
        public var id: Int { range.location }
    }

    /// Retain ordinary prose and single-dollar math in the same text flow.
    /// Double-dollar math alone breaks the flow into a separate display row.
    public static func readingRows(in block: Block, canRender: (String) -> Bool = { _ in true }) -> [ReadingRow]? {
        guard let parts = segments(in: block, canRender: canRender) else { return nil }
        var rows: [ReadingRow] = []
        var rowStart = 0
        var inline: [InlineEquation] = []
        func emitText(until end: Int) {
            if end > rowStart {
                rows.append(.text(NSRange(location: rowStart, length: end - rowStart), inline: inline))
            }
            inline = []
        }
        for part in parts {
            guard case .equation(let range, let latex, let offset) = part else { continue }
            if offset - range.location == 2 {
                emitText(until: range.location)
                rows.append(.display(range, latex: latex, editOffset: offset))
                rowStart = NSMaxRange(range)
            } else {
                inline.append(InlineEquation(
                    range: NSRange(location: range.location - rowStart, length: range.length),
                    latex: latex, editOffset: offset - rowStart
                ))
            }
        }
        emitText(until: block.content.utf16.count)
        return rows
    }

    /// A read-only position map for the inline attachments that were actually
    /// rendered. Unrenderable equations remain literal text and are not listed.
    public struct OffsetMap: Equatable, Sendable {
        public struct Entry: Equatable, Sendable {
            public let displayedLocation: Int
            public let equation: InlineEquation
        }

        public let entries: [Entry]
        public let sourceLength: Int
        public let displayedLength: Int

        public init(sourceLength: Int, rendered: [InlineEquation]) {
            self.sourceLength = max(0, sourceLength)
            var entries: [Entry] = []
            var removed = 0
            var priorEnd = 0
            for equation in rendered.sorted(by: { $0.range.location < $1.range.location }) {
                let range = equation.range
                guard range.location >= priorEnd, range.length > 1,
                      range.location <= self.sourceLength, range.length <= self.sourceLength - range.location,
                      equation.editOffset >= range.location, equation.editOffset < NSMaxRange(range) else { continue }
                entries.append(Entry(displayedLocation: range.location - removed, equation: equation))
                removed += range.length - 1
                priorEnd = NSMaxRange(range)
            }
            self.entries = entries
            self.displayedLength = self.sourceLength - removed
        }

        /// Map a native caret boundary (including the trailing boundary of an
        /// attachment) back to the corresponding UTF-16 source boundary.
        public func sourceOffset(forDisplayedOffset offset: Int) -> Int {
            let location = max(0, min(offset, displayedLength))
            var removed = 0
            for entry in entries {
                guard entry.displayedLocation < location else { break }
                removed += entry.equation.range.length - 1
            }
            return location + removed
        }

        /// A hit inside the actual glyph rect, not a nearby insertion point.
        public func attachmentEditOffset(atDisplayedCharacter index: Int) -> Int? {
            entries.first(where: { $0.displayedLocation == index })?.equation.editOffset
        }
    }

    /// Returns nil on the common text-only path. Each match consumes its source
    /// exactly once; unmatched delimiters remain in the native prose renderer.
    public static func segments(in block: Block, canRender: (String) -> Bool = { _ in true }) -> [Segment]? {
        guard block.kind == .text, !block.isInlineCode, block.content.contains("$") else { return nil }
        let source = block.content as NSString
        let units = Array(block.content.utf16)
        var code = IndexSet()
        for run in block.runs where run.isCode || run.linkURL != nil {
            let lo = max(0, run.location), hi = min(units.count, run.upperBound)
            if lo < hi { code.insert(integersIn: lo..<hi) }
        }

        // Markdown imports store code as style runs. Also protect matched
        // literal backtick spans in newly typed source; a lone backtick is prose.
        if block.content.contains("`") {
            var ticks: [(start: Int, width: Int)] = []
            var t = 0, backslashes = 0
            while t < units.count {
                if units[t] == 92 { backslashes += 1; t += 1; continue }
                let escaped = !backslashes.isMultiple(of: 2)
                backslashes = 0
                guard units[t] == 96 else { t += 1; continue }
                let start = t
                repeat { t += 1 } while t < units.count && units[t] == 96
                guard !escaped, !code.intersects(integersIn: start..<t) else { continue }
                ticks.append((start, t - start))
            }
            var next = Array(repeating: ticks.count, count: ticks.count)
            var last: [Int: Int] = [:]
            for i in ticks.indices.reversed() {
                next[i] = last.updateValue(i, forKey: ticks[i].width) ?? ticks.count
            }
            var j = 0
            while j < ticks.count {
                let end = next[j]
                guard end < ticks.count else { j += 1; continue }
                code.insert(integersIn: ticks[j].start..<(ticks[end].start + ticks[end].width))
                j = end + 1
            }
        }

        // Find unescaped delimiters. Code spans are hard boundaries. Newlines
        // are boundaries for inline equations but not for display equations.
        struct Mark {
            let start: Int
            let width: Int
            let line: Int
            let region: Int
        }
        var marks: [Mark] = []
        var i = 0, line = 0, region = 0, backslashes = 0
        while i < units.count {
            let u = units[i]
            if code.contains(i) {
                region += 1; backslashes = 0; i += 1; continue
            }
            if u == 92 { backslashes += 1; i += 1; continue }
            let escaped = !backslashes.isMultiple(of: 2)
            backslashes = 0
            if u == 10 || u == 13 { line += 1 }
            guard u == 36, !escaped else { i += 1; continue }
            let start = i
            repeat { i += 1 } while i < units.count && units[i] == 36 && !code.contains(i)
            let width = i - start
            if width <= 2 {
                marks.append(Mark(start: start, width: width, line: line, region: region))
            } else {
                // Do not reinterpret an ambiguous or empty dollar run as a formula.
                region += 1
            }
        }
        guard marks.count >= 2 else { return nil }
        // Pre-index display closers so even an unmatched "$$" costs only one pass.
        var nextDisplay = Array(repeating: marks.count, count: marks.count)
        var nearest = marks.count
        for m in marks.indices.reversed() {
            nextDisplay[m] = nearest
            if marks[m].width == 2 { nearest = m }
        }
        var result: [Segment] = []
        var m = 0, consumed = 0
        while m + 1 < marks.count {
            let open = marks[m]
            let n = open.width == 2 ? nextDisplay[m] : m + 1
            guard n < marks.count else { m += 1; continue }
            var close = marks[n]
            // In "$a$$b$", the middle pair ends one inline term and begins the
            // next. A fresh "$$" still opens a display term.
            let sharesDelimiter = open.width == 1 && close.width == 2 && n + 1 < marks.count &&
                open.line == close.line && marks[n + 1].line == close.line &&
                open.region == close.region && marks[n + 1].region == close.region
            if sharesDelimiter {
                close = Mark(start: close.start, width: 1, line: close.line, region: close.region)
            }
            guard open.width == close.width, open.region == close.region,
                  open.width == 2 || open.line == close.line else { m += 1; continue }
            let innerStart = open.start + open.width
            let end = close.start + close.width
            if open.width == 1 {
                // An opening delimiter cannot end a word gap; a closing delimiter
                // cannot start one or precede a price digit ("$5 and $10").
                func whitespace(_ u: UInt16) -> Bool {
                    Unicode.Scalar(u).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
                }
                let padded = whitespace(units[innerStart]) && whitespace(units[close.start - 1])
                func nextIsDigit(from start: Int) -> Bool {
                    var j = start
                    while j < units.count && whitespace(units[j]) { j += 1 }
                    return j < units.count && (48...57).contains(units[j])
                }
                if padded && nextIsDigit(from: innerStart) && nextIsDigit(from: end) { m += 1; continue }
                if !padded && (whitespace(units[innerStart]) || whitespace(units[close.start - 1])) ||
                    (end < units.count && (48...57).contains(units[end])) {
                    m += 1; continue
                }
            }
            let latex = source.substring(with: NSRange(location: innerStart, length: close.start - innerStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !latex.isEmpty, hasBalancedGroups(latex), canRender(latex) else { m += 1; continue }
            if consumed < open.start {
                result.append(.prose(NSRange(location: consumed, length: open.start - consumed)))
            }
            result.append(.equation(NSRange(location: open.start, length: end - open.start),
                                    latex: latex, editOffset: innerStart))
            consumed = end
            if sharesDelimiter {
                marks[n] = Mark(start: end, width: 1, line: close.line, region: close.region)
                m = n
            } else {
                m = n + 1
            }
        }
        guard !result.isEmpty else { return nil }
        if consumed < units.count {
            result.append(.prose(NSRange(location: consumed, length: units.count - consumed)))
        }
        return result
    }

    private static func hasBalancedGroups(_ text: String) -> Bool {
        var depth = 0, escaped = false
        for unit in text.utf16 {
            if escaped { escaped = false; continue }
            switch unit {
            case 92: escaped = true
            case 123: depth += 1
            case 125:
                guard depth > 0 else { return false }
                depth -= 1
            default: break
            }
        }
        return depth == 0 && !escaped
    }

    /// Keep fonts, links and decorations on the visible portion of every run.
    /// Carets reported by its native text view are local to this slice.
    public static func prose(_ range: NSRange, in block: Block) -> Block {
        var slice = block
        slice.content = (block.content as NSString).substring(with: range)
        slice.runs = block.runs.compactMap { run in
            let overlap = NSIntersectionRange(range, NSRange(location: run.location, length: run.length))
            guard overlap.length > 0 else { return nil }
            var copy = run
            copy.location = overlap.location - range.location
            copy.length = overlap.length
            return copy
        }
        return slice
    }
}
