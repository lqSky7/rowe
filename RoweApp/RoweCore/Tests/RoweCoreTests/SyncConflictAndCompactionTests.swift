import Foundation
import Testing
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
}
