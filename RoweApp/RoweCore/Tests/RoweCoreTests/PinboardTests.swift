import Foundation
import Testing
@testable import RoweCore

@Suite("Rowe Pinboard Core Tests")
struct PinboardTests {

    @Test("PinMetadata Codable round-trip & effectiveTags deduplication")
    func pinMetadataCodableAndTags() throws {
        let attachment = PinMediaAttachment(
            id: "att-1",
            imageBase64: "iVBORw0KGgo=",
            width: 1200,
            height: 800,
            dominantHex: "#334455"
        )
        let link = PinLinkMetadata(
            urlString: "https://developer.apple.com/documentation/swiftui",
            title: "SwiftUI Documentation",
            summary: "Declare the user interface."
        )
        let meta = PinMetadata(
            kind: .media,
            text: "Reference architecture layout",
            attachments: [attachment],
            link: link,
            autoTags: ["Design", "SwiftUI", "dismissed-tag"],
            manualTags: ["#swiftui", "Pinned Layout"],
            dismissedAutoTags: ["dismissed-tag"],
            extractedOCRText: "Masonry Grid Spec 2026",
            isTaggingInFlight: true
        )

        #expect(abs(attachment.aspectRatio - 1.5) < 0.001)
        #expect(meta.effectiveTags == ["swiftui", "pinned-layout", "design"])

        let encoded = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(PinMetadata.self, from: encoded)
        #expect(decoded.kind == .media)
        #expect(decoded.attachments.count == 1)
        #expect(decoded.attachments[0].width == 1200)
        #expect(decoded.extractedOCRText == "Masonry Grid Spec 2026")
        #expect(decoded.isTaggingInFlight == false) // ephemeral flag resets on decode
        #expect(decoded.effectiveTags == ["swiftui", "pinned-layout", "design"])
    }

    @Test("SyncDocumentPayloadEnvelope preserves PinMetadata and excludes pins from visibleDocuments")
    @MainActor
    func syncEnvelopeAndStoreVisibility() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-pin-test-\(UUID().uuidString)")
        let store = WorkspaceStore(directoryURL: tempDir)
        let initialVisibleCount = store.visibleDocuments.count

        let pinDoc = store.createPin(
            text: "Check out https://swift.org for Swift 6 concurrency notes",
            manualTags: ["Swift"]
        )

        #expect(pinDoc.isPinboardItem == true)
        #expect(pinDoc.id.hasPrefix(RoweDocument.pinboardDocumentIdPrefix))
        #expect(store.visibleDocuments.count == initialVisibleCount)
        #expect(store.allPins().contains(where: { $0.id == pinDoc.id }))

        // Envelope round-trip
        let env = WorkspaceStore.SyncDocumentPayloadEnvelope(
            blocks: [],
            style: nil,
            isClassDocument: nil,
            lastClassPageDateKey: nil,
            classCardStyle: nil,
            isPinboardItem: true,
            pinMetadata: pinDoc.pinMetadata
        )
        let data = try JSONEncoder().encode(env)
        let jsonStr = String(data: data, encoding: .utf8)
        let decoded = store.decodeSyncPayload(from: jsonStr, decoder: JSONDecoder())
        #expect(decoded?.isPinboardItem == true)
        #expect(decoded?.pinMetadata?.link?.domain == "swift.org")
    }

    @Test("SearchIndexActor indexes Pinboard OCR text and #tags with currentView priority")
    func searchIndexPinOCRAndTags() async {
        let index = SearchIndexActor()
        let pinMeta = PinMetadata(
            kind: .media,
            text: "Whiteboard snapshot from seminar",
            autoTags: ["architecture"],
            manualTags: ["research"],
            extractedOCRText: "KV-Cache Dual Process Attention"
        )
        let pinDoc = RoweDocument(
            id: "pin-test-ocr-1",
            spaceId: "space-1",
            title: pinMeta.displayTitle,
            blocks: [],
            isPinboardItem: true,
            pinMetadata: pinMeta
        )

        await index.rebuildFullIndex(
            documents: [pinDoc],
            folders: [],
            tags: [],
            connections: [],
            sharedDocuments: []
        )

        let ocrResp = await index.searchContextual(
            query: "Dual Process",
            context: .pinboard,
            maxDepth: .everything,
            autoDeepen: true
        )
        #expect(ocrResp.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-test-ocr-1" && $0.depthTier == .currentView }
            return false
        }))

        let tagResp = await index.searchContextual(
            query: "architecture",
            context: .allDocs,
            maxDepth: .everything,
            autoDeepen: true
        )
        #expect(tagResp.hits.contains(where: {
            if case .pin(let id) = $0.kind { return id == "pin-test-ocr-1" }
            return false
        }))
    }

    @Test("ExportServiceActor exports Pinboard as Markdown and HTML masonry gallery")
    func exportPinboardFormats() async {
        let exporter = ExportServiceActor()
        let pinMeta = PinMetadata(
            kind: .link,
            text: "Great typography reference",
            link: PinLinkMetadata(urlString: "https://example.com/type", title: "Type Systems"),
            manualTags: ["design"]
        )
        let pinDoc = RoweDocument(
            id: "pin-export-1",
            spaceId: "space-1",
            title: pinMeta.displayTitle,
            blocks: [],
            isPinboardItem: true,
            pinMetadata: pinMeta
        )

        let md = await exporter.exportPinboardMarkdown(pins: [pinDoc])
        #expect(md.contains("# Rowe Pinboard"))
        #expect(md.contains("https://example.com/type"))
        #expect(md.contains("#design"))

        let html = await exporter.exportPinboardHTML(pins: [pinDoc])
        #expect(html.contains("column-count"))
        #expect(html.contains("Type Systems"))
    }
}
