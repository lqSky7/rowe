import Foundation
import Testing
@testable import RoweCore

@Suite("Markdown & Rich HTML Paste")
struct MarkdownPasteTests {

    @Test("Raw Markdown paste parses headings, bold, inline code, fenced code blocks, lists, and skips blank gaps")
    @MainActor
    func testRawMarkdownPasteNoBlankGaps() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-md-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let doc = store.createDocument(title: "Sync Notes", openImmediately: false)
        let firstBlockId = doc.blocks[0].id

        let markdown = """
        ### Client > Mutation & Fast Debounce

        Every task edit writes to `tasks-day-YYYY-MM-DD` and bumps **dirtyDocumentVersions**.

        **Related snippet — `WorkspaceStore.swift`:**

        ```swift
        private func persistAndReindex(_ doc: RoweDocument, fastSync: Bool = false) {
            dirtyDocumentIds.insert(doc.id)
            dirtyDocumentVersions[doc.id, default: 0] &+= 1
        }
        ```

        - **What was wrong:** `fastSync` waited 400ms before pushing.
          - Sub-detail with *italic* and [link](https://example.com).
        """

        store.pasteContent(in: doc.id, blockId: firstBlockId, atUTF16Offset: 0, text: markdown, html: nil)

        let updatedDoc = store.documents.first(where: { $0.id == doc.id })!
        let blocks = updatedDoc.blocks

        // Must produce 6 structured blocks with ZERO blank empty-string gap blocks
        #expect(blocks.count == 6)
        #expect(blocks.allSatisfy { !$0.content.isEmpty || $0.kind == .line || $0.kind == .table })

        #expect(blocks[0].textStyle == .heading)
        #expect(blocks[0].content == "Client > Mutation & Fast Debounce")

        #expect(blocks[1].textStyle == .body)
        #expect(blocks[1].content == "Every task edit writes to tasks-day-YYYY-MM-DD and bumps dirtyDocumentVersions.")
        #expect(blocks[1].runs.contains(where: { $0.isCode }))
        #expect(blocks[1].runs.contains(where: { $0.isBold }))

        #expect(blocks[2].content == "Related snippet — WorkspaceStore.swift:")
        #expect(blocks[2].runs.contains(where: { $0.isBold && $0.isCode }))

        #expect(blocks[3].kind == .code)
        #expect(blocks[3].codeLanguage == "swift")
        #expect(blocks[3].content.contains("private func persistAndReindex"))
        #expect(!blocks[3].content.contains("\n\n"))

        #expect(blocks[4].listStyle == .bullet)
        #expect(blocks[4].indentLevel == 0)
        #expect(blocks[4].runs.contains(where: { $0.isBold }))
        #expect(blocks[4].runs.contains(where: { $0.isCode }))

