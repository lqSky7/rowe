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

    @Test @MainActor func galleryTrailingDeadlineAndLatestCallbackAreIndependentPerStyle() async throws {
        let visibility = DocumentVisibility()
        let clock = ContinuousClock()
        var events: [String] = []
        var latestGridTime: ContinuousClock.Instant?
        var gridDeadline: ContinuousClock.Instant?
        visibility.update("a", style: "grid", visible: true) { _ in events.append("obsolete") }
        visibility.update("listRow", style: "list", visible: true) {
            #expect($0 == ["listRow"])
            events.append("list")
        }
        // Keep both callbacks in the same actor turn: wall-clock scheduling on
        // a slow CI host cannot accidentally let the obsolete closure settle.
        gridDeadline = clock.now.advanced(by: .milliseconds(75))
        visibility.update("b", style: "grid", visible: true) {
            #expect($0 == ["a", "b"])
            latestGridTime = clock.now
            events.append("latest")
            // Reentrant updates form a new burst. There must be no stale sleeper.
            visibility.update("a", style: "grid", visible: false) {
                #expect($0 == ["b"])
                events.append("reentrant")
            }
        }
        #expect(visibility["grid"] == ["a", "b"])
        #expect(visibility["list"] == ["listRow"])
        // No-op visibility updates must not replace the latest callback.
        visibility.update("b", style: "grid", visible: true) { _ in events.append("duplicate") }
        visibility.update("missing", style: "grid", visible: false) { _ in events.append("absent") }
        for _ in 0..<200 where events.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(events.count == 3 && Set(events) == ["list", "latest", "reentrant"])
        let timestamp = try #require(latestGridTime)
        #expect(timestamp >= gridDeadline!)
        #expect(visibility["grid"] == ["b"])
    }

    @Test @MainActor func galleryPendingSleeperDoesNotRetainOwner() async throws {
        var visibility: DocumentVisibility? = DocumentVisibility()
        weak var released = visibility
        var calls = 0
        visibility?.update("a", style: "grid", visible: true) { _ in calls += 1 }
        visibility = nil
        #expect(released == nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(calls == 0)
    }

    @Test func base64ImageProbeAndCacheKeyBudget() throws {
        // Synthetic 2 MB base64 payload with valid PNG header (320x240)
        var pngHeader = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x01, 0x40, 0x00, 0x00, 0x00, 0xF0
        ])
        pngHeader.append(Data(repeating: 0xAB, count: 1_500_000))
        let hugeB64 = pngHeader.base64EncodedString()
        #expect(hugeB64.utf8.count >= 2_000_000)

        // Synthetic JPEG with 16 KB EXIF/ICC padding before SOF0 (640x480)
        var jpegData = Data([0xFF, 0xD8, 0xFF, 0xE2])
        let app2Len: UInt16 = 16_384
        jpegData.append(UInt8(app2Len >> 8))
        jpegData.append(UInt8(app2Len & 0xFF))
        jpegData.append(Data(repeating: 0x00, count: Int(app2Len) - 2))
        jpegData.append(contentsOf: [0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0xE0, 0x02, 0x80, 0x03])
        jpegData.append(Data(repeating: 0x00, count: 200_000))
        let jpegB64 = jpegData.base64EncodedString()

        let start = ContinuousClock.now
        for _ in 0..<100 {
            let pngSz = RoweImageDimensionProbe.probeBase64(hugeB64)
            #expect(pngSz == CGSize(width: 320, height: 240))
            _ = RoweImageDimensionProbe.fastBase64CacheId(hugeB64)
        }
        let jpegSz = RoweImageDimensionProbe.probeBase64(jpegB64)
        #expect(jpegSz == CGSize(width: 640, height: 480))
        let elapsedMs = milliseconds(start.duration(to: .now))
        print("[PERF] Base64 probe 100x2MB \(Int(elapsedMs)) ms")
        #expect(elapsedMs < 50, "Base64 probe walked String.count or full-decoded: \(elapsedMs) ms")
    }

    @Test func formulaEngineClampsPathologicalRanges() {
        var table = TableData(rows: 3, columns: 3)
        table.cells[0][0].rawContent = "10"
        table.cells[1][0].rawContent = "20"
        table.cells[0][1].rawContent = "=SUM(A1:A9999)"
        table.cells[1][1].rawContent = "=AVERAGE(A1:A9999)"
        table.cells[2][2].rawContent = "=SUM(A1:ZZ99999)"
        let engine = FormulaEngine()
        let start = ContinuousClock.now
        let evaluated = engine.evaluate(table: table)
        let elapsedMs = milliseconds(start.duration(to: .now))
        print("[PERF] Formula pathological range \(Int(elapsedMs)) ms")
        #expect(elapsedMs < 50, "FormulaEngine failed to clamp range bounds: \(elapsedMs) ms")
        #expect(evaluated[0][1].numericValue == 30)
        #expect(evaluated[1][1].numericValue == 15)
        #expect(evaluated[2][2].numericValue == 75)
    }

    @Test func searchIndexIncrementalAndQueryBudget() async {
        let index = SearchIndexActor()
        let docs = (0..<120).map { i -> RoweDocument in
            let docId = "doc-\(i)"
            let blocks = (0..<20).map { j in
                Block(documentId: docId, content: "Paragraph \(j) inside workspace document \(i) about architecture and performance")
            }
            return RoweDocument(id: docId, spaceId: "space", title: "Note \(i)", blocks: blocks)
        }
        await index.rebuildFullIndex(documents: docs, folders: [], tags: [], connections: [], sharedDocuments: [])

        let start = ContinuousClock.now
        for i in 0..<20 {
            var updated = docs[i]
            updated.blocks[0].content = "Updated needle\(i) token"
            await index.indexDocument(updated)
        }
        let hitResp = await index.searchContextual(query: "needle19", context: .allDocs, maxDepth: .everything, autoDeepen: true)
        #expect(!hitResp.hits.isEmpty)
        let singleCharResp = await index.searchContextual(query: "n", context: .allDocs, maxDepth: .everything, autoDeepen: true)
        #expect(!singleCharResp.hits.isEmpty)
        await index.removeDocument(id: "doc-19")
        let afterRemove = await index.searchContextual(query: "needle19", context: .allDocs, maxDepth: .everything, autoDeepen: true)
        #expect(afterRemove.hits.isEmpty)
        let elapsedMs = milliseconds(start.duration(to: .now))
        print("[PERF] Search incremental 20x + queries \(Int(elapsedMs)) ms")
        #expect(elapsedMs < 250, "Incremental search updates exceeded budget: \(elapsedMs) ms")
    }

    @Test @MainActor func idleLifecycleFlushWritesZeroBytes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)

        _ = store.createDocument(title: "Persisted Once")
        await store.flushPendingPersistenceNow()

        let file = dir.appendingPathComponent("workspace.json")
        let beforeInode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
        let beforeMod = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date

        // Idle Cmd+Tab / iOS .inactive + .background must perform zero workspace.json rewrites.
        store.flushPendingSyncImmediately()
        await store.flushPendingPersistenceNow()
        await store.flushPendingPersistenceNow()
        try await Task.sleep(for: .milliseconds(120))

        let afterInode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
        let afterMod = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        print("[PERF] Idle flush zero-write verified")
        #expect(beforeInode != nil && beforeInode == afterInode, "Idle flush rewrote workspace.json unnecessarily")
        #expect(beforeMod == afterMod, "Idle flush modified workspace.json timestamp unnecessarily")
    }

    @Test @MainActor func documentSidebarAndGalleryRoundTrips() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var seed = SeedDataFactory.makeInitialWorkspace()
        var doc = RoweDocument(spaceId: seed.space.id, title: "Long formula note")
        doc.blocks = (0..<8299).map { Block(documentId: doc.id, content: "Row \($0) $x^2$") }
        seed.documents = [doc]
        seed.settings.hasCompletedOnboarding = true
        await RoweDatabaseActor(directoryURL: dir).flushNow(seed)
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { try await Task.sleep(for: .milliseconds(10)) }
        try #require(store.hasLoadedFromDisk)
        store.navigate(to: .allDocs)
        let pane = CGSize(width: 1200, height: 800)
        let origin = try #require(PinFlightOrigin(card: CGRect(x: 100, y: 700, width: 160, height: 220),
                                                  viewport: CGRect(origin: .zero, size: pane)))
        let geometry = DocumentFlightGeometry(tapped: origin)
        var opens = [Double](), closes = [Double](), toggles = [Double]()
        for _ in 0..<4 {
            let start = ContinuousClock.now
            let trip = try #require(DocumentCardTrip(document: doc.id, tab: store.activeTabId,
                                                     library: store.currentDestination, locked: doc.isLocked))
            store.navigate(to: .document(doc.id))
            let tapped = geometry.resolve(returning: false, current: nil,
                                          eligible: trip.presents(store.currentDestination, in: store.activeTabId))
            opens.append(milliseconds(start.duration(to: .now)))
            try #require(tapped != nil)

            let shown = store.isLeftSidebarVisible
            let toggleStart = ContinuousClock.now
            store.toggleLeftSidebar()
            toggles.append(milliseconds(toggleStart.duration(to: .now)))
            try #require(shown != store.isLeftSidebarVisible)
            #expect(store.currentDestination == .document(doc.id))
            // A normal-width page should move without resizing on a wide window.
            let widths = (0...60).map {
                DocumentTransitionLayout.pageWidth(viewport: 1200 - CGFloat($0) * 4, maximum: 724)
            }
            #expect(Set(widths) == [836])
            #expect(DocumentTransitionLayout.pageWidth(viewport: 690, maximum: 724) == 690)

            let back = ContinuousClock.now
            store.goBack()
            let target = geometry.resolve(returning: true, current: origin,
                                          eligible: trip.retains(store.currentDestination, in: store.activeTabId))
            closes.append(milliseconds(back.duration(to: .now)))
            try #require(store.currentDestination == .allDocs && target != nil)
            let frame = CGRect(origin: .zero, size: pane)
            for progress in [CGFloat(0), 0.5, 1, 0.5, 0] {
                let pose = origin.pose(for: pane, in: pane, progress: progress)
                let aperture = origin.aperture(in: frame, progress: progress).rect
                let mapped = aperture.applying(CGAffineTransform(a: pose.scale, b: 0, c: 0,
                    d: pose.scale, tx: pose.translation.x, ty: pose.translation.y))
                if progress == 0 {
                    #expect(abs(mapped.midX - origin.visible.midX) < 0.01)
                    #expect(abs(mapped.height - origin.visible.height) < 0.01)
                } else if progress == 1 { #expect(mapped == frame) }
                else { #expect(mapped.height > origin.visible.height && mapped.height < frame.height) }
            }
            // Respect the real shortcut's 180 ms repeat suppression.
            try await Task.sleep(for: .milliseconds(210))
        }
        check("Document sidebar toggle", toggles, limit: 8)
        check("Gallery document open", opens, limit: 16)
        check("Gallery document close", closes, limit: 16)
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
        require(macShell.contains(".transition(.move(edge: .leading).combined(with: .opacity))") &&
                macShell.contains("DocumentSidebarHost(visible: sidebarShown") &&
                macEditor.contains("rowe.sidebarSlide") &&
                macShell.contains(".geometryGroup()") &&
                macEditor.contains("DocumentTransitionLayout.pageWidth("),
                "Keep the sidebar spring while isolating native page layout")
        require(macShell.contains(".spring(duration: 0.43, bounce: 0.11)") &&
                macShell.contains("MacDocumentPortal(progress: 0") &&
                macShell.contains(".clipShape(MacPortalAperture(") &&
                macAllDocs.contains("preview: AnyView(tile)") && macAllDocs.contains("cardFlight?.hiddenID"),
                "Keep the original tile, clipping aperture and connected spring in both directions")
        require(macFlight.contains("macCollectFlightAnchors") && macShell.contains("\\.macCollectFlightAnchors"), "MacFlightAnchors collection must be gated by macCollectFlightAnchors")
        require(!macShell.contains(".padding(.top, DocumentEditorView.chromeHeight)"), "macOS sidebar must remain full-height in documents and never inset below editor chrome")

        let sidebarHost = try #require(macShell.components(separatedBy: "private struct DocumentSidebarHost").dropFirst().first)
        require(sidebarHost.contains("host.safeAreaRegions = []"),
                "The nested sidebar must not add a second title-bar inset behind the traffic lights")

        let badgeArt = try read("RoweShared/Artwork/RoweAchievementArtwork.swift")
        let badgeView = try read("RoweShared/Views/RoweAchievementsView.swift")
        require(badgeArt.contains("totalCostLimit"), "RoweAchievementArtworkCache must enforce totalCostLimit")
        require(badgeView.contains("hasPresentedStudio"), "RoweBadgeCabinetPanel must defer mounting RoweBadgeStudio until opened")

        let mascot = try read("RoweShared/Artwork/BloubMascotView.swift")
        require(mascot.contains("restingFrame != nil"), "BloubMascotView must pause TimelineView once asleep")
        require(mascot.contains("(!interactive && state == .idle)"), "Non-interactive idle BloubMascotView must render statically instead of ticking forever")

        let moreArt = try read("RoweShared/Artwork/RoweMoreArtwork.swift")
        require(moreArt.contains("frozenAt:"), "RoweMoreArtwork must freeze BloubMascotView when not hovered")

        let eventsView = try read("RoweShared/Calendar/RoweEventsView.swift")
        require(eventsView.contains("frozenAt:") && eventsView.contains("precedingMaxEnd"), "RoweEventsView must freeze idle mascot and avoid O(N²) agenda prefix scans")

        let isoArt = try read("RoweShared/Artwork/RoweIsometricArtwork.swift")
        require(isoArt.contains("roweReduceAnimations") && !isoArt.contains("1.0 / 60.0"), "RoweIsometricArtwork must honor roweReduceAnimations and avoid 60 FPS idle loops")

        let iosTabBar = try read("RoweIOS/Views/Shell/IOSMorphingGlassTabBar.swift")
        require(iosTabBar.contains("isPaused: true"), "IOSMorphingGlassTabBar must keep persistent pill isometric artwork paused")

        let iosDayCal = try read("RoweIOS/Views/Calendar/IOSDayCalendarView.swift")
        require(iosDayCal.contains("isPaused: true"), "IOSDayCalendarView must keep per-event isometric artwork paused")

        let macText = try read("RoweMacOS/Views/Editor/RoweBlockTextView.swift")
        require(!macText.contains("|| newText.contains(\"$\")"), "macOS typing must not bypass debounce on '$'")
        require(macText.contains("availableType(from: [.png, .tiff])"), "pasteboardContainsImage must check type metadata instead of reading full image blobs")
        require(!iosEditor.contains("|| text.contains(\"$\")"), "iOS typing must not bypass debounce on '$'")

        require(!macBlockRow.contains("store.settings.reduceAnimations"), "macOS BlockRowView must use reduceMotion prop instead of observing store.settings")
        require(macBlockRow.contains("fastBase64CacheId"), "macOS BlockRowView image cacheId must use O(1) fastBase64CacheId")

        let masonry = try read("RoweShared/Layouts/PinboardMasonryLayout.swift")
        require(masonry.contains("cachedFingerprint"), "PinboardMasonryLayout must preserve its cache in updateCache when inputs are unchanged")

        let macPinboard = try read("RoweMacOS/Views/Pinboard/PinboardView.swift")
        require(macPinboard.contains("MacPinFrameBox") && !macPinboard.contains("@State private var pinFrames"), "macOS PinboardView must keep pinFrames out of SwiftUI @State")

        let iosTasks = try read("RoweIOS/Views/Tasks/IOSCalendarTasksView.swift")
        require(iosTasks.contains("LazyVStack(spacing: 2)") && !iosTasks.contains("reportDaySectionFrame"), "iOS Tasks must use LazyVStack and omit dead daySectionFrames writes")

        let iosFlight = try read("RoweIOS/Views/Tasks/IOSTaskBubbleFlight.swift")
        require(macFlight.contains("@ObservationIgnored var rowFrames") && iosFlight.contains("@ObservationIgnored var rowFrames"), "Task flight coordinators must mark rowFrames @ObservationIgnored")

        let crazyOptics = try read("RoweIOS/DesignSystem/IOSCrazyBubbleOptics.swift")
        require(crazyOptics.contains("isEnabled: shaderActive") && crazyOptics.contains("if opacity <= 0.002"), "IOSCrazyBubbleOptics must gate idle Metal shaders and material fills")

        let sharedWallpaper = try read("RoweShared/Artwork/RoweBundledWallpaper.swift")
        let macWallpaper = try read("RoweMacOS/DesignSystem/CraftCoverArtwork.swift")
        let iosWallpaper = try read("RoweIOS/DesignSystem/IOSGlassComponents.swift")
        require(sharedWallpaper.contains("totalCostLimit") && sharedWallpaper.contains("kCGImageSourceThumbnailMaxPixelSize") && macWallpaper.contains("RoweBundledWallpaper") && iosWallpaper.contains("RoweBundledWallpaper"), "Wallpaper caches on both platforms must enforce totalCostLimit and downsampling")

        let audioSvc = try read("RoweShared/Media/RoweAudioService.swift")
        require(audioSvc.contains("RoweAudioCardFlareBackdrop") && audioSvc.contains(".drawingGroup()"), "RoweAudioService must isolate flare blur from 8 Hz playback updates")

        let storeSrc = try read("RoweCore/Sources/RoweCore/Store/WorkspaceStore.swift")
        require(storeSrc.contains("sealedVaultCiphertextCache") && storeSrc.contains("createVaultAsync"), "WorkspaceStore must cache sealed vault ciphertexts and run PBKDF2 off-main")

        let sidebar = try read("RoweMacOS/Views/Sidebar/WorkspaceSidebarView.swift")
        require(sidebar.contains("store.visibleDocuments.lazy.filter(\\.isTrashed).count"), "WorkspaceSidebarView trash count must match visibleDocuments")
        require(sidebar.contains("WorkspaceSidebarMascotSlot"), "WorkspaceSidebarView must isolate mascot reaction bus observation")

        print("[PERF] UI contracts \(checked) verified")
    }
}
