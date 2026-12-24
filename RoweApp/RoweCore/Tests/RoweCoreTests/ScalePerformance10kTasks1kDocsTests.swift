import Foundation
import SQLite3
import Testing
@testable import RoweCore

@Suite("1,000 Docs & 10,000 Tasks Scale & Normal Operations")
struct ScalePerformance10kTasks1kDocsTests {

    @MainActor
    private func makeIsolatedStore() -> (WorkspaceStore, URL) {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("rowe-scale-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let store = WorkspaceStore(directoryURL: tempDir)
        return (store, tempDir)
    }

    private func buildRealistic1kDocs10kTasksPreview(spaceId: String) -> (
        preview: CraftImportPreview,
        expectedPastDayKey: String,
        expectedFutureDayKey: String,
        expectedCanceledDayKey: String
    ) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let pastDay45 = cal.date(byAdding: .day, value: -45, to: today)!
        let canceledDay12 = cal.date(byAdding: .day, value: -12, to: today)!
        let futureDay10 = cal.date(byAdding: .day, value: 10, to: today)!

        let expectedPastDayKey = WorkspaceStore.taskDayDateKey(for: pastDay45)
        let expectedFutureDayKey = WorkspaceStore.taskDayDateKey(for: futureDay10)
        let expectedCanceledDayKey = WorkspaceStore.taskDayDateKey(for: canceledDay12)

        var previewDocs: [CraftPreviewDocument] = []
        previewDocs.reserveCapacity(1000)

        let folderNames = ["Engineering", "Research", "Product", "Personal", "Archive"]
        let now = Date()

        for i in 0..<1000 {
            let rootId = "scale-doc-\(i)"
            let folder = folderNames[i % folderNames.count]
            let hasSubpage = (i % 5 == 0)

            var blocks: [Block] = [
                Block(documentId: rootId, kind: .text, content: "Heading for document \(i)", textStyle: .heading),
                Block(documentId: rootId, kind: .text, content: "Detailed engineering notes for project alpha \(i) covering latency, throughput, and caching."),
                Block(documentId: rootId, kind: .code, content: "let result = computeBatch(\(i))", codeLanguage: "swift")
            ]

            var allDocsForPreview: [RoweDocument] = []

            if hasSubpage {
                let childId = "scale-sub-\(i)"
                let linkBlockId = "scale-link-\(i)"
                let childDoc = RoweDocument(
                    id: childId,
                    spaceId: spaceId,
                    folderId: nil,
                    title: "Nested Spec \(i)",
                    blocks: [Block(documentId: childId, kind: .text, content: "Subpage specification content \(i)")],
                    tags: ["spec"],
                    authorName: "Craft Import",
                    createdAt: now,
                    updatedAt: now,
                    lastViewedAt: now,
                    parentDocumentId: rootId,
                    parentBlockId: linkBlockId,
                    externalSourceId: "craft:scale:sub:\(i)"
                )
                allDocsForPreview.append(childDoc)
                blocks.append(Block(
                    id: linkBlockId,
                    documentId: rootId,
                    kind: .text,
                    content: "Nested Spec \(i)",
                    textStyle: .pageCard,
                    subdocumentId: childId,
                    pageCardStyle: PageCardStyle(layout: .card)
                ))
            }

            let rootDoc = RoweDocument(
                id: rootId,
                spaceId: spaceId,
                folderId: nil,
                title: "Craft Doc \(i) — \(folder)",
                blocks: blocks,
                tags: [folder.lowercased()],
                authorName: "Craft Import",
                createdAt: now,
                updatedAt: now,
                lastViewedAt: now,
                externalSourceId: "craft:scale:doc:\(i)"
            )
            allDocsForPreview.insert(rootDoc, at: 0)

            previewDocs.append(CraftPreviewDocument(
                id: rootId,
                externalSourceId: "craft:scale:doc:\(i)",
                title: rootDoc.title,
                folderName: folder,
                isDailyNote: false,
                dailyNoteDateKey: nil,
                subpageCount: hasSubpage ? 1 : 0,
                blockCount: blocks.count + (hasSubpage ? 1 : 0),
                pendingTaskCount: 0,
                completedTaskCount: 0,
                canceledTaskCount: 0,
                updatedAt: now,
                previewSnippet: "Detailed engineering notes for project alpha \(i)",
                sourceKind: .markdown,
                tags: rootDoc.tags,
                documents: allDocsForPreview
            ))
        }

        // 10,000 tasks:
        // - 4,000 historical completed spread across past 365 days (including pastDay45)
        // - 1,000 historical canceled spread across past 180 days (including canceledDay12)
        // - 2,000 scheduled in future (including futureDay10)
        // - 3,000 undated Inbox tasks (must NEVER land on Today!)
        var standaloneTasks: [CraftPreviewTask] = []
        standaloneTasks.reserveCapacity(10_000)

        for i in 0..<4000 {
            let offset = (i == 0) ? -45 : -((i % 364) + 1)
            let day = cal.date(byAdding: .day, value: offset, to: today)!
            standaloneTasks.append(CraftPreviewTask(
                id: "scale-done-\(i)",
                externalId: "craft:scale:task:done:\(i)",
                content: "Completed historical task \(i)",
                state: .completed,
                scheduleDate: nil,
                deadlineDate: nil,
                checkedDate: day,
                canceledDate: nil,
                isInbox: false,
                notes: "",
                originDocumentId: nil,
                originDocumentTitle: "Craft Archive"
            ))
        }

        for i in 0..<1000 {
            let offset = (i == 0) ? -12 : -((i % 179) + 1)
            let day = cal.date(byAdding: .day, value: offset, to: today)!
            standaloneTasks.append(CraftPreviewTask(
                id: "scale-cancel-\(i)",
                externalId: "craft:scale:task:cancel:\(i)",
                content: "Canceled historical task \(i)",
                state: .canceled,
                scheduleDate: nil,
                deadlineDate: nil,
                checkedDate: nil,
                canceledDate: day,
                isInbox: false,
                notes: "",
                originDocumentId: nil,
                originDocumentTitle: "Craft Archive"
            ))
        }

        for i in 0..<2000 {
            let offset = (i == 0) ? 10 : ((i % 60) + 1)
            let day = cal.date(byAdding: .day, value: offset, to: today)!
            standaloneTasks.append(CraftPreviewTask(
                id: "scale-sched-\(i)",
                externalId: "craft:scale:task:sched:\(i)",
                content: "Scheduled future task \(i)",
                state: .pending,
                scheduleDate: day,
                deadlineDate: nil,
                checkedDate: nil,
                canceledDate: nil,
                isInbox: false,
                notes: "",
                originDocumentId: nil,
                originDocumentTitle: "Craft Schedule"
            ))
        }

        for i in 0..<3000 {
            standaloneTasks.append(CraftPreviewTask(
                id: "scale-inbox-\(i)",
                externalId: "craft:scale:task:inbox:\(i)",
                content: "Undated inbox task \(i)",
                state: .pending,
                scheduleDate: nil,
                deadlineDate: nil,
                checkedDate: nil,
                canceledDate: nil,
                isInbox: true,
                notes: "",
                originDocumentId: nil,
                originDocumentTitle: "Craft Inbox"
            ))
        }

        let folders = folderNames.map { CraftPreviewFolder(id: $0, name: $0, documentCount: 200) }
        let preview = CraftImportPreview(
            sourceDescription: "Scale Test 1k Docs / 10k Tasks",
            localAccessStatus: .available(path: "/tmp"),
            folders: folders,
            documents: previewDocs,
            standaloneTasks: standaloneTasks
        )
        return (preview, expectedPastDayKey, expectedFutureDayKey, expectedCanceledDayKey)
    }

