import Foundation

/// Index of disjoint, monotonically ordered page frames. Rebuild for geometry or document
/// changes, not for origin-only scrolling. Touching either edge counts as visible.
public struct EditorPageLayoutIndex {
    public private(set) var tops: [CGFloat] = []
    private var bottoms: [CGFloat] = []
    public private(set) var contentHeight: CGFloat = 0

    public init() {}

    public mutating func rebuild(count: Int, top: CGFloat, spacing: CGFloat, bottom: CGFloat,
                                 height: (Int) -> CGFloat) {
        tops.removeAll(keepingCapacity: true)
        bottoms.removeAll(keepingCapacity: true)
        tops.reserveCapacity(count)
        bottoms.reserveCapacity(count)
        var y = top
        for i in 0..<count {
            tops.append(y)
            y += height(i)
            bottoms.append(y)
            if i + 1 < count { y += spacing }
        }
        contentHeight = y + bottom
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
