import XCTest
@testable import RoweCore

final class DocumentStackLayoutTests: XCTestCase {
    func testLateFocusAndPinchDoNotRescanTheLibraryPerCard() {
        let docs = Array(0..<1_500)
        var inspections = 0
        let layout = DocumentStackPositions(docs, focused: 1_499, zoomed: 373, defaultIndex: 1) {
            inspections += 1
            return $0
        }
        XCTAssertEqual(layout.focus, 1_499)
        XCTAssertEqual(layout.zoom, 373)
        for (i, doc) in DocumentStackRows(docs) {
            XCTAssertEqual(doc, i)
            XCTAssertEqual(layout.zoomDirection(at: i), i < 373 ? -1 : (i > 373 ? 1 : 0))
        }
        XCTAssertEqual(inspections, docs.count)
    }

    func testFocusFallbacksPreserveDocumentAndSectionBehavior() {
        let items = ["all", "folder", "trash"]
        func index(_ focus: String?, secondary: String? = nil, defaultIndex: Int = 1) -> Int? {
            DocumentStackPositions(items, focused: focus, secondary: secondary, zoomed: nil,
                                   defaultIndex: defaultIndex, id: { $0 }).focus
        }
        XCTAssertEqual(index("trash", secondary: "folder"), 2)
        XCTAssertEqual(index("deleted", secondary: "folder", defaultIndex: 0), 1)
        XCTAssertEqual(index(nil, secondary: "trash", defaultIndex: 0), 2)
        XCTAssertEqual(index(nil), 1)
        XCTAssertEqual(index("deleted", secondary: "gone", defaultIndex: 0), 0)
        let empty = DocumentStackPositions([String](), focused: nil, zoomed: "old", defaultIndex: 0, id: { $0 })
        XCTAssertNil(empty.focus)
        XCTAssertNil(empty.zoom)
        XCTAssertEqual(empty.zoomDirection(at: 0), 0)
    }

    func testNoIdReadsForDefaultFocusOrRowsOutsideTheViewport() {
        var inspections = 0
        let items = Array(0..<80_000)
        let layout = DocumentStackPositions(items, focused: nil, zoomed: nil, defaultIndex: 1) {
            inspections += 1
            return $0
        }
        XCTAssertEqual(inspections, 0)
        XCTAssertEqual(layout.focus, 1)
        let rows = DocumentStackRows(items)
        XCTAssertEqual(rows.count, items.count)
        XCTAssertEqual(rows[67_890].offset, 67_890)
        XCTAssertEqual(rows[67_890].element, items[67_890])
    }
}
