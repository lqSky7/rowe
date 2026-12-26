import Foundation
import Testing
@testable import RoweCore

@Suite("Document editor work budgets")
struct EditorLayoutWorkTests {
    @Test("Visible pages match an inclusive brute-force query, including boundaries and gaps")
    func ranges() {
        var layout = EditorPageLayoutIndex()
        #expect(layout.visible(in: 0...99).isEmpty)
        for count in [1, 13, 512] {
            let heights = (0..<count).map { CGFloat(60 + ($0 * 41) % 89) }
            layout.rebuild(count: count, top: 60, spacing: 20, bottom: 110) { heights[$0] }
            let tops = layout.tops
            #expect(layout.contentHeight == (tops.last ?? 0) + (heights.last ?? 0) + 110)
            for (i, start) in tops.enumerated() {
                for low in [start - 1, start, start + heights[i], start + heights[i] + 1] {
                    for width: CGFloat in [0, 18, 500] {
                        let high = low + width
                        let expected = tops.indices.filter { tops[$0] + heights[$0] >= low && tops[$0] <= high }
                        #expect(Array(layout.visible(in: low...high)) == expected)
                    }
                }
            }
            #expect(layout.visible(in: -90 ... -1).isEmpty)
            #expect(layout.visible(in: layout.contentHeight...(layout.contentHeight + 50)).isEmpty)
        }
    }

    @Test func continuousNotesAreBoundedWithoutSyntheticBreaks() {
        let rows = (0..<8299).map { Block(documentId: "long", content: String($0)) }
        let chunks = EditorChunk.splitIntoPageSegments(rows)
        #expect(chunks.allSatisfy { $0.blocks.count <= 12 && $0.leadingBreakId == nil })
        #expect(chunks.flatMap { $0.blocks.map(\.id) } == rows.map(\.id))
        #expect(chunks.filter(\.startsPage).count == 1)
        #expect(chunks.filter(\.endsPage).count == 1)
        let br = Block(documentId: "long", kind: .line, separatorStyle: .pageBreak)
        let pages = EditorChunk.splitIntoPageSegments(Array(rows.prefix(13)) + [br])
        #expect(pages.count == 3)
        #expect(pages.last?.leadingBreakId == br.id)
        #expect(pages.last?.blocks.isEmpty == true)
        var index = EditorPageLayoutIndex()
        index.rebuild(count: 3, top: 0, spacing: 20, bottom: 0,
                      spacingBefore: { pages[$0].startsPage ? 20 : 0 }, height: { _ in 100 })
        #expect(index.tops == [0, 100, 220])
        #expect(EditorChunk.splitIntoPageSegments([]).count == 1)
    }

    @Test("Only a real trailing slash command bypasses normal typing debounce")
    func commands() {
        #expect(EditorSlashTrigger.query(in: "/") == "")
        #expect(EditorSlashTrigger.query(in: "hello\t/α🧑🏾‍🚀") == "α🧑🏾‍🚀")
        #expect(EditorSlashTrigger.query(in: "https://example.com/a") == nil)
        #expect(EditorSlashTrigger.query(in: "go /hello next") == nil)
        #expect(EditorSlashTrigger.query(in: "go /hello\nnext") == nil)
        #expect(EditorSlashTrigger.query(in: "x/y") == nil)
        let twenty = String(repeating: "é", count: 20)
        #expect(EditorSlashTrigger.query(in: "/" + twenty) == twenty)
        #expect(EditorSlashTrigger.query(in: "/" + twenty + "1") == nil)
    }

    @Test("120 scroll samples enqueue one initial timer, preserve exact trailing flush and immediate saves")
    @MainActor func scrollSaves() {
        var time = DispatchTime(uptimeNanoseconds: 1_000_000_000)
        var pending: [(DispatchTime, DispatchWorkItem)] = []
        var persisted: [[String: Double]] = []
        let store = DocumentScrollPositionStore(offsets: [:], now: { time },
                                                enqueue: { pending.append(($0, $1)) },
                                                persist: { persisted.append($0) })
        for n in 1...120 {
            time = time + .milliseconds(2)
            store.save(offset: Double(n), for: "a")
        }
        #expect(pending.count == 1)
        #expect(persisted.isEmpty)
        #expect(store.offset(for: "a") == 120)
        guard !pending.isEmpty else { return }
        var due = pending.removeFirst()
        time = due.0
        due.1.perform()  // before latest quiet deadline: extend, do not write
        #expect(persisted.isEmpty)
        #expect(pending.count == 1)
        guard !pending.isEmpty else { return }
        due = pending.removeFirst()
        time = due.0
        due.1.perform()
        #expect(pending.isEmpty)
        #expect(persisted == [["a": 120]])
        store.save(offset: 121, for: "a")
        store.save(offset: 18, for: "b", immediate: true)
        #expect(pending.first?.1.isCancelled == true)
        #expect(persisted.last == ["a": 121, "b": 18])
        store.save(offset: 0, for: "a", immediate: true)
        #expect(persisted.last == ["b": 18])
    }
}
