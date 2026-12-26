import Foundation
import Testing
@testable import RoweCore

@MainActor
@Suite("Local workspace restoration and document escape")
struct WorkspaceRelaunchTests {
    private func awaitRestore(_ store: WorkspaceStore) async throws {
        for _ in 0..<500 where !store.hasLoadedFromDisk && !store.workspaceLoadFailed {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(store.hasLoadedFromDisk || store.workspaceLoadFailed)
    }

    @Test func restoresAllPreferencesAndProvidesBackForALegacyLockedTab() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var seed = SeedDataFactory.makeInitialWorkspace()
        let folder = Folder(spaceId: seed.space.id, name: "Work")
        let doc = RoweDocument(spaceId: seed.space.id, folderId: folder.id, title: "Locked", isLocked: true)
        let deleted = RoweDocument(spaceId: seed.space.id, title: "Deleted", isTrashed: true)
        seed.folders = [folder]
        seed.documents = [doc, deleted]
        seed.settings.hasCompletedOnboarding = true
        seed.settings.reduceAnimations = true
        seed.settings.hideClassesTab = true
        seed.settings.hideCalendarTab = true
        seed.settings.macOSUIScale = 1.29
        seed.settings.appearanceMode = .dark
        seed.settings.enableHaptics = false
        // Older installed versions have no documentReturnDestination field.
        let legacyData = Data(#"{"id":"chosen","destination":{"document":{"_0":"DOC"}}}"#.replacingOccurrences(of: "DOC", with: doc.id).utf8)
        let tab = try JSONDecoder().decode(BrowserTab.self, from: legacyData)
        #expect(tab.documentReturnDestination == nil)
        seed.savedTabs = [tab, .init(destination: .document(deleted.id)), .init(destination: .folder("removed"))]
        seed.savedActiveTabId = tab.id
        seed.savedLeftSidebarVisible = false
        await RoweDatabaseActor(directoryURL: dir).flushNow(seed)

        let store = WorkspaceStore(directoryURL: dir)
        #expect(!store.hasLoadedFromDisk)
        // Rapid backgrounding before bootstrap must never overwrite local state with seeds.
        store.flushPendingSyncImmediately()
        await store.flushPendingPersistenceNow()
        try await awaitRestore(store)
        #expect(store.hasLoadedFromDisk && !store.workspaceLoadFailed)
        #expect(store.settings == seed.settings)
        #expect(store.currentDestination == .document(doc.id))
        #expect(store.tabs.map(\.destination) == [.document(doc.id), .allDocs, .allDocs])
        #expect(!store.isLeftSidebarVisible && !store.isDocumentUnlocked(doc.id))
        #expect(store.canGoBack)
        store.goBack()
        #expect(store.currentDestination == .folder(folder.id))
        store.goForward()
        #expect(store.currentDestination == .document(doc.id))
        #expect(!store.isDocumentUnlocked(doc.id))
    }

    @Test func tabSwitchAndRelaunchKeepActualSourceAndIndependentHistory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        store.navigate(to: .tasks)
        let doc = store.createDocument(title: "A real note")
        let originalTab = store.activeTabId
        store.openNewTab(destination: .calendar)
        store.navigate(to: .settings)
        store.switchToTab(index: 0)
        #expect(store.activeTabId == originalTab)
        store.goBack()
        #expect(store.currentDestination == .tasks)
        store.goForward()
        #expect(store.currentDestination == .document(doc.id))
        await store.flushPendingPersistenceNow()

        let relaunched = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(relaunched)
        #expect(relaunched.currentDestination == .document(doc.id))
        relaunched.goBack()
        #expect(relaunched.currentDestination == .tasks)
        relaunched.switchToTab(index: 1)
        #expect(relaunched.currentDestination == .settings)
        relaunched.closeTab(id: relaunched.activeTabId)
        #expect(relaunched.currentDestination == .tasks)
    }

