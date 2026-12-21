import Foundation

/// In-process ownership of one recorder presentation. Not serialized or synced.
public struct VoiceCaptureDestination: Equatable, Sendable {
    let workspace: ObjectIdentifier
    let user: String?
    let server: String
    let authServer: String?
    let generation: UInt64
    public let documentID: String
    let created: Date
    let wasLocked: Bool
    let tab: String
}

public extension WorkspaceStore {
    func voiceDestination(for id: String) -> VoiceCaptureDestination? {
        guard currentDestination == .document(id), let doc = document(for: id),
              !doc.isTrashed, !doc.isHiddenPreferencesDocument, isDocumentUnlocked(id) else { return nil }
        return VoiceCaptureDestination(workspace: ObjectIdentifier(self), user: authSession?.user.id, server: serverURL,
            authServer: authSession?.serverURL, generation: voiceOwnerGeneration, documentID: id,
            created: doc.createdAt, wasLocked: doc.isLocked, tab: activeTabId)
    }

    /// Even the presence of a protected take is private until its original is unlocked.
    func mayRecoverVoice(_ target: VoiceCaptureDestination) -> Bool {
        guard target.workspace == ObjectIdentifier(self), target.server == serverURL,
              target.user == authSession?.user.id, target.authServer == authSession?.serverURL else { return false }
        guard let doc = document(for: target.documentID) else { return !target.wasLocked }
        guard doc.createdAt == target.created else { return false }
        return !(target.wasLocked || doc.isLocked) || (!doc.isTrashed && isDocumentUnlocked(doc.id))
    }

    func renewVoiceDestination(_ target: VoiceCaptureDestination, editorID: String) -> VoiceCaptureDestination? {
        guard editorID == target.documentID, mayRecoverVoice(target),
              let live = voiceDestination(for: editorID), live.created == target.created else { return nil }
        return live
    }

    /// Check and insert within one MainActor call. A returned block is not proof of
    /// authorization, so perform every check before touching the store.
    func insertCapturedVoice(_ target: VoiceCaptureDestination, after blockID: String?,
                             base64: String, duration: Double, samples: [Double]) -> Block? {
        guard voiceDestination(for: target.documentID) == target else { return nil }
        return insertVoiceBlock(in: target.documentID, after: blockID, audioBase64: base64,
                                durationSeconds: duration, waveformSamples: samples)
    }
}
