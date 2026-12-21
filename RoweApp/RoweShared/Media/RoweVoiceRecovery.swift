import Foundation
import RoweCore

/// Session-only custody of the original protected temporary file, never a second copy.
@MainActor
final class RoweVoiceRecovery {
    static let shared = RoweVoiceRecovery()
    final class Draft {
        weak var store: WorkspaceStore?
        let target: VoiceCaptureDestination, url: URL, seconds: Double, samples: [Double]
        init(store: WorkspaceStore, target: VoiceCaptureDestination, url: URL, seconds: Double, samples: [Double]) {
            self.store = store; self.target = target; self.url = url; self.seconds = seconds; self.samples = samples
        }
    }
    private var entries: [Draft] = []
    func retain(_ draft: Draft) {
        entries.removeAll { entry in
            if entry.store == nil { try? FileManager.default.removeItem(at: entry.url); return true }
            return entry.url == draft.url
        }
        entries.append(draft)
    }
    func claim(store: WorkspaceStore, editor: VoiceCaptureDestination) -> Draft? {
        guard store.voiceDestination(for: editor.documentID) == editor else { return nil }
        let available = entries.indices.filter { entries[$0].store === store && store.mayRecoverVoice(entries[$0].target) }
        guard let i = available.first(where: { entries[$0].target.documentID == editor.documentID }) ?? available.first else { return nil }
        return entries.remove(at: i)
    }
}
