import Foundation
import Testing
@testable import RoweCore

@Suite("Document Management, Tables & Collections")
struct DocumentAndTableOperationsTests {

    @Test("Custom document reordering assigns monotonic sortOrder and switches sort mode to Custom")
    @MainActor
    func testDocumentCustomReordering() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-doc-order-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)

        let d1 = store.createDocument(title: "Alpha", openImmediately: false)
        let d2 = store.createDocument(title: "Bravo", openImmediately: false)
        let d3 = store.createDocument(title: "Charlie", openImmediately: false)
        let d4 = store.createDocument(title: "Delta", openImmediately: false)

        let baseline = [d1, d2, d3, d4]
        // Drag Alpha and Bravo after Charlie -> expected: Charlie, Alpha, Bravo, Delta
        store.reorderDocuments(movingIds: [d1.id, d2.id], targetId: d3.id, placeAfter: true, inOrderedList: baseline)

        #expect(store.settings.allDocsSortOrderRaw == AllDocsSortOrder.manual.rawValue)
        let customIds = WorkspaceStore.sortedDocuments(
            store.visibleDocuments.filter { [d1.id, d2.id, d3.id, d4.id].contains($0.id) },
            by: .manual
        ).map(\.id)
        #expect(customIds == [d3.id, d1.id, d2.id, d4.id])

        // Nudge Delta up by -1 -> expected: Charlie, Alpha, Delta, Bravo
        let currentOrdered = WorkspaceStore.sortedDocuments(
            store.visibleDocuments.filter { [d1.id, d2.id, d3.id, d4.id].contains($0.id) },
            by: .manual
        )
        store.moveDocumentByOffset(docId: d4.id, delta: -1, in: currentOrdered)
        let nudgedIds = WorkspaceStore.sortedDocuments(
            store.visibleDocuments.filter { [d1.id, d2.id, d3.id, d4.id].contains($0.id) },
            by: .manual
        ).map(\.id)
        #expect(nudgedIds == [d3.id, d1.id, d4.id, d2.id])
    }

    @Test("Batch document star, move to folder, duplicate, trash, restore, and empty trash")
    @MainActor
    func testBatchDocumentOperations() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-batch-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)

        let folder = store.createFolder(name: "Engineering")!
        store.renameFolder(id: folder.id, name: "Product Specs")
        #expect(store.folders.first(where: { $0.id == folder.id })?.name == "Product Specs")

        let a = store.createDocument(title: "Doc A", openImmediately: false)
        let b = store.createDocument(title: "Doc B", openImmediately: false)
        let pair: Set<String> = [a.id, b.id]

        store.setDocumentsStarred(docIds: pair, starred: true)
        #expect(store.documents.filter { pair.contains($0.id) }.allSatisfy { $0.isStarred })

        store.moveDocuments(docIds: pair, toFolderId: folder.id)
        #expect(store.documents.filter { pair.contains($0.id) }.allSatisfy { $0.folderId == folder.id })

        let copies = store.duplicateDocuments(docIds: [a.id, b.id])
        #expect(copies.count == 2)
        #expect(copies[0].title == "Doc A Copy")
        #expect(copies[1].title == "Doc B Copy")

        store.moveDocumentsToTrash(docIds: pair)
        #expect(store.documents.filter { pair.contains($0.id) }.allSatisfy { $0.isTrashed })

        store.restoreDocuments(docIds: [a.id])
        #expect(store.documents.first(where: { $0.id == a.id })?.isTrashed == false)
        #expect(store.documents.first(where: { $0.id == b.id })?.isTrashed == true)

        store.emptyTrash()
        #expect(store.documents.first(where: { $0.id == b.id }) == nil)
        #expect(store.documents.first(where: { $0.id == a.id }) != nil)
    }

    @Test("TableData insert, move, and delete rows and columns preserve cell grid invariants")
    func testTableDataMutations() {
        var table = TableData(rows: 2, columns: 2)
        table.cells[0][0].rawContent = "A1"
        table.cells[0][1].rawContent = "B1"
        table.cells[1][0].rawContent = "A2"
        table.cells[1][1].rawContent = "B2"

        table.insertRow(at: 1)
        #expect(table.rowCount == 3)
        #expect(table.cells[2][0].rawContent == "A2")

        table.moveRow(from: 2, to: 0)
        #expect(table.cells[0][0].rawContent == "A2")
        #expect(table.cells[1][0].rawContent == "A1")

        table.insertColumn(at: 1)
        #expect(table.columnCount == 3)
        #expect(table.cells.allSatisfy { $0.count == 3 })
        #expect(table.cells[0][2].rawContent == "B2")

        table.moveColumn(from: 2, to: 0)
        #expect(table.cells[0][0].rawContent == "B2")

        table.deleteRow(at: 1)
        table.deleteRow(at: 1)
        // Guard prevents deleting the final remaining row
        table.deleteRow(at: 0)
        #expect(table.rowCount == 1)

        table.deleteColumn(at: 2)
        table.deleteColumn(at: 1)
        // Guard prevents deleting the final remaining column
        table.deleteColumn(at: 0)
        #expect(table.columnCount == 1)
    }

    @Test("CollectionData column and row reorder and deletion clean up orphaned cell values")
    func testCollectionDataMutations() {
        let c1 = CollectionColumn(id: "c1", title: "Title", type: .text)
        let c2 = CollectionColumn(id: "c2", title: "Status", type: .singleSelect)
        let r1 = CollectionRow(id: "r1", values: ["c1": "Ship iOS", "c2": "Done"])
        let r2 = CollectionRow(id: "r2", values: ["c1": "Ship Mac", "c2": "In Progress"])
        var col = CollectionData(title: "Roadmap", columns: [c1, c2], rows: [r1, r2])

        col.appendColumn(title: "Owner", type: .text)
        #expect(col.columns.count == 3)

        col.moveColumn(id: "c2", delta: -1)
        #expect(col.columns.map(\.id).prefix(2) == ["c2", "c1"])

        col.moveRow(id: "r2", delta: -1)
        #expect(col.rows.map(\.id) == ["r2", "r1"])

        col.deleteColumn(id: "c2")
        #expect(!col.columns.contains(where: { $0.id == "c2" }))
        #expect(col.rows.allSatisfy { $0.values["c2"] == nil })

        col.deleteRow(id: "r2")
        #expect(col.rows.map(\.id) == ["r1"])
    }

    @Test("Class documents auto-append a page break and dated caption on each new calendar day")
    @MainActor
    func testClassDocumentDailyAutoPageBreak() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-class-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)

        let style = ClassCardStyle(courseCode: "CS 401", subtitle: "Distributed Systems", pattern: .stackedSheets, surface: .inverted)
        let cls = store.createClassDocument(title: "Distributed Systems", cardStyle: style, openImmediately: false)
        #expect(cls.isClassDocument == true)
        #expect(cls.classCardStyle?.courseCode == "CS 401")
        #expect(store.classDocuments.contains(where: { $0.id == cls.id }))

        let initialCount = store.documents.first(where: { $0.id == cls.id })?.blocks.count ?? 0
        let sameDayAdded = store.ensureDailyClassPageIfNeeded(docId: cls.id, now: Date())
        #expect(sameDayAdded == false)
        let afterSameDayCount = store.documents.first(where: { $0.id == cls.id })?.blocks.count ?? 0
        #expect(afterSameDayCount == initialCount)

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let nextDayAdded = store.ensureDailyClassPageIfNeeded(docId: cls.id, now: tomorrow)
        #expect(nextDayAdded == true)
        let updatedBlocks = store.documents.first(where: { $0.id == cls.id })?.blocks ?? []
        #expect(updatedBlocks.count == initialCount + 3)
        #expect(updatedBlocks[initialCount].kind == BlockKind.line)
        #expect(updatedBlocks[initialCount].separatorStyle == SeparatorStyle.pageBreak)
        #expect(updatedBlocks[initialCount + 1].textStyle == BlockTextStyle.caption)
        #expect(!updatedBlocks[initialCount + 1].content.isEmpty)

        #expect(store.ensureDailyClassPageIfNeeded(docId: cls.id, now: tomorrow) == false)
    }

    @Test("Image and Voice blocks persist media payloads cleanly through JSON round-trip")
    @MainActor
    func testImageAndVoiceBlockRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-media-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let doc = store.createDocument(title: "Lecture Media", openImmediately: false)

        let imgBlk = store.insertImageBlock(in: doc.id, after: doc.blocks.first?.id, imageBase64: "aW1hZ2U=", caption: "Whiteboard")
        let audioBlk = store.insertVoiceBlock(
            in: doc.id,
            after: imgBlk.id,
            audioBase64: "YXVkaW8=",
            durationSeconds: 42.5,
            waveformSamples: [0.2, 0.8, 0.5],
            title: "Prof Q&A"
        )

        let encodedImg = try JSONEncoder().encode(imgBlk)
        let decodedImg = try JSONDecoder().decode(Block.self, from: encodedImg)
        #expect(decodedImg.kind == .image)
        #expect(decodedImg.imageBase64 == "aW1hZ2U=")
        #expect(decodedImg.content == "Whiteboard")

        let encodedAudio = try JSONEncoder().encode(audioBlk)
        let decodedAudio = try JSONDecoder().decode(Block.self, from: encodedAudio)
        #expect(decodedAudio.kind == .audio)
        #expect(decodedAudio.audioBase64 == "YXVkaW8=")
        #expect(decodedAudio.audioDurationSeconds == 42.5)
        #expect(decodedAudio.audioWaveformSamples == [0.2, 0.8, 0.5])
        #expect(decodedAudio.content == "Prof Q&A")
    }
}
