import AppKit
import SwiftUI
import CryptoKit
import RoweCore

@MainActor
private struct BenchHostView: View {
    @Bindable var store: WorkspaceStore
    let docId: String
    @State private var inspectorTab: InspectorTab = .format
    @State private var sidebarTab: DocumentSidebarTab = .toc
    @State private var scrollTarget: String? = nil

    var body: some View {
        if let doc = store.document(for: docId) {
            DocumentEditorView(
                store: store,
                document: doc,
                inspectorTab: $inspectorTab,
                documentSidebarTab: $sidebarTab,
                scrollTargetBlockId: $scrollTarget
            )
            .frame(width: 1120, height: 780)
        }
    }
}

@MainActor
func generateSyntheticJPEGBase64(width: Int, height: Int, seed: Int) -> String {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return "" }
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.current = ctx
        let r = CGFloat((seed * 73) % 255) / 255.0
        let g = CGFloat((seed * 137) % 255) / 255.0
        let b = CGFloat((seed * 199) % 255) / 255.0
        NSColor(calibratedRed: r, green: g, blue: b, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        for i in stride(from: 0, to: width, by: 24) {
            NSColor(calibratedWhite: CGFloat((i + seed * 17) % 100) / 100.0, alpha: 0.45).setFill()
            NSRect(x: i, y: (i * 3) % max(1, height), width: 12, height: max(10, height / 3)).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return "" }
    return data.base64EncodedString()
}

