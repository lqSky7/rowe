import Foundation
import Testing
@testable import RoweCore

@MainActor
@Suite("Device-only note privacy")
struct OfflineDocumentVaultTests {
    func restored(_ dir: URL) async throws -> WorkspaceStore {
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)
        return store
    }

    @Test func privateBytesSurviveRelaunchEditsAndPINRotationWithoutAppearingInWorkspace() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await restored(dir)
        let d = store.createDocument(title: "synthetic title sentinel")
        let block = try #require(d.blocks.first)
        store.updateBlock(in: d.id, blockId: block.id) { $0.content = "synthetic private body"; $0.imageBase64 = "synthetic_media_bytes" }
        try await store.makeOfflineLocked(docId: d.id, pin: "123456")
        #expect(store.offlineLockStatus(for: d.id) == .deviceOnly)
        #expect(store.document(for: d.id)?.title != d.title)
        let manifestURL = dir.appendingPathComponent("workspace.json")
        func assertNoPlaintext() throws {
            let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
            #expect(!manifest.contains("synthetic title sentinel"))
            #expect(!manifest.contains("synthetic private body"))
            #expect(!manifest.contains("synthetic_media_bytes"))
            #expect(!manifest.contains("replacement content"))
        }
        try assertNoPlaintext()
        let second = try await restored(dir)
        #expect(!second.isDocumentUnlocked(d.id))
        #expect(throws: (any Error).self) { try second.verifyPinAndUnlock(docId: d.id, pin: "000000") }
        try second.verifyPinAndUnlock(docId: d.id, pin: "123456")
        #expect(second.document(for: d.id)?.blocks.first?.imageBase64 == "synthetic_media_bytes")
        let opened = try #require(second.document(for: d.id))
        #expect(await second.exportDocumentPlainText(opened) == "")
        second.duplicateDocument(docId: d.id)
        #expect(!second.documents.contains { $0.title.contains("sentinel Copy") })
        second.updateBlock(in: d.id, blockId: block.id) { $0.content = "replacement content" }
        #expect(await second.saveLocallyForQuit())
        try await second.changeVaultPin(currentPin: "123456", newPin: "5678", pinLength: 4)
        try assertNoPlaintext()
        let third = try await restored(dir)
        #expect(third.offlinePinLength(for: d.id) == 4)
        #expect(throws: (any Error).self) { try third.verifyPinAndUnlock(docId: d.id, pin: "123456") }
        try third.verifyPinAndUnlock(docId: d.id, pin: "5678")
        #expect(third.document(for: d.id)?.blocks.first?.content == "replacement content")
        await #expect(throws: (any Error).self) { try await third.deleteOfflineLocked(docId: d.id, pin: "0000") }
        try await third.deleteOfflineLocked(docId: d.id, pin: "5678")
        let fourth = try await restored(dir)
        #expect(fourth.document(for: d.id) == nil)
        #expect(fourth.privacyExcludedDocumentIDs.contains(d.id))
        let echo = SyncDocumentDTO(id: d.id, spaceId: d.spaceId, title: "stale remote title", isLocked: false,
                                   payloadJson: "[]", version: 999, updatedAt: Date())
        _ = fourth.mergeRemoteDocuments([echo], localDirtyIds: [], forceFullPull: true)
        #expect(fourth.document(for: d.id) == nil)
        #expect(await fourth.saveLocallyForQuit())
        try assertNoPlaintext()
    }

    @Test func corruptOrMissingDeviceCopyCannotAuthorizePurgeEvenAfterRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = RoweDatabaseActor(directoryURL: dir)
        var seed = SeedDataFactory.makeInitialWorkspace()
        let d = RoweDocument(spaceId: seed.space.id, title: "synthetic")
        let (key, envelope) = try NoteCryptoService.createVault(pin: "123456")
        var record = OfflineDocumentRecord(owner: "test owner", status: .pendingCloudRemoval, envelope: envelope, revision: UUID(), digest: Data())
        try record.reseal(d, key: key)
        seed.offlineRecords[d.id] = record
        seed.privacyGeneration = 5
        #expect(await db.flushConfirmed(seed))
        let restarted = RoweDatabaseActor(directoryURL: dir)
        _ = try await restarted.loadIfPresent()
        try await restarted.verifyDurableOfflineRecord(id: d.id, owner: record.owner, revision: record.revision)
        let file = dir.appendingPathComponent("PrivateDeviceVault").appendingPathComponent(record.revision.uuidString + ".rowevault")
        try Data("corrupt fixture".utf8).write(to: file)
        await #expect(throws: (any Error).self) {
            try await restarted.verifyDurableOfflineRecord(id: d.id, owner: record.owner, revision: record.revision)
        }
        try FileManager.default.removeItem(at: file)
        await #expect(throws: (any Error).self) {
            try await restarted.verifyDurableOfflineRecord(id: d.id, owner: record.owner, revision: record.revision)
        }
        var stale = seed
        stale.privacyGeneration = 4
        stale.offlineRecords = [:]
        stale.documents = [d]
        await restarted.scheduleSave(stale, debounceNanoseconds: 0)
        #expect(await restarted.flushConfirmed(stale) == false)
        // A higher timestamp from unrelated work cannot relax an existing privacy barrier either.
        stale.privacyGeneration = 8
        #expect(await restarted.flushConfirmed(stale) == false)
        #expect(try await restarted.loadIfPresent()?.offlineRecords[d.id] != nil)
    }

    @Test func failingVaultInstallLeavesTheOriginalAndRemoteUntouched() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await restored(dir)
        let d = store.createDocument(title: "unchanged fixture")
        try await store.setupVaultPin("123456", pinLength: 6, thenLockDocId: nil)
        try Data("file, not a directory".utf8).write(to: dir.appendingPathComponent("PrivateDeviceVault"))
        await #expect(throws: (any Error).self) { try await store.makeOfflineLocked(docId: d.id, pin: "123456") }
        #expect(store.document(for: d.id)?.title == "unchanged fixture")
        #expect(store.offlineLockStatus(for: d.id) == nil)
        #expect(await store.saveLocallyForQuit())
        let restoredStore = try await restored(dir)
        #expect(restoredStore.document(for: d.id)?.title == "unchanged fixture")
    }

    @Test func accountSwitchHidesTheOpenBodyAndReturningRequiresPIN() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await restored(dir)
        let d = store.createDocument(title: "local only")
        try await store.setupVaultPin("123456", pinLength: 6, thenLockDocId: nil)
        try await store.makeOfflineLocked(docId: d.id, pin: "123456")
        try store.verifyPinAndUnlock(docId: d.id, pin: "123456")
        // Fake local identity; never sign in or contact an actual service.
        store.authSession = AuthSession(serverURL: store.serverURL, accessToken: "unused", refreshToken: "unused",
                                         user: AuthUser(id: "other", email: "", displayName: ""))
        #expect(store.document(for: d.id) == nil)
        #expect(!store.isDocumentUnlocked(d.id))
        #expect(throws: (any Error).self) { try store.verifyPinAndUnlock(docId: d.id, pin: "123456") }
        store.authSession = nil
        #expect(store.document(for: d.id)?.isLocked == true)
        #expect(!store.isDocumentUnlocked(d.id))
    }
    @Test func anotherLiveWriterCannotRestoreTheOldPINOrRetireTheNewCiphertext() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let writerA = RoweDatabaseActor(directoryURL: dir)
        var old = SeedDataFactory.makeInitialWorkspace()
        let d = RoweDocument(spaceId: old.space.id, title: "synthetic version one")
        let (key, firstPIN) = try NoteCryptoService.createVault(pin: "123456")
        var oldRecord = OfflineDocumentRecord(owner: "local", status: .deviceOnly, envelope: firstPIN,
                                               revision: UUID(), digest: Data())
        try oldRecord.reseal(d, key: key)
        old.offlineRecords[d.id] = oldRecord
        old.vaultEnvelope = firstPIN
        old.privacyGeneration = 1
        #expect(await writerA.flushConfirmed(old))

        // B loads what A committed while A and its possible delayed saves are still alive.
        let writerB = RoweDatabaseActor(directoryURL: dir)
        var updated = try #require(try await writerB.loadIfPresent())
        let freshPIN = try NoteCryptoService.wrapVaultKey(key, withPin: "5678", pinLength: 4)
        var newRecord = oldRecord
        newRecord.envelope = freshPIN
        var edited = d
        edited.title = "synthetic version two"
        try newRecord.reseal(edited, key: key)
        updated.vaultEnvelope = freshPIN
        updated.offlineRecords[d.id] = newRecord
        updated.privacyGeneration = 2
        #expect(await writerB.flushConfirmed(updated))

        // No sleeps: explicitly deliver the delayed save after rotation. A must neither
        // overwrite the wrap nor unlink B's only current media file, even if its own
        // unrelated transitions have inflated its local counter above B's.
        #expect(await writerA.flushConfirmed(old) == false)
        old.privacyGeneration = 99
        old.offlineCleanup.insert(newRecord.revision)
        #expect(await writerA.flushConfirmed(old) == false)
        #expect(await writerA.hasCommittedOfflineRevision(oldRecord.revision) == false)
        let reader = RoweDatabaseActor(directoryURL: dir)
        let onDisk = try #require(try await reader.loadIfPresent())
        let kept = try #require(onDisk.offlineRecords[d.id])
        #expect(onDisk.privacyGeneration == 2)
        #expect(kept.revision == newRecord.revision && kept.envelope.pinLength == 4)
        let openedKey = try NoteCryptoService.unwrapVaultKey(pin: "5678", envelope: kept.envelope)
        let bytes = try reader.offlineFiles.read(kept)
        #expect(try kept.open(bytes, id: d.id, key: openedKey).title == edited.title)
    }

}
