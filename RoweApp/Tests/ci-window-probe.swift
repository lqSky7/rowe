import AppKit

@MainActor
private final class ProbeWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class ProbeSession: NSObject, NSApplicationDelegate {
    private let app: NSApplication
    private var window: NSWindow?
    private var host: NSView?
    private let mode: String

    init(app: NSApplication, mode: String) {
        self.app = app
        self.mode = mode
    }

    private func log(_ text: String) {
        FileHandle.standardError.write(Data(("[\(mode)] " + text + "\n").utf8))
    }

    func prepare() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            log("No WindowServer display, screens=\(NSScreen.screens.count)")
            exit(1)
        }
        let f = screen.visibleFrame
        let frame = CGRect(x: f.midX - 720, y: f.midY - 450, width: 1440, height: 900)
        let w = ProbeWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        self.window = w
        w.ignoresMouseEvents = true
        w.alphaValue = 1
        w.collectionBehavior = [.moveToActiveSpace]
        w.level = .floating
        let v = NSView(frame: CGRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        host = v
        w.contentView = v
        app.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        log("created screens=\(NSScreen.screens.map(\.frame)), frame=\(w.frame), host=\(v.bounds)")
    }

    var visible: Bool {
        guard let w = window else { return false }
        return w.occlusionState.contains(.visible) && w.isKeyWindow && app.isActive
    }

    func finish() -> Never {
        guard let w = window, let v = host else {
            log("Window never created")
            exit(1)
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        log("screen=\(String(describing: w.screen?.frame)); frame=\(w.frame); host=\(v.bounds); ordered=\(w.isVisible); compositor=\(w.occlusionState.contains(.visible)); key=\(w.isKeyWindow); active=\(app.isActive); reduceMotion=\(reduced)")
        let ok = visible && !reduced
        w.orderOut(nil)
        exit(ok ? 0 : 1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        prepare()
        // The real NSApplication event loop owns event dispatch in this mode.
        scheduleCheck(remaining: 50)
    }

    private func scheduleCheck(remaining: Int) {
        if visible || remaining <= 0 { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.scheduleCheck(remaining: remaining - 1)
        }
    }
}

@main @MainActor
struct WindowProbe {
    static func main() {
        let mode = CommandLine.arguments.dropFirst().first ?? "manual"
        guard mode == "manual" || mode == "event-loop" else {
            FileHandle.standardError.write(Data("Expected manual or event-loop\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let probe = ProbeSession(app: app, mode: mode)
        if mode == "manual" {
            app.finishLaunching()
            probe.prepare()
            for _ in 0..<50 where !probe.visible {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            probe.finish()
        } else {
            app.delegate = probe
            // Hard wall-time exit even if AppKit never reaches delegate launch.
            DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
                FileHandle.standardError.write(Data("[event-loop] AppKit event-loop deadline exceeded\n".utf8))
                exit(3)
            }
            withExtendedLifetime(probe) { app.run() }
        }
    }
}
