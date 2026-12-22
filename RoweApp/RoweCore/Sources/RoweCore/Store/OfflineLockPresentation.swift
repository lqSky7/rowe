import Foundation

/// Short-lived consent scoped to the account/endpoint and this exact presentation.
public struct OfflineLockRequest: Identifiable, Equatable, Sendable {
    public enum Action: Equatable, Sendable { case convert, deleteLocal }
    public let id: UUID
    public let documentID: String
    public let action: Action
    public let ownerGeneration: UInt64
    public let pinLength: Int?
}

public extension RoweDocument {
    /// Construct by allowlist. A newly added document field must never accidentally become a preview.
    var lockedPresentationCard: Self {
        Self(id: id, spaceId: spaceId, folderId: folderId, title: "Locked Document",
             isStarred: isStarred, isClassDocument: isClassDocument, isTrashed: isTrashed,
             isLocked: true, authorName: "", createdAt: createdAt, updatedAt: updatedAt,
             lastViewedAt: lastViewedAt, sortOrder: sortOrder, parentDocumentId: parentDocumentId)
    }
}

public extension WorkspaceStore {
    func documentAllowsPreview(_ id: String) -> Bool {
        guard !privacyExcludedDocumentIDs.contains(id) else { return false }
        guard let doc = document(for: id) else { return true } // A shared item need not have a local copy.
        return !doc.isLocked && doc.encryptedPayload == nil
    }

    func cardPresentation(for doc: RoweDocument) -> RoweDocument {
        doc.isLocked || doc.encryptedPayload != nil || !documentAllowsPreview(doc.id) ? doc.lockedPresentationCard : doc
    }

    func editorPresentation(for doc: RoweDocument) -> RoweDocument {
        !documentAllowsPreview(doc.id) && !unlockedDocumentIds.contains(doc.id) ? doc.lockedPresentationCard : doc
    }

    var sharedDocumentPreviews: [SharedDocumentItem] {
        sharedDocuments.filter { documentAllowsPreview($0.id) && ($0.documentId.map(documentAllowsPreview) ?? true) }
    }

    func allowsSearchHit(_ hit: GlobalSearchHit) -> Bool {
        switch hit.kind {
        case .document(let id), .block(let id, _), .task(let id, _), .pin(let id), .habit(let id):
            return document(for: id) != nil && documentAllowsPreview(id)
        case .sharedDocument(let id):
            return sharedDocumentPreviews.contains { $0.id == id }
        case .tag(let name):
            return documents.contains { $0.tags.contains(name) && !$0.isTrashed && documentAllowsPreview($0.id) }
        default:
            return true
        }
    }

    func requestOfflineLock(for id: String, action: OfflineLockRequest.Action = .convert) {
        guard offlineLockRequest == nil, pinPromptRequest == nil else { return }
        let req = OfflineLockRequest(id: UUID(), documentID: id, action: action,
                                     ownerGeneration: voiceOwnerGeneration,
                                     pinLength: offlinePinLength(for: id) ?? vaultEnvelope?.pinLength)
        guard offlineActionAvailable(req) else { return }
        offlineLockRequest = req
    }

    private func offlineActionAvailable(_ req: OfflineLockRequest) -> Bool {
        switch req.action {
        case .convert: return canMakeOfflineLocked(docId: req.documentID)
        case .deleteLocal:
            return offlineLockStatus(for: req.documentID) == .deviceOnly && unlockedDocumentIds.contains(req.documentID)
        }
    }

    func isCurrentOfflineLockRequest(_ req: OfflineLockRequest) -> Bool {
        req == offlineLockRequest && req.ownerGeneration == voiceOwnerGeneration &&
        req.pinLength == (offlinePinLength(for: req.documentID) ?? vaultEnvelope?.pinLength) && offlineActionAvailable(req)
    }
}