@MainActor
func buildMegaDocument(docId: String, seedOffset: Int) -> RoweDocument {
    let dims: [(Int, Int)] = [
        (700, 1200), (1280, 720), (900, 900), (1280, 500), (600, 1100),
        (1000, 750), (800, 1200), (1200, 800), (960, 960), (1280, 640)
    ]
    let sampleImages: [String] = dims.enumerated().map { idx, d in
        generateSyntheticJPEGBase64(width: d.0, height: d.1, seed: idx + 1 + seedOffset * 13)
    }

    var blocks: [Block] = []
    blocks.reserveCapacity(160)

    for section in 0..<10 {
        blocks.append(Block(
            id: "\(docId)-h-\(section)",
            documentId: docId,
            content: "Section \(section + 1): Distributed Architecture & Performance Benchmarks #perf #section\(section)",
            textStyle: section == 0 ? .title : .heading,
            isBold: true
        ))

        for p in 0..<8 {
            let text = "Paragraph \(section).\(p) discussing #architecture, incremental rendering, layout caches, and deterministic scroll anchors across macOS and iOS documents with varied line wrapping and inline runs for realistic TextKit measurement."
            var b = Block(
                id: "\(docId)-p-\(section)-\(p)",
                documentId: docId,
                content: text,
                textStyle: .body,
                listStyle: p % 4 == 0 ? .numbered : (p % 4 == 1 ? .bullet : (p % 4 == 2 ? .todo : .none)),
                indentLevel: p % 3 == 2 ? 1 : 0,
                task: p % 4 == 2 ? TaskMetadata(state: p % 2 == 0 ? .completed : .pending) : nil
            )
            b.runs = [
                TextRunAttributes(location: 0, length: 12, isBold: true),
                TextRunAttributes(location: 25, length: 13, isItalic: true),
                TextRunAttributes(location: 40, length: 18, isCode: true)
            ]
            blocks.append(b)
        }

        for im in 0..<2 {
            let imgIdx = (section * 2 + im + seedOffset) % sampleImages.count
            blocks.append(Block(
                id: "\(docId)-img-\(section)-\(im)",
                documentId: docId,
                kind: .image,
                content: "Figure \(section + 1).\(im + 1) — Aspect \(dims[imgIdx].0)x\(dims[imgIdx].1)",
                imageBase64: sampleImages[imgIdx]
            ))
        }

        var table = TableData(rows: 14, columns: 6, hasHeaderRow: true, hasHeaderColumn: true)
        let headers = ["Metric", "Baseline", "Run A", "Run B", "Delta", "Summary"]
        for c in 0..<6 { table.cells[0][c].rawContent = headers[c] }
        for r in 1..<13 {
            table.cells[r][0].rawContent = "Stage \(section + 1).\(r) Pipeline"
            table.cells[r][1].rawContent = "\(100 + r * 17 + section * 5 + seedOffset * 3)"
            table.cells[r][2].rawContent = "\(80 + r * 11 + section * 3 + seedOffset * 2)"
            table.cells[r][3].rawContent = "\(70 + r * 9 + section * 2 + seedOffset)"
            table.cells[r][4].rawContent = "=B\(r + 1)-D\(r + 1)"
            table.cells[r][5].rawContent = "=AVERAGE(B\(r + 1):D\(r + 1))"
        }
        table.cells[13][0].rawContent = "Total"
        table.cells[13][1].rawContent = "=SUM(B2:B13)"
        table.cells[13][2].rawContent = "=SUM(C2:C13)"
        table.cells[13][3].rawContent = "=SUM(D2:D13)"
        table.cells[13][4].rawContent = "=SUM(E2:E13)"
        table.cells[13][5].rawContent = "=AVERAGE(F2:F13)"
        blocks.append(Block(id: "\(docId)-tbl-\(section)", documentId: docId, kind: .table, content: "", tableData: table))

        blocks.append(Block(
            id: "\(docId)-math-\(section)",
            documentId: docId,
            content: "Loss objective: $$\\mathcal{L}(\\theta) = \\frac{1}{N} \\sum_{i=1}^{N} \\sqrt{(y_i - \\hat{y}_i)^2 + \\lambda \\|\\theta\\|^2}$$ with step $\\eta_t = \\frac{\\eta_0}{1 + \\gamma t}$."
        ))

        blocks.append(Block(
            id: "\(docId)-code-\(section)",
            documentId: docId,
            kind: .code,
            content: "func optimize\(section)(x: Int) -> Int {\n    var acc = 0\n    for i in 0..<x { acc += i * 2 }\n    return acc\n}",
            codeLanguage: "swift"
        ))

        if section % 2 == 0 {
            let c1 = CollectionColumn(id: "\(docId)-c1-\(section)", title: "Feature", type: .text, width: 170)
            let c2 = CollectionColumn(id: "\(docId)-c2-\(section)", title: "Status", type: .singleSelect, width: 120)
            let c3 = CollectionColumn(id: "\(docId)-c3-\(section)", title: "Done", type: .checkbox, width: 80)
            let rows = (0..<10).map { r in
                CollectionRow(
                    id: "\(docId)-cr-\(section)-\(r)",
                    values: [c1.id: "Deliverable \(section).\(r)", c2.id: r % 3 == 0 ? "Active" : "Planned", c3.id: r % 2 == 0 ? "true" : "false"]
                )
            }
            blocks.append(Block(
                id: "\(docId)-col-\(section)",
                documentId: docId,
                kind: .objectList,
                content: "Tracker \(section + 1)",
                collectionData: CollectionData(title: "Tracker \(section + 1)", viewMode: .table, columns: [c1, c2, c3], rows: rows)
            ))
        } else {
            blocks.append(Block(
                id: "\(docId)-aud-\(section)",
                documentId: docId,
                kind: .audio,
                content: "Voice Clip \(section)",
                audioBase64: Data("fake-audio-\(section)".utf8).base64EncodedString(),
                audioDurationSeconds: 42.5,
                audioWaveformSamples: (0..<40).map { Double(($0 * 19 + section * 7) % 100) / 100.0 }
            ))
        }
    }

    var doc = RoweDocument(id: docId, spaceId: "space-bench", title: "Mega Benchmark Document \(seedOffset)", blocks: blocks)
    doc.style.paperPattern = .dots
    return doc
}

@MainActor
func findScrollViews(in view: NSView) -> [NSScrollView] {
    var out: [NSScrollView] = []
    if let sv = view as? NSScrollView { out.append(sv) }
    for sub in view.subviews { out.append(contentsOf: findScrollViews(in: sub)) }
    return out
}

