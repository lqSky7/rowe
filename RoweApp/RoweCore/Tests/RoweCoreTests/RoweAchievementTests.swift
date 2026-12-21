import Foundation
import XCTest
@testable import RoweCore

final class RoweAchievementTests: XCTestCase {
    let stamp = Date(timeIntervalSince1970: 1700000000)
    func note(_ id: String, at: Date? = nil) -> RoweDocument {
        RoweDocument(id: id, spaceId: "space", title: "A real note", createdAt: at ?? stamp)
    }

    func testStableProgressAndEarliestEarnedDateAfterMerge() throws {
        var a = RoweAchievementLedger()
        var b = RoweAchievementLedger()
        for i in 0..<5 {
            let document = note("doc-\(i)", at: stamp.addingTimeInterval(Double(i)))
            if i < 3 { a.observe(document) }
            if i >= 2 { b.observe(document) }
        }
        var reverse = b
        reverse.merge(a)
        a.merge(b)
        a.merge(b)
        XCTAssertEqual(a, reverse)
        let item = try XCTUnwrap(a.achievements.first { $0.id == "notes.5" })
        XCTAssertEqual(item.current, 5)
        XCTAssertEqual(item.unlockedAt, stamp.addingTimeInterval(4))
        let json = try JSONEncoder().encode(a)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("A real note"))
        XCTAssertEqual(try JSONDecoder().decode(RoweAchievementLedger.self, from: json), a)
    }

    func testHiddenLockedEmptyAndTrashedNotesDoNotAward() {
        var ledger = RoweAchievementLedger()
        var doc = note("locked")
        doc.isLocked = true
        ledger.observe(doc)
        doc.isLocked = false
        doc.isTrashed = true
        ledger.observe(doc)
        ledger.observe(note(RoweDocument.preferencesDocumentId))
        doc.isTrashed = false
        doc.title = " "
        ledger.observe(doc)
        XCTAssertTrue(ledger.evidence.isEmpty)
    }

    func testMovingOrRetogglingTaskDoesNotDoubleCount() {
        var ledger = RoweAchievementLedger()
        var doc = note("tasks-day-2026-12-21")
        doc.blocks = [Block(id: "task", documentId: doc.id, content: "Complete", listStyle: .todo,
                            task: TaskMetadata(state: .completed, checkedDate: stamp))]
        ledger.observe(doc)
        doc.id = "tasks-day-2026-12-22"
        ledger.observe(doc)
        doc.blocks[0].task?.state = .pending
        ledger.observe(doc)
        XCTAssertEqual(ledger.evidence["tasks"]?.count, 1)
        XCTAssertNil(ledger.evidence["notes"])
    }

    func testWornSelectionRequiresAwardAndRemovalWinsOverStaleDevice() {
        var a = RoweAchievementLedger()
        XCTAssertFalse(a.setWorn("notes.1"))
        a.observe(note("one"))
        XCTAssertTrue(a.setWorn("notes.1", now: stamp))
        var b = a
        XCTAssertTrue(b.setWorn(nil, now: stamp.addingTimeInterval(1)))
        b.merge(a)
        a.merge(b)
        XCTAssertNil(a.wornAchievementID)
        XCTAssertEqual(a, b)
    }

    @MainActor
    func testOfflineUnlockAndWornBadgeSurviveRelaunchWithoutReplay() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<200 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.hasLoadedFromDisk)
        let note = store.createDocument(title: "My note", openImmediately: false)
        await store.flushPendingPersistenceNow()
        XCTAssertTrue(store.achievements.first { $0.id == "notes.1" }?.isUnlocked == true)
        store.setWornAchievement("notes.1")
        store.moveDocumentToTrash(docId: note.id)
        await store.flushPendingPersistenceNow()
        XCTAssertEqual(store.wornAchievementID, "notes.1")

        let restored = WorkspaceStore(directoryURL: dir)
        for _ in 0..<200 where !restored.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(restored.wornAchievementID, "notes.1")
        XCTAssertNil(restored.latestAchievementUnlock)
        XCTAssertEqual(restored.achievements, store.achievements)

        // Signing in doesn't inherit previously authenticated or offline evidence.
        let user = AuthUser(id: "other", email: "other@example.test", displayName: "Other")
        restored.authSession = AuthSession(serverURL: "http://localhost:1", accessToken: "test",
                                           refreshToken: "test", user: user)
        XCTAssertNil(restored.wornAchievementID)
        XCTAssertFalse(restored.achievements.contains(where: { $0.isUnlocked }))
        restored.authSession = nil
        XCTAssertEqual(restored.wornAchievementID, "notes.1")
    }
}