    @MainActor
    @Test("Full normal operations stay fast and accurate with 1,000 docs and 10,000 tasks")
    func fullNormalOperationsAt1kDocs10kTasks() async throws {
        let (store, tempDir) = makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (preview, pastDayKey, futureDayKey, canceledDayKey) = buildRealistic1kDocs10kTasksPreview(spaceId: store.space.id)
        let todayKey = WorkspaceStore.taskDayDateKey(for: Date())

        // 1. Scale Import
        let clock = ContinuousClock()
        let importStart = clock.now
        let result = await store.commitCraftImport(preview: preview, options: CraftImportOptions())
        let importElapsed = importStart.duration(to: clock.now)
        let importSec = Double(importElapsed.components.seconds) + Double(importElapsed.components.attoseconds) / 1e18
        print(String(format: "[SCALE] commitCraftImport(1k docs, 10k tasks): %.3fs", importSec))

        #expect(result.importedDocuments == 1000)
        #expect(result.importedNestedPages == 200)
        #expect(result.importedFolders == 5)
        #expect(result.importedPendingTasks == 5000)
        #expect(result.importedCompletedTasks == 4000)
        #expect(result.importedCanceledTasks == 1000)
        #expect(importSec < 3.0)

        // Verify proper date bucketing: ZERO undated / historical tasks polluted Today!
        let todayDocId = "\(RoweDocument.taskDayDocumentIdPrefix)\(todayKey)"
        let todayDoc = store.documents.first(where: { $0.id == todayDocId })
        #expect((todayDoc?.blocks.count ?? 0) == 0)

        let pastDoc = store.documents.first(where: { $0.id == "\(RoweDocument.taskDayDocumentIdPrefix)\(pastDayKey)" })
        #expect(pastDoc?.blocks.contains(where: { $0.task?.externalId == "craft:scale:task:done:0" }) == true)

        let canceledDoc = store.documents.first(where: { $0.id == "\(RoweDocument.taskDayDocumentIdPrefix)\(canceledDayKey)" })
        #expect(canceledDoc?.blocks.contains(where: { $0.task?.externalId == "craft:scale:task:cancel:0" }) == true)

        let futureDoc = store.documents.first(where: { $0.id == "\(RoweDocument.taskDayDocumentIdPrefix)\(futureDayKey)" })
        #expect(futureDoc?.blocks.contains(where: { $0.task?.externalId == "craft:scale:task:sched:0" }) == true)

        let inboxDoc = store.documents.first(where: { $0.id == "tasks-inbox-\(store.space.id)" })
        #expect(inboxDoc?.blocks.count == 3000)

        // 2. Idempotent Re-Import
        let reimportStart = clock.now
        let reResult = await store.commitCraftImport(preview: preview, options: CraftImportOptions())
        let reimportSec = Double(reimportStart.duration(to: clock.now).components.seconds) + Double(reimportStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] idempotent re-import(1k docs, 10k tasks): %.3fs", reimportSec))
        #expect(reResult.skippedDuplicates == 1000)
        #expect(reResult.totalTasks == 0)
        #expect(reimportSec < 1.5)

        // 3. Normal Task Operations at 10,000 tasks
        let coldTasksStart = clock.now
        let allTasksCold = store.allTasks()
        let coldTasksSec = Double(coldTasksStart.duration(to: clock.now).components.seconds) + Double(coldTasksStart.duration(to: clock.now).components.attoseconds) / 1e18
        let warmTasksStart = clock.now
        let allTasksWarm = store.allTasks()
        let warmTasksSec = Double(warmTasksStart.duration(to: clock.now).components.seconds) + Double(warmTasksStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] allTasks() cold=%.3fs warm=%.4fs count=%d", coldTasksSec, warmTasksSec, allTasksCold.count))
        #expect(allTasksCold.count == 10_000)
        #expect(allTasksWarm.count == 10_000)
        #expect(coldTasksSec < 0.8)
        #expect(warmTasksSec < 0.05)

        // Toggle state, pin, edit content, reschedule, delete a task
        let sampleTask = try #require(allTasksCold.first(where: { $0.block.task?.externalId == "craft:scale:task:sched:0" }))
        let taskOpStart = clock.now
        store.setTaskState(docId: sampleTask.documentId, blockId: sampleTask.block.id, state: .completed)
        store.setTaskState(docId: sampleTask.documentId, blockId: sampleTask.block.id, state: .canceled)
        store.setTaskState(docId: sampleTask.documentId, blockId: sampleTask.block.id, state: .pending)
        store.setTaskPinned(docId: sampleTask.documentId, blockId: sampleTask.block.id, isPinned: true)
        store.updateBlock(in: sampleTask.documentId, blockId: sampleTask.block.id) { blk in
            blk.content = "Edited scheduled future task 0"
        }
        store.reorderOrRescheduleTask(sourceBlockId: sampleTask.block.id, targetBlockId: nil, targetDay: Date())
        let taskOpsSec = Double(taskOpStart.duration(to: clock.now).components.seconds) + Double(taskOpStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] task ops (state/pin/edit/reschedule): %.3fs", taskOpsSec))
        #expect(taskOpsSec < 0.5)

        // Create a quick task & delete it
        let todayCreatedDoc = store.ensureTaskDayDocument(for: Date())
        let newTaskBlock = Block(documentId: todayCreatedDoc.id, kind: .text, content: "Fresh task", listStyle: .todo, task: TaskMetadata(state: .pending))
        _ = store.insertBlock(in: todayCreatedDoc.id, after: nil, block: newTaskBlock)
        #expect(store.allTasks().contains(where: { $0.block.id == newTaskBlock.id }))
        store.deleteBlock(in: todayCreatedDoc.id, blockId: newTaskBlock.id)
        #expect(store.allTasks().contains(where: { $0.block.id == newTaskBlock.id && $0.block.deletedAt == nil }) == false)

        // 4. Normal Document & Nested Subdocument Operations at 1,000 docs
        let docReadStart = clock.now
        let visible = store.visibleDocuments
        let topLevel = store.topLevelDocuments
        let docReadSec = Double(docReadStart.duration(to: clock.now).components.seconds) + Double(docReadStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] visibleDocuments=%d topLevelDocuments=%d elapsed=%.4fs", visible.count, topLevel.count, docReadSec))
        #expect(topLevel.count >= 1000)
        #expect(visible.count >= 1200)
        #expect(docReadSec < 0.25)

        let parentDoc = try #require(topLevel.first(where: { $0.id == "scale-doc-0" }))
        let subs = store.subdocuments(of: parentDoc.id)
        #expect(subs.count == 1)
        let chain = store.ancestorChain(for: subs[0].id)
        #expect(chain.map(\.id) == [parentDoc.id, subs[0].id])

        let docOpsStart = clock.now
        let createdDoc = store.createDocument(title: "New Scale Doc", openImmediately: false)
        store.updateDocumentTitle(docId: createdDoc.id, title: "Renamed Scale Doc")
        store.toggleStarDocument(docId: createdDoc.id)
        if let firstBlockId = createdDoc.blocks.first?.id {
            _ = store.convertBlockToSubdocument(docId: createdDoc.id, blockId: firstBlockId, style: .pageCard, openImmediately: false)
        }
        store.moveDocumentToTrash(docId: createdDoc.id)
        store.restoreDocument(docId: createdDoc.id)
        let docOpsSec = Double(docOpsStart.duration(to: clock.now).components.seconds) + Double(docOpsStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] doc ops (create/rename/star/convert/trash/restore): %.3fs", docOpsSec))
        #expect(docOpsSec < 0.5)

        // 5. SearchIndexActor full rebuild & interactive query latency
        let searchActor = SearchIndexActor()
        let idxStart = clock.now
        await searchActor.rebuildFullIndex(
            documents: store.documents,
            folders: store.folders,
            tags: store.tags,
            connections: store.connections,
            sharedDocuments: store.sharedDocuments
        )
        let idxSec = Double(idxStart.duration(to: clock.now).components.seconds) + Double(idxStart.duration(to: clock.now).components.attoseconds) / 1e18
        let qStart = clock.now
        let docResp = await searchActor.searchContextual(query: "Nested Spec 500", context: .allDocs, maxDepth: .everything, autoDeepen: true, limit: 20)
        let taskResp = await searchActor.searchContextual(query: "Completed historical task 42", context: .calendar, maxDepth: .everything, autoDeepen: true, limit: 20)
        let qSec = Double(qStart.duration(to: clock.now).components.seconds) + Double(qStart.duration(to: clock.now).components.attoseconds) / 1e18
        print(String(format: "[SCALE] SearchIndexActor rebuild=%.3fs 2xQueries=%.4fs docHits=%d taskHits=%d", idxSec, qSec, docResp.hits.count, taskResp.hits.count))
        #expect(!docResp.hits.isEmpty)
        #expect(!taskResp.hits.isEmpty)
        #expect(idxSec < 1.5)
        #expect(qSec < 0.35)

        // 6. ExportServiceActor & SyncDocumentPayloadEnvelope round-trip
        let exporter = ExportServiceActor()
        let md = await exporter.exportMarkdown(document: parentDoc)
        let txt = await exporter.exportPlainText(document: parentDoc)
        #expect(md.contains("Nested Spec 0"))
        #expect(txt.contains("Heading for document 0"))

        let encodedDoc = try JSONEncoder().encode(parentDoc)
        let decodedDoc = try JSONDecoder().decode(RoweDocument.self, from: encodedDoc)
        #expect(decodedDoc.id == parentDoc.id)
        #expect(decodedDoc.blocks.count == parentDoc.blocks.count)
    }

