import Foundation
import Testing
@testable import RoweCore

@Suite(.serialized)
struct InteractionPerformanceTests {
    // Budget the synchronous work a user waits on. A median alone hides
    // intermittent stalls, especially the first edit after a document opens.
    @MainActor
    private func benchmark(_ label: String, count: Int, p95Limit: Double,
                           _ action: (Int) -> Void, verify: (Int) throws -> Void) throws {
        var times = [Double]()
        for i in 0..<count {
            let start = ContinuousClock.now
            action(i)
            let duration = start.duration(to: .now).components
            times.append(Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15)
            try verify(i)
        }
        times.sort()
        let p95 = times[Int(ceil(Double(count) * 0.95)) - 1]
        let peak = times[count - 1]
        print("[PERF] \(label) p95 \(p95) ms (limit \(p95Limit)), peak \(peak) ms")
        #expect(p95 < p95Limit, "\(label) slow repeated actions")
        #expect(peak < 3 * p95Limit, "\(label) single-action stall")
    }

    @Test @MainActor func largeDocumentInteractions() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)
        var note = RoweDocument(spaceId: store.space.id, title: "Long editor fixture")
        note.blocks = (0..<4000).map { Block(documentId: note.id, content: "Paragraph \($0) $x^2$") }
        let last = try #require(note.blocks.last)
        var tasks = RoweDocument(spaceId: store.space.id, title: "Checklist")
        tasks.blocks = (0..<500).map {
            Block(documentId: tasks.id, content: "Task \($0)", listStyle: .todo, task: TaskMetadata(state: .pending))
        }
        store.documents = [note, tasks]
        store.navigate(to: .document(note.id))
        try benchmark("End-of-note typing", count: 24, p95Limit: 16) { _ in
            store.updateBlock(in: note.id, blockId: last.id, coalesceUndo: true) { $0.content.append("a") }
        } verify: { i in
            let content = store.document(for: note.id)?.blocks.last?.content
            try #require(content == last.content + String(repeating: "a", count: i + 1))
        }

        let typed = try #require(store.document(for: note.id)?.blocks.last?.content)
        try benchmark("Long note undo redo", count: 20, p95Limit: 16) { i in
            if i.isMultiple(of: 2) { store.undo(in: note.id) } else { store.redo(in: note.id) }
        } verify: { i in
            let expected = i.isMultiple(of: 2) ? last.content : typed
            try #require(store.document(for: note.id)?.blocks.last?.content == expected)
        }

        let originalTab = try #require(store.tabs.firstIndex { $0.id == store.activeTabId })
        store.openNewTab(destination: .document(tasks.id))
        let otherTab = try #require(store.tabs.firstIndex { $0.id == store.activeTabId })
        try benchmark("Alternating document tabs", count: 40, p95Limit: 5) { i in
            store.switchToTab(index: i.isMultiple(of: 2) ? originalTab : otherTab)
        } verify: { i in
            try #require(store.currentDestination == .document(i.isMultiple(of: 2) ? note.id : tasks.id))
        }

        var refreshed = [ResolvedTaskItem]()
        try benchmark("Checklist completion refresh", count: 20, p95Limit: 40) { i in
            store.setTaskState(docId: tasks.id, blockId: tasks.blocks[499 - i].id, state: .completed)
            refreshed = store.allTasks()
        } verify: { i in
            try #require(refreshed.count == 500)
            let task = refreshed.first { $0.id == tasks.blocks[499 - i].id }
            try #require(task?.block.task?.state == .completed)
        }

        var total = 0
        try benchmark("Cached task reads", count: 20, p95Limit: 3) { _ in
            for _ in 0..<100 { total += store.allTasks().count }
        } verify: { i in
            try #require(total == (i + 1) * 50_000)
        }
        await store.flushPendingPersistenceNow()
    }
}
