import Foundation
import Testing
@testable import RoweCore

@Suite("Bloub's companion choreography")
struct MascotChoreographyTests {
    @Test("Resting mascots peek, settle gradually, then breathe with closed eyes")
    func nap() {
        let track = MascotChoreography(at: 10)
        #expect(track.sample(at: 16.5).beat == .peek)
        #expect(track.sample(at: 33.9).beat == .resting)
        let drowsy = track.sample(at: 37)
        #expect(drowsy.beat == .drowsy)
        #expect((0.1..<1).contains(drowsy.eyelid))
        let nap = track.sample(at: 40)
        #expect(nap.beat == .asleep)
        #expect(nap.eyelid < 0.11 && nap.sleepInk == 1)
        #expect(track.sample(at: 41).sy != nap.sy)
        #expect(track.sample(at: 41, ambient: false).beat == .resting)
    }

    @Test("A completed task wakes the companion before its victory hop")
    func wakeThenCelebrate() {
        var track = MascotChoreography()
        track.receive(.celebrate, at: 42)
        #expect(track.sample(at: 42).beat == .wake)
        #expect(track.sample(at: 42.8).yawn > 0.95)
        #expect(track.sample(at: 44.2).beat == .celebrate)
        #expect(track.sample(at: 44.2).sparkle > 0)
        #expect(track.sample(at: 45.4).beat == .resting)
    }

    @Test("Quiet activity defers sleep without interrupting a trick")
    func activity() {
        var track = MascotChoreography()
        track.receive(.activity, at: 22)
        #expect(track.sample(at: 33).beat == .resting)
        track.receive(.celebrate, at: 34)
        track.receive(.activity, at: 34.1)
        #expect(track.sample(at: 34.2).beat == .celebrate)
        // A fresh foreground session doesn't replay background inputs.
        track = MascotChoreography(at: 94)
        #expect(track.sample(at: 94).beat == .resting)
    }

    @Test("A tap, quick encore and long pet have distinct reactions")
    func gestures() {
        var track = MascotChoreography()
        track.receive(.tap, at: 1)
        track.receive(.inspect, at: 1.01) // A callback delivered by the hosting view.
        #expect(track.sample(at: 1.10).beat == .boop)
        track.receive(.tap, at: 1.45)
        #expect(track.sample(at: 1.75).beat == .encore)
        track.receive(.tap, at: 4)
        #expect(track.sample(at: 4.1).beat == .boop)
        track.receive(.cuddle, at: 6)
        #expect(track.sample(at: 6.8).cheeks > 0.9)
    }

    @Test("Sampling is repeatable and all facial/transform channels stay bounded")
    func bounds() {
        for cue in [MascotChoreography.Input.tap, .celebrate, .nod, .inspect, .cuddle, .activity] {
            var track = MascotChoreography()
            track.receive(cue, at: 45)
            for frame in 0...900 {
                let time = 45 + Double(frame) / 24
                let p = track.sample(at: time)
                #expect(p.sx.isFinite && p.sy.isFinite && p.sx > 0 && p.sy > 0)
                #expect((0...1).contains(p.yawn) && (0...1).contains(p.cheeks))
                #expect((0...1).contains(p.sleepInk) && (0...1).contains(p.sparkle))
                #expect((0...1).contains(p.eyelid))
                #expect(p.dy == track.sample(at: time).dy)
            }
        }
    }
}