    @MainActor
    @Test("Craft SQLite reader extracts CoreData, Unix, and ISO8601 task dates without fabricating Today")
    func sqliteDateAndCoreDataTimestampExtraction() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("rowe-craft-sqlite-dates-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("craft_tasks.sqlite")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        guard let db else { return }

        let createSQL = """
        CREATE TABLE tasks (
            id TEXT PRIMARY KEY,
            title TEXT,
            state TEXT,
            scheduleDate TEXT,
            completedAt REAL,
            canceledAt TEXT,
            documentTitle TEXT
        );
        """
        #expect(sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK)

        // CoreData timestamp for 2025-03-15T12:00:00Z
        let refComps = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 0), year: 2025, month: 3, day: 15, hour: 12)
        let march15 = refComps.date!
        let coreDataTs = march15.timeIntervalSinceReferenceDate

        let inserts = """
        INSERT INTO tasks (id, title, state, scheduleDate, completedAt, canceledAt, documentTitle) VALUES
            ('t-sched', 'Future Scheduled', '0', '2026-12-28', NULL, NULL, 'Roadmap'),
            ('t-done', 'Past Completed', '1', NULL, \(coreDataTs), NULL, 'Sprint 4'),
            ('t-cancel', 'Past Canceled', '2', NULL, NULL, '2025-06-10T09:00:00Z', 'Ideas'),
            ('t-inbox', 'No Date Task', '0', NULL, NULL, NULL, 'Inbox');
        """
        #expect(sqlite3_exec(db, inserts, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let (store, storeDir) = makeIsolatedStore()
        defer { try? FileManager.default.removeItem(at: storeDir) }

        let service = CraftImportService()
        let preview = await service.scan(urls: [dbURL], spaceId: store.space.id)
        #expect(preview.allTasks.count == 4)

        let byId = Dictionary(uniqueKeysWithValues: preview.allTasks.map { ($0.id, $0) })
        let doneTask = try #require(byId["t-done"])
        #expect(doneTask.state == .completed)
        #expect(doneTask.checkedDate != nil)
        #expect(WorkspaceStore.taskDayDateKey(for: doneTask.checkedDate!) == "2025-03-15")

        let cancelTask = try #require(byId["t-cancel"])
        #expect(cancelTask.state == .canceled)
        #expect(cancelTask.canceledDate != nil)
        #expect(WorkspaceStore.taskDayDateKey(for: cancelTask.canceledDate!) == "2025-06-10")

        let schedTask = try #require(byId["t-sched"])
        #expect(schedTask.scheduleDate != nil)
        #expect(WorkspaceStore.taskDayDateKey(for: schedTask.scheduleDate!) == "2026-12-28")

        let inboxTask = try #require(byId["t-inbox"])
        #expect(inboxTask.scheduleDate == nil)
        #expect(inboxTask.checkedDate == nil)
        #expect(inboxTask.canceledDate == nil)
        #expect(inboxTask.isInbox == true)

        // Commit and verify placement!
        _ = await store.commitCraftImport(preview: preview, options: CraftImportOptions())
        #expect(store.documents.first(where: { $0.id == "tasks-day-2025-03-15" })?.blocks.contains(where: { $0.content == "Past Completed" }) == true)
        #expect(store.documents.first(where: { $0.id == "tasks-day-2025-06-10" })?.blocks.contains(where: { $0.content == "Past Canceled" }) == true)
        #expect(store.documents.first(where: { $0.id == "tasks-day-2026-12-28" })?.blocks.contains(where: { $0.content == "Future Scheduled" }) == true)
        #expect(store.documents.first(where: { $0.id == "tasks-inbox-\(store.space.id)" })?.blocks.contains(where: { $0.content == "No Date Task" }) == true)
    }
}
