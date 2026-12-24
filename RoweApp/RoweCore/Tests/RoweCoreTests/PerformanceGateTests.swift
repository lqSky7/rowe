import Foundation
import Testing
@testable import RoweCore

@Suite(.serialized)
struct PerformanceGateTests {
    private func check(_ name: String, _ samples: [Double], limit: Double) {
        let median = samples.sorted()[samples.count / 2]
        print("[PERF] \(name) median \(Int(median)) ms, limit \(Int(limit)) ms")
        #expect(median < limit, "\(name) exceeded \(limit) ms, measured \(samples)")
    }

    @Test func largeWorkspace() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = RoweDatabaseActor(directoryURL: dir)
        var seed = SeedDataFactory.makeInitialWorkspace()
        let payload = String(repeating: "a", count: 1024)
        seed.documents = (0..<120).map { i in
            var doc = RoweDocument(spaceId: seed.space.id, title: "Fixture \(i)")
            doc.blocks = (0..<(i == 0 ? 8299 : 23)).map { j in
                Block(documentId: doc.id, content: "\(i) \(j) " + payload)
            }
            return doc
        }
        let clock = ContinuousClock()
        var reads = [Double](), saves = [Double]()
        for _ in 0..<3 {
            let start = clock.now
            let saved = await database.flushConfirmed(seed)
            let mid = clock.now
            try #require(saved)
            let snapshot = try await database.loadIfPresent()
            let end = clock.now
            try #require(snapshot?.documents.count == 120 && snapshot?.documents.first?.blocks.count == 8299)
            reads.append(milliseconds(mid.duration(to: end)))
            saves.append(milliseconds(start.duration(to: mid)))
        }
        let bytes = try dir.appendingPathComponent("workspace.json").resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        print("[PERF] workspace bytes \(bytes)")
        #expect((12_000_000...32_000_000).contains(bytes))
        check("Workspace load", reads, limit: 600)
        check("Atomic save", saves, limit: 700)
    }

    private func milliseconds(_ time: Duration) -> Double {
        Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15
    }

    @Test func scrollWork() {
        var layout = EditorPageLayoutIndex()
        layout.rebuild(count: 10_000, top: 0, spacing: 0, bottom: 0) { _ in 600 }
        var hosts = Set<Int>()
        var mounts = 0
        for offset in [0, 800, 1600, 2400, 1600, 800, 0] {
            let y = CGFloat(offset)
            let next = layout.mountedIndices(viewport: y...(y+800), overscan: 700,
                                             existing: hosts, forced: [9999])
            mounts += next.subtracting(hosts).count
            #expect(next.contains(9999) && next.count <= 12)
            #expect(next.isSuperset(of: layout.visible(in: y...(y+800))))
            hosts = next
        }
        #expect(mounts == 8)
        var times = [Double]()
        for _ in 0..<3 {
            let start = ContinuousClock.now
            var work = 0
            for i in 0..<2000 {
                let y = CGFloat(i * 500)
                hosts = layout.mountedIndices(viewport: y...(y+800), overscan: 700,
                                              existing: hosts, forced: [])
                work += hosts.count
            }
            times.append(milliseconds(start.duration(to: .now)))
            #expect(work > 6000 && work <= 22000)
        }
        check("2,000 editor viewport updates", times, limit: 120)
    }

    @Test @MainActor func galleryCoalescesBursts() async throws {
        let visibility = DocumentVisibility()
        var callbacks = 0
        var visible = Set<String>()
        let start = ContinuousClock.now
        for i in 0..<1000 {
            visibility.update(String(i % 500), style: "grid", visible: i < 500) {
                callbacks += 1
                visible = $0
            }
        }
        visibility.update("last", style: "grid", visible: true) {
            callbacks += 1
            visible = $0
        }
        let burstMs = milliseconds(start.duration(to: .now))
        #expect(callbacks == 0)
        for _ in 0..<100 where callbacks == 0 { try await Task.sleep(for: .milliseconds(10)) }
        print("[PERF] Gallery burst \(Int(burstMs)) ms, callbacks \(callbacks)")
        #expect(burstMs < 150, "Gallery visibility burst took \(burstMs) ms")
        #expect(callbacks == 1 && visible == ["last"])
    }

    @Test func uiPerformanceContracts() throws {
        // Resolve RoweApp/ relative to this test file so the gate works locally and in CI.
        let roweAppRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RoweCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RoweCore
            .deletingLastPathComponent() // RoweApp

        func read(_ relativePath: String) throws -> String {
            try String(contentsOf: roweAppRoot.appendingPathComponent(relativePath), encoding: .utf8)
        }

        var checked = 0
        func require(_ condition: Bool, _ message: String) {
            checked += 1
            #expect(condition, "\(message)")
        }

        let macEditor = try read("RoweMacOS/Views/Editor/DocumentEditorView.swift")
        require(macEditor.contains("EditorChunk.splitIntoPageSegments("), "macOS editor must chunk long documents with EditorChunk.splitIntoPageSegments")
        require(macEditor.contains("scrollSyncQueued"), "macOS editor must coalesce boundsDidChangeNotification off the synchronous callback")
        require(macEditor.contains("pageLayout.mountedIndices("), "macOS editor must retain bounded nearby hosts via EditorPageLayoutIndex.mountedIndices")

        let macBlockRow = try read("RoweMacOS/Views/Editor/BlockRowView.swift")
        require(macBlockRow.contains("ViewThatFits(in: .horizontal)"), "macOS formula blocks must use ViewThatFits to avoid unnecessary horizontal scroll containers")
        require(macBlockRow.contains("let fit = hosting.frame.size"), "RowePassThroughHorizontalScrollContainer.sizeThatFits must read cached hosting.frame.size")

        let iosEditor = try read("RoweIOS/Views/Editor/IOSDocumentEditorView.swift")
        require(iosEditor.contains("EditorChunk.splitIntoPageSegments("), "iOS editor must chunk long documents with EditorChunk.splitIntoPageSegments")
        require(iosEditor.contains("LazyVStack(spacing: 0)"), "iOS editor must use a single outer LazyVStack over bounded chunks")
        require(iosEditor.contains("ViewThatFits(in: .horizontal)"), "iOS formula blocks must use ViewThatFits to avoid unnecessary horizontal ScrollViews")
        require(iosEditor.contains("scrollState.mountedChunks.removeAll()"), "iOS editor must reset mountedChunks when switching documents")

        let macAllDocs = try read("RoweMacOS/Views/Documents/AllDocsView.swift")
        require(macAllDocs.contains("DocumentVisibility()"), "macOS AllDocsView must use coalesced DocumentVisibility")
        require(!macAllDocs.contains("private var visibleByStyle"), "macOS AllDocsView must not keep per-scroll visibleByStyle in SwiftUI @State")
        require(!macAllDocs.contains("private var hoveredDocId"), "macOS AllDocsView must isolate hover per card via DocumentHover")

        let iosAllDocs = try read("RoweIOS/Views/Documents/IOSAllDocsView.swift")
        require(iosAllDocs.contains("DocumentVisibility()"), "iOS IOSAllDocsView must use coalesced DocumentVisibility")
        require(!iosAllDocs.contains("private var visibleByStyle"), "iOS IOSAllDocsView must not keep per-scroll visibleByStyle in SwiftUI @State")

        let macFlight = try read("RoweMacOS/Views/CalendarAndTasks/MacTaskBubbleFlight.swift")
        let macShell = try read("RoweMacOS/DesignSystem/CraftWindowShell.swift")
        require(macFlight.contains("macCollectFlightAnchors") && macShell.contains("\\.macCollectFlightAnchors"), "MacFlightAnchors collection must be gated by macCollectFlightAnchors")
        require(!macShell.contains(".padding(.top, DocumentEditorView.chromeHeight)"), "macOS sidebar must remain full-height in documents and never inset below editor chrome")

        let badgeArt = try read("RoweShared/Artwork/RoweAchievementArtwork.swift")
        let badgeView = try read("RoweShared/Views/RoweAchievementsView.swift")
        require(badgeArt.contains("totalCostLimit"), "RoweAchievementArtworkCache must enforce totalCostLimit")
        require(badgeView.contains("hasPresentedStudio"), "RoweBadgeCabinetPanel must defer mounting RoweBadgeStudio until opened")

        let mascot = try read("RoweShared/Artwork/BloubMascotView.swift")
        require(mascot.contains("restingFrame != nil"), "BloubMascotView must pause TimelineView once asleep")

        let sidebar = try read("RoweMacOS/Views/Sidebar/WorkspaceSidebarView.swift")
        require(sidebar.contains("store.visibleDocuments.lazy.filter(\\.isTrashed).count"), "WorkspaceSidebarView trash count must match visibleDocuments")

        print("[PERF] UI contracts \(checked) verified")
    }
}
