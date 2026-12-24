import AppKit
import SwiftUI
import RoweCore

/// Exercise the production shell in a non-key, offscreen window. Use process
/// CPU instead of wall time so a busy CI host doesn't look like extra layout.
@main @MainActor
struct DocumentTransitionBenchmark {
    @MainActor final class Widths { var values = Set<Int>() }

    static func pump(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            RunLoop.main.run(until: min(end, Date(timeIntervalSinceNow: 0.008)))
        }
    }

    static func measure(_ action: () -> Void) -> Double {
        let start = clock()
        action()
        pump(0.60)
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

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WorkspaceStore(directoryURL: dir)
        for _ in 0..<500 where !store.hasLoadedFromDisk { pump(0.01) }
        precondition(store.hasLoadedFromDisk)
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
        let rect = CGRect(x: -16000, y: -16000, width: 1440, height: 900)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        let host = NSHostingView(rootView: CraftWindowShell(store: store, documentFlight: flight))
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        pump(0.8)
        let origin = PinFlightOrigin(card: CGRect(x: 30, y: 100, width: 220, height: 200),
                                     viewport: CGRect(x: 0, y: 0, width: 1100, height: 900))!
        var open = [Double](), hide = [Double](), show = [Double](), close = [Double]()
        for _ in 0..<3 {
            let trip = DocumentCardTrip(document: docs[0].id, tab: store.activeTabId, library: .allDocs, locked: false)!
            open.append(measure {
                flight.begin(trip, owner: MacDocumentCardFlight.owner(for: store), tapped: origin, libraryWidth: rect.width - store.leftSidebarWidth) { origin }
                store.navigate(to: .document(trip.document))
            })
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
            hide.append(measure { withAnimation(.spring()) { store.toggleLeftSidebar() } })
            precondition(!store.isLeftSidebarVisible && editor!.contentView.bounds.width > original)
            show.append(measure { withAnimation(.spring()) { store.toggleLeftSidebar() } })
            precondition(store.isLeftSidebarVisible && findEditor(host) === editor)
            precondition(abs(editor!.contentView.bounds.width - original) < 1)
            NotificationCenter.default.removeObserver(observer)
            print("[PERF] Sidebar viewport widths \(widths.values.sorted())")
            precondition((2...3).contains(widths.values.count), "Editor relaid out at intermediate sidebar widths")
            close.append(measure { store.goBack() })
            precondition(store.currentDestination == .allDocs && flight.trip == nil && findEditor(host) == nil)
        }
        window.orderOut(nil)
        budget("All Docs open", open, 900)
        budget("Hide document sidebar", hide, 200)
        budget("Show document sidebar", show, 220)
        budget("All Docs close", close, 650)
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