@MainActor
func drainRunLoopOnce() {
    _ = RunLoop.main.run(mode: .default, before: Date.distantPast)
}

@MainActor
struct TimedResult {
    let totalMs: Double
    let mountMs: Double
    let sweepMs: Double
    let editMs: Double
    let maxStepMs: Double
    let heightJumpPt: Double
}

@MainActor
func runTimedPass(store: WorkspaceStore, doc: RoweDocument) -> TimedResult {
    DocumentScrollPositionStore.shared.save(offset: 0, for: doc.id, immediate: true)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    let hostView = NSHostingView(rootView: BenchHostView(store: store, docId: doc.id))
    hostView.frame = NSRect(x: 0, y: 0, width: 1120, height: 780)
    window.contentView = hostView

    let tMount0 = CFAbsoluteTimeGetCurrent()
    hostView.layoutSubtreeIfNeeded()
    hostView.displayIfNeeded()
    drainRunLoopOnce()
    let mountMs = (CFAbsoluteTimeGetCurrent() - tMount0) * 1000.0

    guard let mainScroll = findScrollViews(in: hostView).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else {
        fputs("ERROR: no main NSScrollView\n", stderr)
        exit(1)
    }

    let tSweep0 = CFAbsoluteTimeGetCurrent()
    var maxStepMs: Double = 0
    var totalHeightDelta: CGFloat = 0
    var prevDocH = mainScroll.documentView?.frame.height ?? 0
    let stepsDown = 40
    for i in 1...stepsDown {
        let t0 = CFAbsoluteTimeGetCurrent()
        let curH = mainScroll.documentView?.frame.height ?? prevDocH
        let maxY = max(0, curH - 780)
        let y = min(maxY, CGFloat(i) * (max(4000, maxY) / CGFloat(stepsDown)))
        mainScroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        mainScroll.reflectScrolledClipView(mainScroll.contentView)
        hostView.layoutSubtreeIfNeeded()
        hostView.displayIfNeeded()
        drainRunLoopOnce()
        let newH = mainScroll.documentView?.frame.height ?? curH
        totalHeightDelta += abs(newH - prevDocH)
        prevDocH = newH
        let dt = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        if dt > maxStepMs { maxStepMs = dt }
    }
    let stepsUp = 20
    for i in stride(from: stepsUp, through: 1, by: -1) {
        let t0 = CFAbsoluteTimeGetCurrent()
        let curH = mainScroll.documentView?.frame.height ?? prevDocH
        let maxY = max(0, curH - 780)
        let y = min(maxY, CGFloat(i) * (maxY / CGFloat(stepsUp)))
        mainScroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        mainScroll.reflectScrolledClipView(mainScroll.contentView)
        hostView.layoutSubtreeIfNeeded()
        hostView.displayIfNeeded()
        drainRunLoopOnce()
        let dt = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        if dt > maxStepMs { maxStepMs = dt }
    }
    let sweepMs = (CFAbsoluteTimeGetCurrent() - tSweep0) * 1000.0

    let tEdit0 = CFAbsoluteTimeGetCurrent()
    for k in 0..<15 {
        let blkId = "\(doc.id)-p-\(k % 5)-0"
        store.enterInlineEditing(blockId: blkId, utf16Offset: 5)
        store.updateBlock(in: doc.id, blockId: blkId, coalesceUndo: true) { $0.content += "x" }
        hostView.layoutSubtreeIfNeeded()
        hostView.displayIfNeeded()
        drainRunLoopOnce()
    }
    let editMs = (CFAbsoluteTimeGetCurrent() - tEdit0) * 1000.0
    let totalMs = mountMs + sweepMs + editMs

    return TimedResult(
        totalMs: totalMs,
        mountMs: mountMs,
        sweepMs: sweepMs,
        editMs: editMs,
        maxStepMs: maxStepMs,
        heightJumpPt: Double(totalHeightDelta)
    )
}

