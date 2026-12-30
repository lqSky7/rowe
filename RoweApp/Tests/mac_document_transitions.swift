import AppKit
import SwiftUI
import Observation
import RoweCore

/// Exercise the production shell with a real visible compositor surface in CI.
/// Use process CPU instead of wall time so a busy CI host doesn't look like extra layout.
@main @MainActor
struct DocumentTransitionBenchmark {
    @MainActor final class Widths { var values = Set<Int>() }
    // AppKit's ordinary borderless NSWindow cannot become key. Keep the same
    // borderless geometry while allowing the hosted runner to activate this one.
    @MainActor final class BenchmarkWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    static var portalSamples = Set<Int>()
    static func observePortal(_ progress: CGFloat) {
        if progress > 0 && progress < 1 { portalSamples.insert(Int(progress * 1000)) }
    }

    static weak var sidebarLayer: CALayer?
    static var slidePositions = Set<Int>()
    static var sawSlide = false

    static func pump(_ seconds: Double) async {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            // Yield the main actor to the actual NSApplication event loop so
            // AppKit events, SwiftUI layout, and deferred main-queue work run.
            let interval = max(0, min(0.008, end.timeIntervalSinceNow))
            try? await Task.sleep(for: .seconds(interval))
            if let layer = sidebarLayer, layer.animation(forKey: "rowe.slide") is CASpringAnimation {
                sawSlide = true
                if let position = layer.presentation()?.transform.m41 {
                    slidePositions.insert(Int(position.rounded()))
                }
            }
        }
    }

    static func measure(_ action: () -> Void) async -> Double {
        let start = clock()
        action()
        await pump(0.60)
        return Double(clock() - start) * 1000 / Double(CLOCKS_PER_SEC)
    }

    static func budget(_ label: String, _ samples: [Double], _ limit: Double) {
        let median = samples.sorted()[samples.count / 2]
        print("[PERF] \(label) CPU ms \(samples.map { Int($0) }) limit \(limit)")
        if median >= limit {
            print("error: Rendering budget exceeded for \(label)")
            exit(1)
        }
    }

    @MainActor final class BenchmarkSession: NSObject, NSApplicationDelegate {
        let onRunner: Bool
        init(onRunner: Bool) { self.onRunner = onRunner }

        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in
                do {
                    try await DocumentTransitionBenchmark.runBenchmark(onRunner: self.onRunner)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data(("Transition benchmark failed: \(error)\n").utf8))
                    exit(1)
                }
            }
        }
    }

    static func main() {
        // The hosted runner can stop presenting layers in fully occluded windows.
        // Keep local runs invisible and use the runner's disposable desktop in CI.
        let onRunner = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
        let app = NSApplication.shared
        app.setActivationPolicy(onRunner ? .regular : .prohibited)
        let session = BenchmarkSession(onRunner: onRunner)
        app.delegate = session
        withExtendedLifetime(session) { app.run() }
        preconditionFailure("AppKit event loop exited before the benchmark finished")
    }

    static func runBenchmark(onRunner: Bool) async throws {
        let app = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { await pump(0.01) }
        precondition(store.hasLoadedFromDisk)
        // Test the real fresh-install default. Check resources before measuring
        // without pre-rendering or warming any glyph used by the workload.
        guard store.settings.iconPack == .iconSe,
              let bundle = Bundle.main.url(forResource: "RoweIconSe", withExtension: "bundle"),
              let entry = RoweIconSe.resolve("house.fill", size: 22), entry.frames == 85,
              FileManager.default.isReadableFile(atPath: bundle.appendingPathComponent("rest/\(entry.id).pdf").path),
              FileManager.default.isReadableFile(atPath: bundle.appendingPathComponent("motion/\(entry.id).rpdf").path)
        else {
            throw NSError(domain: "RoweTransitionTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Expected default iconSe pack and its bundled native home artwork; refusing to benchmark SF fallback."
            ])
        }
        print("[QA] Default iconSe pack and bundled rest/motion assets are present.")
        store.updateSettings {
            $0.hasCompletedOnboarding = true
            $0.reduceAnimations = false
            $0.enableSound = false
            $0.enableHaptics = false
            $0.macOSUIScale = 1
        }
        let docs = (0..<18).map { i in
            var doc = RoweDocument(spaceId: store.space.id, title: "Note \(i)")
            doc.blocks = (0..<(i == 0 ? 74 : 8)).map { j in
                Block(documentId: doc.id, content: "Equation \(j) $x^2 + y^2 = z^2$")
            }
            return doc
        }
        store.documents = docs
        store.isLeftSidebarVisible = true
        store.navigate(to: .allDocs)
        let flight = MacDocumentCardFlight()
        var rect = CGRect(x: -16000, y: -16000, width: 1440, height: 900)
        if onRunner {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else {
                fatalError("Transition benchmark needs a WindowServer display")
            }
            let visible = screen.visibleFrame
            rect.origin = CGPoint(x: visible.midX - rect.width / 2, y: visible.midY - rect.height / 2)
        }
        let window: NSWindow
        if onRunner {
            window = BenchmarkWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        } else {
            window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        }
        window.ignoresMouseEvents = true
        window.alphaValue = onRunner ? 1 : 0
        let host = NSHostingView(rootView: CraftWindowShell(store: store, documentFlight: flight))
        window.contentView = host
        if onRunner {
            window.collectionBehavior = [.moveToActiveSpace]
            window.level = .floating
            app.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        } else {
            window.orderBack(nil)
        }
        host.layoutSubtreeIfNeeded()
        await pump(0.8)
        if onRunner {
            // Presentation-layer assertions are only meaningful with a real
            // visible window. Give launch/activation/WindowServer time to settle
            // outside any timed measurements. Fail closed if no surface exists.
            for _ in 0..<50 where !window.occlusionState.contains(.visible) || !window.isKeyWindow || !app.isActive {
                await pump(0.1)
            }
            let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let diagnostic = "[PERF] CI display frame \(window.frame), host bounds \(host.bounds), screens \(NSScreen.screens.map(\.frame)), window screen \(String(describing: window.screen?.frame)), ordered \(window.isVisible), occlusion visible \(window.occlusionState.contains(.visible)), key \(window.isKeyWindow), appActive \(app.isActive), reduceMotion \(systemReduced)"
            FileHandle.standardError.write(Data((diagnostic + "\n").utf8))
            precondition(window.occlusionState.contains(.visible) && window.isKeyWindow && app.isActive,
                         "Transition benchmark could not acquire an active visible WindowServer surface: \(diagnostic)")
            precondition(!systemReduced, "Transition benchmark requires the runner's Reduce Motion setting to be off")
        }
        let origin = PinFlightOrigin(card: CGRect(x: 30, y: 100, width: 220, height: 200),
                                     viewport: CGRect(x: 0, y: 0, width: 1100, height: 900))!
        var open = [Double](), hide = [Double](), show = [Double](), close = [Double]()
        var openFrames = [Int](), closeFrames = [Int]()
        for _ in 0..<3 {
            let trip = DocumentCardTrip(document: docs[0].id, tab: store.activeTabId, library: .allDocs, locked: false)!
            portalSamples.removeAll()
            open.append(await measure {
                flight.begin(trip, owner: MacDocumentCardFlight.owner(for: store), tile: AnyView(Text(docs[0].title)), tapped: origin) { origin }
                store.navigate(to: .document(trip.document))
            })
            print("[PERF] Opening portal positions \(portalSamples.count)")
            // Do not attribute the spring's settling tail to the next action.
            await pump(0.45)
            openFrames.append(portalSamples.count)
            precondition(flight.shown && flight.retains(store))
            let editor = findEditor(host)
            precondition(editor != nil, "Editor never mounted")
            let original = editor!.contentView.bounds.width
            let widths = Widths()
            let clip = editor!.contentView
            clip.postsFrameChangedNotifications = true
            let observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: clip, queue: .main
            ) { _ in
                MainActor.assumeIsolated { _ = widths.values.insert(Int(clip.frame.width.rounded())) }
            }
            slidePositions.removeAll()
            sawSlide = false
            hide.append(await measure { withAnimation(CraftTheme.craftSpring(reduceMotion: false)) { store.toggleLeftSidebar() } })
            precondition(!store.isLeftSidebarVisible && editor!.contentView.bounds.width > original)
            precondition(sawSlide && slidePositions.count >= 3, "Missing sidebar hide motion, spring=\(sawSlide), positions=\(slidePositions.count), visible=\(window.occlusionState.contains(.visible))")
            print("[PERF] Hide positions \(slidePositions.count), spring \(sawSlide)")
            slidePositions.removeAll()
            sawSlide = false
            show.append(await measure { withAnimation(CraftTheme.craftSpring(reduceMotion: false)) { store.toggleLeftSidebar() } })
            precondition(sawSlide && slidePositions.count >= 3, "Missing sidebar reveal motion, spring=\(sawSlide), positions=\(slidePositions.count), visible=\(window.occlusionState.contains(.visible))")
            print("[PERF] Show positions \(slidePositions.count), spring \(sawSlide)")
            precondition(store.isLeftSidebarVisible && findEditor(host) === editor)
            precondition(abs(editor!.contentView.bounds.width - original) < 1)
            NotificationCenter.default.removeObserver(observer)
            print("[PERF] Sidebar viewport widths \(widths.values.sorted())")
            precondition((2...3).contains(widths.values.count), "Editor relaid out at intermediate sidebar widths")
            portalSamples.removeAll()
            close.append(await measure { store.goBack() })
            print("[PERF] Closing portal positions \(portalSamples.count)")
            for _ in 0..<100 where flight.trip != nil || findEditor(host) != nil { await pump(0.01) }
            closeFrames.append(portalSamples.count)
            precondition(store.currentDestination == .allDocs && flight.trip == nil && findEditor(host) == nil)
        }
        precondition(openFrames.sorted()[1] >= 3 && closeFrames.sorted()[1] >= 3,
                     "Both directions must render intermediate portal frames")
        budget("All Docs open", open, 900)
        budget("Hide document sidebar", hide, 200)
        budget("Show document sidebar", show, 220)
        budget("All Docs close", close, 650)
        await interactionBudgets(store, host: host, window: window)
        window.orderOut(nil)
        // No new rendering work before any original measured scenario.
        AllDocsView(store: store).verifyCompactPreviewPixels()
        verifyGalleryFocusObservation()
    }

    @MainActor final class FocusChanges { var ids: Set<String> = [] }

    static func verifyGalleryFocusObservation() {
        let anchor = MacGalleryAnchor()
        let a = anchor.flag(for: "a")
        let b = anchor.flag(for: "b")
        let c = anchor.flag(for: "c")
        precondition(anchor.flag(for: ["a", ""].joined()) === a)
        anchor.set("a")
        precondition(a.isFocused && !b.isFocused && !c.isFocused)
        let changes = FocusChanges()
        func track(_ id: String, _ flag: MacGalleryAnchorFlag) {
            withObservationTracking {
                _ = flag.isFocused
            } onChange: {
                MainActor.assumeIsolated { _ = changes.ids.insert(id) }
            }
        }
        track("a", a)
        track("b", b)
        track("c", c)
        anchor.set("b")
        precondition(changes.ids == ["a", "b"] && !a.isFocused && b.isFocused && !c.isFocused,
                     "Settling gallery focus invalidated untouched cards")
        changes.ids.removeAll()
        track("b", b)
        anchor.set("b")
        precondition(changes.ids.isEmpty, "An unchanged anchor published a new value")
        anchor.set("detached")
        var detached: MacGalleryAnchorFlag? = anchor.flag(for: "detached")
        weak var released = detached
        precondition(detached?.isFocused == true)
        detached = nil
        precondition(released == nil, "A recycled card's focus flag was retained")
        precondition(anchor.flag(for: "detached").isFocused, "Recycled focused card lost matched source")
        print("PASS: gallery focus invalidates only outgoing/incoming flags and releases recycled flags")
    }

    // Drive real AppKit clip views and allow deferred SwiftUI work to run.
    // Keep these fixtures separate from the matched-card timing baseline.
    static func interactionBudgets(_ store: WorkspaceStore, host: NSView, window: NSWindow) async {
        var notes = (0..<100).map { i in
            var note = RoweDocument(spaceId: store.space.id, title: "Gallery note \(i)")
            note.blocks = [Block(documentId: note.id, content: String(repeating: "Preview \(i) ", count: 20))]
            return note
        }
        let id = notes[0].id
        notes[0].blocks = (0..<1200).map {
            Block(documentId: id, content: "Paragraph \($0) with inline math $x^2+y^2$ and text.")
        }
        store.documents = notes
        await pump(0.8)
        func gallery(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.bounds.width > 700,
               (scroll.documentView?.bounds.height ?? 0) > scroll.bounds.height * 2 { return scroll }
            for child in view.subviews {
                if let match = gallery(in: child) { return match }
            }
            return nil
        }
        guard let grid = gallery(in: host) else { fatalError("All Docs gallery never mounted") }
        await scrollBudget("All Docs", grid)
        store.navigate(to: .document(id))
        await pump(0.8)
        guard let editor = findEditor(host) else { fatalError("Long editor never mounted") }
        await scrollBudget("Long editor", editor)
        var resize = [Double]()
        let initialWidth = editor.contentView.bounds.width
        for width in [960, 1440, 960, 1440] {
            let before = editor.contentView.bounds.width
            resize.append(await measure {
                window.setContentSize(NSSize(width: width, height: 900))
                host.layoutSubtreeIfNeeded()
            })
            precondition(abs(before - editor.contentView.bounds.width) > 200 && findEditor(host) === editor,
                         "Resize failed to relayout the existing editor")
        }
        precondition(abs(initialWidth - editor.contentView.bounds.width) < 1)
        budget("Editor resize", resize, 200)
        var idle: [Double] = []
        for _ in 0..<3 { idle.append(await measure {}) }
        budget("Idle long editor", idle, 60)
        let sourceTab = store.activeTabId
        func backRoute() -> WorkspaceDestination? {
            guard store.activeTabId == sourceTab else { return nil }
            return store.tabs.first { $0.id == sourceTab }?.destination
        }
        let began = ProcessInfo.processInfo.systemUptime
        func reportBack(_ phase: String) {
            let mounted = findEditor(host)
            let center = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
            let hit = host.superview.flatMap { host.hitTest($0.convert(center, from: host)) }
            let ownsHit = hit.map { $0 === editor || $0.isDescendant(of: editor) } ?? false
            let millis = Int((ProcessInfo.processInfo.systemUptime - began) * 1_000)
            let info = "[PERF] Long editor Back \(phase), \(millis) ms; sameTab=\(store.activeTabId == sourceTab) route=\(String(describing: backRoute())) editorMounted=\(mounted != nil) originalMounted=\(mounted === editor) originalInWindow=\(editor.window === window) originalHidden=\(editor.isHiddenOrHasHiddenAncestor) originalVisibleRect=\(editor.visibleRect) centerHit=\(hit.map { String(describing: type(of: $0)) } ?? "nil") centerInOriginal=\(ownsHit)"
            FileHandle.standardError.write(Data((info + "\n").utf8))
            fflush(nil) // Retain previous measurements if the precondition traps in a pipe.
        }
        precondition(backRoute() == .document(id), "Long-editor fixture lost its active document before Back")
        store.goBack()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        guard backRoute() == .allDocs else {
            reportBack("wrong synchronous route")
            preconditionFailure("Back did not synchronously restore the original tab to All Docs")
        }
        await pump(max(0, deadline - ProcessInfo.processInfo.systemUptime))
        guard backRoute() == .allDocs, findEditor(host) == nil else {
            reportBack("FAILED original 500 ms gate")
            // Postmortem only: even if native teardown finishes later, the run must fail.
            let stop = ProcessInfo.processInfo.systemUptime + 1.0
            while ProcessInfo.processInfo.systemUptime < stop,
                  backRoute() != .allDocs || findEditor(host) != nil { await pump(0.01) }
            reportBack("postmortem")
            preconditionFailure("All Docs route or native editor teardown missed the original 500 ms gate")
        }
    }

    static func scrollBudget(_ name: String, _ scroll: NSScrollView) async {
        let clip = scroll.contentView
        guard let body = scroll.documentView else { fatalError("Missing scroll content") }
        var samples = [Double]()
        var elapsed = [Double]()
        let distance = body.bounds.height - clip.bounds.height
        precondition(distance > 900, "Fixture too small to exercise scrolling")
        let step = min(200, distance / 13)
        func trace(_ message: String) {
            FileHandle.standardError.write(Data(("[SCROLL] " + message + "\n").utf8))
        }
        // stdout goes through tee on CI and may never flush if a precondition
        // traps. Emit the phase now, and each sample AFTER both timing endpoints.
        fflush(nil)
        trace("\(name) begin 24 movements; viewport=\(clip.bounds.size) content=\(body.bounds.size) step=\(step)")
        for i in Array(1...12) + Array((0..<12).reversed()) {
            let previous = clip.bounds.minY
            let rasterStart = RoweIconSe.transitionRasterWork
            let began = ProcessInfo.processInfo.systemUptime
            let start = clock()
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: CGFloat(i) * step))
            scroll.reflectScrolledClipView(clip)
            let reflected = ProcessInfo.processInfo.systemUptime
            await pump(0.032)
            samples.append(Double(clock() - start) * 1000 / Double(CLOCKS_PER_SEC))
            elapsed.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
            let rasterEnd = RoweIconSe.transitionRasterWork
            let rasterMS = (rasterEnd.missSeconds - rasterStart.missSeconds) * 1000
            let direction = clip.bounds.minY > previous ? "forward" : "reverse"
            trace("\(name) #\(samples.count) \(direction) y=\(Int(previous))->\(Int(clip.bounds.minY)) cpuMS=\(samples.last!) wallMS=\(elapsed.last!) scrollAndReflectMS=\((reflected - began) * 1000) iconRequests=\(rasterEnd.requests - rasterStart.requests) iconRasterMisses=\(rasterEnd.misses - rasterStart.misses) motionMisses=\(rasterEnd.motionMisses - rasterStart.motionMisses) rasterMS=\(rasterMS)")
            precondition(abs(clip.bounds.minY - previous) > 1, "Scroll did not move")
        }
        let p95 = samples.sorted()[Int(ceil(Double(samples.count) * 0.95)) - 1]
        print("[PERF] \(name) scroll CPU p95 \(Int(p95)) ms, peak \(Int(samples.max()!)) ms")
        // The 32 ms pump includes intentional waiting. Check for blocked
        // main-thread work as well as CPU consumed by the process.
        let wallP95 = elapsed.sorted()[Int(ceil(Double(elapsed.count) * 0.95)) - 1]
        print("[PERF] \(name) scroll wall p95 \(Int(wallP95)) ms including 32 ms pump")
        fflush(nil)
        trace("\(name) end wallP95MS=\(wallP95) cpuMedianMS=\(samples.sorted()[samples.count / 2]) cpuP95MS=\(p95) cpuMaxMS=\(samples.max()!)")
        precondition(wallP95 < 110, "Scroll event loop stalled")
        budget("\(name) scrolling", samples, 28)
        precondition(p95 < 100 && samples.max()! < 200, "Scroll CPU spike")
    }

    static func findEditor(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, let body = scroll.documentView, String(describing: type(of: body)) == "FlippedDocumentContainerView" {
            return scroll
        }
        for child in view.subviews {
            if let found = findEditor(child) { return found }
        }
        return nil
    }
}
