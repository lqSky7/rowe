import Foundation
import Testing
@testable import RoweCore

@MainActor
struct SyncServerSelectionTests {
    @Test func acceptsOnlyHTTPSBaseAddresses() {
        #expect(WorkspaceStore.validatedSyncServer(" notes.example.com:8443/rowe/ ") == "https://notes.example.com:8443/rowe")
        for raw in ["", "https://", "http://example.org", "https://a:b@example.org",
                    "https://example.org?token=test", "file:///tmp/file", "bad url", "https://example.org/#info",
                    "https://example.org/../api", "https://example.org:99999", "https://example.org\\evil"] {
            #expect(WorkspaceStore.validatedSyncServer(raw) == nil, "Accepted invalid server address")
        }
    }

    @Test func selectionKeepsLocalDocumentsAndRequiresSignOut() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)
        let original = store.serverURL
        let ids = store.documents.map(\.id)
        store.authSession = AuthSession(serverURL: original, accessToken: "test", refreshToken: "test",
                                        user: .init(id: "fixture", email: "", displayName: "Test"))
        let attempted = await store.selectSyncServer("https://notes.example.org")
        #expect(!attempted && store.serverURL == original && store.authSession?.serverURL == original)
        store.authSession = nil
        let changed = await store.selectSyncServer("notes.example.org/")
        try #require(changed)
        #expect(store.serverURL == "https://notes.example.org")
        #expect(store.documents.map(\.id) == ids)
        let snapshot = try await RoweDatabaseActor(directoryURL: dir).loadIfPresent()
        #expect(snapshot?.serverURL == store.serverURL)
        #expect(snapshot?.authSession == nil)
        let reset = await store.selectSyncServer(WorkspaceStore.defaultServerURL)
        #expect(reset && store.serverURL == WorkspaceStore.defaultServerURL)
    }
}