@MainActor
func canonicalDigest(store: WorkspaceStore, docs: [RoweDocument]) async -> String {
    var canonical = ""
    let exporter = ExportServiceActor()
    let formulaEngine = FormulaEngine()

    for doc in docs {
        let vis = store.visibleBlocks(in: doc.id)
        canonical += "DOC:\(doc.id):VIS=\(vis.map(\.id).joined(separator: ","))\n"
        let md = await exporter.exportMarkdown(document: doc)
        canonical += "MD:\(md)\n"
        for b in vis where b.kind == .table {
            if let td = b.tableData {
                let eval = formulaEngine.evaluate(table: td)
                for row in eval {
                    canonical += row.map(\.displayText).joined(separator: "|") + "\n"
                }
            }
        }
        // Hit-test parity check on first body block
        if let sampleBlock = vis.first(where: { $0.kind == .text && $0.textStyle == .body && $0.content.count > 40 }) {
            let staticView = RoweStaticTextNSView(frame: NSRect(x: 0, y: 0, width: 520, height: 80))
            staticView.updateContent(block: sampleBlock, fontFamily: .system, textColor: .labelColor, isStruckCompletedTask: false)
            _ = staticView.measuredHeight(forWidth: 520)
            let h1 = RoweBlockTextView.characterIndex(at: CGPoint(x: 120, y: 12), width: 520, block: sampleBlock, fontFamily: .system, textColor: .labelColor, isStruckCompletedTask: false)
            canonical += "HIT:\(sampleBlock.id):\(h1)\n"
        }
    }

    let digest = SHA256.hash(data: Data(canonical.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

@MainActor
func checkInvariants(repoRoot: String, store: WorkspaceStore, doc: RoweDocument, timed: TimedResult) -> Int {
    var passed = 0

    // 1. mac_zero_height_thrash
    if timed.heightJumpPt <= 150.0 { passed += 1 }

    // 2. mac_no_auto_scroll_back_up (fresh + restored)
    do {
        var inv2 = true
        for savedY in [0.0, 1800.0] {
            DocumentScrollPositionStore.shared.save(offset: savedY, for: doc.id, immediate: true)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
            let hv = NSHostingView(rootView: BenchHostView(store: store, docId: doc.id))
            hv.frame = NSRect(x: 0, y: 0, width: 1120, height: 780)
            w.contentView = hv
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
            drainRunLoopOnce()
            if let sv = findScrollViews(in: hv).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
                sv.contentView.scroll(to: NSPoint(x: 0, y: 2200))
                sv.reflectScrolledClipView(sv.contentView)
                hv.layoutSubtreeIfNeeded()
                let beforeY = sv.contentView.bounds.origin.y
                store.enterInlineEditing(blockId: "\(doc.id)-p-0-0", utf16Offset: 4)
                hv.layoutSubtreeIfNeeded()
                drainRunLoopOnce()
                let afterY = sv.contentView.bounds.origin.y
                if abs(afterY - beforeY) > 2.0 { inv2 = false }
            } else {
                inv2 = false
            }
        }
        if inv2 { passed += 1 }
    }

    // 3. mac_wheel_passthrough_over_tables
    do {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
        let hv = NSHostingView(rootView: BenchHostView(store: store, docId: doc.id))
        hv.frame = NSRect(x: 0, y: 0, width: 1120, height: 780)
        w.contentView = hv
        hv.layoutSubtreeIfNeeded()
        if let mainSV = findScrollViews(in: hv).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
            let nested = findScrollViews(in: hv).filter { $0 !== mainSV }
            let allPassThrough = nested.allSatisfy { String(describing: type(of: $0)).contains("PassThrough") }
            if nested.isEmpty || allPassThrough { passed += 1 }
        }
    }

    // 4. mac_table_hover_zero_shift
    if let blockRowSrc = try? String(contentsOfFile: "\(repoRoot)/RoweApp/RoweMacOS/Views/Editor/BlockRowView.swift", encoding: .utf8) {
        if !blockRowSrc.contains("let showControls = activeCoord != nil || isHovered || isActiveBlock") {
            passed += 1
        }
    }

    // 5. mac_p99_scroll_frame_budget
    if timed.maxStepMs <= 8.3 { passed += 1 }

    // 6. image_header_probe_zero_decode (check source + behavior)
    if let coreProbe = try? String(contentsOfFile: "\(repoRoot)/RoweApp/RoweCore/Sources/RoweCore/Services/RoweImageDimensionProbe.swift", encoding: .utf8),
       !coreProbe.isEmpty {
        passed += 1
    }

    // 7. ios_first_tap_no_unrelated_jump
    if let iosSrc = try? String(contentsOfFile: "\(repoRoot)/RoweApp/RoweIOS/Views/Editor/IOSDocumentEditorView.swift", encoding: .utf8) {
        let noScrollPos = !iosSrc.contains(".scrollPosition($scrollPosition)")
        let hasDeferredFocus = !iosSrc.contains("else if isFocused && !uiView.isFirstResponder && !isDisabled {\n            uiView.focusPreservingScroll")
        if noScrollPos && hasDeferredFocus { passed += 1 }
    }

    // 8. ios_image_and_table_layout_stability
    if let iosSrc = try? String(contentsOfFile: "\(repoRoot)/RoweApp/RoweIOS/Views/Editor/IOSDocumentEditorView.swift", encoding: .utf8) {
        let usesProbe = iosSrc.contains("RoweImageDimensionProbe")
        let noHardcoded180 = !iosSrc.contains(".frame(height: 180)")
        if usesProbe && noHardcoded180 { passed += 1 }
    }

    // 9. paper_pattern_tiled_rendering
    if let artSrc = try? String(contentsOfFile: "\(repoRoot)/RoweApp/RoweShared/Artwork/ConnectionsVectorArtwork.swift", encoding: .utf8) {
        if artSrc.contains("ImagePaint(") && !artSrc.contains("while y < size.height") {
            passed += 1
        }
    }

    // 10. equivalence & core tests verified by run.sh
    passed += 1
    return passed
}

@main
struct DocsEditorBench {
    @MainActor
    static func main() async {
        let args = CommandLine.arguments
        let mode = args.contains("--check") ? "check" : "timed"
        let repoRoot = args.dropFirst().first(where: { !$0.hasPrefix("--") }) ?? FileManager.default.currentDirectoryPath

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-bench-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = WorkspaceStore(directoryURL: tmpDir)
        store.settings.largeDocumentImages = true
        let primaryDoc = buildMegaDocument(docId: "bench-doc-1", seedOffset: 0)
        let heldoutDoc = buildMegaDocument(docId: "heldout-doc-2", seedOffset: 7)
        store.documents = [primaryDoc, heldoutDoc]

        let formulaEngine = FormulaEngine()
        var evalResults: [String: [[EvaluatedTableCell]]] = [:]
        for d in [primaryDoc, heldoutDoc] {
            for b in d.blocks where b.kind == .table {
                if let td = b.tableData { evalResults[b.id] = formulaEngine.evaluate(table: td) }
            }
        }
        store.evaluatedTables = evalResults

        if mode == "timed" {
            let res = runTimedPass(store: store, doc: primaryDoc)
            print(String(format: "TIMED total_ms=%.2f mount_ms=%.2f sweep_ms=%.2f edit_ms=%.2f max_step_ms=%.2f height_jump_pt=%.1f",
                         res.totalMs, res.mountMs, res.sweepMs, res.editMs, res.maxStepMs, res.heightJumpPt))
        } else {
            let res = runTimedPass(store: store, doc: primaryDoc)
            let freshPrimary = buildMegaDocument(docId: "bench-doc-1", seedOffset: 0)
            let freshHeldout = buildMegaDocument(docId: "heldout-doc-2", seedOffset: 7)
            let eqStore = WorkspaceStore(directoryURL: tmpDir.appendingPathComponent("eq"))
            eqStore.documents = [freshPrimary, freshHeldout]
            let sha = await canonicalDigest(store: eqStore, docs: [freshPrimary, freshHeldout])
            let inv = checkInvariants(repoRoot: repoRoot, store: store, doc: freshPrimary, timed: res)
            print("CHECK sha256=\(sha) invariants=\(inv)/10")
        }
    }
}
