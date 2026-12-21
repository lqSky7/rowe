import Foundation
import Testing
@testable import RoweCore

@Suite("Voice capture ownership")
struct VoiceCaptureDestinationTests {
    @Test @MainActor func writesOnlyAfterLiveOwnerAndDestinationValidation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<200 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        let doc = store.createDocument(title: "Recorder", openImmediately: true)
        let initial = try #require(store.voiceDestination(for: doc.id))
        func write(_ target: VoiceCaptureDestination) -> Block? {
            store.insertCapturedVoice(target, after: nil, base64: "eA==", duration: 1, samples: [0.5])
        }
        func count() -> Int { store.document(for: doc.id)?.blocks.filter { $0.kind == .audio }.count ?? 0 }
        let i = try #require(store.documents.firstIndex(where: { $0.id == doc.id }))
        await Task.yield()
        store.documents[i].isTrashed = true
        #expect(write(initial) == nil && count() == 0)
        store.documents[i].isTrashed = false
        store.documents[i].isLocked = true
        #expect(!store.mayRecoverVoice(initial))
        #expect(write(initial) == nil && count() == 0)
        store.documents[i].isLocked = false
        store.navigate(to: .allDocs)
        #expect(write(initial) == nil && count() == 0)
        store.navigate(to: .document(doc.id))
        let oldServer = store.serverURL
        store.serverURL = "https://test.invalid"
        #expect(!store.mayRecoverVoice(initial))
        #expect(write(initial) == nil && count() == 0)
        store.serverURL = oldServer
        #expect(write(initial) == nil && count() == 0)
        let fresh = try #require(store.renewVoiceDestination(initial, editorID: doc.id))
        store.authSession = AuthSession(serverURL: "https://account.invalid", accessToken: "test",
            refreshToken: "test", user: .init(id: "B", email: "", displayName: "B"))
        #expect(!store.mayRecoverVoice(fresh))
        #expect(write(fresh) == nil && count() == 0)
        store.authSession = nil
        #expect(write(fresh) == nil && count() == 0)
        #expect(store.renewVoiceDestination(initial, editorID: "different") == nil)
        let retry = try #require(store.renewVoiceDestination(initial, editorID: doc.id))
        #expect(write(retry) != nil && count() == 1)
    }
}
