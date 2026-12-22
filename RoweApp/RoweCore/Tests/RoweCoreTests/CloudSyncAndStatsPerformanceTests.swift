import Foundation
import Testing
@testable import RoweCore

@Suite("Workspace save and sync performance")
struct CloudSyncAndStatsPerformanceTests {
    @Test("Cancelling a debounce timer during its callback never cancels the actual sync")
    @MainActor func timerOwnsOnlySleep() async {
        let scheduler = DelayedCloudSync()
        var events: [String] = []
        let stale = scheduler.schedule(afterNanoseconds: 60_000_000_000) { events.append("obsolete") }
        let latest = scheduler.schedule(afterNanoseconds: 0) {
            scheduler.cancelPending() // same sequence as WorkspaceStore.syncWithBackend
            if !Task.isCancelled { events.append("push") }
            let retry = scheduler.schedule(afterNanoseconds: 0) {
                scheduler.cancelPending()
                if !Task.isCancelled { events.append("retry") }
            }
            await retry.value
            if !Task.isCancelled { events.append("completed") }
        }
        await latest.value
        await stale.value
        #expect(events == ["push", "retry", "completed"])
    }

    @Test("Only changed docs are counted; same timestamp edits, reloads, trash, unicode and nested content stay accurate")
    func countsOnlyDirtyContent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = RoweDatabaseActor(directoryURL: dir)
        var docs = (0..<256).map { n in
            RoweDocument(id: "doc-\(n)", spaceId: "space", title: "Title", blocks: [
                Block(documentId: "doc-\(n)", content: "héllo 🌍", subblocks: [Block(documentId: "doc-\(n)", content: "one two")])
            ])
        }
        let base = await db.computeStats(for: docs)
        #expect(base.wordCount == 5 * 256 && base.blockCount == 2 * 256)
        #expect(await db.lastStatsDocumentScans == 256)
        docs[9].lastViewedAt = .distantPast
        let unchanged = await db.computeStats(for: docs)
        #expect(unchanged == base)
        #expect(await db.lastStatsDocumentScans == 0)

        // Two independently mutated copies may have the same ID, timestamp and number of edits.
        var fork = docs[2]
        fork.blocks[0].subblocks[0].content = "a b c d"
        docs[2].blocks[0].subblocks[0].content = "first"
        let edited = await db.computeStats(for: docs)
        #expect(edited.wordCount == base.wordCount - 1)
        #expect(await db.lastStatsDocumentScans == 1)
        docs[2] = fork
        let forked = await db.computeStats(for: docs)
        #expect(forked.wordCount == base.wordCount + 2)
        #expect(await db.lastStatsDocumentScans == 1)

        docs[3].isTrashed = true
        docs[2].title = "A new title"
        let changed = await db.computeStats(for: docs)
        #expect(changed.wordCount == base.wordCount - 1)
        #expect(changed.documentCount == 255)
        #expect(await db.lastStatsDocumentScans == 1)
        docs[3].isTrashed = false
        let restored = await db.computeStats(for: docs)
        #expect(restored.wordCount == base.wordCount + 4)
        #expect(await db.lastStatsDocumentScans == 1)
        // Revisions are never wire state and never affect equality.
        let fresh = try JSONDecoder().decode(RoweDocument.self, from: JSONEncoder().encode(docs[2]))
        #expect(fresh == docs[2])
        #expect(fresh.hashValue == docs[2].hashValue)
        docs[2] = fresh
        let decoded = await db.computeStats(for: docs)
        #expect(decoded == restored)
        #expect(await db.lastStatsDocumentScans == 1)
    }
}
