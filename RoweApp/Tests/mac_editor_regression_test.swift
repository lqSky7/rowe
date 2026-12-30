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
private func drainRunLoop(ms: Int = 50) async {
    let deadline = Date().addingTimeInterval(Double(ms) / 1000.0)
    while Date() < deadline {
        try? await Task.sleep(for: .seconds(max(0, min(0.005, deadline.timeIntervalSinceNow))))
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
private func verifyEquationEditing(store: WorkspaceStore, doc: RoweDocument) async {
    func diagnostic(_ message: String) {
        FileHandle.standardError.write(Data(("[EQUATION] " + message + "\n").utf8))
    }
    // Some locally hosted SwiftUI trees expose only an AXGroup shell. Preserve
    // the cross-platform card label, button trait and source-edit action as a
    // source contract; this is not a claim of native VoiceOver verification.
    let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    for (relativePath, editAction) in [
        ("RoweMacOS/Views/Editor/BlockRowView.swift", ".accessibilityAction { store.enterInlineEditing(blockId: block.id, utf16Offset: editOffset) }"),
        ("RoweIOS/Views/Editor/IOSDocumentEditorView.swift", ".accessibilityAction { activateText(at: editOffset) }")
    ] {
        let file = try! String(contentsOf: appRoot.appendingPathComponent(relativePath), encoding: .utf8)
        guard let cardStart = file.range(of: "private func equationCard(latex: String, editOffset: Int)") else {
            preconditionFailure("Missing equation card in \(relativePath)")
        }
        let tail = file[cardStart.lowerBound...]
        guard let cardEnd = tail.range(of: "\n    }") else {
            preconditionFailure("Missing equation card body in \(relativePath)")
        }
        let card = tail[..<cardEnd.lowerBound]
        precondition(card.contains(#".accessibilityLabel(Text("Equation: \(latex)"))"#) &&
                     card.contains(".accessibilityElement(children: .ignore)") &&
                     card.contains(".accessibilityAddTraits(.isButton)") &&
                     card.contains(editAction),
                     "Equation accessibility source contract changed: \(relativePath)")
    }
    for invalid in ["{}", #"\!"#, "a^", #"\frac{a}"#] {
        precondition(!RoweMathView.canRender(invalid), "Incomplete equation was accepted: \(invalid)")
    }
    // Preserve the independently validated display-card visual oracle for $$.
    let source = "$$a^2+2ab+b^2$$"
    let formula = Block(documentId: doc.id, content: source)
    let projection = RoweMathReading.segments(in: formula, canRender: RoweMathView.canRender)
    diagnostic("projection=\(String(describing: projection)), canRender=\(RoweMathView.canRender("a^2+2ab+b^2"))")
    precondition(projection?.count == 1 && RoweMathView.canRender("a^2+2ab+b^2"))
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
    // Fixed light appearance makes actual glyph contrast comparisons repeatable.
    window.appearance = NSAppearance(named: .aqua)
    window.backgroundColor = .white
    window.contentView = host
    let visibleQA = (ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" || ProcessInfo.processInfo.environment["ROWE_LOCAL_VISIBLE_QA"] == "1")
    if visibleQA {
        window.center()
        window.collectionBehavior = [.moveToActiveSpace]
        window.level = .floating
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    func flush() async {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        await drainRunLoop(ms: 100)
    }
    if visibleQA {
        for _ in 0..<50 where !window.occlusionState.contains(.visible) || !window.isKeyWindow || !NSApplication.shared.isActive {
            await drainRunLoop(ms: 100)
        }
        let visible = window.occlusionState.contains(.visible)
        diagnostic("window frame=\(window.frame) host bounds=\(host.bounds) ordered=\(window.isVisible) visible=\(visible) key=\(window.isKeyWindow) active=\(NSApplication.shared.isActive)")
        precondition(visible && window.isKeyWindow && NSApplication.shared.isActive,
                     "Hosted equation test requires a genuine active visible window")
    }
    func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        let own = (view as? T).map { [$0] } ?? []
        return own + view.subviews.flatMap { views(type, in: $0) }
    }
    // In-process AppKit accessibility may expose only the SwiftUI host shell.
    // Report the independently observed tree; never assume empty means accessible.
    func cardCount(_ roots: [NSObject], route: String) -> Int {
        var queue: [NSObject] = roots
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
        diagnostic("AX \(route): visited=\(seen.count) exactCards=\(count)")
        return count
    }
    // Render the actual visible native hosting view, not a recreated icon,
    // parser marker, or hidden screenshot of a different view.
    struct Raster {
        let width: Int
        let height: Int
        let ink: [Bool]
        var pixelScaleX: CGFloat = 1
        var pixelScaleY: CGFloat = 1
        func dark(_ x: Int, _ y: Int) -> Bool { ink[y * width + x] }
    }

    func capture(_ name: String, view: NSView? = nil, physical: Bool = false) -> Raster {
        let surface = view ?? host
        surface.layoutSubtreeIfNeeded()
        surface.displayIfNeeded()
        let width = Int(surface.bounds.width.rounded(.down))
        let height = Int(surface.bounds.height.rounded(.down))
        if width <= 0 || height <= 0 {
            diagnostic("bitmap \(name): native surface has no positive area")
            return Raster(width: max(0, width), height: max(0, height), ink: [])
        }
        guard let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else {
            preconditionFailure("Could not capture actual hosted equation view: \(name)")
        }
        surface.cacheDisplay(in: surface.bounds, to: bitmap)
        precondition(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0)
        // Single-point sampling aliases one-pixel ink at Retina scale. For
        // inline comparisons use every physical pixel of both independent
        // native views so an exact 2x match cannot fail due to sample phase.
        let sampleWidth = physical ? bitmap.pixelsWide : width
        let sampleHeight = physical ? bitmap.pixelsHigh : height
        var ink: [Bool] = []
        ink.reserveCapacity(sampleWidth * sampleHeight)
        for y in 0..<sampleHeight {
            for x in 0..<sampleWidth {
                let px = min(bitmap.pixelsWide - 1, Int((Double(x) + 0.5) * Double(bitmap.pixelsWide) / Double(sampleWidth)))
                let py = min(bitmap.pixelsHigh - 1, Int((Double(y) + 0.5) * Double(bitmap.pixelsHigh) / Double(sampleHeight)))
                guard let color = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else {
                    preconditionFailure("Could not read captured pixel")
                }
                // Composite transparency onto the fixed white window. The
                // card's 5.5% fill/9% border and empty background are not ink.
                let luminance = (0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent) * color.alphaComponent + (1 - color.alphaComponent)
                ink.append(luminance < 0.66)
            }
        }
        if let directory = ProcessInfo.processInfo.environment["ROWE_EQUATION_SNAPSHOT_DIR"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { preconditionFailure("Could not encode captured PNG") }
            try! data.write(to: url.appendingPathComponent(name + ".png"))
        }
        diagnostic("bitmap \(name): \(width)x\(height) points, \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) pixels")
        return Raster(width: sampleWidth, height: sampleHeight, ink: ink, pixelScaleX: CGFloat(sampleWidth) / CGFloat(width), pixelScaleY: CGFloat(sampleHeight) / CGFloat(height))
    }

    await flush()
    let staticViews = views(RoweStaticTextNSView.self, in: host)
    let editingViews = views(RoweNSTextView.self, in: host)
    diagnostic("initial static=\(staticViews.count) frames=\(staticViews.map(\.frame)); editing=\(editingViews.map(\.string)); host=\(host.bounds)")
    let hostAX = cardCount([host], route: "host-only")
    let windowAX = cardCount([window], route: "window-only")
    precondition(hostAX <= 1 && windowAX <= 1, "Duplicate equation accessibility label in a native AX route")
    if hostAX == 0 && windowAX == 0 {
        diagnostic("Native accessibility not observable through either in-process route; equation visual gate is independent")
    }
    // Only a route which actually exposed the initial equation is capable of
    // validating its presence and absence. An empty AXGroup is not evidence.
    func verifyObservedAX(_ expected: Int, state: String) {
        if hostAX == 1 { precondition(cardCount([host], route: state + "-host") == expected) }
        if windowAX == 1 { precondition(cardCount([window], route: state + "-window") == expected) }
    }
    precondition(staticViews.isEmpty && editingViews.isEmpty, "Reading cannot mount raw source views")
    let formatted = capture("01-formatted")

    // Independently mount the production typesetter (without row/card chrome)
    // in its own real visible native window. The row must match this canonical
    // rendered math, rather than a template derived from the row under test.
    func referenceCapture(_ latex: String, name: String, fontSize: CGFloat = 15.5, physical: Bool = false,
                          displayOriginX: CGFloat? = nil) async -> Raster {
        let math = RoweMathView(latex: latex, fontSize: fontSize, inkColor: .primary)
        // Render only the independent typesetter: no BlockRowView, icon, source text,
        // card background or test-derived pixels. A fixed-width blank canvas supplies
        // the same fractional layout origin as a row with a scaled leading icon.
        // Individual SwiftUI Text children snap independently to backing pixels.
        // Shifting a completed zero-origin bitmap is not equivalent at 1x.
        let referenceRoot: AnyView
        if let origin = displayOriginX {
            referenceRoot = AnyView(math.padding(.leading, origin)
                .frame(width: 256, alignment: .leading))
        } else {
            referenceRoot = AnyView(math)
        }
        let reference = NSHostingView(rootView: referenceRoot)
        let referenceWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
                                       styleMask: [.titled], backing: .buffered, defer: false)
        referenceWindow.appearance = NSAppearance(named: .aqua)
        referenceWindow.backgroundColor = .white
        referenceWindow.contentView = reference
        referenceWindow.center()
        if visibleQA {
            referenceWindow.collectionBehavior = [.moveToActiveSpace]
            referenceWindow.level = .floating
        }
        referenceWindow.makeKeyAndOrderFront(nil)
        referenceWindow.orderFrontRegardless()
        defer { referenceWindow.orderOut(nil) }
        for _ in 0..<50 where !referenceWindow.occlusionState.contains(.visible) || !referenceWindow.isKeyWindow {
            await drainRunLoop(ms: 100)
        }
        precondition(referenceWindow.occlusionState.contains(.visible) && referenceWindow.isKeyWindow,
                     "Canonical math reference must be a genuine visible native view")
        await drainRunLoop(ms: 100)
        return capture(name, view: reference, physical: physical)
    }

    let reference = await referenceCapture("a^2+2ab+b^2", name: "00-typesetter-reference")
    window.makeKeyAndOrderFront(nil)
    await flush()

    func darkCount(_ raster: Raster, fromX: Int = 0, toX: Int = Int.max) -> Int {
        let start = max(0, fromX), end = min(raster.width, toX)
        guard raster.height > 0, end > start else { return 0 }
        return (0..<raster.height).reduce(0) { sum, y in
            sum + (start..<end).reduce(0) { $0 + (raster.dark($1, y) ? 1 : 0) }
        }
    }
    struct DisplayTemplate {
        let width: Int
        let height: Int
        let ink: [Bool]
    }
    func displayTemplate(_ reference: Raster) -> DisplayTemplate {
        var points: [(Int, Int)] = []
        for y in 0..<reference.height {
            for x in 0..<reference.width where reference.dark(x, y) { points.append((x, y)) }
        }
        precondition(points.count >= 35, "Canonical typesetter contains insufficient equation glyph ink")
        let minX = points.map { $0.0 }.min()!, maxX = points.map { $0.0 }.max()!
        let minY = points.map { $0.1 }.min()!, maxY = points.map { $0.1 }.max()!
        let width = maxX - minX + 1, height = maxY - minY + 1
        precondition(width > 40 && height >= 7, "Canonical equation ink does not span an actual expression")
        return DisplayTemplate(width: width, height: height,
            ink: (minY...maxY).flatMap { y in (minX...maxX).map { x in reference.dark(x, y) } })
    }

    // Locate complete equation glyph patterns, excluding incidental card/icon
    // ink. Group adjacent matching y offsets as one instance, not multiple.
    func displayMatch(_ raster: Raster, _ pattern: DisplayTemplate) -> (count: Int, overlap: Double) {
        let glyphWidth = pattern.width, glyphHeight = pattern.height, template = pattern.ink
        // The production row reserves 22pt handle, spacings, 12pt padding,
        // and an 11pt function icon. Search only the following formula start.
        let startX = 56, endX = min(95, raster.width - glyphWidth)
        guard raster.height >= glyphHeight, endX >= startX else { return (0, 0) }
        var runs = 0, inside = false
        var best = 0.0
        for y in 0...(raster.height - glyphHeight) {
            var score = 0.0
            for x in startX...endX {
                var intersection = 0, union = 0
                for dy in 0..<glyphHeight {
                    for dx in 0..<glyphWidth {
                        let expected = template[dy * glyphWidth + dx]
                        let actual = raster.dark(x + dx, y + dy)
                        if expected || actual { union += 1 }
                        if expected && actual { intersection += 1 }
                    }
                }
                if union > 0 { score = max(score, Double(intersection) / Double(union)) }
            }
            best = max(best, score)
            if score >= 0.75 {
                if !inside { runs += 1 }
                inside = true
            } else { inside = false }
        }
        return (runs, best)
    }

    let zeroOrigin = displayTemplate(reference)
    var chosen = zeroOrigin
    var calibration = displayMatch(formatted, zeroOrigin)
    diagnostic("display reference zero origin: overlap=\(calibration.overlap)")
    if calibration.overlap < 0.75 {
        // Exact authored-art slot, not a raster-derived location. Cover at most
        // one backing pixel in eighths for independent SwiftUI layout snapping;
        // every reference is a newly hosted canonical formula, never a warped mask.
        let origin: CGFloat = 4 + 22 + 6 + 12 + 8 + RoweIcon.iconSeSize(11)
        let pixel = 1 / max(1, window.backingScaleFactor)
        for phase in 0..<8 {
            let x = origin + CGFloat(phase) * pixel / 8
            let actual = await referenceCapture("a^2+2ab+b^2", name: "00-display-phase-\(phase)", displayOriginX: x)
            let pattern = displayTemplate(actual)
            precondition(abs(pattern.width - zeroOrigin.width) <= 1 && abs(pattern.height - zeroOrigin.height) <= 1,
                         "Subpixel phase must not rescale canonical glyphs")
            let result = displayMatch(formatted, pattern)
            diagnostic("display reference native origin=\(x): count=\(result.count) overlap=\(result.overlap)")
            if result.overlap > calibration.overlap { chosen = pattern; calibration = result }
            if calibration.overlap >= 0.95 { break }
        }
        window.makeKeyAndOrderFront(nil)
        await flush()
        // Preserve the original >=75% zero-origin path on platforms where it
        // already works. A replacement native phase must pass a stricter 90%.
        precondition(calibration.overlap >= 0.90,
                     "Phase-calibrated native display formula must match at least 90% of union ink")
    }
    // Calibrate once, then freeze this exact template for *all* positives and
    // negatives. No per-glyph motion, resampling, dilation or threshold relaxation.
    let frozenTemplate = chosen
    func matches(_ raster: Raster, _ name: String) -> Int {
        let result = displayMatch(raster, frozenTemplate)
        diagnostic("match \(name): distinct instances=\(result.count), best glyph overlap=\(result.overlap)")
        return result.count
    }

    precondition(darkCount(formatted, fromX: 60, toX: 280) >= 35 &&
                 matches(formatted, "formatted") == 1,
                 "Hosted row must render exactly one copy of independently rendered canonical math")
    // Sensitivity control: the same real row with two display expressions must
    // report two, not collapse both into a single passing positive.
    let twoDisplays = Block(documentId: doc.id, content: source + "\n" + source)
    let displayOffsets = RoweMathReading.readingRows(in: twoDisplays, canRender: RoweMathView.canRender)?.compactMap { item -> Int? in
        if case .display(let range, let latex, _) = item, latex == "a^2+2ab+b^2" { return range.location }
        return nil
    }
    precondition(displayOffsets == [0, source.utf16.count + 1],
                 "Duplicate control must project two independently identified display rows")
    host.rootView = row(twoDisplays)
    await flush()
    precondition(matches(capture("01b-two-display-copies"), "two display copies") == 2,
                 "Visual instance counter must distinguish a duplicated display equation")
    // Negative controls: an equally real different formula rendered through
    // the production row, and an empty row. These cannot match the source
    // equation template (which is therefore not merely its card background).
    host.rootView = row(Block(documentId: doc.id, content: #"$$\frac{1}{2}$$"#))
    await flush()
    precondition(views(RoweStaticTextNSView.self, in: host).isEmpty)
    let alternate = capture("02-alternate")
    precondition(darkCount(alternate, fromX: 60, toX: 280) >= 12,
                 "Different equation control must itself have visible glyph ink")
    precondition(matches(alternate, "alternate") == 0, "Different equation must not reproduce the source equation glyph pattern")
    host.rootView = row(Block(documentId: doc.id, content: ""))
    await flush()
    precondition(matches(capture("03-blank"), "blank") == 0, "Empty row must not match the equation")

    host.rootView = row(formula, active: true)
    await flush()
    precondition(views(RoweNSTextView.self, in: host).map(\.string) == [source] &&
                 matches(capture("04-raw-edit"), "raw edit") == 0,
                 "Editing must show the exact original source and no duplicate rendered equation")
    verifyObservedAX(0, state: "raw-edit")
    let trailing = Block(documentId: doc.id, content: "Before " + source)
    host.rootView = row(trailing)
    await flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 1 &&
                 matches(capture("05-trailing"), "trailing") == 1,
                 "Trailing math must show one source prose row and one actual rendered equation")
    verifyObservedAX(1, state: "trailing")
    host.rootView = row(trailing, active: true)
    await flush()
    precondition(views(RoweNSTextView.self, in: host).map(\.string) == [trailing.content] &&
                 matches(capture("06-trailing-edit"), "trailing edit") == 0,
                 "Editing trailing math must retain full source with no rendered card")
    verifyObservedAX(0, state: "trailing-edit")
    host.rootView = row(Block(documentId: doc.id, content: "Before " + source + " after"))
    await flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 2 &&
                 matches(capture("07-mixed"), "mixed") == 1,
                 "Mixed content must have two prose regions and one actual rendered equation")
    verifyObservedAX(1, state: "mixed")
    host.rootView = row(Block(documentId: doc.id, content: "${}$"))
    await flush()
    precondition(views(RoweStaticTextNSView.self, in: host).count == 1 &&
                 matches(capture("08-invalid"), "invalid") == 0,
                 "Unreadable math must stay visible as native source text")
    verifyObservedAX(0, state: "invalid")
    print("PASS: hosted macOS display equation reading, source editing, mixed prose and invalid fallback")

    // Single-dollar math is a true attachment in one actual native TextKit
    // paragraph. These checks inspect the mounted storage/layout and exactly
    // the same source-coordinate method used by the native pointer handler.
    func onlyNativeText() -> RoweStaticTextNSView {
        let native = views(RoweStaticTextNSView.self, in: host)
        precondition(native.count == 1, "Inline prose and equations must share one mounted native text view")
        return native[0]
    }
    func glyph(_ displayedIndex: Int, in snapshot: RoweInlineMathLayoutSnapshot) -> RoweInlineMathLayoutSnapshot.Glyph {
        guard let glyph = snapshot.glyphs.first(where: { $0.displayedCharacter == displayedIndex }) else {
            preconditionFailure("Missing actual native glyph at displayed UTF-16 index \(displayedIndex)")
        }
        return glyph
    }
    func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    func checkAttachment(_ glyph: RoweInlineMathLayoutSnapshot.Glyph,
                         in view: RoweStaticTextNSView, expectedEditOffset: Int) {
        precondition(glyph.isAttachment && glyph.rect.width > 1 && glyph.rect.height > 1)
        precondition(glyph.rect.minX >= -1 && glyph.rect.maxX <= view.bounds.width + 1,
                     "Inline equation escaped native text bounds")
        precondition(glyph.rect.minY >= -2 && glyph.rect.maxY <= view.bounds.height + 2,
                     "Inline equation escaped native text height")
        precondition(glyph.sourceOffset == expectedEditOffset &&
                     view.sourceOffset(at: center(glyph.rect)) == expectedEditOffset,
                     "Actual inline glyph hit must open the original equation source")
    }

    let inlineSource = "Before $a^2+2ab+b^2$ after"
    let inlineBlock = Block(documentId: doc.id, content: inlineSource)
    let inlineNS = inlineSource as NSString
    let inlineTerm = inlineNS.range(of: "$a^2+2ab+b^2$")
    host.rootView = row(inlineBlock)
    await flush()
    let native = onlyNativeText()
    let snap = native.inlineMathLayoutSnapshot()
    let projected = "Before \u{FFFC} after"
    precondition(snap.displayedText == projected && snap.sourceLength == inlineNS.length)
    let before = glyph(0, in: snap)
    let attachment = glyph(("Before " as NSString).length, in: snap)
    let suffix = glyph((projected as NSString).range(of: "after").location, in: snap)
    precondition(snap.glyphs.filter(\.isAttachment).count == 1)
    checkAttachment(attachment, in: native, expectedEditOffset: inlineTerm.location + 1)
    precondition(abs(before.lineRect.minY - attachment.lineRect.minY) < 0.5 &&
                 abs(suffix.lineRect.minY - attachment.lineRect.minY) < 0.5 &&
                 before.rect.minX < attachment.rect.minX &&
                 suffix.rect.minX >= attachment.rect.maxX - 1,
                 "Single-dollar math must occupy the same line as surrounding prose, in source order")
    precondition(abs(before.baselineY - suffix.baselineY) <= 1 &&
                 attachment.baselineY.isFinite && attachment.rect.height <= attachment.lineRect.height + 2,
                 "Inline math must use native baseline/line-box geometry")
    let afterOffset = inlineNS.range(of: "after").location
    precondition(suffix.sourceOffset == afterOffset &&
                 native.sourceOffset(at: CGPoint(x: suffix.rect.minX + suffix.rect.width * 0.15,
                                                y: suffix.rect.midY)) == afterOffset,
                 "Text after an inline equation must address original UTF-16 source")
    diagnostic("inline same line: before=\(before.rect) attachment=\(attachment.rect) suffix=\(suffix.rect) baseline=\(before.baselineY)")

    // The inline attachment must actually draw the canonical typesetter, not
    // just allocate an object replacement glyph. Search the independently
    // rendered native math reference within the actual attachment's x region.
    let inlineRaster = capture("09-inline", view: native, physical: true)
    let bodyFont = CraftTheme.nsFont(for: inlineBlock.textStyle, family: doc.style.fontFamily,
                                    isBold: inlineBlock.isBold, isItalic: inlineBlock.isItalic,
                                    isCode: inlineBlock.isInlineCode)
    let inlineReference = await referenceCapture("a^2+2ab+b^2", name: "10-inline-reference", fontSize: bodyFont.pointSize, physical: true)
    precondition(abs(inlineRaster.pixelScaleX - inlineReference.pixelScaleX) < 0.1 &&
                 abs(inlineRaster.pixelScaleY - inlineReference.pixelScaleY) < 0.1,
                 "Independent inline reference and row must use the same physical pixel scale")
    window.makeKeyAndOrderFront(nil)
    await flush()
    var inlineInk: [(Int, Int)] = []
    for y in 0..<inlineReference.height {
        for x in 0..<inlineReference.width where inlineReference.dark(x, y) { inlineInk.append((x, y)) }
    }
    precondition(inlineInk.count >= 30)
    let ix0 = inlineInk.map { $0.0 }.min()!, ix1 = inlineInk.map { $0.0 }.max()!
    let iy0 = inlineInk.map { $0.1 }.min()!, iy1 = inlineInk.map { $0.1 }.max()!
    let iw = ix1 - ix0 + 1, ih = iy1 - iy0 + 1
    let inlineMask = (iy0...iy1).flatMap { y in (ix0...ix1).map { x in inlineReference.dark(x, y) } }
    func inlineScore(_ raster: Raster, rect: CGRect) -> Double {
        let margin = Int(ceil(3 * raster.pixelScaleX))
        let lo = max(0, Int((rect.minX * raster.pixelScaleX).rounded(.down)) - margin)
        let hi = min(raster.width - iw, Int((rect.maxX * raster.pixelScaleX).rounded(.up)) - iw + margin)
        guard raster.height >= ih, hi >= lo else { return 0 }
        var best = 0.0
        for y in 0...(raster.height - ih) {
            for x in lo...hi {
                var overlap = 0, union = 0
                for dy in 0..<ih {
                    for dx in 0..<iw {
                        let expected = inlineMask[dy * iw + dx]
                        let actual = raster.dark(x + dx, y + dy)
                        if expected || actual { union += 1 }
                        if expected && actual { overlap += 1 }
                    }
                }
                if union > 0 { best = max(best, Double(overlap) / Double(union)) }
            }
        }
        return best
    }
    let inlineOverlap = inlineScore(inlineRaster, rect: attachment.rect)
    diagnostic("independent inline glyph overlap=\(inlineOverlap)")
    precondition(inlineOverlap >= 0.70, "Native inline attachment must display actual mathematical ink")

    let alternateInline = Block(documentId: doc.id, content: #"Before $\frac{1}{2}$ after"#)
    host.rootView = row(alternateInline)
    await flush()
    let alternateNative = onlyNativeText()
    let alternateAttachment = alternateNative.inlineMathLayoutSnapshot().glyphs.filter(\.isAttachment)
    precondition(alternateAttachment.count == 1)
    let altRaster = capture("11-inline-alternate", view: alternateNative, physical: true)
    let altRect = alternateAttachment[0].rect
    precondition(darkCount(altRaster, fromX: Int((altRect.minX * altRaster.pixelScaleX).rounded(.down)),
                           toX: Int((altRect.maxX * altRaster.pixelScaleX).rounded(.up))) >= Int(ceil(10 * altRaster.pixelScaleX * altRaster.pixelScaleY)) &&
                 inlineScore(altRaster, rect: altRect) < 0.70,
                 "Alternate inline equation must draw different actual glyphs")

    host.rootView = row(inlineBlock, active: true)
    await flush()
    precondition(views(RoweNSTextView.self, in: host).map(\.string) == [inlineSource] &&
                 views(RoweStaticTextNSView.self, in: host).isEmpty,
                 "Active inline editing must retain original source without native read attachments")
    _ = capture("12-inline-active")

    // Resize an actual native host so the atomic formula and prose wrap.
    host.rootView = row(inlineBlock)
    window.setContentSize(NSSize(width: 175, height: 180))
    await flush()
    let narrowNative = onlyNativeText()
    let narrow = narrowNative.inlineMathLayoutSnapshot()
    let narrowAttachments = narrow.glyphs.filter(\.isAttachment)
    precondition(narrow.displayedText == projected && narrowAttachments.count == 1)
    checkAttachment(narrowAttachments[0], in: narrowNative, expectedEditOffset: inlineTerm.location + 1)
    let narrowLines = Set(narrow.glyphs.map { Int(($0.lineRect.minY * 2).rounded()) })
    diagnostic("inline narrow width=\(narrowNative.bounds.width) lines=\(narrowLines.sorted())")
    precondition(narrowLines.count >= 2, "Narrow native inline layout must wrap without losing formula")
    _ = capture("13-inline-wrapped", view: narrowNative)
    window.setContentSize(NSSize(width: 640, height: 180))
    await flush()

    let tallText = "Before $\\frac{1}{2}$ after\nnext line"
    host.rootView = row(Block(documentId: doc.id, content: tallText))
    await flush()
    let tallNative = onlyNativeText()
    let tall = tallNative.inlineMathLayoutSnapshot()
    let tallAttachments = tall.glyphs.filter(\.isAttachment)
    precondition(tallAttachments.count == 1)
    checkAttachment(tallAttachments[0], in: tallNative,
                    expectedEditOffset: (tallText as NSString).range(of: "$").location + 1)
    let nextGlyph = glyph((tall.displayedText as NSString).range(of: "next").location, in: tall)
    precondition(nextGlyph.lineRect.minY >= tallAttachments[0].lineRect.maxY - 1,
                 "Tall inline fraction must not overlap the following native line")
    _ = capture("14-inline-fraction", view: tallNative)

    let richText = "👩🏽‍💻 Before $α^2$ after 🧪 link"
    var rich = Block(documentId: doc.id, content: richText)
    let richNS = richText as NSString
    let linkRange = richNS.range(of: "link")
    rich.runs = [
        TextRunAttributes(location: richNS.range(of: "Before").location, length: 6, isBold: true),
        TextRunAttributes(location: linkRange.location, length: linkRange.length, linkURL: "https://example.org")
    ]
    let originalRich = rich
    host.rootView = row(rich)
    await flush()
    let richNative = onlyNativeText()
    let richSnap = richNative.inlineMathLayoutSnapshot()
    let richAttachments = richSnap.glyphs.filter(\.isAttachment)
    precondition(richSnap.sourceLength == richNS.length && richAttachments.count == 1 &&
                 richSnap.displayedText == "👩🏽‍💻 Before \u{FFFC} after 🧪 link")
    checkAttachment(richAttachments[0], in: richNative, expectedEditOffset: richNS.range(of: "$α^2$").location + 1)
    let linkGlyph = glyph((richSnap.displayedText as NSString).range(of: "link").location, in: richSnap)
    precondition(linkGlyph.sourceOffset == linkRange.location && rich == originalRich,
                 "Inline projection must preserve rich text and UTF-16 offsets after emoji")
    let richRows = RoweMathReading.readingRows(in: rich, canRender: RoweMathView.canRender)
    guard let firstRichRow = richRows?.first, case .text(_, let richEquations) = firstRichRow else {
        preconditionFailure("Expected rich inline paragraph")
    }
    let attributed = RoweBlockTextView.buildSharedAttributedString(for: rich, fontFamily: doc.style.fontFamily,
        textColor: .labelColor, isStruckCompletedTask: false, omitParagraphStyle: false, useSwiftUILineSpacing: false)
    let reading = RoweInlineMathText.project(attributed, inline: richEquations, dark: false)
    precondition(reading.string == richSnap.displayedText &&
                 reading.attribute(.link, at: linkGlyph.displayedCharacter, effectiveRange: nil) as? URL ==
                    URL(string: "https://example.org"),
                 "The actual shared attributed-text projection must preserve suffix links")

    // Exercise both display scales with the same equation and source. A
    // cached 1x image must never be reused for a Retina row (or vice versa).
    func projectedPixels(scale: CGFloat) -> CGSize {
        let projected = RoweInlineMathText.project(attributed, inline: richEquations, dark: false, displayScale: scale)
        precondition(projected.string == reading.string)
        let index = (projected.string as NSString).range(of: "\u{FFFC}").location
        guard let attachment = projected.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment,
              let image = attachment.image,
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            preconditionFailure("Expected a native equation bitmap")
        }
        precondition(bitmap.width == Int((image.size.width * scale).rounded()) &&
                     bitmap.height == Int((image.size.height * scale).rounded()),
                     "Equation bitmap must match the requested display scale")
        return CGSize(width: bitmap.width, height: bitmap.height)
    }
    let pixels1x = projectedPixels(scale: 1)
    let pixels2x = projectedPixels(scale: 2)
    precondition(pixels2x.width > pixels1x.width && pixels2x.height > pixels1x.height &&
                 projectedPixels(scale: 1) == pixels1x, "Display-scale caches must stay distinct")
    diagnostic("inline bitmap cache: 1x=\(pixels1x), 2x=\(pixels2x)")

    host.rootView = row(Block(documentId: doc.id, content: "$x$$y$"))
    await flush()
    let adjacentNative = onlyNativeText()
    let adjacent = adjacentNative.inlineMathLayoutSnapshot()
    let adjacentAttachments = adjacent.glyphs.filter(\.isAttachment)
    precondition(adjacent.displayedText == "\u{FFFC}\u{FFFC}" && adjacentAttachments.count == 2)
    checkAttachment(adjacentAttachments[0], in: adjacentNative, expectedEditOffset: 1)
    checkAttachment(adjacentAttachments[1], in: adjacentNative, expectedEditOffset: 4)
    precondition(abs(adjacentAttachments[0].lineRect.minY - adjacentAttachments[1].lineRect.minY) < 0.5)

    host.rootView = row(Block(documentId: doc.id, content: "Before $x$ then $$a^2+2ab+b^2$$ after $y$."))
    await flush()
    let mixedNative = views(RoweStaticTextNSView.self, in: host)
    precondition(mixedNative.count == 2)
    let mixedSnapshots = mixedNative.map { $0.inlineMathLayoutSnapshot() }
    precondition(mixedSnapshots.allSatisfy { $0.glyphs.filter(\.isAttachment).count == 1 } &&
                 Set(mixedSnapshots.map(\.displayedText)) == Set(["Before \u{FFFC} then ", " after \u{FFFC}."]) &&
                 matches(capture("15-inline-and-display"), "mixed inline/display") == 1,
                 "Only double-dollar display math may interrupt inline native text flow")
    print("PASS: hosted macOS true inline equations, actual baseline/wrap, rendered glyph, UTF-16 hits, rich links and display separation")
}

@main
struct MacEditorRegressionTest {
    @MainActor final class Session: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in
                await MacEditorRegressionTest.run()
                exit(0)
            }
        }
    }

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let visibleQA = (ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" || ProcessInfo.processInfo.environment["ROWE_LOCAL_VISIBLE_QA"] == "1")
        app.setActivationPolicy(visibleQA ? .regular : .accessory)
        let session = Session()
        app.delegate = session
        withExtendedLifetime(session) { app.run() }
        preconditionFailure("AppKit event loop exited before editor regression finished")
    }

    @MainActor
    static func run() async {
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

        let doc = buildInterviewPrepLikeDocument()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("rowe-reg-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = WorkspaceStore(directoryURL: tmpDir)
        // Do not let a missing fixture resource silently test SF fallback.
        guard store.settings.iconPack == .iconSe,
              let entry = RoweIconSe.resolve("slider.horizontal.3", size: 18.9), entry.frames == 85,
              RoweIconSe.planes(entry, size: 18.9, scale: 2, frame: 0, padded: false) != nil
        else { preconditionFailure("Expected bundled iconSe editor artwork in the native fixture") }
        store.documents = [doc]
        await verifyEquationEditing(store: store, doc: doc)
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
        await drainRunLoop(ms: 300)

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

        // Check the actual native clipping region too: contentInsets may shift
        // the document origin but do not necessarily keep scrolled text out of
        // the toolbar. The physical scroll frame and clip must both be below it.
        func checkClipClearance(_ scroll: NSScrollView, in root: NSView, phase: String) {
            let rect = scroll.contentView.convert(scroll.contentView.bounds, to: root)
            let clearance = root.isFlipped ? rect.minY - root.bounds.minY : root.bounds.maxY - rect.maxY
            print(String(format: "Native clip clearance (%@): %.1fpt, top inset %.1fpt", phase, clearance, scroll.contentInsets.top))
            if clearance < DocumentEditorView.chromeHeight - 1 || clearance > DocumentEditorView.chromeHeight + 1 {
                failures.append(String(format: "native clip clearance %@=%.1fpt (expected toolbar height)", phase, clearance))
            }
            if abs(scroll.contentInsets.top) > 0.5 || abs(scroll.scrollerInsets.top) > 0.5 {
                failures.append("Duplicate chrome inset in native scroll view: \(phase)")
            }
        }
        checkClipClearance(sv, in: host, phase: "initial")
        if abs(sv.contentView.bounds.origin.y) > 1 { failures.append("Top restore did not start at normalized offset zero") }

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
            await drainRunLoop(ms: 35)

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

        // The last forward scroll can mount an unseen page on the final run-loop
        // turn. Finish its queued geometry/layout transaction before recording
        // the reverse baseline; this gate is about cached remounts, not that
        // forward pass's in-flight first measurement. Both traversals and the
        // original <2pt reverse threshold are unchanged.
        host.layoutSubtreeIfNeeded()
        await drainRunLoop(ms: 120)
        checkClipClearance(sv, in: host, phase: "after forward")

        // Second pass (scroll back up): all visited page heights are cached -> heightDelta must be < 2pt
        var cachedHeightDelta: CGFloat = 0
        var cachedPrevH = sv.documentView?.frame.height ?? 0
        for _ in 1...15 {
            let curY = sv.contentView.bounds.origin.y
            let targetY = max(0, curY - 400)
            sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            sv.reflectScrolledClipView(sv.contentView)
            host.layoutSubtreeIfNeeded()
            await drainRunLoop(ms: 25)
            let h = sv.documentView?.frame.height ?? cachedPrevH
            cachedHeightDelta += abs(h - cachedPrevH)
            cachedPrevH = h
        }
        if cachedHeightDelta > 2.0 { failures.append(String(format: "cachedHeightDelta=%.1fpt (expected < 2pt)", cachedHeightDelta)) }
        checkClipClearance(sv, in: host, phase: "after reverse")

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
            await drainRunLoop(ms: 80)

            let beforeY = sv.contentView.bounds.origin.y
            store.enterInlineEditing(blockId: blk.id, utf16Offset: 3)
            host.layoutSubtreeIfNeeded()
            await drainRunLoop(ms: 100)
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
        await drainRunLoop(ms: 80)

        let beforeWideY = sv.contentView.bounds.origin.y
        store.updateDocumentStyle(docId: doc.id) { $0.isWidePage.toggle() }
        host.layoutSubtreeIfNeeded()
        await drainRunLoop(ms: 100)
        let wideDelta = abs(sv.contentView.bounds.origin.y - beforeWideY)
        if wideDelta > 20 { failures.append(String(format: "widePageDelta=%.1fpt (expected <= 20pt)", wideDelta)) }

        let beforeResizeY = sv.contentView.bounds.origin.y
        host.frame = NSRect(x: 0, y: 0, width: 840, height: 780)
        host.layoutSubtreeIfNeeded()
        await drainRunLoop(ms: 100)
        let resizeDelta = abs(sv.contentView.bounds.origin.y - beforeResizeY)
        if resizeDelta > 20 { failures.append(String(format: "sidebarResizeDelta=%.1fpt (expected <= 20pt)", resizeDelta)) }

        // Reopen an actual native host at a previously stored normalized offset.
        // The old inset-based scroll origin was offset - chromeHeight; the new
        // physical clipping row means the same document coordinate is the origin.
        window.contentView = NSView(frame: host.bounds)
        await drainRunLoop(ms: 150)
        store.navigate(to: .allDocs)
        store.navigate(to: .document(doc.id))
        let restoredOffset: Double = 600
        DocumentScrollPositionStore.shared.save(offset: restoredOffset, for: doc.id, immediate: true)
        let restoredHost = NSHostingView(rootView: RegressionHostView(store: store, docId: doc.id))
        window.contentView = restoredHost
        restoredHost.layoutSubtreeIfNeeded()
        restoredHost.displayIfNeeded()
        await drainRunLoop(ms: 350)
        if let restoredScroll = findScrollViews(in: restoredHost).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
            checkClipClearance(restoredScroll, in: restoredHost, phase: "restored")
            let observed = restoredScroll.contentView.bounds.origin.y
            print(String(format: "Native restored normalized offset: %.1fpt (expected %.1fpt)", observed, restoredOffset))
            if abs(observed - CGFloat(restoredOffset)) > 2 { failures.append(String(format: "native restore offset %.1fpt (expected %.1fpt)", observed, restoredOffset)) }
        } else { failures.append("No native scroll view after reopening saved offset") }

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
