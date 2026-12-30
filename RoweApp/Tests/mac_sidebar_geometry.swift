import AppKit
import SwiftUI
import Observation
import RoweCore

/// Untimed native regression for workspace restore and narrow layout.
/// This executable mounts the real CraftWindowShell, not a replacement layout.
@main @MainActor
struct SidebarGeometryRegression {
    @Observable @MainActor final class Sampling { var generation = 0 }
    struct Sample: Equatable { let generation: Int; let frame: CGRect }
    static let sampling = Sampling()
    static var frames = [String: CGRect]()
    static var failures = [String]()
    static var minimumRepairCount = 0
    static var minimumHookAttachmentCount = 0

    static func noteWindowHook(_ message: String) {
        FileHandle.standardError.write(Data(("[SIDEBAR WINDOW HOOK] " + message + "\n").utf8))
    }

    static func record(_ name: String, sample: Sample) {
        guard sample.generation == sampling.generation else { return }
        frames[name] = sample.frame
    }

    static func freshFrames() async {
        frames.removeAll()
        sampling.generation += 1
        // Every assertion now requires the live geometry probes to respond
        // during this generation, even if an unchanged frame is reported.
        await pump(0.25)
    }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            failures.append(message)
            FileHandle.standardError.write(Data(("FAIL: " + message + "\n").utf8))
        }
    }

    @MainActor final class Session: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in
                do {
                    try await SidebarGeometryRegression.run()
                    if SidebarGeometryRegression.failures.isEmpty {
                        print("PASS: native Mac window restore, visible sidebar geometry, scale, and hide/reopen endpoints")
                        exit(0)
                    }
                    exit(1)
                } catch {
                    FileHandle.standardError.write(Data(("Sidebar geometry regression: \(error)\n").utf8))
                    exit(1)
                }
            }
        }
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let session = Session()
        app.delegate = session
        withExtendedLifetime(session) { app.run() }
        preconditionFailure("AppKit event loop exited before the sidebar geometry regression")
    }

    static func pump(_ seconds: Double = 0.55) async {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// Wait for the deferred production window hook and for the real native
    /// size/minimum to survive several AppKit event-loop turns. This method
    /// only observes state; it never sets the native minimum or window size.
    static func waitForStableMinimum(_ window: NSWindow, label: String,
                                     minimumRequired: NSSize = NSSize(width: 900, height: 620),
                                     recoveryStartedAt: TimeInterval? = nil,
                                     recoveryLimit: TimeInterval? = nil) async -> Bool {
        let startedAt = recoveryStartedAt ?? ProcessInfo.processInfo.systemUptime
        let deadline = ProcessInfo.processInfo.systemUptime + 3.0
        var stableSince: TimeInterval?
        var lastState = ""
        repeat {
            let minimum = window.contentMinSize
            let size = window.contentRect(forFrameRect: window.frame).size
            let state = "hookAttachments=\(minimumHookAttachmentCount) repairCount=\(minimumRepairCount) nativeMin=\(minimum) content=\(size)"
            if state != lastState {
                noteWindowHook("\(label) observed \(state)")
                lastState = state
            }
            let now = ProcessInfo.processInfo.systemUptime
            // The actual scene's content-derived minimum can perform
            // restoration before the fallback hook needs to repair it.
            // Require the production native hook attached plus the actual
            // native minimum and actual content size, not a particular setter.
            if minimumHookAttachmentCount > 0
                && minimum.width >= max(900, minimumRequired.width)
                && minimum.height >= max(620, minimumRequired.height)
                && size.width >= minimum.width - 0.5 && size.height >= minimum.height - 0.5 {
                if stableSince == nil {
                    let elapsed = now - startedAt
                    if let recoveryLimit, elapsed > recoveryLimit {
                        noteWindowHook("\(label) recovered too late: \(elapsed)s (limit \(recoveryLimit)s)")
                        return false
                    }
                    stableSince = now
                    noteWindowHook("\(label) reached actual native minimum after \(Int(elapsed * 1000))ms")
                }
                if let stableSince, now - stableSince >= 0.25 {
                    noteWindowHook("\(label) retained native minimum and content for >=250ms")
                    return true
                }
            } else {
                stableSince = nil
                if let recoveryLimit, now - startedAt > recoveryLimit {
                    noteWindowHook("\(label) still below actual native minimum after \(recoveryLimit)s")
                    return false
                }
            }
            await pump(0.05)
        } while ProcessInfo.processInfo.systemUptime < deadline
        noteWindowHook("\(label) timed out: \(lastState)")
        return false
    }

    static func snapshot(_ host: NSView, name: String) {
        guard let path = ProcessInfo.processInfo.environment["ROWE_SIDEBAR_SNAPSHOT_DIR"],
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
            print("[SIDEBAR] actual native capture \(name): \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
        } catch {
            check(false, "Could not save requested actual native fixture capture: \(error)")
        }
    }

    static func checkWorkspace(_ label: String, contentWidth: CGFloat, scale: CGFloat,
                               expectedSidebar: CGFloat) {
        guard let shell = frames["shell"], let sidebar = frames["sidebar"], let content = frames["content"],
              let scroll = frames["workspaceScroll"] else {
            check(false, "\(label): real workspace frames absent \(frames.keys.sorted())")
            return
        }
        print("[SIDEBAR] \(label): shell=\(shell), sidebar=\(sidebar), main=\(content), scroll=\(scroll)")
        let ratio = shell.width / (contentWidth / scale)
        check(ratio.isFinite && ratio > 0, "\(label): invalid logical-to-observed geometry factor")
        let tolerance = max(2, ratio * 2)
        check(abs(sidebar.minX - shell.minX) <= tolerance, "\(label): sidebar leading edge shifted out of window")
        check(abs(sidebar.width / ratio - expectedSidebar) <= 2,
              "\(label): applied sidebar width \(sidebar.width / ratio), expected \(expectedSidebar)")
        check(abs(content.minX - sidebar.maxX) <= tolerance, "\(label): pane seam overlaps or has a gap")
        check(abs(content.maxX - shell.maxX) <= tolerance, "\(label): pane overflow escaped window allocation")
        check(scroll.minX >= sidebar.minX - tolerance && scroll.maxX <= sidebar.maxX + tolerance,
              "\(label): native scroll viewport exceeds sidebar")
        for key in ["icon.New Document", "label.New Document", "spaceAvatar"] {
            guard let frame = frames[key] else {
                check(false, "\(label): missing real \(key) geometry")
                continue
            }
            check(!frame.isEmpty && frame.minX >= sidebar.minX + 5 * ratio &&
                  frame.maxX <= sidebar.maxX + tolerance,
                  "\(label): \(key) is clipped: \(frame)")
        }
        if let icon = frames["icon.New Document"], let title = frames["label.New Document"] {
            check(title.minX > icon.maxX, "\(label): icon and title overlap")
        }
    }

    static func findWorkspaceScroll(in view: NSView, host: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView {
            let rect = scroll.convert(scroll.bounds, to: host)
            if abs(rect.minX) < 65, (180...310).contains(rect.width), rect.height > 100 {
                return scroll
            }
        }
        for child in view.subviews {
            if let found = findWorkspaceScroll(in: child, host: host) { return found }
        }
        return nil
    }

    static func run() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WorkspaceStore(directoryURL: directory)
        for _ in 0..<500 where !store.hasLoadedFromDisk { await pump(0.01) }
        precondition(store.hasLoadedFromDisk)
        // Do not let a missing fixture resource silently test SF fallback.
        guard store.settings.iconPack == .iconSe,
              let entry = RoweIconSe.resolve("doc.text", size: 18.9), entry.frames == 85,
              RoweIconSe.planes(entry, size: 18.9, scale: 2, frame: 0, padded: false) != nil
        else { preconditionFailure("Expected bundled iconSe sidebar artwork in the native fixture") }
        store.updateSettings {
            $0.hasCompletedOnboarding = true
            $0.reduceAnimations = false
            $0.enableSound = false
            $0.enableHaptics = false
            $0.macOSUIScale = 1
            $0.appearanceMode = .dark
        }
        store.documents = (0..<18).map { i in
            var document = RoweDocument(spaceId: store.space.id,
                title: i == 0 ? String(repeating: "A very long document title ", count: 6) : "Document \(i)")
            document.blocks = [Block(documentId: document.id, content: "Sidebar fixture text")]
            return document
        }
        store.isLeftSidebarVisible = true
        store.navigate(to: .allDocs)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw NSError(domain: "SidebarGeometry", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Native display required"])
        }

        // Reproduce an existing undersized saved/restored content frame before
        // the workspace is mounted. No live user defaults or windows are touched.
        let restored = NSRect(x: screen.visibleFrame.midX - 360, y: screen.visibleFrame.midY - 230,
                              width: 720, height: 460)
        let window = NSWindow(contentRect: restored,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        // NSWindow init can add a point on a Retina titlebar. Explicitly
        // set the saved undersized content size before mounting the shell.
        window.setContentSize(restored.size)
        let initialRestoredContent = window.contentRect(forFrameRect: window.frame).size
        check(abs(initialRestoredContent.width - 720) < 1 && abs(initialRestoredContent.height - 460) < 1,
              "Fixture did not begin from an undersized restored content frame: \(initialRestoredContent)")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.ignoresMouseEvents = true
        // Mount the exact shared window-content bounds used by RoweApp's
        // WindowGroup. Direct NSHostingView applies its corresponding
        // .minSize policy; [] would explicitly disable and reset that native
        // constraint, unlike the shipping scene's .contentMinSize.
        // No fixture code assigns window.contentMinSize or minSize.
        let host = NSHostingView(rootView: CraftWindowShell(store: store).roweWorkspaceWindowBounds())
        host.sizingOptions = [.minSize]
        window.contentView = host
        let app = NSApplication.shared
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        await pump(0.85)
        for _ in 0..<40 where !window.occlusionState.contains(.visible) || !window.isKeyWindow {
            await pump(0.075)
        }
        check(window.occlusionState.contains(.visible) && window.isKeyWindow, "Expected genuine visible native window")
        // The first native repair is dispatched after attachment, not
        // guaranteed to have run when the window first becomes key. No manual
        // resize occurs until the restoration assertions and capture finish.
        let restoredStable = await waitForStableMinimum(window, label: "initial restored frame")
        check(restoredStable, "Production window content did not retain the required initial native minimum")
        let restoredContent = window.contentRect(forFrameRect: window.frame).size
        let restoredMinimum = window.contentMinSize
        check(minimumHookAttachmentCount > 0, "Production native restoration hook never attached to window")
        check(restoredMinimum.width >= 900 && restoredMinimum.height >= 620,
              "Native window minimum wasn't installed: \(restoredMinimum)")
        check(restoredContent.width >= restoredMinimum.width - 0.5 &&
              restoredContent.height >= restoredMinimum.height - 0.5,
              "Undersized restored content frame was not repaired to actual native minimum: \(restoredContent)")
        snapshot(host, name: "00-restore")

        // Apple documents contentMinSize for user resize and setContentSize.
        // On the real AppKit/SwiftUI host a programmatic setter can briefly
        // report the requested frame before the next layout turn corrects it.
        // Require the native minimum itself to remain installed immediately,
        // then automatic correction within one second and stable content at
        // or above that actual minimum. No test-only correction of the frame.
        let resizeAttemptStarted = ProcessInfo.processInfo.systemUptime
        window.setContentSize(NSSize(width: 720, height: 460))
        let attemptedContent = window.contentRect(forFrameRect: window.frame).size
        print("[SIDEBAR] requested native resize 720x460, synchronous content \(attemptedContent)")
        check(window.contentMinSize.width >= restoredMinimum.width &&
              window.contentMinSize.height >= restoredMinimum.height,
              "Native minimum was discarded during the attempted undersized resize")
        let resizeStable = await waitForStableMinimum(window, label: "after attempted below-minimum resize",
                                                        minimumRequired: restoredMinimum,
                                                        recoveryStartedAt: resizeAttemptStarted, recoveryLimit: 1.0)
        check(resizeStable, "Native window did not recover and retain actual minimum after attempted undersized resize")
        snapshot(host, name: "00b-restored-after-undersized-resize")

        // Hold the exact same physical width while changing accessibility UI
        // scale and preferred sidebar size. An oversized editor/toolbar must
        // never push the sidebar away from the leading window boundary.
        window.setContentSize(NSSize(width: 900, height: 620))
        host.layoutSubtreeIfNeeded()
        let cases: [(String, Double, Double, CGFloat)] = [
            ("01-small-preferred", 1, 30, 220),
            ("02-default", 1, 240, 240),
            ("03-max-scale", 1.35, 240, 240),
            ("04-max-scale-capped", 1.35, 400, 900 / 1.35 - 420),
            ("05-small-scale", 0.85, 400, 400)
        ]
        for (label, scale, preferred, expected) in cases {
            store.updateSettings { $0.macOSUIScale = scale }
            store.leftSidebarWidth = preferred
            await pump()
            await freshFrames()
            checkWorkspace(label, contentWidth: 900, scale: scale, expectedSidebar: expected)
            snapshot(host, name: label)
            if label == "02-default" {
                if let scroll = findWorkspaceScroll(in: host, host: host) {
                    let oldStyle = scroll.scrollerStyle
                    let oldAutohide = scroll.autohidesScrollers
                    // Fixture-local AppKit scroller style, never change system preferences.
                    scroll.scrollerStyle = .legacy
                    scroll.autohidesScrollers = false
                    scroll.tile()
                    await pump()
                    await freshFrames()
                    check(scroll.scrollerStyle == .legacy, "Legacy scroller fixture reverted unexpectedly")
                    checkWorkspace("02b-legacy-scrollbar", contentWidth: 900, scale: 1, expectedSidebar: 240)
                    let clip = scroll.contentView.convert(scroll.contentView.bounds, to: host)
                    check(clip.minX >= -2 && clip.maxX <= 242, "Legacy native scroll clip crosses sidebar allocation: \(clip)")
                    snapshot(host, name: "02b-legacy-scrollbar")
                    scroll.scrollerStyle = oldStyle
                    scroll.autohidesScrollers = oldAutohide
                } else { check(false, "Real workspace NSScrollView not found for legacy scrollbar") }
            }
        }

        // Exercise an actual AppKit resize of the existing window and live
        // shell at maximum UI scale. Preferred width is retained while capped.
        store.updateSettings { $0.macOSUIScale = 1.35 }
        store.leftSidebarWidth = 400
        let resizeCases: [(CGFloat, CGFloat)] = [(1020, 280), (900, 900 / 1.35 - 420)]
        for (width, expected) in resizeCases {
            window.setContentSize(NSSize(width: width, height: 620))
            host.layoutSubtreeIfNeeded()
            await pump()
            await freshFrames()
            let nativeWidth = window.contentRect(forFrameRect: window.frame).width
            check(abs(nativeWidth - width) < 1, "Native resize did not reach \(width): \(nativeWidth)")
            checkWorkspace("resize-\(Int(width))", contentWidth: width, scale: 1.35, expectedSidebar: expected)
            snapshot(host, name: "resize-\(Int(width))")
        }

        // Real content destinations with independently sized toolbars/panels.
        store.leftSidebarWidth = 240
        for destination in [WorkspaceDestination.tasks, .calendar, .settings, .allDocs] {
            store.navigate(to: destination)
            await pump()
            await freshFrames()
            checkWorkspace("06-route-\(destination)", contentWidth: 900, scale: 1.35, expectedSidebar: 240)
            if destination == .settings { snapshot(host, name: "06-settings-overflow") }
        }

        // Document host has a separate nested NSHostingView. Check the actual
        // outer sidebar and editor allocation at rest without timing animation.
        if let document = store.documents.first {
            store.navigate(to: .document(document.id))
            await pump(0.9)
            await freshFrames()
            guard let shell = frames["shell"], let sidebar = frames["documentSidebar"],
                  let content = frames["content"] else {
                check(false, "Document host did not mount")
                return
            }
            check(abs(sidebar.minX - shell.minX) < 3 && abs(content.minX - sidebar.maxX) < 3 &&
                  abs(content.maxX - shell.maxX) < 3, "Document sidebar/editor seam not contained")
            snapshot(host, name: "07-document-open")
            let initialWidth = content.width
            withAnimation(CraftTheme.craftSpring(reduceMotion: false)) { store.toggleLeftSidebar() }
            await pump(0.8)
            await freshFrames()
            if let shell = frames["shell"], let content = frames["content"] {
                check(abs(content.minX - shell.minX) < 3 && abs(content.width - shell.width) < 3,
                      "Hidden sidebar still reserves an editor gap")
            } else { check(false, "Hidden editor geometry absent") }
            snapshot(host, name: "08-document-hidden")
            withAnimation(CraftTheme.craftSpring(reduceMotion: false)) { store.toggleLeftSidebar() }
            await pump(0.8)
            await freshFrames()
            if let shell = frames["shell"], let sidebar = frames["documentSidebar"], let content = frames["content"] {
                check(abs(sidebar.minX - shell.minX) < 3 && abs(content.minX - sidebar.maxX) < 3 &&
                      abs(content.width - initialWidth) < 3, "Reopening failed to restore document geometry")
            } else { check(false, "Reopened editor geometry absent") }
            snapshot(host, name: "09-document-reopened")
        } else { check(false, "No fixture document") }
        let retainedStable = await waitForStableMinimum(window, label: "after actual resize, scale and route changes",
                                                          minimumRequired: restoredMinimum)
        check(retainedStable, "Native minimum did not persist after actual resize, scale and route changes")
    }
}
