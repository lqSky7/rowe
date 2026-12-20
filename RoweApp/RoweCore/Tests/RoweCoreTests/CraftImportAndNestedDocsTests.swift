import Foundation
import Testing
@testable import RoweCore

@Suite("Craft Import & Nested Documents")
struct CraftImportAndNestedDocsTests {

    @MainActor
    private func makeTempStore() -> WorkspaceStore {
        WorkspaceStore()
    }

    @Test("Nested Page and Card creation, 3-level ancestorChain, two-way title sync, and cascade trash/restore")
    @MainActor
    func nestedPagesAndCardsLifecycle() {
        let store = makeTempStore()
        let root = store.createDocument(title: "Root Doc", openImmediately: false)
        let child1 = store.createSubdocument(in: root.id, afterBlockId: root.blocks.first?.id, style: .pageRegular, title: "Level 1 Page", openImmediately: false)
        #expect(child1 != nil)
        #expect(child1?.parentDocumentId == root.id)
        #expect(child1?.isSubdocument == true)

        let child2 = store.createSubdocument(in: child1!.id, afterBlockId: child1?.blocks.first?.id, style: .pageCard, title: "Level 2 Card", openImmediately: false)
        #expect(child2 != nil)
        #expect(child2?.parentDocumentId == child1?.id)

        let chain = store.ancestorChain(for: child2!.id)
        #expect(chain.map(\.id) == [root.id, child1!.id, child2!.id])
        #expect(store.subdocumentCount(for: root.id) == 2)
        #expect(store.topLevelDocuments.contains(where: { $0.id == root.id }))
        #expect(!store.topLevelDocuments.contains(where: { $0.id == child1!.id }))

        // Two-way title sync
        store.updateDocumentTitle(docId: child1!.id, title: "Renamed Level 1")
        let updatedParentBlock = store.document(for: root.id)?.blocks.first(where: { $0.subdocumentId == child1!.id })
        #expect(updatedParentBlock?.content == "Renamed Level 1")

        // Cascade trash & restore
        store.moveDocumentToTrash(docId: root.id)
        #expect(store.document(for: root.id)?.isTrashed == true)
        #expect(store.document(for: child1!.id)?.isTrashed == true)
        #expect(store.document(for: child2!.id)?.isTrashed == true)

        store.restoreDocument(docId: root.id)
        #expect(store.document(for: root.id)?.isTrashed == false)
        #expect(store.document(for: child1!.id)?.isTrashed == false)
        #expect(store.document(for: child2!.id)?.isTrashed == false)
    }

    @Test("MarkdownBlockParser parses Craft canceled tasks ([~] and ~~crossed~~), callouts, and images")
    func markdownParserCraftExtensions() {
        let md = """
        # Sprint Plan
        - [ ] Open task
        - [x] Tickmarked task
        - [~] Crossed tilde task
        - [ ] ~~Crossed strikethrough task~~
        <callout>Important Craft callout</callout>
        ![Diagram](assets/diagram.png)
        """
        let (title, blocks) = MarkdownBlockParser.parseBlocks(from: md, documentId: "doc-1", extractFirstH1AsTitle: true)
        #expect(title == "Sprint Plan")
        let tasks = blocks.filter(\.isTask)
        #expect(tasks.count == 4)
        #expect(tasks[0].task?.state == .pending)
        #expect(tasks[1].task?.state == .completed)
        #expect(tasks[2].task?.state == .canceled)
        #expect(tasks[3].task?.state == .canceled)
        #expect(tasks[3].content == "Crossed strikethrough task")
        #expect(blocks.contains(where: { $0.decoration == .block && $0.content == "Important Craft callout" }))
        #expect(blocks.contains(where: { $0.kind == .image && $0.urlString == "assets/diagram.png" }))
    }

