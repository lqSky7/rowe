import Foundation
import Testing
@testable import RoweCore

@Suite("Focus import and disabled-work fast paths")
struct FocusImportRegressionTests {
    private func interval(_ id: String, at end: Date, duration: TimeInterval = 10) -> UsageInterval {
        UsageInterval(id: id, deviceId: "fixture", canonicalTarget: "canon:reddit",
                      startUTC: end.addingTimeInterval(-duration), endUTC: end, tzOffsetMinutes: 0,
                      sourceFidelity: .macForeground)
    }

    @Test func mixedBatchRetainsOrderAndReplayDoesNotDirtyState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = interval("old", at: now.addingTimeInterval(-46 * 86400))
        let keep = interval("keep", at: now.addingTimeInterval(-45 * 86400))
        let a = interval("a", at: now)
        let b = interval("b", at: now)
        var state = FocusBehaviorState(intervals: [old, keep])
        let changed = state.ingestIntervals([b, a, b, keep, old, interval("tiny", at: now, duration: 4)], now: now)
        #expect(changed)
        #expect(state.intervals == [keep, b, a])
        let last = state.updatedAt
        let replay = state.ingestIntervals([b, a], now: now)
        #expect(!replay)
        #expect(state.updatedAt == last)
    }

    @Test func oldLocalDuplicatesDoNotCrashRemoteMerge() {
        let now = Date()
        let short = interval("same", at: now.addingTimeInterval(-60))
        let longer = interval("same", at: now)
        var state = FocusBehaviorState(intervals: [short, longer])
        state.merge(with: FocusBehaviorState(intervals: [short]))
        #expect(state.intervals == [longer])
    }

    @Test func cooldownDoesNotTraverseCandidatesAndPreviewStillCan() {
        let now = Date()
        var state = FocusBehaviorState(isEnabled: true)
        state.globalCooldownUntilUTC = now.addingTimeInterval(100)
        var scans = 0
        func candidates() -> [NudgeCandidateTask] {
            scans += 1
            return [NudgeCandidateTask(id: "task", documentId: "doc", title: "Review", updatedAt: now)]
        }
        let engine = FocusNudgeEngine()
        let blocked = engine.evaluateNudge(target: "canon:reddit", candidates: candidates(), state: state, now: now)
        #expect(blocked == nil && scans == 0)
        let preview = engine.evaluateNudge(target: "canon:reddit", candidates: candidates(), state: state,
                                           now: now, bypassColdStartForPreview: true)
        #expect(preview?.task.id == "task" && scans == 1)
    }

    @Test func loggingDisabledDoesNotFormatOrLoadHistoryUntilRequested() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try "old line\n".write(to: file, atomically: true, encoding: .utf8)
        let logger = SyncDiagnosticLogger(fileURL: file, enabled: false)
        var messages = 0
        func message() -> String { messages += 1; return "test" }
        logger.log("TEST", message())
        #expect(messages == 0)
        try "updated line\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(logger.recentLines() == ["updated line"])
    }

    /// Opt in to timing with ROWE_FOCUS_BENCHMARK=1 and a release configuration.
    /// Both paths exclude sync, scheduling, SQLite and UI. Not a battery measurement.
    @Test func benchmarkImportWithEqualResults() {
        guard ProcessInfo.processInfo.environment["ROWE_FOCUS_BENCHMARK"] == "1" else { return }
        let now = Date()
        let input = (0..<4000).map { interval("st-kc-\($0)", at: now.addingTimeInterval(Double($0 - 4000))) }
        let cutoff = now.addingTimeInterval(-45 * 86400)
        var oldTimings = [Double](), newTimings = [Double]()
        for round in 0..<8 {
            var oldState = FocusBehaviorState()
            var newState = FocusBehaviorState()
            func measure(_ work: () -> Void) -> Double {
                let start = DispatchTime.now().uptimeNanoseconds
                work()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            }
            func old() {
                for record in input where record.durationSeconds >= 5 {
                    oldState.intervals.append(record)
                    oldState.intervals = oldState.intervals.filter { $0.endUTC >= cutoff }
                }
            }
            func new() { _ = newState.ingestIntervals(input, now: now) }
            let oldMS: Double, newMS: Double
            if round.isMultiple(of: 2) { oldMS = measure(old); newMS = measure(new) }
            else { newMS = measure(new); oldMS = measure(old) }
            #expect(oldState.intervals == newState.intervals)
            if round > 0 { oldTimings.append(oldMS); newTimings.append(newMS) }
        }
        print("Focus import 4000 synthetic rows; 7-sample medians (ms): old=\(oldTimings.sorted()[3]) new=\(newTimings.sorted()[3])")
    }
}
