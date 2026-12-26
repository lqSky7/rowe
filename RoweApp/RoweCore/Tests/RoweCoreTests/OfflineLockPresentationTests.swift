import Foundation
import Testing
@testable import RoweCore

@MainActor
@Suite("No previews for locked notes")
struct OfflineLockPresentationTests {
    private func fixture() async throws -> (WorkspaceStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)
        return (store, dir)
    }

    @Test func redactedCardUsesAllowlistEvenWithPlaintextInMemory() throws {
        var doc = RoweDocument(id: "doc", spaceId: "test", title: "secret-title",
                               blocks: [Block(documentId: "doc", content: "secret-body")],
                               tags: ["secret-tag"], isLocked: true, encryptedPayload: "secret-cipher",
                               authorName: "secret-author", publishedURL: "secret-link")
        doc.style.coverImageName = "secret-cover"
        doc.style.customBackdropBase64 = "secret-image"
        let result = doc.lockedPresentationCard
        let text = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(!text.contains("secret-"))
        #expect(result.id == doc.id && result.isLocked)
        #expect(result.title == "Locked Document" && result.blocks.isEmpty)
    }

    @Test func warmedCardsAndStaleSearchHitsAreRedactedOnConversionAndTemporarilyUnlocking() async throws {
        let (s, dir) = try await fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = s.createDocument(title: "synthetic-title")
        _ = s.documentCards
        let hit = GlobalSearchHit(id: "hit", kind: .document(documentId: doc.id), title: doc.title, subtitle: "synthetic-body",
                                  depthTier: .currentView, scopeLabel: "", score: 1)
        #expect(s.allowsSearchHit(hit))
        try await s.makeOfflineLocked(docId: doc.id, pin: "1234")
        #expect(!s.allowsSearchHit(hit))
        try await s.verifyPinAndUnlockForPresentation(docId: doc.id, pin: "1234")
        #expect(s.offlinePinLength(for: doc.id) == 4)
        #expect(s.editorPresentation(for: try #require(s.document(for: doc.id))).title == doc.title)
        #expect(s.documentCards.first(where: { $0.id == doc.id })?.title == "Locked Document")
        #expect(!s.allowsSearchHit(hit))
        s.sealOfflineDocumentsForPrivacy()
        #expect(s.editorPresentation(for: doc).title == "Locked Document")
    }

    @Test func consentDoesNotFollowAnEndpointChangeOrSurviveRelock() async throws {
        let (s, dir) = try await fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = s.createDocument(title: "synthetic-delete-target")
        s.requestOfflineLock(for: doc.id)
        let old = try #require(s.offlineLockRequest)
        #expect(s.isCurrentOfflineLockRequest(old))
        let original = s.serverURL
        s.serverURL = "https://example.invalid"
        s.serverURL = original
        #expect(!s.isCurrentOfflineLockRequest(old))
        s.offlineLockRequest = nil
        #expect(!s.canMakeOfflineLocked(docId: doc.id))
        do {
            try await s.makeOfflineLocked(docId: doc.id, pin: "123456")
            Issue.record("Conversion must not regain eligibility after the endpoint changes")
        } catch OfflineLockError.ineligible { }
        let fresh = s.createDocument(title: "fresh-synthetic-delete-target")
        s.requestOfflineLock(for: fresh.id, action: .deleteLocal)
        #expect(s.offlineLockRequest == nil)
        try await s.makeOfflineLocked(docId: fresh.id, pin: "123456")
        s.requestOfflineLock(for: fresh.id, action: .deleteLocal)
        #expect(s.offlineLockRequest == nil)
        try await s.verifyPinAndUnlockForPresentation(docId: fresh.id, pin: "123456")
        s.requestOfflineLock(for: fresh.id, action: .deleteLocal)
        let deletion = try #require(s.offlineLockRequest)
        #expect(s.isCurrentOfflineLockRequest(deletion))
        s.sealOfflineDocumentsForPrivacy()
        #expect(!s.isCurrentOfflineLockRequest(deletion))
        #expect(s.document(for: fresh.id) != nil)
    }
}
