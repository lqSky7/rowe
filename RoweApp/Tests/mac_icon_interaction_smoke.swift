import AppKit
import SwiftUI
import RoweCore

/// Exercises the real segmented NSView's mouse tracking logic with in-process NSEvents;
/// no handoff, screen input, foreground window, AX grants or system preference changes.
@main @MainActor struct MacIconInteractionSmoke {
    struct Failure: Error { let message: String }
    static func check(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message: message) }
    }

    static func main() throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)
        let view = RoweLiquidGlassSegmentedNSView(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        // Unordered window provides coordinate conversion for drag events, never visibility.
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        let names = ["list.bullet", "calendar", "paperclip"]
        let items = names.map { RoweLensSegmentDescriptor.symbol($0, accessibilityLabel: $0) }
        var calls: [Int] = []
        view.onSelectIndex = { calls.append($0) }
        @MainActor func configure(_ index: Int, _ pack: IconPackChoice = .iconSe,
                       quiet: Bool = false, phase: ScenePhase = .active, suspended: Bool = false, enabled: Bool = true) {
            view.configure(descriptors: items, selectedIndex: index, height: 32, reduceMotion: quiet,
                           iconPack: pack, isDark: false, scenePhase: phase, artworkSuspended: suspended, isEnabled: enabled) { idx, visualSelection in
                AnyView(RoweMacLensGlyph(name: names[idx], visualSelection: visualSelection)
                    .environment(\.roweIconPack, pack)
                    .environment(\.isEnabled, enabled)
                    .environment(\.roweReduceAnimations, quiet)
                    .environment(\.roweArtworkSuspended, suspended)
                    .environment(\.scenePhase, phase))
            }
        }
        @MainActor func epochs() -> [Int] { (0..<names.count).map { view.iconInput(at: $0).epoch } }
        @MainActor func native(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let point = view.convert(NSPoint(x: x, y: view.bounds.midY), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                                 clickCount: 1, pressure: 0) else { throw Failure(message:"event construction") }
            return event
        }
        let up = try native(.leftMouseUp, x: 150)
        @MainActor func click(_ x: CGFloat) {
            var once = true
            view.trackSelection(from: NSPoint(x:x,y:16)) {
                guard once else { return nil }; once = false; return up
            }
        }

        configure(0)
        try check(epochs() == [0,0,0] && view.iconInput(at:0).selected, "mount must be silent")
        click(150)
        try check(epochs() == [0,1,0] && calls == [1], "click on inactive tab")
        configure(1)
        try check(epochs() == [0,1,0], "binding echo must not double-play")
        click(150)
        try check(epochs() == [0,2,0] && calls == [1,1], "reselect must replay exactly once")
        configure(0)
        try check(epochs() == [1,2,0] && !view.iconInput(at:1).selected, "programmatic switch/deselect")

        let drag = try native(.leftMouseDragged, x: 248)
        var pending = [drag,up]
        var beforeRelease: [[Int]] = []
        view.trackSelection(from: NSPoint(x:50,y:16)) {
            beforeRelease.append(epochs())
            return pending.isEmpty ? nil : pending.removeFirst()
        }
        try check(beforeRelease == [[1,2,0],[1,2,0]], "press/drag preview must not play")
        try check(calls == [1,1,2] && epochs() == [1,2,1], "only final dragged-to tab plays")
        view.trackSelection(from: NSPoint(x:150,y:16)) { nil }
        try check(calls == [1,1,2] && epochs() == [1,2,1] && view.iconInput(at:2).selected,
                  "interrupted tracking cannot activate an icon or switch tabs")

        configure(2, quiet:true); click(248)
        configure(2, phase:.inactive); click(248)
        configure(2, suspended:true); click(248)
        configure(2, .sfSymbols); click(248)
        configure(2, .mingcuteFill); click(248)
        try check(epochs() == [1,2,1] && calls.count == 8, "quiet/inactive/suspended/legacy still activate once, without authored playback")
        configure(2, enabled:false); click(50)
        try check(epochs() == [1,2,1] && calls.count == 8 && view.iconInput(at:2).selected, "disabled control cannot activate")
        configure(2); click(248)
        try check(epochs() == [1,2,2] && calls.count == 9, "fresh click after resume")
        try check(!window.isVisible, "fixture must not show a window")

        let t = ContinuousClock().now
        var action = RoweMacIconPulse()
        action.enter(authored: true, at:t); action.commit(at:t.advanced(by:.milliseconds(60)))
        try check(action.epoch == 1 && action.active, "immediate hover+click should share a play")
        action.exit(); try check(action.active, "pointer exit shouldn't cancel a committed click")
        action.commit(at:t.advanced(by:.milliseconds(80))); try check(action.epoch == 2, "repeat click replay")
        action.enter(authored:true, at:t); action.commit(at:t.advanced(by:.seconds(2)))
        try check(action.epoch == 4, "long stationary hover must not swallow a later click")
        action.enter(authored:true, at:t); action.exit()
        try check(!action.active, "uncommitted hover cancels on exit")
        action.enter(authored:false, at:t); try check(!action.active && action.epoch == 6, "legacy hover still emits its original pulse")

        // In addition to tracking the real production input, sample its bundled native
        // vector artwork. This tests distinct actual poses, not a transform on a still.
        var rendered = 0
        for name in ["doc.text","books.vertical","pin","checkmark.circle","calendar","cloud","person.2","folder","number","trash","gearshape","doc.plaintext"] +
                    ["list.bullet","checkmark.circle","calendar","paperclip","doc.text.magnifyingglass"] {
            guard let entry = RoweIconSe.resolve(name, size: 18.9) else {
                throw Failure(message: "missing native tab artwork for " + name)
            }
            try check(entry.frames == 85, "a tab must have its original 85-frame timeline: " + name)
            @MainActor func pixels(_ frame: Int) throws -> Data {
                guard let planes = RoweIconSe.planes(entry, size: 18.9, scale: 2, frame: frame, padded: true),
                      let ink = planes.ink.dataProvider?.data, let shape = planes.silhouette.dataProvider?.data else {
                    throw Failure(message: "failed to render " + name)
                }
                var out = ink as Data; out.append(shape as Data)
                if let pigment = planes.pigment?.dataProvider?.data { out.append(pigment as Data) }
                return out
            }
            let rest = try pixels(0)
            var differs = false
            for frame in [8,21,33,49,63] { if try pixels(frame) != rest { differs = true } }
            try check(differs, "frozen native vector: " + name)
            rendered += 1
        }
        try check(rendered == 17, "incomplete tab inventory")
        print("PASS macOS: native segmented mouse click/replay, drag commit/cancel, external selection, quiet/legacy; \(rendered) authored tab timelines; no visible window.")
    }
}
