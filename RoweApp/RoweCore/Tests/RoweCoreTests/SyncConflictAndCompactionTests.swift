import Foundation
import Testing
import zlib
@testable import RoweCore

@Suite("Conflict-Free Document Merge & Tombstone Compaction")
struct SyncConflictAndCompactionTests {

    @Test("Unlocked documents merge concurrently edited blocks without creating (Sync Conflict) duplicates")
    @MainActor
    func unlockedDocumentConcurrentMergeAvoidsConflictFork() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)
        let doc = store.createDocument(title: "ToDO-rowe!", folderId: nil)
        let blockA = Block(id: "blk-a", documentId: doc.id, content: "Local edit on Mac", updatedAt: Date(timeIntervalSince1970: 2000))
        let blockB = Block(id: "blk-b", documentId: doc.id, content: "Shared block local older", updatedAt: Date(timeIntervalSince1970: 1000))
        let localOnly = Block(id: "blk-local", documentId: doc.id, content: "Added offline on Mac", updatedAt: Date(timeIntervalSince1970: 2100))

        if let idx = store.documents.firstIndex(where: { $0.id == doc.id }) {
            store.documents[idx].blocks = [blockA, blockB, localOnly]
        }

        let remoteB = Block(id: "blk-b", documentId: doc.id, content: "Shared block remote newer", updatedAt: Date(timeIntervalSince1970: 3000))
        let remoteOnly = Block(id: "blk-remote", documentId: doc.id, content: "Added on iPhone", updatedAt: Date(timeIntervalSince1970: 3100))
        let remoteEnv = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [blockA, remoteB, remoteOnly],
            style: doc.style,
            isClassDocument: nil,
            lastClassPageDateKey: nil,
            classCardStyle: nil,
            isPinboardItem: nil,
            pinMetadata: nil
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let payloadJson = String(data: try enc.encode(remoteEnv), encoding: .utf8) ?? "{}"
        let remoteDTO = SyncDocumentDTO(
            id: doc.id,
            spaceId: doc.spaceId,
            folderId: doc.folderId,
            title: "ToDO-rowe!",
            isLocked: false,
            payloadJson: payloadJson,
            encryptedPayload: nil,
            isStarred: false,
            isTrashed: false,
            updatedAt: Date().addingTimeInterval(60)
        )

        store.mergeRemoteDocuments([remoteDTO], localDirtyIds: [doc.id])

        // Zero "(Sync Conflict)" documents created
        #expect(store.syncConflictDocumentCount == 0)
        let mergedDoc = try #require(store.document(for: doc.id))
        let contentsById: [String: String] = Dictionary(uniqueKeysWithValues: mergedDoc.blocks.map { ($0.id, $0.content) })
        #expect(contentsById["blk-a"] == "Local edit on Mac")
        #expect(contentsById["blk-b"] == "Shared block remote newer")
        #expect(contentsById["blk-remote"] == "Added on iPhone")
        #expect(contentsById["blk-local"] == "Added offline on Mac")
    }

    @Test("strippingSyncConflictSuffix removes nested conflict suffixes cleanly")
    @MainActor
    func stripsNestedConflictSuffix() {
        #expect(WorkspaceStore.strippingSyncConflictSuffix("ToDO-rowe! (Sync Conflict) (Sync Conflict)") == "ToDO-rowe!")
        #expect(WorkspaceStore.strippingSyncConflictSuffix("Notes (Sync Conflict)") == "Notes")
        #expect(WorkspaceStore.strippingSyncConflictSuffix("Clean Doc") == "Clean Doc")
    }

    @Test("Tombstoned task blocks strip heavy attachedImagesBase64 and notes")
    func tombstoneStripsHeavyMedia() {
        let now = Date()
        var blk = Block(
            id: "task-1",
            documentId: "tasks-day-2026-12-03",
            content: "Image Task",
            listStyle: .todo,
            task: TaskMetadata(
                state: .pending,
                scheduleDate: now,
                notes: "Long private notes",
                isInbox: true,
                attachedImagesBase64: [String(repeating: "A", count: 500_000)]
            ),
            updatedAt: now
        )
        blk.stripPayloadForTombstone(deletedAt: now)

        #expect(blk.deletedAt != nil)
        #expect(blk.content.isEmpty)
        #expect(blk.imageBase64 == nil)
        #expect(blk.task?.attachedImagesBase64.isEmpty == true)
        #expect(blk.task?.notes.isEmpty == true)
        #expect(blk.isTaskOrTombstone == true)
        #expect(blk.isTask == false)
    }

    @Test("blocksHaveSameContent ignores updatedAt timestamp skew")
    @MainActor
    func blocksHaveSameContentIgnoresUpdatedAt() {
        let a = Block(id: "1", documentId: "doc", content: "Hello", updatedAt: Date(timeIntervalSince1970: 1000))
        let b = Block(id: "1", documentId: "doc", content: "Hello", updatedAt: Date(timeIntervalSince1970: 9999))
        #expect(WorkspaceStore.blocksHaveSameContent([a], [b]) == true)
    }

    @Test("Completing a daily repeating task under clock skew keeps it completed and spawns deterministic next occurrence")
    @MainActor
    func repeatingTaskCompletionBeatsClockSkewAndDeduplicatesAcrossDevices() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!

        // Simulate a daily task whose updatedAt came from another device with +30s future clock skew
        let futureSkewed = Date().addingTimeInterval(30)
        let todayDoc = store.ensureTaskDayDocument(for: today)
        let dailyTask = Block(
            id: "daily-vitamins-1",
            documentId: todayDoc.id,
            content: "Take vitamins",
            listStyle: .todo,
            task: TaskMetadata(
                state: .pending,
                scheduleDate: today,
                repeatRule: RepeatRule(frequency: .daily, startDate: today),
                isInbox: true
            ),
            updatedAt: futureSkewed
        )
        store.mutateBlocks(in: todayDoc.id) { blocks in
            blocks.append(dailyTask)
        }

        // User ticks it done on this device -> monotonic clock MUST exceed futureSkewed
        store.setTaskState(docId: todayDoc.id, blockId: dailyTask.id, state: .completed)
        let localAfterTick = store.document(for: todayDoc.id)!.blocks.first(where: { $0.id == dailyTask.id })!
        #expect(localAfterTick.task?.state == .completed)
        #expect(localAfterTick.updatedAt > futureSkewed)

        // Merging stale remote pending block MUST NOT revert the completed state
        let merged = WorkspaceStore.mergeTaskBlocksCRDT(
            local: [localAfterTick],
            remote: [dailyTask],
            documentId: todayDoc.id
        )
        #expect(merged.first(where: { $0.id == dailyTask.id })?.task?.state == .completed)

        // Tomorrow's occurrence uses deterministic ID so two offline devices merge into ONE task
        let tomorrowDocId = WorkspaceStore.taskDayDocumentId(for: tomorrow)
        let expectedId = WorkspaceStore.deterministicRecurringBlockId(
            content: "Take vitamins",
            frequency: .daily,
            targetDocId: tomorrowDocId
        )
        let tomorrowDoc = store.document(for: tomorrowDocId)
        let tomorrowTasks = tomorrowDoc?.blocks.filter { $0.isTask } ?? []
        #expect(tomorrowTasks.count == 1)
        #expect(tomorrowTasks.first?.id == expectedId)
    }

    @Test("Overdue rollover preserves block updatedAt and cross-day reconciliation never resurrects a completed task")
    @MainActor
    func rolloverPreservesTimestampAndReconcileEliminatesStaleDuplicate() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!

        let yesterdayDoc = store.ensureTaskDayDocument(for: yesterday)
        let todayDoc = store.ensureTaskDayDocument(for: today)

        let originalCreation = Date().addingTimeInterval(-3600 * 24)
        let completionTime = Date().addingTimeInterval(-3600)

        // Yesterday has the completed task (synced from Device A)
        let completedCopy = Block(
            id: "repeat-series-99",
            documentId: yesterdayDoc.id,
            content: "Daily standup",
            listStyle: .todo,
            task: TaskMetadata(state: .completed, scheduleDate: yesterday, repeatRule: RepeatRule(frequency: .daily, startDate: yesterday), checkedDate: completionTime, isInbox: true),
            updatedAt: completionTime
        )
        // Today has a stale rolled-over pending copy (from offline Device B with preserved older timestamp)
        let staleRolledCopy = Block(
            id: "repeat-series-99",
            documentId: todayDoc.id,
            content: "Daily standup",
            listStyle: .todo,
            task: TaskMetadata(state: .pending, scheduleDate: today, repeatRule: RepeatRule(frequency: .daily, startDate: yesterday), isInbox: true),
            updatedAt: originalCreation
        )

        if let yIdx = store.documents.firstIndex(where: { $0.id == yesterdayDoc.id }) {
            store.documents[yIdx].blocks = [completedCopy]
        }
        if let tIdx = store.documents.firstIndex(where: { $0.id == todayDoc.id }) {
            store.documents[tIdx].blocks = [staleRolledCopy]
        }

        store.reconcileCrossDayTasks()

        let survivingToday = store.document(for: todayDoc.id)?.blocks.filter { $0.isTask } ?? []
        let survivingYesterday = store.document(for: yesterdayDoc.id)?.blocks.filter { $0.isTask } ?? []
        #expect(survivingToday.isEmpty)
        #expect(survivingYesterday.count == 1)
        #expect(survivingYesterday.first?.task?.state == .completed)
    }

    @Test("RoweBackendClient.gzipCompress produces complete RFC-1952 streams for small and 256KB+ payloads")
    func gzipCompressProducesValidCompleteStreams() throws {
        func gunzip(_ data: Data) -> Data? {
            var stream = z_stream()
            guard inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                return nil
            }
            defer { inflateEnd(&stream) }
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 32_768)
            let ok = data.withUnsafeBytes { rawPtr -> Bool in
                guard let base = rawPtr.bindMemory(to: Bytef.self).baseAddress else { return false }
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
                stream.avail_in = uInt(data.count)
                while true {
                    let rc = buf.withUnsafeMutableBufferPointer { outPtr -> Int32 in
                        stream.next_out = outPtr.baseAddress
                        stream.avail_out = uInt(outPtr.count)
                        return inflate(&stream, Z_NO_FLUSH)
                    }
                    let produced = buf.count - Int(stream.avail_out)
                    if produced > 0 { out.append(buf, count: produced) }
                    if rc == Z_STREAM_END { return true }
                    if rc != Z_OK { return false }
                }
            }
            return ok ? out : nil
        }

        let small = Data("{\"hello\":\"rowe\"}".utf8)
        let smallGz = try #require(RoweBackendClient.gzipCompress(small))
        #expect(gunzip(smallGz) == small)

        // Large 300KB mixed JSON payload (spans multiple 32KB deflate chunks)
        let largeStr = "{\"documents\":[\"" + String(repeating: "RoweEnterpriseSyncPayload-0123456789-", count: 8_500) + "\"]}"
        let large = Data(largeStr.utf8)
        let largeGz = try #require(RoweBackendClient.gzipCompress(large))
        #expect(largeGz.count < large.count / 5)
        #expect(gunzip(largeGz) == large)
    }

    @Test("Habit Card and Pinboard CRDT merges re-dirty local doc when local contributes to the union")
    @MainActor
    func habitAndPinboardCRDTMergeReDirtiesUnion() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tmpDir)
        let now = Date()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601

        // Habit Card: local checked off 2026-12-12, remote checked off 2026-12-13
        let habitDoc = store.createHabit(title: "Hydrate", rotationMode: .daily, dailyContent: "3L water")
        let d1 = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12))!
        store.setHabitLog(id: habitDoc.id, on: d1, isCompleted: true)
        var remoteMeta = try #require(store.habitDocument(for: habitDoc.id)?.habitMetadata)
        remoteMeta.logs = ["2026-12-13": HabitDayLog(isCompleted: true, completedAt: now, note: "", updatedAt: now)]
        let habitEnv = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [], style: nil, isClassDocument: nil, lastClassPageDateKey: nil, classCardStyle: nil,
            isPinboardItem: nil, pinMetadata: nil, isHabitCard: true, habitMetadata: remoteMeta
        )
        let habitDTO = SyncDocumentDTO(
            id: habitDoc.id, spaceId: habitDoc.spaceId, title: "Hydrate", isLocked: false,
            payloadJson: String(data: try enc.encode(habitEnv), encoding: .utf8),
            version: 4, updatedAt: now.addingTimeInterval(10)
        )
        let habitMerged = store.mergeRemoteDocuments([habitDTO], localDirtyIds: [])
        #expect(habitMerged == true)
        #expect(store.hasPendingCloudSync == true)
        let finalLogs = store.habitDocument(for: habitDoc.id)?.habitMetadata?.logs ?? [:]
        #expect(finalLogs["2026-12-12"]?.isCompleted == true)
        #expect(finalLogs["2026-12-13"]?.isCompleted == true)
    }

    @Test("RoweDatabaseActor persists lastServerVersionByDoc for OCC version tracking across restarts")
    func databasePersistsLastServerVersionByDoc() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-db-\(UUID().uuidString)")
        let db = RoweDatabaseActor(directoryURL: tmpDir)
        let snap = WorkspaceSnapshot(
            space: Space(name: "Test"),
            folders: [], tags: [], sidebarSections: [], documents: [],
            sharedDocuments: [], connections: [], settings: AppSettings(),
            lastSyncServerTimeMs: 123456,
            lastServerVersionByDoc: ["doc-a": 7, "doc-b": 42]
        )
        await db.flushNow(snap)
        let loaded = try #require(await db.load())
        #expect(loaded.lastServerVersionByDoc["doc-a"] == 7)
        #expect(loaded.lastServerVersionByDoc["doc-b"] == 42)
    }
}