        #expect(blocks[5].listStyle == .bullet)
        #expect(blocks[5].indentLevel == 1)
        #expect(blocks[5].runs.contains(where: { $0.isItalic }))
        #expect(blocks[5].runs.contains(where: { $0.linkURL == "https://example.com" }))
    }

    @Test("Rich HTML clipboard paste (Gemini/browser style) preserves bold, inline code, code blocks, nested lists, and tables")
    @MainActor
    func testRichHTMLClipboardPaste() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-html-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let doc = store.createDocument(title: "HTML Paste", openImmediately: false)
        let firstBlockId = doc.blocks[0].id

        let html = """
        <html><body>
        <h3>Client &gt; Outbound Sync</h3>
        <p>Every task edit writes to <code>tasks-day-YYYY-MM-DD</code> and bumps <strong>dirtyDocumentVersions</strong>.</p>
        <p><strong>Related snippet &mdash; <code>WorkspaceStore.swift</code>:</strong></p>
        <div class="code-card">
          <button>Copy code</button>
          <pre><code class="language-swift">private func persistAndReindex(_ doc: RoweDocument) {
            dirtyDocumentIds.insert(doc.id)
        }</code></pre>
        </div>
        <ul>
          <li><strong>What was wrong:</strong> <code>fastSync</code> previously waited 400ms.
            <ul>
              <li>Fixed by dropping debounce to <em>80ms</em>.</li>
            </ul>
          </li>
        </ul>
        <table>
          <thead><tr><th>Layer</th><th>Fix</th></tr></thead>
          <tbody><tr><td>Client</td><td>Unbuffered SSE</td></tr></tbody>
        </table>
        </body></html>
        """

        // Plain text fallback deliberately has NO markdown markers (just like copying from a browser!)
        let strippedPlain = "Client > Outbound Sync\n\nEvery task edit writes to tasks-day-YYYY-MM-DD..."

        store.pasteContent(in: doc.id, blockId: firstBlockId, atUTF16Offset: 0, text: strippedPlain, html: html)

        let blocks = store.documents.first(where: { $0.id == doc.id })!.blocks
        #expect(blocks.count == 7)

        #expect(blocks[0].textStyle == .heading)
        #expect(blocks[0].content == "Client > Outbound Sync")

        #expect(blocks[1].runs.contains(where: { $0.isCode }))
        #expect(blocks[1].runs.contains(where: { $0.isBold }))

        #expect(blocks[2].content == "Related snippet — WorkspaceStore.swift:")
        #expect(blocks[2].runs.contains(where: { $0.isBold }))
        #expect(blocks[2].runs.contains(where: { $0.isCode }))

        #expect(blocks[3].kind == .code)
        #expect(blocks[3].codeLanguage == "swift")
        #expect(!blocks[3].content.contains("Copy code"))
        #expect(blocks[3].content.contains("dirtyDocumentIds.insert(doc.id)"))

        #expect(blocks[4].listStyle == .bullet)
        #expect(blocks[4].indentLevel == 0)
        #expect(blocks[4].runs.contains(where: { $0.isBold }))
        #expect(blocks[4].runs.contains(where: { $0.isCode }))

        #expect(blocks[5].listStyle == .bullet)
        #expect(blocks[5].indentLevel == 1)
        #expect(blocks[5].runs.contains(where: { $0.isItalic }))

        #expect(blocks[6].kind == .table)
        #expect(blocks[6].tableData?.rowCount == 2)
        #expect(blocks[6].tableData?.columnCount == 2)
        #expect(blocks[6].tableData?.cells[0][0].rawContent == "Layer")
        #expect(blocks[6].tableData?.cells[1][1].rawContent == "Unbuffered SSE")
    }

    @Test("Unicode bullets (• and ◦) parse into indented bullet blocks without raw glyphs")
    func testUnicodeBulletsParsing() {
        let input = """
        • Top level bullet
        ◦ Nested hollow bullet
        """
        let (_, blocks) = MarkdownBlockParser.parseBlocks(from: input, documentId: "doc-1")
        #expect(blocks.count == 2)
        #expect(blocks[0].listStyle == .bullet)
        #expect(blocks[0].indentLevel == 0)
        #expect(blocks[0].content == "Top level bullet")
        #expect(blocks[1].listStyle == .bullet)
        #expect(blocks[1].indentLevel == 1)
        #expect(blocks[1].content == "Nested hollow bullet")
    }

    @Test("Single-line Markdown paste replaces selection and preserves surrounding head/tail text and runs")
    @MainActor
    func testSingleLineSelectionReplacementAndUndo() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-sel-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let doc = store.createDocument(title: "Inline", openImmediately: false)
        let bid = doc.blocks[0].id
        store.updateBlock(in: doc.id, blockId: bid) { $0.content = "Check OLD here" }

        // Select "OLD" (offset 6, length 3) and paste "**fastSync** (`80ms`)"
        store.pasteContent(
            in: doc.id,
            blockId: bid,
            atUTF16Offset: 6,
            selectionLength: 3,
            text: "**fastSync** (`80ms`)",
            html: nil
        )

        let after = store.documents.first(where: { $0.id == doc.id })!.blocks
        #expect(after.count == 1)
        #expect(after[0].content == "Check fastSync (80ms) here")
        #expect(after[0].runs.contains(where: { $0.isBold }))
        #expect(after[0].runs.contains(where: { $0.isCode }))

        // Undo in a single step restores original block
        store.undo(in: doc.id)
        let undone = store.documents.first(where: { $0.id == doc.id })!.blocks
        #expect(undone[0].content == "Check OLD here")
    }
}
