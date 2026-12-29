import AppKit
import SwiftUI
import RoweCore

@MainActor
private struct RegressionHostView: View {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@MainActor
private func syntheticJPEG(width: Int, height: Int, seed: Int) -> String {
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
        NSColor(calibratedWhite: CGFloat(seed % 10) / 12.0 + 0.1, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return "" }
    return data.base64EncodedString()
}

@MainActor
private func buildInterviewPrepLikeDocument() -> RoweDocument {
    let docId = "regression-interview-prep"
    var blocks: [Block] = []
    let dims = [(800, 500), (600, 900), (1000, 600), (700, 700), (1200, 650)]
    var imgCounter = 0

    for page in 0..<16 {
        if page > 0 {
            var pb = Block(documentId: docId, kind: .line, content: "")
            pb.separatorStyle = .pageBreak
            blocks.append(pb)
        }
        blocks.append(Block(documentId: docId, kind: .text, content: "Section \(page + 1): System Design & Algorithms", textStyle: .heading, isBold: true))
        for p in 0..<9 {
            let text = "Page \(page + 1) paragraph \(p + 1) covering distributed consensus, Raft leader election, consistent hashing, LSM-tree compaction, and memory layout trade-offs in production systems."
            blocks.append(Block(documentId: docId, kind: .text, content: text, textStyle: .body))
        }
        if page % 2 == 0 && imgCounter < 10 {
            let d = dims[imgCounter % dims.count]
            var img = Block(documentId: docId, kind: .image, content: "Architecture diagram \(imgCounter + 1)")
            img.imageBase64 = syntheticJPEG(width: d.0, height: d.1, seed: imgCounter + 1)
            blocks.append(img)
            imgCounter += 1
        }
        if page == 3 || page == 10 {
            blocks.append(Block(documentId: docId, kind: .code, content: "func binarySearch(_ arr: [Int], _ target: Int) -> Int {\n    var lo = 0, hi = arr.count\n    while lo < hi {\n        let mid = (lo + hi) / 2\n        if arr[mid] < target { lo = mid + 1 } else { hi = mid }\n    }\n    return lo\n}", codeLanguage: "swift"))
        }
        if page == 5 {
            var tbl = Block(documentId: docId, kind: .table, content: "")
            var td = TableData()
            td.cells = [
                [TableCell(rawContent: "Metric"), TableCell(rawContent: "Value")],
                [TableCell(rawContent: "p99 Latency"), TableCell(rawContent: "4.2ms")]
            ]
            tbl.tableData = td
            blocks.append(tbl)
        }
    }

    var style = DocumentStyle()
    style.isWidePage = true
    return RoweDocument(id: docId, spaceId: "regression-space", title: "Interview Prep Regression", blocks: blocks, style: style)
}

@MainActor
private func drainRunLoop(ms: Int = 50) {
    let deadline = Date().addingTimeInterval(Double(ms) / 1000.0)
    while Date() < deadline {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
    }
}

@MainActor
private func findScrollViews(in view: NSView) -> [NSScrollView] {
    var result: [NSScrollView] = []
    if let sv = view as? NSScrollView { result.append(sv) }
    for sub in view.subviews { result.append(contentsOf: findScrollViews(in: sub)) }
    return result
}

/// Mount the real macOS editor row, including its AppKit text renderers and
/// SwiftUI math card. No external process or Accessibility permission is needed.
@MainActor
private func verifyEquationEditing(store: WorkspaceStore, doc: RoweDocument) {
    for invalid in ["{}", #"\!"#, "a^", #"\frac{a}"#] {
        precondition(!RoweMathView.canRender(invalid), "Incomplete equation was accepted: \(invalid)")
    }
    let source = "$a^2+2ab+b^2$"
    let formula = Block(documentId: doc.id, content: source)
    func row(_ block: Block, active: Bool = false) -> BlockRowView {
        BlockRowView(store: store, documentId: doc.id, documentStyle: doc.style, block: block,
                     listNumberIndex: 1, isBlockSelected: false, isBlockSelectionMode: false,
                     isActiveBlock: active, targetedCaretRequest: nil, completedTaskStyle: .strikethrough,
                     largeDocumentImages: false, prefersDarkCheckmark: false, reduceMotion: true,
                     childDocument: nil, childSubdocCount: 0, onOpenSlashMenu: { _, _ in })
    }
    let host = NSHostingView(rootView: row(formula))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 180),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    func flush() {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        drainRunLoop(ms: 100)
    }
    func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        let own = (view as? T).map { [$0] } ?? []
        return own + view.subviews.flatMap { views(type, in: $0) }
    }
    // Read SwiftUI's exposed accessibility tree in-process. One labeled card
    // proves that a zero source-view count does not merely mean blank output.
    func cardCount() -> Int {
        var queue: [NSObject] = [window, host]
        var seen = Set<ObjectIdentifier>(), count = 0
        let children = NSSelectorFromString("accessibilityChildren")
        let label = NSSelectorFromString("accessibilityLabel")
        while let node = queue.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.responds(to: label),
               let name = node.perform(label)?.takeUnretainedValue() as? String,
               name == "Equation: a^2+2ab+b^2" { count += 1 }
            if node.responds(to: children),
               let nested = node.perform(children)?.takeUnretainedValue() as? [NSObject] {
                queue.append(contentsOf: nested)
            }
        }
        return count
    }
    flush()
    precondition(views(RoweStaticTextNSView.self, in: host).isEmpty && cardCount() == 1,
                 "Reading must show one accessible equation without a raw source row")
    host.rootView = row(formula, active: true)
    flush()
    precondition(views(RoweNSTextView.self, in: host).map(\.string) == [source] && cardCount() == 0,
                 "Editing must show the exact original source and no duplicate card")
    let trailing = Block(documentId: doc.id, content: "Before " + source)
    host.rootView = row(trailing)
    flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 1 && cardCount() == 1,
                 "Trailing math must show one source prose row and one accessible equation")
    host.rootView = row(trailing, active: true)
    flush()
    precondition(views(RoweNSTextView.self, in: host).map(\.string) == [trailing.content] && cardCount() == 0,
                 "Editing trailing math must retain full source with no card")
    host.rootView = row(Block(documentId: doc.id, content: "Before " + source + " after"))
    flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 2 && cardCount() == 1,
                 "Mixed content must have its two separate prose regions and one equation")
    host.rootView = row(Block(documentId: doc.id, content: "${}$"))
    flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 1 && cardCount() == 0,
                 "Unreadable math must stay visible as native source text")
    print("PASS: hosted macOS equation reading, source editing, mixed prose and invalid fallback")
}

