import Foundation

/// A view-local, clock-injected choreography track for Bloub. This has no timers,
/// persistence, global input monitors or animation-framework dependencies.
public struct MascotChoreography: Sendable {
    public enum Input: Equatable, Sendable {
        case activity, inspect, nod, celebrate, tap, cuddle
    }

    public enum Beat: Equatable, Sendable {
        case resting, peek, drowsy, asleep, wake, boop, encore, cuddle, inspect, nod, celebrate
    }

    public struct Pose: Sendable {
        public var beat: Beat = .resting
        // Artwork coordinates: body radius is 100, canvas radius is 158.
        public var dx = 0.0, dy = 0.0, angle = 0.0
        public var sx = 1.0, sy = 1.0, eyelid = 1.0
        public var yawn = 0.0, sleepInk = 0.0, sparkle = 0.0, cheeks = 0.0
        public init() {}
    }

    public static let drowsyAfter = 24.0
    public static let sleepAfter = 30.0
    public static let wakeDuration = 1.65

    private var quietSince: Double
    private var start: Double
    private var current: Beat = .resting
    private var afterWake: Beat = .resting
    private var wakeDepth = 1.0
    private var lastTap: Double?

    public init(at time: Double = 0) {
        quietSince = time
        start = time
    }

    public mutating func receive(_ input: Input, at time: Double) {
        let quiet = max(0, time - quietSince)
        quietSince = time
        let next: Beat
        switch input {
        case .activity: next = .resting
        case .inspect: next = .inspect
        case .nod: next = .nod
        case .celebrate: next = .celebrate
        case .cuddle: next = .cuddle
        case .tap:
            let interval = lastTap.map { time - $0 } ?? .infinity
            next = (0..<0.85).contains(interval) ? .encore : .boop
            lastTap = time
        }

        // Always finish opening our eyes before performing the next trick.
        if quiet >= Self.drowsyAfter {
            let p = min(1, (quiet - Self.drowsyAfter) / (Self.sleepAfter - Self.drowsyAfter))
            wakeDepth = p * p * (3 - 2 * p)
            start = time
            current = .wake
            afterWake = next
        } else if current == .wake && time - start < Self.wakeDuration {
            if next != .resting && (afterWake == .resting || !Self.isTouch(afterWake) || Self.isTouch(next)) {
                afterWake = next
            }
        } else if next != .resting {
            // A tap's callback can also publish a task/settings reaction in the same
            // run loop. Don't let that reaction swallow the tap or double-tap.
            if Self.isTouch(current) && !Self.isTouch(next) && time - start < 0.35 { return }
            start = time
            current = next
            afterWake = .resting
        }
    }

    private static func isTouch(_ beat: Beat) -> Bool {
        beat == .boop || beat == .encore || beat == .cuddle
    }

    private static func duration(_ beat: Beat) -> Double {
        switch beat {
        case .wake: return wakeDuration
        case .boop: return 0.62
        case .encore: return 1.12
        case .cuddle: return 1.65
        case .inspect: return 1.20
        case .nod: return 0.88
        case .celebrate: return 1.55
        default: return 0
        }
    }

    public func sample(at time: Double, ambient: Bool = true) -> Pose {
        var beat = current
        var t = max(0, time - start)
        if beat == .wake && t >= Self.wakeDuration {
            beat = afterWake
            t -= Self.wakeDuration
        }
        let length = Self.duration(beat)
        if length > 0 && t < length { return Self.perform(beat, t / length, wakeDepth: wakeDepth) }
        guard ambient else { return Pose() }

        let quiet = max(0, time - quietSince)
        var result = Pose()
        if quiet >= Self.drowsyAfter {
            let p = min(1, (quiet - Self.drowsyAfter) / (Self.sleepAfter - Self.drowsyAfter))
            let settle = p * p * (3 - 2 * p)
            let breath = settle * sin((quiet - Self.sleepAfter) * .pi / 2)
            result.beat = p < 1 ? .drowsy : .asleep
            result.eyelid = 1 - 0.90 * settle
            result.sx += 0.12 * settle - 0.015 * breath
            result.sy -= 0.17 * settle - 0.022 * breath
            result.dy = 12 * settle - 1.8 * breath
            result.angle = -7 * settle
            result.sleepInk = settle
        } else if (6..<8).contains(quiet) || (15..<17).contains(quiet) {
            let direction = quiet < 8 ? -1.0 : 1.0
            let p = (quiet - (quiet < 8 ? 6 : 15)) / 2
            let lean = pow(sin(.pi * p), 2)
            result.beat = .peek
            result.dx = direction * 6 * lean
            result.angle = direction * 7 * lean
        }
        return result
    }

    private static func perform(_ beat: Beat, _ p: Double, wakeDepth: Double) -> Pose {
        var pose = Pose()
        pose.beat = beat
        let arch = pow(sin(.pi * p), 2)
        switch beat {
        case .wake:
            let settle = pow(1 - p, 3) * wakeDepth
            pose.sy = 1 - 0.17 * settle + 0.17 * arch
            pose.sx = 1 + 0.12 * settle - 0.09 * arch
            pose.dy = 12 * settle - 10 * arch
            pose.angle = -7 * settle + 5 * arch
            pose.eyelid = 1 - 0.90 * pow(1 - p, 1.4) * wakeDepth
            pose.yawn = arch
            pose.sleepInk = max(0, 1 - 5 * p) * wakeDepth
        case .boop, .nod:
            let pulse = sin(2 * .pi * p) * (1 - p)
            pose.sy -= 0.13 * pulse
            pose.sx += 0.12 * pulse
            pose.dy = 8 * pulse
            pose.angle = (beat == .boop ? -7 : 4) * arch
        case .encore, .celebrate:
            let hop = abs(sin(2 * .pi * p)) * (1 - 0.4 * p)
            pose.dy = -19 * hop
            pose.angle = 11 * sin(2 * .pi * p) * (1 - p)
            pose.sy += 0.07 * hop
            pose.sx -= 0.05 * hop
            pose.sparkle = arch
        case .cuddle:
            pose.dx = 5 * sin(4 * .pi * p) * arch
            pose.angle = 9 * sin(4 * .pi * p) * arch
            pose.sy -= 0.07 * arch
            pose.eyelid -= 0.68 * arch
            pose.cheeks = arch
        case .inspect:
            pose.angle = -11 * arch
            pose.dx = -5 * arch
            pose.sy += 0.07 * arch
        default: break
        }
        return pose
    }
}