    @Test("CraftImportService scans Craft JSON subBlocks, Markdown <page>/<card>, and commits with deduplication")
    @MainActor
    func craftImportEndToEndAndDeduplication() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("craft-export-fixture-\(UUID().uuidString)", isDirectory: true)
        let folderURL = tempRoot.appendingPathComponent("Engineering", isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let jsonDoc: [String: Any] = [
            "title": "Architecture Spec",
            "subBlocks": [
                ["type": "text", "content": "Overview paragraph"],
                [
                    "type": "text",
                    "content": "Nested Card",
                    "styleAttributes": ["textStyle": "pageCard"],
                    "subBlocks": [
                        ["type": "text", "content": "Inside card", "styleAttributes": ["listStyle": "todo"], "properties": ["isTodoChecked": "1"]],
                        ["type": "text", "content": "Dropped item", "styleAttributes": ["listStyle": "todo"], "properties": ["isTodoChecked": "2"]]
                    ]
                ]
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: jsonDoc)
        try jsonData.write(to: folderURL.appendingPathComponent("Architecture Spec.json"))

        let mdText = """
        # Daily Log
        - [ ] Ship importer
        - [x] Write tests
        - [ ] ~~Old task~~
        <page>Meeting Notes</page>
        """
        try mdText.write(to: folderURL.appendingPathComponent("Daily Log.md"), atomically: true, encoding: .utf8)

        let store = makeTempStore()
        let service = CraftImportService()
        let preview = await service.scan(urls: [tempRoot], spaceId: store.space.id)

        #expect(preview.totalDocumentCount == 2)
        #expect(preview.totalNestedPageCount == 2)
        #expect(preview.totalPendingTasks == 1)
        #expect(preview.totalCompletedTasks == 2)
        #expect(preview.totalCanceledTasks == 2)

        let result = await store.commitCraftImport(preview: preview, options: CraftImportOptions())
        #expect(result.importedDocuments == 2)
        #expect(result.importedNestedPages == 2)
        #expect(result.importedFolders == 1)
        #expect(result.importedPendingTasks == 1)
        #expect(result.importedCompletedTasks == 2)
        #expect(result.importedCanceledTasks == 2)

        // Repeat import should deduplicate cleanly
        let repeatResult = await store.commitCraftImport(preview: preview, options: CraftImportOptions())
        #expect(repeatResult.importedDocuments == 0)
        #expect(repeatResult.skippedDuplicates == 2)
    }

    @Test("CraftImportService scans simulated PlainTextSearch container folder and sets diagnosticMessage when empty")
    @MainActor
    func craftContainerScanAndDiagnostic() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("craft-container-sim-\(UUID().uuidString)", isDirectory: true)
        let ptsDir = tempRoot.appendingPathComponent("Library/Application Support/PlainTextSearch/space-1", isDirectory: true)
        try fm.createDirectory(at: ptsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let ptsDoc: [String: Any] = [
            "id": "pts-123",
            "title": "From Local Cache",
            "markdown": "- [ ] Verify scan\n- [x] Done item",
            "tags": ["craft"],
            "isDailyNote": false
        ]
        let data = try JSONSerialization.data(withJSONObject: ptsDoc)
        try data.write(to: ptsDir.appendingPathComponent("doc-cache.json"))

        let store = makeTempStore()
        let service = CraftImportService()
        let preview = await service.scan(urls: [tempRoot], spaceId: store.space.id)
        #expect(preview.totalDocumentCount == 1)
        #expect(preview.documents.first?.title == "From Local Cache")
        #expect(preview.totalPendingTasks == 1)
        #expect(preview.totalCompletedTasks == 1)
        #expect(preview.diagnosticMessage == nil)

        let emptyDir = fm.temporaryDirectory.appendingPathComponent("craft-empty-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: emptyDir) }
        let emptyPreview = await service.scan(urls: [emptyDir], spaceId: store.space.id)
        #expect(emptyPreview.totalDocumentCount == 0)
        #expect(emptyPreview.diagnosticMessage != nil)
    }

    @MainActor
    @Test("PlainTextSearch JSON extracts text from string arrays, plainText/textContent block keys, and nested fallbacks")
    func plainTextSearchFlexibleExtraction() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("craft-pts-flex-\(UUID().uuidString)", isDirectory: true)
        let ptsDir = tempRoot.appendingPathComponent("PlainTextSearch/space-flex", isDirectory: true)
        try fm.createDirectory(at: ptsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let stringBlocksDoc: [String: Any] = [
            "id": "pts-str-arr",
            "title": "String Array Doc",
            "blocks": ["First line from cache", "Second line from cache"]
        ]
        try JSONSerialization.data(withJSONObject: stringBlocksDoc)
            .write(to: ptsDir.appendingPathComponent("str_arr.json"))

        let altBlockKeysDoc: [String: Any] = [
            "id": "pts-alt-keys",
            "title": "Alt Keys Doc",
            "blocks": [
                ["type": "text", "plainText": "Body via plainText"],
                ["type": "text", "textContent": "Body via textContent"]
            ]
        ]
        try JSONSerialization.data(withJSONObject: altBlockKeysDoc)
            .write(to: ptsDir.appendingPathComponent("alt_keys.json"))

        let fallbackDoc: [String: Any] = [
            "id": "pts-fallback",
            "title": "Fallback Doc",
            "blocks": [
                ["id": "11111111-2222-3333-4444-555555555555", "type": "unknown"]
            ],
            "indexedPayload": [
                "sections": ["Recovered paragraph from nested cache"]
            ]
        ]
        try JSONSerialization.data(withJSONObject: fallbackDoc)
            .write(to: ptsDir.appendingPathComponent("fallback.json"))

        let store = makeTempStore()
        let service = CraftImportService()
        let preview = await service.scan(urls: [tempRoot], spaceId: store.space.id)

        #expect(preview.totalDocumentCount == 3)
        let byTitle = Dictionary(uniqueKeysWithValues: preview.documents.map { ($0.title, $0) })

        let strDoc = try #require(byTitle["String Array Doc"])
        #expect(strDoc.documents.first?.blocks.contains(where: { $0.content.contains("First line from cache") }) == true)

        let altDoc = try #require(byTitle["Alt Keys Doc"])
        #expect(altDoc.documents.first?.blocks.contains(where: { $0.content.contains("Body via plainText") }) == true)
        #expect(altDoc.documents.first?.blocks.contains(where: { $0.content.contains("Body via textContent") }) == true)

        let fbDoc = try #require(byTitle["Fallback Doc"])
        #expect(fbDoc.documents.first?.blocks.contains(where: { $0.content.contains("Recovered paragraph from nested cache") }) == true)
    }
}
