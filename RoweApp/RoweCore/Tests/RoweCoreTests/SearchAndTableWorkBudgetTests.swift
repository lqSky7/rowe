import Foundation
import Testing
@testable import RoweCore

@Suite("Search owner postings and visible table evaluation")
struct SearchAndTableWorkBudgetTests {
    private func doc(_ id: String, _ title: String, blockCount: Int = 1) -> RoweDocument {
        RoweDocument(id: id, spaceId: "test", title: title, blocks: (0..<blockCount).map {
            Block(id: "\(id)-\($0)", documentId: id, content: "Crème foobar \(id) row \($0)")
        })
    }
    private func hits(_ index: SearchIndexActor, _ text: String, limit: Int = 100) async -> [GlobalSearchHit] {
        await index.searchContextual(query: text, context: .allDocs, maxDepth: .everything,
                                     autoDeepen: true, limit: limit).hits
    }
    private func rebuild(_ index: SearchIndexActor, _ docs: [RoweDocument], shared: [SharedDocumentItem] = [],
                         version: UInt64? = nil) async -> Bool {
        await index.rebuildFullIndex(documents: docs, folders: [], tags: [], connections: [],
                                     sharedDocuments: shared, snapshotVersion: version)
    }

    @Test("Different result limits do not poison the cache; folded infix terms intersect and punctuation remains searchable")
    func cacheAndTerms() async {
        let index = SearchIndexActor()
        _ = await rebuild(index, [doc("one", "Single", blockCount: 5)])
        let small = await hits(index, "reme oob", limit: 1)
        let large = await hits(index, "reme oob", limit: 10)
        #expect(small.count == 1)
        #expect(large.filter { $0.id.hasPrefix("blk:") }.count == 5)
        #expect(await hits(index, "---", limit: 1).count == 1)
        #expect(await hits(index, "reme oob", limit: 0).isEmpty)
        #expect(await hits(index, "reme absentterm").isEmpty)
    }

    @Test("A block that moves between owners survives either batch order without stale tokens")
    func transfer() async {
        var a = doc("a", "First")
        var b = doc("b", "Second", blockCount: 0)
        a.blocks[0].content = "departure"
        let original = a
        var moved = a.blocks.removeFirst()
        moved.documentId = b.id
        moved.content = "arrival"
        b.blocks = [moved]
        for updates in [[a, b], [b, a]] {
            let index = SearchIndexActor()
            _ = await rebuild(index, [original])
            await index.applyDocumentChanges(updates, deleting: [])
            #expect(await hits(index, "departure").isEmpty)
            #expect(await hits(index, "arrival").contains { $0.kind == .block(documentId: "b", blockId: moved.id) })
            await index.removeDocument(id: "a")
            #expect(await hits(index, "arrival").contains { $0.id == "blk:\(moved.id)" })
        }
    }

    @Test("Old full/delta deliveries cannot reintroduce locked text, aliases or retired device identities")
    func privacyAndOrdering() async {
        let original = doc("private", "confidential")
        var locked = original
        locked.isLocked = true  // May still have plaintext blocks while the editor is unlocked.
        let alias = SharedDocumentItem(id: "alias", title: "confidential", sharedByName: "owner",
                                       sharedByInitial: "O", dateShared: Date(), lastViewed: Date(), documentId: original.id)
        let index = SearchIndexActor()
        _ = await rebuild(index, [original], shared: [alias], version: 1)
        #expect(await hits(index, "confidential").count > 1)
        #expect(await index.applyDocumentChanges([locked], deleting: [], sharedDocuments: [alias], snapshotVersion: 3))
        #expect(await index.applyDocumentChanges([original], deleting: [], snapshotVersion: 2) == false)
        #expect(await rebuild(index, [original], shared: [alias], version: 2) == false)
        #expect(await hits(index, "confidential").isEmpty)
        await index.replaceMetadata(folders: [], tags: [], connections: [], sharedDocuments: [alias], snapshotVersion: 4)
        #expect(await hits(index, "confidential").isEmpty)
        await index.applyDocumentChanges([original], deleting: [], sharedDocuments: [alias], snapshotVersion: 5)
        #expect(await hits(index, "confidential").contains { $0.id == "shared:alias" })
        await index.setPrivacyExcludedIDs([original.id])
        _ = await rebuild(index, [original], shared: [alias], version: 6)
        #expect(await hits(index, "confidential").isEmpty)
        #expect(await hits(index, "foobar").isEmpty)
    }

    @Test("A 13-document sync delta produces the same postings and result identities as a clean rebuild")
    func changedOwnersAtScale() async {
        var docs = (0..<256).map { doc("d\($0)", "Title \($0)", blockCount: 16) }
        let incremental = SearchIndexActor()
        _ = await rebuild(incremental, docs)
        let baseline = await incremental.currentStats()
        #expect(baseline.indexedRecordCount == 4361) // 256*(one title + 16 blocks) + nine settings.
        for i in 0..<13 { docs[i].blocks[15].content = "changedneedle \(i)" }
        await incremental.applyDocumentChanges(Array(docs.prefix(13)), deleting: [])
        let full = SearchIndexActor()
        _ = await rebuild(full, docs)
        let incrementalStats = await incremental.currentStats()
        let fullStats = await full.currentStats()
        #expect(incrementalStats == fullStats)
        let expected = Set(await hits(full, "changedneedle").map(\.id))
        let actual = Set(await hits(incremental, "changedneedle").map(\.id))
        #expect(expected == actual)
        #expect(actual.filter { $0.hasPrefix("blk:") }.count == 13)
    }

    @Test("Visible calculations match synchronous formulas; cancelled rows do not publish partial tables")
    func formulaParity() async {
        var table = TableData(rows: 4, columns: 2)
        for (r, row) in [["Input", "Total"], ["2", "=A2*3"], ["4", "=SUM(A2:A3)"], ["=A4", "=1/0"]].enumerated() {
            for (c, value) in row.enumerated() { table.cells[r][c].rawContent = value }
        }
        let engine = FormulaEngine()
        let expected = engine.evaluate(table: table)
        let visible = await engine.evaluateVisible(table: table)
        #expect(expected == visible)
        #expect(expected[1][1].numericValue == 6)
        #expect(expected[3][0].error != nil)
        var checkpoints = 0
        let interrupted = engine.evaluate(table: table, isCancelled: { checkpoints += 1; return checkpoints == 3 })
        #expect(interrupted == nil)
        #expect(checkpoints == 3)
    }
}
