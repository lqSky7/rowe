import Foundation

/// Index of disjoint, monotonically ordered page frames. Rebuild for geometry or document
/// changes, not for origin-only scrolling. Touching either edge counts as visible.
public struct EditorPageLayoutIndex {
    public private(set) var tops: [CGFloat] = []
    private var bottoms: [CGFloat] = []
    public private(set) var contentHeight: CGFloat = 0

    public init() {}

    public mutating func rebuild(count: Int, top: CGFloat, spacing: CGFloat, bottom: CGFloat,
                                 spacingBefore: ((Int) -> CGFloat)? = nil, height: (Int) -> CGFloat) {
        tops.removeAll(keepingCapacity: true)
        bottoms.removeAll(keepingCapacity: true)
        tops.reserveCapacity(count)
        bottoms.reserveCapacity(count)
        var y = top
        for i in 0..<count {
            tops.append(y)
            y += height(i)
            bottoms.append(y)
            if i + 1 < count { y += spacingBefore?(i + 1) ?? spacing }
        }
        contentHeight = y + bottom
    }

    /// Reuse nearby hosts on direction reversal. Explicit editing targets are
    /// preserved independently of the six-host retention allowance.
    public func mountedIndices(viewport: ClosedRange<CGFloat>, overscan: CGFloat,
                               existing: Set<Int>, forced: Set<Int>) -> Set<Int> {
        let buffer = (viewport.upperBound - viewport.lowerBound) * 3
        let midpoint = (viewport.lowerBound + viewport.upperBound) / 2
        let low = viewport.lowerBound - overscan
        let high = viewport.upperBound + overscan
        var needed = forced.filter { tops.indices.contains($0) }
        needed.formUnion(visible(in: low...high))
        let trailing = existing.filter { i in
            tops.indices.contains(i) && !needed.contains(i) &&
                tops[i] < high + buffer && bottoms[i] > low - buffer
        }.sorted { abs(tops[$0] - midpoint) < abs(tops[$1] - midpoint) }
        needed.formUnion(trailing.prefix(6))
        return needed
    }

    public func visible(in bounds: ClosedRange<CGFloat>) -> Range<Int> {
        // Find the first page ending at/after the leading edge, then the first
        // page starting strictly after the trailing edge. Gaps stay empty.
        var lo = 0, hi = bottoms.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if bottoms[mid] < bounds.lowerBound { lo = mid + 1 } else { hi = mid }
        }
        let start = lo
        hi = tops.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if tops[mid] <= bounds.upperBound { lo = mid + 1 } else { hi = mid }
        }
        return start..<lo
    }
}

/// Same slash-command grammar as the editor. Stop after at most 21 trailing
/// Characters; a slash in an old URL must not disable normal edit coalescing.
public enum EditorSlashTrigger {
    public static func query(in text: String) -> String? {
        var i = text.endIndex
        for _ in 0...20 {
            guard i > text.startIndex else { return nil }
            let j = text.index(before: i)
            switch text[j] {
            case "/":
                guard j == text.startIndex || text[text.index(before: j)].isWhitespace else { return nil }
                return String(text[i...])
            case " ", "\n": return nil
            default: i = j
            }
        }
        return nil
    }
}

/// A rendering boundary is independent from a user-authored page break.
/// Slices share the document array. A break always belongs to the following page.
public struct EditorChunk {
    public let leadingBreakId: String?
    public let blocks: ArraySlice<Block>
    public let startsPage: Bool
    public let endsPage: Bool

    public static func splitIntoPageSegments(_ blocks: [Block], limit: Int = 12) -> [Self] {
        precondition(limit > 0)
        var result = [Self]()
        var first = 0
        var breakID: String?
        func appendPage(until end: Int) {
            var start = first
            repeat {
                let next = min(end, start + limit)
                result.append(Self(leadingBreakId: start == first ? breakID : nil,
                                   blocks: blocks[start..<next], startsPage: start == first,
                                   endsPage: next == end))
                start = next
            } while start < end
        }
        for i in blocks.indices where blocks[i].kind == .line && blocks[i].separatorStyle == .pageBreak {
            appendPage(until: i)
            first = i + 1
            breakID = blocks[i].id
        }
        appendPage(until: blocks.count)
        return result
    }
}

/// Keep per-tile visibility outside SwiftUI observation. A scroll can change
/// many tiles at once, but only one matched-geometry anchor needs publishing.
@MainActor public final class DocumentVisibility {
    public init() {}
    private var ids: [String: Set<String>] = [:]
    private var pending: [String: Task<Void, Never>] = [:]

    public subscript(style: String) -> Set<String> { ids[style] ?? [] }

    public func update(_ id: String, style: String, visible: Bool,
                settled: @escaping @MainActor (Set<String>) -> Void) {
        if visible {
            guard ids[style, default: []].insert(id).inserted else { return }
        } else {
            guard ids[style]?.remove(id) != nil else { return }
        }
        pending[style]?.cancel()
        pending[style] = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            guard let self else { return }
            pending[style] = nil
            settled(self[style])
        }
    }
}
