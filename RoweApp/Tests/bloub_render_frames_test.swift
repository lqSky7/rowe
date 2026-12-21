import Foundation

// Native macOS command-line check; no simulator, UI, or network access.
// swiftc -O -parse-as-library RoweApp/RoweShared/Artwork/BloubMascotEngine.swift \
//   RoweApp/Tests/bloub_render_frames_test.swift -o /tmp/rowe-bloub-frames
// /tmp/rowe-bloub-frames --bench
@main
enum BloubRenderFramesTest {
    static func sameStorage(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        precondition(!a.isEmpty && !b.isEmpty)
        return a.withUnsafeBufferPointer { ap in
            b.withUnsafeBufferPointer { bp in ap.baseAddress == bp.baseAddress }
        }
    }

    @MainActor
    static func main() {
        let frames = BloubRenderFrames()
        typealias Inputs = (BloubStateId, BloubShapeId, BloubExpressionId, Double)
        let cases: [Inputs] = [
            (.wink, .circle, .neutral, 0.6), (.wide, .circle, .neutral, 0.6),
            (.wide, .ghost, .neutral, 0.6), (.wide, .ghost, .happy, 0.6),
            (.wide, .ghost, .happy, 0.9)
        ]
        var previous: BloubFrame?
        for (state, shape, expression, time) in cases {
            let frame = frames.still(state: state, shape: shape, expression: expression, time: time)
            let fresh = BloubBotEngine(initial: state, shape: shape, expression: expression).sample(now: time)
            precondition(frame.bodyPoints == fresh.bodyPoints && frame.eyes.map(\.open) == fresh.eyes.map(\.open))
            if let previous { precondition(!sameStorage(previous.bodyPoints, frame.bodyPoints), "stale geometry key") }
            let hit = frames.still(state: state, shape: shape, expression: expression, time: time)
            precondition(sameStorage(frame.bodyPoints, hit.bodyPoints), "unchanged pose was sampled twice")
            precondition(frames.currentEngine == nil, "frozen art retained a gameplay engine")
            previous = frame
        }
        frames.discardStill()
        let rebuilt = frames.still(state: .wide, shape: .ghost, expression: .happy, time: 0.9)
        precondition(!sameStorage(previous!.bodyPoints, rebuilt.bodyPoints), "disappeared view retained geometry")
        let live = frames.live(state: .idle, shape: .circle, expression: .neutral)
        precondition(live === frames.live(state: .idle, shape: .circle, expression: .neutral))
        frames.discardLive()
        precondition(frames.currentEngine == nil)
        let resume = frames.live(state: .wink, shape: .ghost, expression: .happy)
        precondition(live !== resume && resume.state == .wink)
        print("PASS: frozen geometry reuse, all key fields, discard, and lazy live state")
        if CommandLine.arguments.contains("--bench") {
            let storage = cases.map { _ in BloubRenderFrames() }
            for cached in [false, true] {
                var sum = 0.0
                let iterations = 500, start = ProcessInfo.processInfo.systemUptime
                for _ in 0..<iterations {
                    for (i, inputs) in cases.enumerated() {
                        let (state, shape, expression, t) = inputs
                        let frame = cached ? storage[i].still(state: state, shape: shape, expression: expression, time: t)
                            : BloubBotEngine(initial: state, shape: shape, expression: expression).sample(now: t)
                        sum += Double(frame.bodyPoints[0].x)
                    }
                }
                let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
                print("\(cached ? "cached" : "uncached"): \(iterations * cases.count) geometry requests, \(ms) ms, checksum \(sum)")
            }
        }
    }
}