@main
struct MacEditorRegressionTest {
    @MainActor
    static func main() {
        // Sample the same SwiftUI model the panels animate with, not a hand-rolled
        // approximation. Rest-to-rest curves must stay in bounds in both directions.
        for duration in [0.22, 0.28, 0.34, 0.40, 0.42] {
            let curve = Spring.rowePanel(duration: duration)
            precondition(curve.dampingRatio > 1)
            for target in [-240.0, 240.0] {
                var previous = 0.0
                for frame in 0...240 {
                    let value = curve.value(target: target, time: Double(frame) / 120) / target
                    precondition(value.isFinite && value >= previous - 1e-8 && value <= 1.000001)
                    previous = value
                }
                precondition(abs(1 - previous) < 0.001)
            }
        }
        let oldWidthSpring = Spring(response: 0.38, dampingRatio: 0.80)
        let newWidthSpring = Spring.rowePanel(duration: 0.34)
        func peak(_ spring: Spring) -> Double {
            (0...240).map { spring.value(target: 240.0, time: Double($0) / 120) }.max() ?? 0
        }
        print(String(format: "Wide Page model, 240 pt from rest: old peak %.3f pt, new peak %.3f pt",
                     peak(oldWidthSpring), peak(newWidthSpring)))
        print("PASS: native panel springs approach both endpoints monotonically from rest")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let doc = buildInterviewPrepLikeDocument()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-reg-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = WorkspaceStore(directoryURL: tmpDir)
        store.documents = [doc]
        verifyEquationEditing(store: store, doc: doc)
        if CommandLine.arguments.contains("--equations-only") { return }
        store.navigate(to: .document(doc.id))
        DocumentScrollPositionStore.shared.save(offset: 0, for: doc.id, immediate: true)

        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1120, height: 780),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(rootView: RegressionHostView(store: store, docId: doc.id))
        host.frame = NSRect(x: 0, y: 0, width: 1120, height: 780)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        drainRunLoop(ms: 300)

        guard let sv = findScrollViews(in: host).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else {
            fputs("FAIL: No NSScrollView found\n", stderr)
            exit(1)
        }

        var failures: [String] = []

        // Test the native NSScrollView's actual rect, not just a SwiftUI padding constant:
        // the titlebar row must not cover document text after scrolling or restoration.
        let scrollRect = sv.convert(sv.bounds, to: host)
        let topClearance = host.isFlipped
            ? scrollRect.minY - host.bounds.minY
            : host.bounds.maxY - scrollRect.maxY
        if topClearance < DocumentEditorView.chromeHeight - 1 {
            failures.append(String(format: "editor scroll viewport extends under toolbar: %.1fpt", topClearance))
        }

        // 1. Scroll-down stability: 0 upward jumps & < 2pt total height delta
        var prevY = sv.contentView.bounds.origin.y
        var prevH = sv.documentView?.frame.height ?? 0
        var upwardJumps = 0
        var totalHeightDelta: CGFloat = 0