    @Test func unknownOrMalformedTabCannotInvalidateUnrelatedWorkspaceData() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = RoweDatabaseActor(directoryURL: dir)
        var seed = SeedDataFactory.makeInitialWorkspace()
        seed.space.name = "My original workspace"
        seed.savedActiveTabId = "keep-me"
        await db.flushNow(seed)
        let path = dir.appendingPathComponent("workspace.json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        object["savedTabs"] = [
            ["id": "keep-me", "destination": ["settings": [:]]],
            ["id": "keep-me", "destination": ["futureView": ["query": "test"]]],
            NSNull()
        ] as [Any]
        object["savedLeftSidebarVisible"] = "not a boolean"
        try JSONSerialization.data(withJSONObject: object).write(to: path, options: .atomic)
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        #expect(store.hasLoadedFromDisk)
        #expect(store.space.name == "My original workspace")
        #expect(store.currentDestination == .settings)
        #expect(store.tabs.map(\.destination) == [.settings, .allDocs, .allDocs])
        #expect(Set(store.tabs.map(\.id)).count == 3)
    }

    @Test func immediateBackAndQuitFlushFirstTypedTextAndLatestSettings() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        let note = store.createDocument()
        let block = try #require(note.blocks.first)
        store.pendingTextFlushHandler = { [weak store] in
            store?.pendingTextFlushHandler = nil
            store?.updateBlock(in: note.id, blockId: block.id) { $0.content = "First keystrokes" }
        }
        store.goBack() // no keystroke debounce and no onDisappear have fired yet
        #expect(store.document(for: note.id)?.blocks.first?.content == "First keystrokes")
        store.updateSettings { $0.macOSUIScale = 1.21 }
        #expect(await store.saveLocallyForQuit())
        let next = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(next)
        #expect(next.settings.macOSUIScale == 1.21)
        #expect(next.document(for: note.id)?.blocks.first?.content == "First keystrokes")
    }

    @Test func quitCannotSucceedWhenAtomicWriteFails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        let path = dir.appendingPathComponent("workspace.json")
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        try Data([1]).write(to: path.appendingPathComponent("keep"))
        #expect(await store.saveLocallyForQuit() == false)
    }

    @Test func damagedSnapshotIsNotANewInstallAndRetryRecovers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("workspace.json")
        let original = Data("{incomplete".utf8)
        try original.write(to: path)
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        #expect(store.workspaceLoadFailed && !store.hasLoadedFromDisk)
        store.flushPendingSyncImmediately()
        await store.flushPendingPersistenceNow()
        #expect(try Data(contentsOf: path) == original)
        var repaired = SeedDataFactory.makeInitialWorkspace()
        repaired.space.name = "Recovered"
        await RoweDatabaseActor(directoryURL: dir).flushNow(repaired)
        store.retryWorkspaceLoad()
        try await awaitRestore(store)
        #expect(!store.workspaceLoadFailed && store.hasLoadedFromDisk)
        #expect(store.space.name == "Recovered")
    }

    @Test func navigationDoesNotRewriteDocuments() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        try await awaitRestore(store)
        let doc = store.createDocument(title: "Content stays out of navigation")
        await store.flushPendingPersistenceNow()
        let file = dir.appendingPathComponent("workspace.json")
        let navigation = dir.appendingPathComponent("navigation.json")
        let before = try Data(contentsOf: file)
        let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
        store.navigate(to: .calendar)
        store.toggleLeftSidebar()
        store.updateSettings { $0.allDocsViewStyleRaw = "list" }
        store.updateSettings { $0.allDocsSortOrderRaw = AllDocsSortOrder.titleAsc.rawValue }
        store.openNewTab(destination: .document(doc.id))
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: navigation.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let bytes = try Data(contentsOf: navigation)
        print("[PERF] Navigation bytes \(bytes.count)")
        #expect(bytes.count < 4096)
        let after = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
        #expect(inode != nil && inode == after)
        #expect(!String(decoding: bytes, as: UTF8.self).contains(doc.title))
        #expect(try Data(contentsOf: file) == before)
        let restored = try #require(await RoweDatabaseActor(directoryURL: dir).load())
        #expect(restored.savedTabs == store.tabs)
        #expect(restored.savedActiveTabId == store.activeTabId)
        #expect(restored.savedLeftSidebarVisible == store.isLeftSidebarVisible)
        #expect(restored.settings.allDocsViewStyleRaw == "list")
        #expect(restored.settings.allDocsSortOrderRaw == AllDocsSortOrder.titleAsc.rawValue)
        try Data("broken".utf8).write(to: navigation, options: .atomic)
        let fallback = try #require(await RoweDatabaseActor(directoryURL: dir).load())
        #expect(fallback.documents.contains { $0.id == doc.id })
    }

    @Test func olderCheckpointPreservesNewerSession() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = RoweDatabaseActor(directoryURL: dir)
        var seed = SeedDataFactory.makeInitialWorkspace()
        let note = RoweDocument(spaceId: seed.space.id, title: "Note")
        seed.documents = [note]
        await db.flushNow(seed)
        let tab = BrowserTab(destination: .tasks)
        let date = Date(timeIntervalSince1970: 1900000000)
        let nav = WorkspaceNavigation(spaceID: seed.space.id, revision: 2, tabs: [tab],
            activeTabID: tab.id, sidebar: false, style: "gallery", stacked: false, viewed: [note.id: date])
        try await db.saveNavigation(nav)
        let next = RoweDatabaseActor(directoryURL: dir)
        _ = try await next.loadIfPresent()
        try await next.saveNavigation(.init(spaceID: seed.space.id, revision: 3, tabs: [tab],
            activeTabID: tab.id, sidebar: true, style: "list", stacked: false, viewed: [:]))
        await next.flushNow(seed)
        try await next.saveNavigation(nav)
        let restored = try #require(await RoweDatabaseActor(directoryURL: dir).load())
        #expect(restored.savedTabs == [tab])
        #expect(restored.savedLeftSidebarVisible == true)
        #expect(restored.documents.first?.lastViewedAt == date)
        #expect(restored.settings.allDocsViewStyleRaw == "list")
    }

    @Test func canonicalAndLegacyTimestampCompatibility() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = RoweDatabaseActor(directoryURL: dir)
        var seed = SeedDataFactory.makeInitialWorkspace()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for ms in 0..<1000 {
            let timestamp = String(format: "2026-12-24T00:00:00.%03dZ", ms)
            seed.lastServerUpdatedAtByDoc[String(ms)] = formatter.date(from: timestamp)
        }
        await db.flushNow(seed)
        let file = dir.appendingPathComponent("workspace.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var dates = try #require(json["lastServerUpdatedAtByDoc"] as? [String: String])
        dates["legacy"] = "2026-12-24T05:30:00+05:30"
        json["lastServerUpdatedAtByDoc"] = dates
        try JSONSerialization.data(withJSONObject: json).write(to: file, options: .atomic)
        seed.lastServerUpdatedAtByDoc["legacy"] = seed.lastServerUpdatedAtByDoc["0"]
        let restored = try #require(await db.load())
        #expect(restored.lastServerUpdatedAtByDoc == seed.lastServerUpdatedAtByDoc)
    }
}
