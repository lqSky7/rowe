import Foundation
import Testing
@testable import RoweCore

@Suite("Class Document Conflict-Free Merge Tests")
struct ClassSyncMergeTests {
    @Test("Merges concurrent class edits from two devices without duplicating daily page breaks or captions")
    @MainActor
    func mergesConcurrentClassNotesAndDeduplicatesStamps() {
        let docId = "class-bcse203e"
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let t1 = t0.addingTimeInterval(30)
        let t2 = t0.addingTimeInterval(60)

        let sharedId = "blk-shared"
        let localBlocks: [Block] = [
            Block(id: "cap-local", documentId: docId, kind: .text, content: "Dec 5, 2026", textStyle: .caption, color: .gray, updatedAt: t0),
            Block(id: sharedId, documentId: docId, kind: .text, content: "DOM events old", updatedAt: t0),
            Block(id: "brk-local", documentId: docId, kind: .line, content: "---", separatorStyle: .pageBreak, updatedAt: t1),
            Block(id: "note-local", documentId: docId, kind: .text, content: "Local lecture note", updatedAt: t1),
            Block(id: "empty-local", documentId: docId, kind: .text, content: "", updatedAt: t1)
        ]

        let remoteBlocks: [Block] = [
            Block(id: "cap-remote", documentId: docId, kind: .text, content: "Dec 5, 2026", textStyle: .caption, color: .gray, updatedAt: t0),
            Block(id: sharedId, documentId: docId, kind: .text, content: "DOM events updated", updatedAt: t2),
            Block(id: "brk-remote", documentId: docId, kind: .line, content: "---", separatorStyle: .pageBreak, updatedAt: t2),
            Block(id: "note-remote", documentId: docId, kind: .text, content: "Remote lecture note", updatedAt: t2)
        ]

        let merged = WorkspaceStore.mergeClassBlocks(
            local: localBlocks,
            remote: remoteBlocks,
            documentId: docId,
            remoteIsNewer: true
        )

        #expect(merged.first(where: { $0.id == sharedId })?.content == "DOM events updated")
        #expect(merged.contains(where: { $0.id == "note-remote" && $0.content == "Remote lecture note" }))
        #expect(merged.contains(where: { $0.id == "note-local" && $0.content == "Local lecture note" }))
        #expect(!merged.contains(where: { $0.id == "empty-local" }))
        #expect(merged.filter { $0.kind == .line && $0.separatorStyle == .pageBreak }.count == 1)
        #expect(merged.filter { $0.content == "Dec 5, 2026" }.count == 1)
    }
}