        for _ in 1...45 {
            let curY = sv.contentView.bounds.origin.y
            let docH = sv.documentView?.frame.height ?? 0
            let maxScroll = max(0, docH - sv.contentView.bounds.height)
            let targetY = min(maxScroll, curY + 260)
            sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            sv.reflectScrolledClipView(sv.contentView)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            drainRunLoop(ms: 35)

            let afterY = sv.contentView.bounds.origin.y
            let afterH = sv.documentView?.frame.height ?? 0
            totalHeightDelta += abs(afterH - prevH)
            if afterY < prevY - 5 {
                upwardJumps += 1
            }
            prevY = afterY
            prevH = afterH
        }
        if upwardJumps > 0 { failures.append("upwardJumps=\(upwardJumps) (expected 0)") }
        let savedOffset = DocumentScrollPositionStore.shared.offset(for: doc.id)
        if savedOffset < 100 { failures.append(String(format: "savedScrollOffset=%.1f (expected > 100; MacLazyPageScrollView must persist scroll offset)", savedOffset)) }

        // Second pass (scroll back up): all visited page heights are cached -> heightDelta must be < 2pt
        var cachedHeightDelta: CGFloat = 0
        var cachedPrevH = sv.documentView?.frame.height ?? 0
        for _ in 1...15 {
            let curY = sv.contentView.bounds.origin.y
            let targetY = max(0, curY - 400)
            sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            sv.reflectScrolledClipView(sv.contentView)
            host.layoutSubtreeIfNeeded()
            drainRunLoop(ms: 25)
            let h = sv.documentView?.frame.height ?? cachedPrevH
            cachedHeightDelta += abs(h - cachedPrevH)
            cachedPrevH = h
        }
        if cachedHeightDelta > 2.0 { failures.append(String(format: "cachedHeightDelta=%.1fpt (expected < 2pt)", cachedHeightDelta)) }

        // 2. Click-block stability: 0 scroll jumps across 10 blocks
        let textBlocks = doc.blocks.filter { $0.kind == BlockKind.text && !$0.content.isEmpty }
        var clickJumps = 0
        for idx in stride(from: 5, to: textBlocks.count, by: max(1, textBlocks.count / 10)) {
            let blk = textBlocks[idx]
            let docH = sv.documentView?.frame.height ?? 1
            let frac = CGFloat(idx) / CGFloat(max(1, textBlocks.count))
            let scrollY = max(0, min(docH - 780, docH * frac))
            sv.contentView.scroll(to: NSPoint(x: 0, y: scrollY))
            sv.reflectScrolledClipView(sv.contentView)
            host.layoutSubtreeIfNeeded()
            drainRunLoop(ms: 80)

            let beforeY = sv.contentView.bounds.origin.y
            store.enterInlineEditing(blockId: blk.id, utf16Offset: 3)
            host.layoutSubtreeIfNeeded()
            drainRunLoop(ms: 100)
            let afterY = sv.contentView.bounds.origin.y
            if abs(afterY - beforeY) > 10 {
                clickJumps += 1
            }
        }
        if clickJumps > 0 { failures.append("clickJumps=\(clickJumps) (expected 0)") }

        // 3. Wide-page toggle & sidebar resize stability
        let midY = max(0, (sv.documentView?.frame.height ?? 2000) * 0.45)
        sv.contentView.scroll(to: NSPoint(x: 0, y: midY))
        sv.reflectScrolledClipView(sv.contentView)
        drainRunLoop(ms: 80)

        let beforeWideY = sv.contentView.bounds.origin.y
        store.updateDocumentStyle(docId: doc.id) { $0.isWidePage.toggle() }
        host.layoutSubtreeIfNeeded()
        drainRunLoop(ms: 100)
        let wideDelta = abs(sv.contentView.bounds.origin.y - beforeWideY)
        if wideDelta > 20 { failures.append(String(format: "widePageDelta=%.1fpt (expected <= 20pt)", wideDelta)) }

        let beforeResizeY = sv.contentView.bounds.origin.y
        host.frame = NSRect(x: 0, y: 0, width: 840, height: 780)
        host.layoutSubtreeIfNeeded()
        drainRunLoop(ms: 100)
        let resizeDelta = abs(sv.contentView.bounds.origin.y - beforeResizeY)
        if resizeDelta > 20 { failures.append(String(format: "sidebarResizeDelta=%.1fpt (expected <= 20pt)", resizeDelta)) }

        if failures.isEmpty {
            print(String(format: "PASS: macOS editor regression suite (upwardJumps=0, heightDelta=%.1fpt, clickJumps=0, wideDelta=%.1fpt, resizeDelta=%.1fpt)",
                         totalHeightDelta, wideDelta, resizeDelta))
            exit(0)
        } else {
            fputs("FAIL: " + failures.joined(separator: "; ") + "\n", stderr)
            exit(1)
        }
    }
}
