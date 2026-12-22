import Foundation
import XCTest
@testable import RoweCore

final class RoweAchievementTests: XCTestCase {
    let stamp = Date(timeIntervalSince1970: 1700000000)
    func note(_ id: String, at: Date? = nil) -> RoweDocument {
        RoweDocument(id: id, spaceId: "space", title: "A real note", createdAt: at ?? stamp)
    }

    func testFourthTierFromExistingEvidence() throws {
        var ledger = RoweAchievementLedger()
        XCTAssertEqual(Set(ledger.achievements.map(\.id)).count, 20)
        for metric in RoweAchievementLedger.metrics {
            let id = metric + ".30"
            for i in 0..<29 {
                ledger.record(metric, identity: String(i), at: stamp, now: stamp)
            }
            XCTAssertFalse(ledger.setWorn(id))
            let last = stamp.addingTimeInterval(1)
            ledger.record(metric, identity: "last", at: last, now: last)
            XCTAssertEqual(ledger.achievements.first { $0.id == id }?.unlockedAt, last)
            XCTAssertTrue(ledger.setWorn(id))
            let data = try JSONEncoder().encode(ledger)
            XCTAssertEqual(try JSONDecoder().decode(RoweAchievementLedger.self, from: data).wornAchievementID, id)
        }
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

    func testWearEligibilityMatchesTheCatalogAtEveryMilestone() {
        var ledger = RoweAchievementLedger()
        for count in 0...30 {
            if count > 0 {
                for metric in ["notes", "tasks", "pins", "classes", "habits"] {
                    ledger.record(metric, identity: String(count), at: stamp, now: stamp)
                }
            }
            for badge in ledger.achievements {
                var copy = ledger
                XCTAssertEqual(copy.setWorn(badge.id), badge.isUnlocked, badge.id)
                XCTAssertEqual(copy.wornAchievementID, badge.isUnlocked ? badge.id : nil)
            }
        }
        for id in ["", "notes.01", "Notes.1", "notes.3", "notes.1.extra", "other.1"] {
            XCTAssertFalse(ledger.setWorn(id))
        }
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
    func testRapidActionsSurviveUndoBeforeFirstFlush() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<200 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        let document = store.createDocument(title: "Tasks", openImmediately: false)
        let block = try XCTUnwrap(document.blocks.first)
        store.setTaskState(docId: document.id, blockId: block.id, state: .completed)
        store.setTaskState(docId: document.id, blockId: block.id, state: .pending)
        let day = Date()
        let habit = store.createHabit(title: "Stretch")
        store.toggleHabitCompletion(id: habit.id, on: day)
        store.toggleHabitCompletion(id: habit.id, on: day)
        let pin = store.createPin(text: "Remember this")
        store.moveDocumentToTrash(docId: pin.id)
        let klass = store.createClassDocument(title: "Art", openImmediately: false)
        store.moveDocumentToTrash(docId: klass.id)
        // No suspension or persistence flush happened between a positive action and its undo.
        for id in ["tasks.1", "habits.1", "pins.1", "classes.1"] {
            XCTAssertNotNil(store.achievements.first { $0.id == id }?.unlockedAt, id)
        }
        await store.flushPendingPersistenceNow()
        XCTAssertEqual(store.achievements.filter { $0.id.hasSuffix(".1") && $0.isUnlocked }.count, 5)
    }

    @MainActor
    func testEditingRetainedDocumentDoesNotSeedNextAccountsLedger() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<200 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        let doc = store.createDocument(title: "Account A", openImmediately: false)
        let aTask = try XCTUnwrap(doc.blocks.first)
        store.setTaskState(docId: doc.id, blockId: aTask.id, state: .completed)
        let user = AuthUser(id: "b", email: "b@example.test", displayName: "B")
        store.authSession = AuthSession(serverURL: "http://localhost:1", accessToken: "test", refreshToken: "test", user: user)
        store.updateDocumentTitle(docId: doc.id, title: "Edited without completing anything")
        await store.flushPendingPersistenceNow()
        XCTAssertFalse(store.achievements.contains(where: { $0.isUnlocked }))
        let bTask = store.insertBlock(in: doc.id, after: aTask.id)
        store.setTaskState(docId: doc.id, blockId: bTask.id, state: .completed)
        XCTAssertEqual(store.achievements.first { $0.id == "tasks.5" }?.current, 1)
        XCTAssertNil(store.achievements.first { $0.id == "notes.1" }?.unlockedAt)
        store.authSession = nil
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
