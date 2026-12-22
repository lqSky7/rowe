// Immutable inputs for one layout pass. A row must never walk the document
// library to find another row while the accordion is tracking a gesture.
public struct DocumentStackPositions: Equatable, Sendable {
    public let focus: Int?
    public let zoom: Int?

    public init<Element, ID: Equatable>(_ items: [Element], focused: ID?, secondary: ID? = nil,
                                         zoomed: ID?, defaultIndex: Int, id: (Element) -> ID) {
        var preferred: Int?, fallback: Int?, pinch: Int?
        if focused != nil || secondary != nil || zoomed != nil {
            for (index, item) in items.enumerated() {
                let value = id(item)
                if preferred == nil && focused == value { preferred = index }
                if fallback == nil && secondary == value { fallback = index }
                if pinch == nil && zoomed == value { pinch = index }
                if (preferred != nil || (focused == nil && (secondary == nil || fallback != nil)))
                    && (zoomed == nil || pinch != nil) { break }
            }
        }
        focus = preferred ?? fallback ?? (items.indices.contains(defaultIndex) ? defaultIndex : nil)
        zoom = pinch
    }

    public func zoomDirection(at index: Int) -> Int {
        guard let zoom else { return 0 }
        return index < zoom ? -1 : (index > zoom ? 1 : 0)
    }
}

/// Supply stable element IDs and offsets to SwiftUI's lazy rows without
/// allocating an (offset, whole document) tuple array on each gesture update.
public struct DocumentStackRows<Item>: RandomAccessCollection {
    public typealias Index = Int
    public typealias Element = (offset: Int, element: Item)
    private let elements: [Item]
    public init(_ elements: [Item]) { self.elements = elements }
    public var startIndex: Int { elements.startIndex }
    public var endIndex: Int { elements.endIndex }
    public subscript(position: Int) -> Element { (position, elements[position]) }
}
