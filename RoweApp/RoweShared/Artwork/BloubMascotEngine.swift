import Foundation
import CoreGraphics

// MARK: - Native Swift 6 Port of @meowsora/bloub (https://github.com/meowsora/bloub)

public enum BloubStateId: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case idle
    case thinking
    case wink
    case wide
    case alert
    case notify
    case exclaim
    case sleep
    case egg
    case hexagon
    case play
    case orbit
    case burst
    case comet
    case swirl

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .idle: return "Idle"
        case .thinking: return "Thinking"
        case .wink: return "Wink"
        case .wide: return "Wide"
        case .alert: return "Alert"
        case .notify: return "Notify"
        case .exclaim: return "Exclaim"
        case .sleep: return "Sleep"
        case .egg: return "Egg"
        case .hexagon: return "Hexagon"
        case .play: return "Play"
        case .orbit: return "Orbit"
        case .burst: return "Burst"
        case .comet: return "Comet"
        case .swirl: return "Swirl"
        }
    }

    public var duration: Double {
        switch self {
        case .idle: return 2.4
        case .thinking: return 2.6
        case .wink: return 1.6
        case .wide: return 1.8
        case .alert: return 2.4
        case .notify: return 2.2
        case .exclaim: return 2.0
        case .sleep: return 2.4
        case .egg: return 1.8
        case .hexagon: return 1.6
        case .play: return 2.0
        case .orbit: return 3.4
        case .swirl: return 1.3
        case .burst: return 2.6
        case .comet: return 2.4
        }
    }

    public var morph: Double {
        switch self {
        case .idle: return 0.45
        case .thinking: return 0.40
        case .wink: return 0.30
        case .wide: return 0.55
        case .alert: return 0.45
        case .notify: return 0.50
        case .exclaim: return 0.45
        case .sleep: return 0.50
        case .egg: return 0.40
        case .hexagon: return 0.40
        case .play: return 0.50
        case .orbit: return 0.60
        case .swirl: return 0.30
        case .burst: return 0.40
        case .comet: return 0.45
        }
    }

    public var blinkIn: Bool {
        switch self {
        case .thinking, .wink, .wide, .notify, .egg, .hexagon, .play, .swirl:
            return true
        case .idle, .alert, .exclaim, .sleep, .orbit, .burst, .comet:
            return false
        }
    }

    public var baseBody: Bool {
        switch self {
        case .idle, .wink, .wide, .notify, .swirl:
            return true
        default:
            return false
        }
    }

    public var baseFace: Bool {
        self == .idle || self == .swirl
    }

    public var previewPoseTime: Double {
        switch self {
        case .idle: return 1.0
        case .thinking: return 1.1
        case .wink: return 0.8
        case .wide: return 0.8
        case .alert: return 0.75
        case .notify: return 0.9
        case .exclaim: return 0.8
        case .sleep: return 0.45
        case .egg: return 0.8
        case .hexagon: return 0.8
        case .play: return 0.9
        case .orbit: return 1.2
        case .swirl: return 0.5
        case .burst: return 0.45
        case .comet: return 1.15
        }
    }
}

public enum BloubExpressionId: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case neutral
    case attentive
    case surprised
    case excited
    case happy
    case laughing
    case angry
    case sad
    case scared
    case wary
    case confused
    case curious
    case proud
    case shy
    case unimpressed
    case sleepy

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .neutral: return "Neutral"
        case .attentive: return "Attentive"
        case .surprised: return "Surprised"
        case .excited: return "Excited"
        case .happy: return "Happy"
        case .laughing: return "Laughing"
        case .angry: return "Angry"
        case .sad: return "Sad"
        case .scared: return "Scared"
        case .wary: return "Wary"
        case .confused: return "Confused"
        case .curious: return "Curious"
        case .proud: return "Proud"
        case .shy: return "Shy"
        case .unimpressed: return "Unimpressed"
        case .sleepy: return "Sleepy"
        }
    }
}

public enum BloubShapeId: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case circle
    case pebble
    case squircle
    case capsule
    case triangle
    case hexagon
    case cloud
    case droplet
    case square
    case diamond
    case pentagon
    case ghost
    case jellyfish
    case octopus

    public var id: String { rawValue }

    public var label: String {
        rawValue.capitalized
    }
}

public enum BloubColorId: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case accent
    case ink
    case brown
    case red
    case orange
    case amber
    case green
    case turquoise
    case blue
    case purple
    case pink
    case gray
    case cream

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .accent: return "Accent"
        case .ink: return "Ink"
        case .brown: return "Brown"
        case .red: return "Red"
        case .orange: return "Orange"
        case .amber: return "Amber"
        case .green: return "Green"
        case .turquoise: return "Turquoise"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .gray: return "Gray"
        case .cream: return "Cream"
        }
    }

    public var hex: String? {
        switch self {
        case .accent: return nil
        case .ink: return "#0a0a0c"
        case .brown: return "#8b5e3c"
        case .red: return "#e8483f"
        case .orange: return "#f08a24"
        case .amber: return "#f0b429"
        case .green: return "#3ecf8e"
        case .turquoise: return "#2fbfa0"
        case .blue: return "#3b93f0"
        case .purple: return "#8b5cf6"
        case .pink: return "#e152b0"
        case .gray: return "#a3a3a3"
        case .cream: return "#f1efe9"
        }
    }
}

public enum BloubRenderStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case flat
    case plush

    public var id: String { rawValue }
    public var label: String { self == .flat ? "Flat" : "Plush" }
}

public enum BloubPlushTransition: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case flip
    case pop
    case warp
    case dissolve
    case cut

    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

// MARK: - Core Constants & Math

public enum BloubGeometry {
    public static let bodyRadius: Double = 100
    public static let halfViewBox: Double = 158
    public static let profileSamples: Int = 64
    public static let tau: Double = Double.pi * 2
    public static let shapeMorph: Double = 0.45
    public static let lookMorph: Double = 0.24
    public static let forcedBlink: Double = 0.2
    public static let notifBlueHex: String = "#2496e8"

    @inline(__always)
    public static func clamp(_ v: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
        v < lo ? lo : (v > hi ? hi : v)
    }

    @inline(__always)
    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    @inline(__always)
    public static func easeOutCubic(_ t: Double) -> Double {
        let u = 1 - t
        return 1 - u * u * u
    }

    @inline(__always)
    public static func easeInOutCubic(_ t: Double) -> Double {
        if t < 0.5 {
            return 4 * t * t * t
        }
        let u = -2 * t + 2
        return 1 - (u * u * u) / 2
    }

    @inline(__always)
    public static func easeOutQuint(_ t: Double) -> Double {
        let u = 1 - t
        let u2 = u * u
        return 1 - u2 * u2 * u
    }

    public static func loopNoise(_ t: Double, period: Double, seed: Double = 0) -> Double {
        let p = (t / period) * tau
        return 0.55 * sin(p + seed)
            + 0.30 * sin(2 * p + seed * 1.7 + 1.1)
            + 0.15 * sin(3 * p + seed * 2.3 + 2.4)
    }

    public struct Mulberry32: Sendable {
        private var state: UInt32
        public init(seed: UInt32) { self.state = seed }
        public mutating func next() -> Double {
            state = state &+ 0x6d2b79f5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296.0
        }
    }
}

// MARK: - Geometry Structs

public struct BloubPoint: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct BloubSilhouette: Sendable {
    public var radii: [Double]
    public var rot: Double
    public var cx: Double
    public var cy: Double
    public var sx: Double
    public var sy: Double

    public init(radii: [Double], rot: Double = 0, cx: Double = 0, cy: Double = 0, sx: Double = 1, sy: Double = 1) {
        self.radii = radii
        self.rot = rot
        self.cx = cx
        self.cy = cy
        self.sx = sx
        self.sy = sy
    }
}

public struct BloubHeadGaze: Sendable, Hashable {
    public var yaw: Double
    public var pitch: Double
    public var roll: Double
    public init(yaw: Double, pitch: Double, roll: Double) {
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
    }
}

public struct BloubEyeCfg: Sendable, Hashable {
    public var w: Double
    public var h: Double
    public var open: Double
    public var tilt: Double
    public init(w: Double, h: Double, open: Double = 1, tilt: Double = 0) {
        self.w = w
        self.h = h
        self.open = open
        self.tilt = tilt
    }
}

public struct BloubFace: Sendable, Hashable {
    public var gaze: BloubHeadGaze
    public var split: Double
    public var leftEye: BloubEyeCfg
    public var rightEye: BloubEyeCfg
}

public struct BloubLook: Sendable, Hashable {
    public var yaw: Double
    public var pitch: Double
    public var mix: Double
    public var spin: Double
    public var wander: Double
    public var blink: Double?

    public static let none = BloubLook(yaw: 0, pitch: 0, mix: 0, spin: 0, wander: 1, blink: nil)

    public init(yaw: Double, pitch: Double, mix: Double, spin: Double, wander: Double, blink: Double? = nil) {
        self.yaw = yaw
        self.pitch = pitch
        self.mix = mix
        self.spin = spin
        self.wander = wander
        self.blink = blink
    }
}

public struct BloubRGB: Sendable, Hashable {
    public var r: Double
    public var g: Double
    public var b: Double
    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
}

public struct BloubDotRender: Sendable {
    public var x: Double
    public var y: Double
    public var r: Double
    public var opacity: Double
    public var depth: Double?
    public var isTear: Bool
    public var rotDeg: Double

    public init(x: Double, y: Double, r: Double, opacity: Double, depth: Double? = nil, isTear: Bool = false, rotDeg: Double = 0) {
        self.x = x
        self.y = y
        self.r = r
        self.opacity = opacity
        self.depth = depth
        self.isTear = isTear
        self.rotDeg = rotDeg
    }
}

public struct BloubArcSeed: Sendable {
    public var a: Double
    public var k: Double
    public var tilt: Double
    public var speed: Double
    public var phase: Double
    public var sweep: Double
    public var hue: Double
    public var hueSpan: Double
    public var width: Double
    public var cx: Double
    public var cy: Double
}

public struct BloubArcSpec: Sendable {
    public var id: String
    public var seed: BloubArcSeed
    public var t: Double
    public var opacity: Double
}

public struct BloubArcSegment: Sendable {
    public var points: [CGPoint]
    public var isBack: Bool
}

public struct BloubArcRender: Sendable {
    public var id: String
    public var segments: [BloubArcSegment]
    public var width: Double
    public var opacity: Double
    public var gradStart: CGPoint
    public var gradEnd: CGPoint
    public var stops: [BloubRGB]
}

public struct BloubNotifPose: Sendable {
    public var x: Double
    public var y: Double
    public var r: Double
    public var notch: Double
}

public struct BloubPose: Sendable {
    public var sil: BloubSilhouette
    public var offX: Double
    public var offY: Double
    public var face: BloubFace
    public var eyeAlpha: Double
    public var bodyAlpha: Double
    public var dots: [BloubDotRender]
    public var arcs: [BloubArcSpec]
    public var notif: BloubNotifPose?
    public var dotsBehind: Bool
}

public struct BloubRenderedEye: Sendable {
    public var side: Int
    public var a: Double
    public var b: Double
    public var c: Double
    public var d: Double
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var open: Double
    public var rest: Double
    public var alpha: Double
}

/// A settled catalog silhouette changes only by this affine transform. Path control
/// points commute with affine transforms, so the Canvas can reuse the exact curve,
/// even while the gaze, blink, breath, tilt and choreography continue to advance.
struct BloubAffineBody: Sendable {
    let shape: BloubShapeId
    let transform: CGAffineTransform

    static func unitPoints(for shape: BloubShapeId) -> [CGPoint] {
        let r = BloubLibrary.radii(for: shape)
        return r.indices.map { i in
            CGPoint(x: r[i] * BloubLibrary.cosTable[i], y: r[i] * BloubLibrary.sinTable[i])
        }
    }
}

public struct BloubFrame: Sendable {
    var affineBody: BloubAffineBody? = nil
    public var bodyPoints: [CGPoint]
    public var bodyAlpha: Double
    public var eyes: [BloubRenderedEye]
    public var dots: [BloubDotRender]
    public var dotsBehind: Bool
    public var arcs: [BloubArcRender]
    public var notif: (x: Double, y: Double, r: Double)?
    public var notch: (x: Double, y: Double, r: Double)?
    public var tearPolygon: [CGPoint]
}

// MARK: - Precomputed Profiles, Shapes, Expressions & Decor

public enum BloubLibrary {
    static let sampleCount = BloubGeometry.profileSamples
    static let angles: [Double] = (0..<sampleCount).map { (Double($0) / Double(sampleCount)) * BloubGeometry.tau }
    static let cosTable: [Double] = angles.map(cos)
    static let sinTable: [Double] = angles.map(sin)

    static let eyeSplit: Double = 15.46
    static let eyeW: Double = 0.186
    static let eyeH: Double = 0.412
    static let restGaze = BloubHeadGaze(yaw: 28.49, pitch: 28.62, roll: -13)

    static let eggProfile: [Double] = [
        0.8369, 0.8424, 0.8497, 0.8585, 0.8674, 0.8775, 0.8878, 0.8983, 0.9089, 0.9185, 0.9288, 0.9374, 0.9445,
        0.9504, 0.9543, 0.9559, 0.9555, 0.9519, 0.9466, 0.9389, 0.9302, 0.9193, 0.9085, 0.8969, 0.8852, 0.8734,
        0.8625, 0.8513, 0.8411, 0.8325, 0.8243, 0.8179, 0.8137, 0.8112, 0.8102, 0.8128, 0.8178, 0.8262, 0.8374,
        0.8518, 0.8702, 0.8922, 0.9169, 0.9446, 0.9741, 1.0023, 1.0267, 1.0433, 1.0481, 1.0393, 1.0216, 0.997,
        0.9697, 0.9418, 0.9169, 0.8949, 0.876, 0.8604, 0.849, 0.8394, 0.8337, 0.8314, 0.8305, 0.8326,
    ]

    static let hexagonProfile: [Double] = [
        0.921, 0.9282, 0.9441, 0.9706, 0.9984, 1.0059, 0.9896, 0.9562, 0.929, 0.9124, 0.9047, 0.9058, 0.9157,
        0.9349, 0.9642, 0.9873, 0.9882, 0.9665, 0.9336, 0.9105, 0.8968, 0.8918, 0.8955, 0.908, 0.9293, 0.9611,
        0.982, 0.9812, 0.959, 0.9282, 0.9089, 0.8978, 0.8964, 0.9026, 0.9189, 0.9439, 0.9778, 0.999, 0.9964,
        0.9713, 0.9439, 0.9274, 0.9196, 0.9206, 0.9308, 0.9502, 0.9799, 1.0121, 1.0226, 1.0071, 0.9752, 0.951,
        0.9366, 0.9316, 0.9351, 0.9485, 0.9711, 1.0026, 1.0213, 1.0155, 0.9863, 0.9547, 0.9347, 0.9232,
    ]

    static let triangleProfile: [Double] = [
        0.7819, 0.8211, 0.8747, 0.944, 1.0223, 1.096, 1.1401, 1.134, 1.0808, 1.0047, 0.9265, 0.8603, 0.8104,
        0.773, 0.745, 0.7273, 0.7151, 0.7118, 0.7148, 0.7245, 0.7427, 0.768, 0.8037, 0.8518, 0.9148, 0.9876,
        1.0583, 1.1073, 1.1109, 1.0667, 0.994, 0.9164, 0.8482, 0.7948, 0.7555, 0.7261, 0.7056, 0.6925, 0.6859,
        0.6869, 0.6938, 0.7084, 0.7305, 0.7615, 0.804, 0.8595, 0.9311, 1.0092, 1.0791, 1.1171, 1.1054, 1.0501,
        0.9779, 0.905, 0.845, 0.799, 0.7656, 0.7413, 0.7258, 0.716, 0.7146, 0.7204, 0.733, 0.7528,
    ]

    static let circleRadii: [Double] = Array(repeating: 1.0, count: sampleCount)

    static let barUprightCY: Double = -0.1875
    static let barUprightRadii: [Double] = profileFromPolygon(hullOfCircles(0, -0.505, 0.132, 0, 0.13, 0.075), cx: 0, cy: barUprightCY)
    static let barItalicRadii: [Double] = profileFromPolygon(hullOfCircles(0, -0.2535, 0.1345, 0, 0.2535, 0.1345), cx: 0, cy: 0)
    static let tearPolygon: [CGPoint] = hullOfCircles(0, 0, 0.118, 0, 0.172, 0.012).map { CGPoint(x: $0.x, y: $0.y) }

    static let shapes: [BloubShapeId: [Double]] = {
        func normalize(_ radii: [Double], maxVal: Double = 1.0) -> [Double] {
            guard let peak = radii.max(), peak > 0 else { return radii }
            let k = maxVal / peak
            return radii.map { $0 * k }
        }
        func union(_ profiles: [[Double]]) -> [Double] {
            (0..<sampleCount).map { i in profiles.reduce(0.0) { max($0, $1[i]) } }
        }
        func rectangle(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Double] {
            profileFromPolygon([
                BloubPoint(x0, y0), BloubPoint(x1, y0), BloubPoint(x1, y1), BloubPoint(x0, y1)
            ], cx: 0, cy: 0)
        }
        func hem(_ n: Int, _ half: Double, _ y: Double, _ r: Double, _ lift: Double = 0) -> [(x: Double, y: Double, r: Double)] {
            (0..<n).map { i in
                let t = (Double(i) / Double(max(1, n - 1))) * 2 - 1
                return (t * half, y - lift * t * t, r)
            }
        }

        let pebble = normalize(angles.map { a in 1 + 0.075 * cos(2 * a + 0.5) + 0.035 * cos(3 * a + 2.1) }, maxVal: 1.02)
        let cloud = normalize(unionOfCirclesProfile([
            (-0.44, 0.2, 0.54), (0.46, 0.2, 0.50), (0.02, 0.3, 0.60), (-0.24, -0.3, 0.48), (0.30, -0.24, 0.44)
        ]), maxVal: 1.02)
        let droplet = normalize(profileFromPolygon(hullOfCircles(0, 0.28, 0.66, 0, -0.96, 0.05), cx: 0, cy: 0), maxVal: 1.04)
        let ghost = normalize(union([
            unionOfCirclesProfile([(0, -0.12, 0.8)]),
            rectangle(-0.8, -0.12, 0.8, 0.62),
            unionOfCirclesProfile(hem(3, 0.54, 0.66, 0.27))
        ]), maxVal: 1.1)
        let jellyfish = normalize(union([
            profileFromPolygon((0...40).map { i in
                let a = Double.pi + (Double(i) / 40.0) * Double.pi
                return BloubPoint(cos(a) * 0.9, sin(a) * 0.86 + 0.18)
            }, cx: 0, cy: 0),
            rectangle(-0.9, 0, 0.9, 0.3),
            unionOfCirclesProfile(hem(6, 0.72, 0.38, 0.17, 0.08))
        ]), maxVal: 1.1)
        let octopus = normalize(union([
            unionOfCirclesProfile([(0, -0.18, 0.78)]),
            rectangle(-0.66, -0.1, 0.66, 0.5),
            unionOfCirclesProfile(hem(4, 0.78, 0.6, 0.22, 0.16))
        ]), maxVal: 1.1)
        let capsule = profileFromPolygon(hullOfCircles(-0.42, 0, 0.62, 0.42, 0, 0.62), cx: 0, cy: 0)

        return [
            .circle: circleRadii,
            .pebble: pebble,
            .squircle: normalize(superellipseProfile(4.2), maxVal: 1.15),
            .capsule: capsule,
            .triangle: regularPolygonProfile(sides: 3, radius: 1.12, rc: 0.34, rotationDeg: -90),
            .hexagon: regularPolygonProfile(sides: 6, radius: 1.04, rc: 0.26, rotationDeg: 0),
            .cloud: cloud,
            .droplet: droplet,
            .square: regularPolygonProfile(sides: 4, radius: 1.2, rc: 0.24, rotationDeg: 45),
            .diamond: regularPolygonProfile(sides: 4, radius: 1.14, rc: 0.3, rotationDeg: -90),
            .pentagon: regularPolygonProfile(sides: 5, radius: 1.08, rc: 0.28, rotationDeg: -90),
            .ghost: ghost,
            .jellyfish: jellyfish,
            .octopus: octopus,
        ]
    }()

    public static func radii(for shape: BloubShapeId) -> [Double] {
        shapes[shape] ?? circleRadii
    }

    public static func expressionFace(for id: BloubExpressionId) -> BloubFace {
        func pair(_ w: Double, _ h: Double, tilt: Double = 0, open: Double = 1) -> (BloubEyeCfg, BloubEyeCfg) {
            (BloubEyeCfg(w: w, h: h, open: open, tilt: tilt), BloubEyeCfg(w: w, h: h, open: open, tilt: -tilt))
        }
        switch id {
        case .neutral:
            return BloubFace(gaze: restGaze, split: eyeSplit, leftEye: BloubEyeCfg(w: eyeW, h: eyeH), rightEye: BloubEyeCfg(w: eyeW, h: eyeH))
        case .attentive:
            let p = pair(0.21, 0.44)
            return BloubFace(gaze: BloubHeadGaze(yaw: 4, pitch: 5, roll: -4), split: 16, leftEye: p.0, rightEye: p.1)
        case .surprised:
            let p = pair(0.45, 0.47)
            return BloubFace(gaze: BloubHeadGaze(yaw: 3, pitch: -3, roll: 0), split: 19, leftEye: p.0, rightEye: p.1)
        case .excited:
            let p = pair(0.4, 0.56, tilt: -10)
            return BloubFace(gaze: BloubHeadGaze(yaw: 6, pitch: -14, roll: 0), split: 19.5, leftEye: p.0, rightEye: p.1)
        case .happy:
            let p = pair(0.27, 0.17, tilt: 14)
            return BloubFace(gaze: BloubHeadGaze(yaw: 5, pitch: 9, roll: 0), split: 17, leftEye: p.0, rightEye: p.1)
        case .laughing:
            let p = pair(0.34, 0.13, tilt: 20)
            return BloubFace(gaze: BloubHeadGaze(yaw: 4, pitch: 14, roll: 0), split: 18, leftEye: p.0, rightEye: p.1)
        case .angry:
            let p = pair(0.34, 0.15, tilt: 30)
            return BloubFace(gaze: BloubHeadGaze(yaw: 3, pitch: 7, roll: 0), split: 17, leftEye: p.0, rightEye: p.1)
        case .sad:
            let p = pair(0.22, 0.4, tilt: -28)
            return BloubFace(gaze: BloubHeadGaze(yaw: 3, pitch: -13, roll: 0), split: 16, leftEye: p.0, rightEye: p.1)
        case .scared:
            let p = pair(0.4, 0.6)
            return BloubFace(gaze: BloubHeadGaze(yaw: 2, pitch: -20, roll: 0), split: 20.5, leftEye: p.0, rightEye: p.1)
        case .wary:
            return BloubFace(gaze: BloubHeadGaze(yaw: 12, pitch: 6, roll: -6), split: 16,
                             leftEye: BloubEyeCfg(w: 0.21, h: 0.4), rightEye: BloubEyeCfg(w: 0.22, h: 0.15))
        case .confused:
            return BloubFace(gaze: BloubHeadGaze(yaw: -14, pitch: 3, roll: 8), split: 16.5,
                             leftEye: BloubEyeCfg(w: 0.2, h: 0.44, tilt: -18), rightEye: BloubEyeCfg(w: 0.28, h: 0.17, tilt: 14))
        case .curious:
            return BloubFace(gaze: BloubHeadGaze(yaw: 16, pitch: -9, roll: -15), split: 16.5,
                             leftEye: BloubEyeCfg(w: 0.24, h: 0.46, tilt: -8), rightEye: BloubEyeCfg(w: 0.2, h: 0.38, tilt: -8))
        case .proud:
            let p = pair(0.3, 0.15, tilt: 18)
            return BloubFace(gaze: BloubHeadGaze(yaw: 5, pitch: 17, roll: 0), split: 17, leftEye: p.0, rightEye: p.1)
        case .shy:
            let p = pair(0.17, 0.3)
            return BloubFace(gaze: BloubHeadGaze(yaw: -19, pitch: -14, roll: -7), split: 14, leftEye: p.0, rightEye: p.1)
        case .unimpressed:
            let p = pair(0.3, 0.12)
            return BloubFace(gaze: BloubHeadGaze(yaw: -22, pitch: 2, roll: 0), split: 16, leftEye: p.0, rightEye: p.1)
        case .sleepy:
            let p = pair(0.2, 0.42, open: 0.42)
            return BloubFace(gaze: BloubHeadGaze(yaw: 6, pitch: -9, roll: -3), split: 16, leftEye: p.0, rightEye: p.1)
        }
    }

    // Blink schedule matching @meowsora/bloub
    static let blinks: [Double] = {
        var rng = BloubGeometry.Mulberry32(seed: 0x5eed)
        var out: [Double] = []
        var t = 1.4
        while t < 900 {
            out.append(t)
            t += 1.9 + rng.next() * 2.7
            if rng.next() < 0.18 {
                out.append(t)
                t += 0.24
            }
        }
        return out
    }()
    static let blinkDur: Double = 0.18
    static let blinkPeriod: Double = (blinks.last ?? 900) + 1.9 - (blinks.first ?? 1.4)

    static let rings: [BloubArcSeed] = {
        var rng = BloubGeometry.Mulberry32(seed: 0xa11ce)
        return (0..<6).map { i in
            BloubArcSeed(
                a: 1.3 + rng.next() * 0.1,
                k: 0.05 + rng.next() * 0.4,
                tilt: (Double(i) / 6.0) * Double.pi + rng.next() * 0.5,
                speed: 3 + rng.next() * 0.7,
                phase: rng.next() * BloubGeometry.tau,
                sweep: 0.6 + rng.next() * 0.25,
                hue: (Double(i) * 360.0) / 6.0 + rng.next() * 30.0,
                hueSpan: 60 + rng.next() * 60,
                width: 0.05 + rng.next() * 0.012,
                cx: 0,
                cy: 0.1
            )
        }
    }()

    static let swoosh: [BloubArcSeed] = (0..<4).map { (i: Int) -> BloubArcSeed in
        let di = Double(i)
        let a: Double = 0.78 + di * 0.2
        let k: Double = 0.05 + di * 0.02
        let tilt: Double = -0.62 + di * 0.05
        let phase: Double = 0.06 * di
        let hue: Double = 95.0 + di * 62.0
        return BloubArcSeed(
            a: a,
            k: k,
            tilt: tilt,
            speed: 0.3,
            phase: phase,
            sweep: 0.4,
            hue: hue,
            hueSpan: 100.0,
            width: 0.05,
            cx: 0.0,
            cy: -0.12
        )
    }

    static let cometRibbons: [BloubArcSeed] = {
        var rng = BloubGeometry.Mulberry32(seed: 0xc0e7)
        return (0..<4).map { i in
            let d = Double(i) - 1.5
            return BloubArcSeed(
                a: 0.85 * (1 + d * 0.03),
                k: (0.15 / 0.85) * (1 + d * 0.16),
                tilt: (34 * Double.pi) / 180 + d * 0.035,
                speed: 210.0 / 360.0,
                phase: -Double(i) * 0.045 + rng.next() * 0.012,
                sweep: 0.34,
                hue: Double(i) * 85 + rng.next() * 20,
                hueSpan: 80,
                width: 0.095,
                cx: 0,
                cy: 0
            )
        }
    }()

    static let burstParticles: [(birth: Double, angle: Double, rho: Double)] = {
        var rng = BloubGeometry.Mulberry32(seed: 0xbeef)
        return (0..<5).map { i in
            (Double(i) * 0.2, rng.next() * BloubGeometry.tau, 0.58 + rng.next() * 0.18)
        }
    }()

    // Contour helpers
    static func profileFromPolygon(_ poly: [BloubPoint], cx: Double, cy: Double) -> [Double] {
        var radii = Array(repeating: 0.0, count: sampleCount)
        let n = poly.count
        for k in 0..<sampleCount {
            let dx = cosTable[k]
            let dy = sinTable[k]
            var best = 0.0
            for i in 0..<n {
                let a = poly[i]
                let b = poly[(i + 1) % n]
                let ex = b.x - a.x
                let ey = b.y - a.y
                let den = dx * ey - dy * ex
                if abs(den) < 1e-9 { continue }
                let px = a.x - cx
                let py = a.y - cy
                let t = (px * ey - py * ex) / den
                let u = (px * dy - py * dx) / den
                if t > best && u >= 0 && u <= 1 {
                    best = t
                }
            }
            radii[k] = best
        }
        return radii
    }

    static func hullOfCircles(_ x1: Double, _ y1: Double, _ r1: Double, _ x2: Double, _ y2: Double, _ r2v: Double, steps: Int = 96) -> [BloubPoint] {
        let dx = x2 - x1
        let dy = y2 - y1
        let dist = max(hypot(dx, dy), 1e-6)
        let base = atan2(dy, dx)
        let spread = acos(BloubGeometry.clamp((r1 - r2v) / dist, -1, 1))
        var pts: [BloubPoint] = []
        let half = steps / 2
        for i in 0...half {
            let a = base + spread + ((BloubGeometry.tau - 2 * spread) * Double(i)) / Double(half)
            pts.append(BloubPoint(x1 + cos(a) * r1, y1 + sin(a) * r1))
        }
        for i in 0...half {
            let a = base - spread + (2 * spread * Double(i)) / Double(half)
            pts.append(BloubPoint(x2 + cos(a) * r2v, y2 + sin(a) * r2v))
        }
        return pts
    }

    static func superellipseProfile(_ n: Double, sx: Double = 1, sy: Double = 1) -> [Double] {
        (0..<sampleCount).map { i in
            let c = pow(abs(cosTable[i] / sx), n)
            let s = pow(abs(sinTable[i] / sy), n)
            return pow(c + s, -1.0 / n)
        }
    }

    static func unionOfCirclesProfile(_ circles: [(x: Double, y: Double, r: Double)]) -> [Double] {
        var out = Array(repeating: 0.0, count: sampleCount)
        for i in 0..<sampleCount {
            let dx = cosTable[i]
            let dy = sinTable[i]
            var best = 0.0
            for c in circles {
                let b = dx * c.x + dy * c.y
                let disc = b * b - (c.x * c.x + c.y * c.y - c.r * c.r)
                if disc < 0 { continue }
                let t = b + sqrt(disc)
                if t > best { best = t }
            }
            out[i] = best
        }
        return out
    }

    static func regularPolygonProfile(sides: Int, radius: Double, rc: Double, rotationDeg: Double) -> [Double] {
        let rot = (rotationDeg * Double.pi) / 180.0
        let verts = (0..<sides).map { i -> BloubPoint in
            let a = rot + (Double(i) / Double(sides)) * BloubGeometry.tau
            return BloubPoint(cos(a) * (radius - rc), sin(a) * (radius - rc))
        }
        let n = verts.count
        var out: [BloubPoint] = []
        func normal(_ a: BloubPoint, _ b: BloubPoint) -> Double {
            let dx = b.x - a.x
            let dy = b.y - a.y
            let len = max(hypot(dx, dy), 1e-6)
            return atan2(-dx / len, dy / len)
        }
        for i in 0..<n {
            let prev = verts[(i - 1 + n) % n]
            let cur = verts[i]
            let next = verts[(i + 1) % n]
            let a0 = normal(prev, cur)
            let a1 = normal(cur, next)
            var d = a1 - a0
            while d > Double.pi { d -= BloubGeometry.tau }
            while d < -Double.pi { d += BloubGeometry.tau }
            for k in 0...10 {
                let a = a0 + (d * Double(k)) / 10.0
                out.append(BloubPoint(cur.x + cos(a) * rc, cur.y + sin(a) * rc))
            }
        }
        return profileFromPolygon(out, cx: 0, cy: 0)
    }

    static func radiusAtAngle(_ radii: [Double], _ angle: Double) -> Double {
        let n = radii.count
        var u = (angle / BloubGeometry.tau).truncatingRemainder(dividingBy: 1.0)
        if u < 0 { u += 1.0 }
        let t = u * Double(n)
        let i = Int(floor(t))
        return BloubGeometry.lerp(radii[i % n], radii[(i + 1) % n], t - Double(i))
    }

    static func wheelRGB(_ hue: Double, s: Double = 0.55, l: Double = 0.62) -> BloubRGB {
        var h = hue.truncatingRemainder(dividingBy: 360.0)
        if h < 0 { h += 360.0 }
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1))
        let m = l - c / 2
        let rgb: (Double, Double, Double)
        if h < 60 { rgb = (c, x, 0) }
        else if h < 120 { rgb = (x, c, 0) }
        else if h < 180 { rgb = (0, c, x) }
        else if h < 240 { rgb = (0, x, c) }
        else if h < 300 { rgb = (x, 0, c) }
        else { rgb = (c, 0, x) }
        return BloubRGB(r: rgb.0 + m, g: rgb.1 + m, b: rgb.2 + m)
    }
}

// MARK: - Bot Engine

@MainActor
public final class BloubBotEngine {
    public let scale: Double

    private var cur: BloubStateId
    private var prev: BloubStateId?
    private var frozenStart: BloubPose?
    private var tCur: Double = 0
    private var tPrev: Double = 0
    private var posePhase: Double = 0
    private var previousPosePhase: Double = 0
    private var blinkAt: Double = -.infinity
    private var turnOffset: Double = 0

    private var shapeFrom: [Double]
    private var shapeTo: [Double]
    private var shapeAt: Double = -.infinity

    private var exprFrom: BloubFace
    private var exprTo: BloubFace
    private var exprAt: Double = -.infinity
    private var exprId: BloubExpressionId

    private var look: BloubLook = .none
    private var lookPrev: BloubLook = .none
    private var lookAt: Double = -10
    private var lookMorph: Double = BloubGeometry.lookMorph

    private var shapeId: BloubShapeId

    public init(
        scale: Double = BloubGeometry.bodyRadius,
        initial: BloubStateId = .idle,
        shape: BloubShapeId = .circle,
        expression: BloubExpressionId = .neutral
    ) {
        self.scale = scale
        self.cur = initial
        self.shapeId = shape
        self.exprId = expression
        let r = BloubLibrary.radii(for: shape)
        self.shapeFrom = r
        self.shapeTo = r
        let f = BloubLibrary.expressionFace(for: expression)
        self.exprFrom = f
        self.exprTo = f
    }

    public var state: BloubStateId { cur }

    public func setShape(_ shape: BloubShapeId, now: Double) {
        guard shape != shapeId else { return }
        shapeFrom = shapeAtTime(now)
        shapeTo = BloubLibrary.radii(for: shape)
        shapeAt = now
        shapeId = shape
    }

    public func setExpression(_ expression: BloubExpressionId, now: Double) {
        guard expression != exprId else { return }
        exprFrom = exprAtTime(now)
        exprTo = BloubLibrary.expressionFace(for: expression)
        exprAt = now
        exprId = expression
    }

    public func setLook(_ look: BloubLook?, now: Double, morph: Double = BloubGeometry.lookMorph) {
        self.lookPrev = lookAtTime(now)
        self.look = look ?? .none
        self.lookAt = now
        self.lookMorph = morph
    }

    public func triggerBlink(now: Double) {
        blinkAt = now
    }

    public func reset(_ id: BloubStateId, now: Double) {
        cur = id
        prev = nil
        frozenStart = nil
        tCur = now
        tPrev = now
        posePhase = 0
        previousPosePhase = 0
        blinkAt = -.infinity
    }

    public func setState(_ id: BloubStateId, now: Double, posePhase: Double = 0, forceRestart: Bool = false) {
        if id == cur && !forceRestart { return }
        let interrupted = prev != nil && (now - tCur) < cur.morph
        frozenStart = interrupted ? blendedPose(now) : nil
        if var f = frozenStart {
            f.arcs = f.arcs.filter { $0.opacity > 0.01 }
            f.dots = f.dots.filter { $0.opacity > 0.01 }
            frozenStart = f
        }
        let source = frozenStart?.sil.rot ?? Self.rotationAt(cur, max(0, now - tCur + self.posePhase))
        let target = Self.rotationAt(id, max(0, posePhase))
        turnOffset = BloubGeometry.tau * round((source - target) / BloubGeometry.tau)

        prev = cur
        tPrev = tCur
        previousPosePhase = self.posePhase
        self.posePhase = posePhase
        cur = id
        tCur = now

        if id.blinkIn && (now - blinkAt) >= BloubGeometry.forcedBlink {
            blinkAt = now
        }
    }

    public func sample(now: Double) -> BloubFrame {
        sample(now: now, reusingContours: false)
    }

    func sample(now: Double, reusingContours: Bool) -> BloubFrame {
        let R = scale
        let pose = blendedPose(now)
        let alive = pose.eyeAlpha > 0.01
        let curLook = lookAtTime(now)

        let wander = alive ? curLook.wander : 0
        let dYaw = (BloubGeometry.loopNoise(now, period: 11.3, seed: 0.4) * 5.5 + BloubGeometry.loopNoise(now, period: 3.7, seed: 2.1) * 1.6) * wander
        let dPitch = (BloubGeometry.loopNoise(now, period: 9.1, seed: 1.3) * 4.2 + BloubGeometry.loopNoise(now, period: 4.3, seed: 0.7) * 1.3) * wander
        let dRoll = BloubGeometry.loopNoise(now, period: 13.7, seed: 3.2) * 2.2 * wander
        let lifeLid = alive ? Self.blinkLid(now) : 1.0
        let driftX = BloubGeometry.loopNoise(now, period: 7.9, seed: 1.9) * 0.006
        let driftY = BloubGeometry.loopNoise(now, period: 5.3, seed: 0.3) * 0.007
        let breath = 1.0 + sin((now / 3.4) * BloubGeometry.tau) * 0.005

        let gaze = BloubHeadGaze(
            yaw: BloubGeometry.lerp(pose.face.gaze.yaw, curLook.yaw, curLook.mix) + dYaw - curLook.spin,
            pitch: BloubGeometry.lerp(pose.face.gaze.pitch, curLook.pitch, curLook.mix) + dPitch,
            roll: pose.face.gaze.roll + dRoll
        )

        let forced = BloubGeometry.clamp((now - blinkAt) / BloubGeometry.forcedBlink)
        let forcedLid = forced < 1 ? abs(forced * 2 - 1) : 1
        let closed = min(lifeLid, forcedLid)
        let lid: Double
        if let blinkFactor = curLook.blink, blinkFactor != 1 {
            lid = 1 - (1 - closed) * BloubGeometry.clamp(blinkFactor)
        } else {
            lid = closed
        }

        let offX = pose.offX + driftX
        let offY = pose.offY + driftY

        var sil = pose.sil
        sil.cx += offX
        sil.cy += offY
        sil.sy *= breath

        let affineBody: BloubAffineBody?
        if reusingContours && cur.baseBody && (prev == nil || now - tCur >= cur.morph)
            && now - shapeAt >= BloubGeometry.shapeMorph {
            let c = cos(sil.rot), s = sin(sil.rot)
            affineBody = BloubAffineBody(shape: shapeId, transform: CGAffineTransform(
                a: c * sil.sx * R, b: s * sil.sy * R, c: -s * sil.sx * R, d: c * sil.sy * R,
                tx: sil.cx * R, ty: sil.cy * R
            ))
        } else {
            affineBody = nil
        }
        let bodyPoints = affineBody == nil ? Self.toCGPoints(sil, scale: R) : []

        var eyes: [BloubRenderedEye] = []
        if alive {
            let liveFace = BloubFace(gaze: gaze, split: pose.face.split, leftEye: pose.face.leftEye, rightEye: pose.face.rightEye)
            let projected = Self.projectEyes(face: liveFace, sil: pose.sil, scale: R)
            let cfgs = [pose.face.leftEye, pose.face.rightEye]
            for i in 0..<2 {
                let e = projected[i]
                let vis = Self.eyeVisibility(e.depth)
                if vis <= 0 { continue }
                let cfg = cfgs[i]
                let k = 0.06 + 0.94 * BloubGeometry.clamp(min(lid, cfg.open))
                let rest = 0.06 + 0.94 * BloubGeometry.clamp(cfg.open)
                eyes.append(BloubRenderedEye(
                    side: i,
                    a: e.a,
                    b: e.b * k,
                    c: e.c,
                    d: e.d * k,
                    x: e.x + offX * R,
                    y: e.y + offY * R,
                    w: cfg.w * R,
                    h: cfg.h * R,
                    open: k,
                    rest: rest,
                    alpha: pose.eyeAlpha * vis
                ))
            }
        }

        let dots: [BloubDotRender] = pose.dots
            .filter { $0.opacity > 0.01 && $0.r > 0.0005 }
            .map { p in
                BloubDotRender(
                    x: (p.x + offX) * R,
                    y: (p.y + offY) * R,
                    r: p.r * R,
                    opacity: p.opacity,
                    depth: p.depth,
                    isTear: p.isTear,
                    rotDeg: p.rotDeg
                )
            }

        let notif: (x: Double, y: Double, r: Double)?
        let notch: (x: Double, y: Double, r: Double)?
        if let n = pose.notif {
            let fit = BloubLibrary.radiusAtAngle(pose.sil.radii, atan2(n.y, n.x) - pose.sil.rot)
            let nx = (n.x * fit + offX) * R
            let ny = (n.y * fit + offY) * R
            notif = (nx, ny, n.r * R)
            notch = (nx, ny, n.notch * R)
        } else {
            notif = nil
            notch = nil
        }

        let arcs: [BloubArcRender] = pose.arcs
            .filter { $0.opacity > 0.01 }
            .map { Self.renderArc(seed: $0.seed, t: $0.t, scale: R, id: $0.id, opacity: $0.opacity) }

        return BloubFrame(
            affineBody: affineBody,
            bodyPoints: bodyPoints,
            bodyAlpha: pose.bodyAlpha,
            eyes: eyes,
            dots: dots,
            dotsBehind: pose.dotsBehind,
            arcs: arcs,
            notif: notif,
            notch: notch,
            tearPolygon: BloubLibrary.tearPolygon
        )
    }

    // MARK: - Interpolation Helpers

    private func shapeAtTime(_ now: Double) -> [Double] {
        let dt = now - shapeAt
        if dt >= BloubGeometry.shapeMorph { return shapeTo }
        let t = BloubGeometry.easeOutQuint(BloubGeometry.clamp(dt / BloubGeometry.shapeMorph))
        return zip(shapeFrom, shapeTo).map { BloubGeometry.lerp($0, $1, t) }
    }

    private func exprAtTime(_ now: Double) -> BloubFace {
        let dt = now - exprAt
        if dt >= BloubGeometry.shapeMorph { return exprTo }
        let t = BloubGeometry.easeOutQuint(BloubGeometry.clamp(dt / BloubGeometry.shapeMorph))
        return Self.blendFace(exprFrom, exprTo, t)
    }

    private func lookAtTime(_ now: Double) -> BloubLook {
        if lookMorph <= 0 { return look }
        let k = (now - lookAt) / lookMorph
        if k >= 1 { return look }
        let t = BloubGeometry.easeOutQuint(BloubGeometry.clamp(k))
        let mix = BloubGeometry.lerp(lookPrev.mix, look.mix, t)
        let weight = mix > 0 ? (look.mix * t) / mix : t
        let blink: Double? = (lookPrev.blink == nil && look.blink == nil)
            ? nil
            : BloubGeometry.lerp(lookPrev.blink ?? 1, look.blink ?? 1, t)
        return BloubLook(
            yaw: BloubGeometry.lerp(lookPrev.yaw, look.yaw, weight),
            pitch: BloubGeometry.lerp(lookPrev.pitch, look.pitch, weight),
            mix: mix,
            spin: BloubGeometry.lerp(lookPrev.spin, look.spin, t),
            wander: BloubGeometry.lerp(lookPrev.wander, look.wander, t),
            blink: blink
        )
    }

    private func posed(_ state: BloubStateId, t: Double, shape: [Double], expr: BloubFace) -> BloubPose {
        var pose = Self.sampleStatePose(state, local: t)
        if state.baseBody {
            pose.sil.radii = shape
        }
        if state.baseFace {
            pose.face = expr
        }
        return pose
    }

    private func blendedPose(_ now: Double) -> BloubPose {
        let shape = shapeAtTime(now)
        let expr = exprAtTime(now)
        let target = posed(cur, t: max(0, now - tCur + posePhase), shape: shape, expr: expr)
        let since = now - tCur
        if since >= cur.morph { return target }

        let origin: BloubPose?
        if let frozenStart {
            origin = frozenStart
        } else if let prev {
            origin = posed(prev, t: max(0, now - tPrev + previousPosePhase), shape: shape, expr: expr)
        } else {
            origin = nil
        }

        guard let origin else { return target }
        let t = BloubGeometry.easeOutQuint(BloubGeometry.clamp(since / cur.morph))
        return Self.blendPose(origin, target, t: t, turnOffset: turnOffset)
    }

    // MARK: - State Pose Generators (All 15 States)

    private static func basePose(
        sil: BloubSilhouette = BloubSilhouette(radii: BloubLibrary.circleRadii),
        gaze: BloubHeadGaze = BloubLibrary.restGaze,
        split: Double = BloubLibrary.eyeSplit,
        leftEye: BloubEyeCfg = BloubEyeCfg(w: BloubLibrary.eyeW, h: BloubLibrary.eyeH),
        rightEye: BloubEyeCfg = BloubEyeCfg(w: BloubLibrary.eyeW, h: BloubLibrary.eyeH),
        eyeAlpha: Double = 1,
        bodyAlpha: Double = 1,
        dots: [BloubDotRender] = [],
        arcs: [BloubArcSpec] = [],
        notif: BloubNotifPose? = nil,
        dotsBehind: Bool = false
    ) -> BloubPose {
        BloubPose(
            sil: sil,
            offX: 0,
            offY: 0,
            face: BloubFace(gaze: gaze, split: split, leftEye: leftEye, rightEye: rightEye),
            eyeAlpha: eyeAlpha,
            bodyAlpha: bodyAlpha,
            dots: dots,
            arcs: arcs,
            notif: notif,
            dotsBehind: dotsBehind
        )
    }

    private static func rotationAt(_ id: BloubStateId, _ t: Double) -> Double {
        if id == .orbit {
            return -BloubGeometry.tau * 1.25 * t * BloubGeometry.easeInOutCubic(BloubGeometry.clamp(t / 0.35))
        }
        return id == .alert ? (17.7 * Double.pi) / 180.0 : 0
    }

    private static func spinningTriangle(_ rot: Double) -> BloubSilhouette {
        let triOrbit = 0.213
        return BloubSilhouette(
            radii: BloubLibrary.triangleProfile,
            rot: rot,
            cx: -triOrbit * sin(rot),
            cy: triOrbit * cos(rot)
        )
    }

    private static func dotPulse(_ t: Double, index: Int) -> Double {
        var p = ((t - Double(index) * 0.5) / 1.5).truncatingRemainder(dividingBy: 1.0)
        if p < 0 { p += 1.0 }
        return p < 0.5 ? 0.5 - 0.5 * cos(2 * p * BloubGeometry.tau) : 0
    }

    private static func popCurve(_ t: Double) -> Double {
        let p = BloubGeometry.clamp(t / 0.45)
        return p < 1 ? 1 + (1.14 - 1) * sin(p * Double.pi) * (1 - p * 0.35) : 1
    }

    private static func sampleStatePose(_ state: BloubStateId, local t: Double) -> BloubPose {
        switch state {
        case .idle:
            return basePose()

        case .thinking:
            let dotX = [-0.557, -0.013, 0.532]
            let dotR = 0.165
            let dotPeak = 1.25
            let mid = dotPulse(t, index: 1)
            let emerge = 0.3 + 0.7 * BloubGeometry.easeOutCubic(BloubGeometry.clamp(t / 0.3))
            let midR = dotR * (1 + (dotPeak - 1) * mid)
            let dots = [0, 2].map { i -> BloubDotRender in
                let k = dotPulse(t, index: i)
                return BloubDotRender(x: dotX[i] * emerge, y: 0, r: dotR * (1 + (dotPeak - 1) * k), opacity: 0.55 + 0.45 * k)
            }
            return basePose(
                sil: BloubSilhouette(radii: Array(repeating: midR, count: BloubLibrary.sampleCount), cx: dotX[1]),
                eyeAlpha: 0,
                dots: dots
            )

        case .wink:
            return basePose(
                gaze: BloubHeadGaze(yaw: -5.37, pitch: 4.55, roll: 6.7),
                split: 16.25,
                leftEye: BloubEyeCfg(w: 0.236, h: 0.464),
                rightEye: BloubEyeCfg(w: 0.447, h: 0.089)
            )

        case .wide:
            let e = BloubEyeCfg(w: 0.356, h: 0.875)
            return basePose(
                gaze: BloubHeadGaze(yaw: 6.92, pitch: -21.96, roll: 11.6),
                split: 18.43,
                leftEye: e,
                rightEye: e
            )

        case .alert:
            let p = BloubGeometry.clamp(t / 1.5)
            let travel = BloubGeometry.easeInOutCubic(p) * 0.82 - 0.087
            let back = t > 1.6 ? BloubGeometry.clamp((t - 1.6) / 0.4) : 0
            let x = travel * (1 - back) + 0.1 * back
            let buzz = sin(t * 2.5 * BloubGeometry.tau) * 0.005
            let tilt = rotationAt(.alert, t)
            return basePose(
                sil: BloubSilhouette(radii: BloubLibrary.barItalicRadii, rot: tilt, cx: x, cy: -0.325 - buzz),
                eyeAlpha: 0,
                dots: [
                    BloubDotRender(
                        x: x - sin(tilt) * 0.58,
                        y: -0.325 + cos(tilt) * 0.58 + buzz * 2.8,
                        r: 0.118,
                        opacity: 1,
                        isTear: true,
                        rotDeg: (tilt * 180.0) / Double.pi
                    )
                ]
            )

        case .notify:
            let r = 0.15 * popCurve(t)
            let a = (-42.0 * Double.pi) / 180.0
            let e = BloubEyeCfg(w: 0.505, h: 0.498)
            return basePose(
                gaze: BloubHeadGaze(yaw: -21.94, pitch: -5.82, roll: -12.2),
                split: 18.89,
                leftEye: e,
                rightEye: e,
                notif: BloubNotifPose(x: cos(a) * 1.003, y: sin(a) * 1.003, r: r, notch: r + 0.054)
            )

        case .exclaim:
            return basePose(
                sil: BloubSilhouette(radii: BloubLibrary.barUprightRadii, cy: BloubLibrary.barUprightCY),
                eyeAlpha: 0,
                dots: [BloubDotRender(x: -0.012, y: 0.526, r: 0.113, opacity: 1)]
            )

        case .sleep:
            let cy = 0.11 + sin(t * (BloubGeometry.tau / 0.6)) * 0.19
            return basePose(
                sil: BloubSilhouette(radii: Array(repeating: 0.1585, count: BloubLibrary.sampleCount), cy: cy),
                eyeAlpha: 0
            )

        case .egg:
            let e = BloubEyeCfg(w: 0.164, h: 0.385)
            return basePose(
                sil: BloubSilhouette(radii: BloubLibrary.eggProfile),
                gaze: BloubHeadGaze(yaw: 19.97, pitch: 26.01, roll: -17.1),
                split: 11.07,
                leftEye: e,
                rightEye: e
            )

        case .hexagon:
            let e = BloubEyeCfg(w: 0.177, h: 0.411)
            return basePose(
                sil: BloubSilhouette(radii: BloubLibrary.hexagonProfile),
                gaze: BloubHeadGaze(yaw: 23.11, pitch: 24.42, roll: -13.3),
                split: 13.37,
                leftEye: e,
                rightEye: e
            )

        case .play:
            let fade = BloubGeometry.clamp(t / 0.35) * BloubGeometry.clamp((2.2 - t) / 0.5)
            let e = BloubEyeCfg(w: 0.18, h: 0.34)
            let arcs = BloubLibrary.swoosh.enumerated().map { idx, s -> BloubArcSpec in
                var seed = s
                seed.cx = 0.45 - t * 0.42
                return BloubArcSpec(id: "sw\(idx)", seed: seed, t: t, opacity: fade)
            }
            return basePose(
                sil: spinningTriangle(0),
                gaze: BloubHeadGaze(yaw: 12, pitch: -8, roll: -6),
                split: 15,
                leftEye: e,
                rightEye: e,
                arcs: arcs
            )

        case .orbit:
            let rot = rotationAt(.orbit, t)
            let back = BloubGeometry.easeInOutCubic(BloubGeometry.clamp((t - 1.6) / 0.9))
            let tri = spinningTriangle(rot)
            let radii = tri.radii.map { $0 + (1.0 - $0) * back }
            let sil = BloubSilhouette(radii: radii, rot: rot, cx: tri.cx * (1 - back), cy: tri.cy * (1 - back))
            let fade = BloubGeometry.clamp(t / 0.8) * BloubGeometry.clamp((3.6 - t) / 0.9)
            let e = BloubEyeCfg(w: 0.18, h: 0.34 + back * 0.07)
            let arcs = BloubLibrary.rings.enumerated().map { idx, s in
                BloubArcSpec(id: "rg\(idx)", seed: s, t: t, opacity: fade * BloubGeometry.clamp((t - Double(idx) * 0.13) / 0.3))
            }
            return basePose(
                sil: sil,
                gaze: BloubHeadGaze(
                    yaw: BloubLibrary.restGaze.yaw + sin(t * 6.5) * 65 * (1 - back),
                    pitch: -4 + back * 32,
                    roll: -13
                ),
                leftEye: e,
                rightEye: e,
                arcs: arcs
            )

        case .swirl:
            let arcs = BloubLibrary.rings.prefix(3).enumerated().map { idx, s in
                BloubArcSpec(
                    id: "sw\(idx)",
                    seed: s,
                    t: t,
                    opacity: BloubGeometry.clamp((t - Double(idx) * 0.06) / 0.14) * BloubGeometry.clamp((1.22 - t) / 0.34)
                )
            }
            return basePose(arcs: arcs)

        case .burst:
            let collapse = 1 - 0.834 * BloubGeometry.easeOutQuint(BloubGeometry.clamp(t / 0.7))
            let regrow = BloubGeometry.easeOutQuint(BloubGeometry.clamp((t - 1.7) / 0.7))
            let r = collapse + (1 - collapse) * regrow
            var dots: [BloubDotRender] = []
            for p in BloubLibrary.burstParticles {
                let u = t - p.birth
                if u < 0 || u > 0.62 { continue }
                let rho = p.rho * pow(0.75, u * 10)
                let a = p.angle + (u * 100 * Double.pi) / 180.0
                dots.append(BloubDotRender(
                    x: cos(a) * rho,
                    y: sin(a) * rho,
                    r: 0.04 + 0.028 * BloubGeometry.clamp(u / 0.55),
                    opacity: BloubGeometry.clamp(u / 0.06) * BloubGeometry.clamp((0.62 - u) / 0.08),
                    depth: BloubGeometry.clamp(1 - rho / 0.8)
                ))
            }
            return basePose(
                sil: BloubSilhouette(radii: Array(repeating: r, count: BloubLibrary.sampleCount)),
                eyeAlpha: BloubGeometry.clamp((t - 1.85) / 0.4),
                dots: dots,
                dotsBehind: true
            )

        case .comet:
            let collapse = 1 - (1 - 0.129) * BloubGeometry.easeOutQuint(BloubGeometry.clamp(t / 0.55))
            let regrow = BloubGeometry.easeOutQuint(BloubGeometry.clamp((t - 1.85) / 0.6))
            let fade = BloubGeometry.clamp((t - 0.15) / 0.25) * BloubGeometry.clamp((1.95 - t) / 0.3)
            let r = collapse + (1 - collapse) * regrow
            let cy = sin(BloubGeometry.clamp(t / 1.7) * Double.pi) * 0.035
            let arcs = BloubLibrary.cometRibbons.enumerated().map { idx, s in
                BloubArcSpec(id: "cm\(idx)", seed: s, t: t, opacity: fade)
            }
            return basePose(
                sil: BloubSilhouette(radii: Array(repeating: r, count: BloubLibrary.sampleCount), cy: cy),
                eyeAlpha: BloubGeometry.clamp((t - 2.0) / 0.35),
                arcs: arcs
            )
        }
    }

    // MARK: - Projection & Blending

    private struct EyePose {
        var x: Double
        var y: Double
        var a: Double
        var b: Double
        var c: Double
        var d: Double
        var depth: Double
    }

    private static func eyeVisibility(_ depth: Double) -> Double {
        BloubGeometry.clamp((depth - 0.02) / 0.1)
    }

    private static func projectEyes(face: BloubFace, sil: BloubSilhouette, scale: Double) -> [EyePose] {
        typealias Vec3 = (Double, Double, Double)
        func spin(_ u: Vec3, _ v: Vec3, _ angle: Double) -> (Vec3, Vec3) {
            let c = cos(angle)
            let s = sin(angle)
            return (
                (u.0 * c + v.0 * s, u.1 * c + v.1 * s, u.2 * c + v.2 * s),
                (v.0 * c - u.0 * s, v.1 * c - u.1 * s, v.2 * c - u.2 * s)
            )
        }
        func deg(_ d: Double) -> Double { d * Double.pi / 180.0 }

        var f: Vec3 = (0, 0, 1)
        var right: Vec3 = (1, 0, 0)
        var down: Vec3 = (0, 1, 0)
        (f, right) = spin(f, right, deg(face.gaze.yaw))
        (down, f) = spin(down, f, deg(face.gaze.pitch))
        (right, down) = spin(right, down, deg(face.gaze.roll))

        func build(_ side: Double) -> EyePose {
            let (ef, er) = spin(f, right, deg(face.split * side))
            return EyePose(x: ef.0 * scale, y: ef.1 * scale, a: er.0, b: er.1, c: down.0, d: down.1, depth: ef.2)
        }

        var poses = [build(-1), build(1)]
        let cfgs = [face.leftEye, face.rightEye]
        let step = BloubGeometry.tau / Double(sil.radii.count)
        var span = 0.0

        for i in 0..<2 {
            let cfg = cfgs[i]
            let phi = deg(cfg.tilt)
            let cp = cos(phi)
            let sp = sin(phi)
            let a = poses[i].a, b = poses[i].b, c = poses[i].c, d = poses[i].d
            poses[i].a = a * cp + c * sp
            poses[i].b = b * cp + d * sp
            poses[i].c = -a * sp + c * cp
            poses[i].d = -b * sp + d * cp

            let angle = atan2(poses[i].y, poses[i].x) - sil.rot
            let fit = (BloubLibrary.radiusAtAngle(sil.radii, angle - step)
                + 2 * BloubLibrary.radiusAtAngle(sil.radii, angle)
                + BloubLibrary.radiusAtAngle(sil.radii, angle + step)) / 4.0
            poses[i].x *= fit
            poses[i].y *= fit

            let r = min(cfg.w, cfg.h)
            span += abs(poses[i].a) * (cfg.w - r) + abs(poses[i].c) * (cfg.h - r) + r * hypot(poses[i].a, poses[i].c)
        }

        let visibility = eyeVisibility(min(poses[0].depth, poses[1].depth))
        let halfGap = max(0, ((span / 2 + 0.02) * scale - (poses[1].x - poses[0].x)) / 2) * visibility
        poses[0].x -= halfGap
        poses[1].x += halfGap
        return poses
    }

    private static func blinkLid(_ t: Double) -> Double {
        var phase = t.truncatingRemainder(dividingBy: BloubLibrary.blinkPeriod)
        if phase < 0 { phase += BloubLibrary.blinkPeriod }
        let blinks = BloubLibrary.blinks
        var low = 0
        var high = blinks.count
        while low < high {
            let mid = (low + high) >> 1
            if blinks[mid] <= phase { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return 1 }
        let start = blinks[low - 1]
        if phase - start >= BloubLibrary.blinkDur { return 1 }
        let k = (phase - start) / BloubLibrary.blinkDur
        return k < 0.45 ? 1 - k / 0.45 : (k - 0.45) / 0.55
    }

    private static func blendFace(_ a: BloubFace, _ b: BloubFace, _ t: Double) -> BloubFace {
        func lerpEye(_ x: BloubEyeCfg, _ y: BloubEyeCfg) -> BloubEyeCfg {
            BloubEyeCfg(
                w: BloubGeometry.lerp(x.w, y.w, t),
                h: BloubGeometry.lerp(x.h, y.h, t),
                open: BloubGeometry.lerp(x.open, y.open, t),
                tilt: BloubGeometry.lerp(x.tilt, y.tilt, t)
            )
        }
        return BloubFace(
            gaze: BloubHeadGaze(
                yaw: BloubGeometry.lerp(a.gaze.yaw, b.gaze.yaw, t),
                pitch: BloubGeometry.lerp(a.gaze.pitch, b.gaze.pitch, t),
                roll: BloubGeometry.lerp(a.gaze.roll, b.gaze.roll, t)
            ),
            split: BloubGeometry.lerp(a.split, b.split, t),
            leftEye: lerpEye(a.leftEye, b.leftEye),
            rightEye: lerpEye(a.rightEye, b.rightEye)
        )
    }

    private static func blendPose(_ a: BloubPose, _ b: BloubPose, t: Double, turnOffset: Double) -> BloubPose {
        let out = 1 - t
        let radii = (0..<BloubLibrary.sampleCount).map { i in
            BloubGeometry.lerp(a.sil.radii[i], b.sil.radii[i], t)
        }
        let sil = BloubSilhouette(
            radii: radii,
            rot: BloubGeometry.lerp(a.sil.rot, b.sil.rot + turnOffset, t),
            cx: BloubGeometry.lerp(a.sil.cx, b.sil.cx, t),
            cy: BloubGeometry.lerp(a.sil.cy, b.sil.cy, t),
            sx: BloubGeometry.lerp(a.sil.sx, b.sil.sx, t),
            sy: BloubGeometry.lerp(a.sil.sy, b.sil.sy, t)
        )
        let dots = a.dots.map { var d = $0; d.opacity *= out; return d }
            + b.dots.map { var d = $0; d.opacity *= t; return d }
        let arcs = a.arcs.enumerated().map { idx, r -> BloubArcSpec in
            var copy = r; copy.id = "a\(idx)"; copy.opacity *= out; return copy
        } + b.arcs.map { r -> BloubArcSpec in
            var copy = r; copy.id = "b\(r.id)"; copy.opacity *= t; return copy
        }
        let notif: BloubNotifPose?
        if let badge = a.notif ?? b.notif {
            notif = BloubNotifPose(
                x: badge.x,
                y: badge.y,
                r: BloubGeometry.lerp(a.notif?.r ?? 0, b.notif?.r ?? 0, t),
                notch: BloubGeometry.lerp(a.notif?.notch ?? 0, b.notif?.notch ?? 0, t)
            )
        } else {
            notif = nil
        }

        return BloubPose(
            sil: sil,
            offX: BloubGeometry.lerp(a.offX, b.offX, t),
            offY: BloubGeometry.lerp(a.offY, b.offY, t),
            face: blendFace(a.face, b.face, t),
            eyeAlpha: BloubGeometry.lerp(a.eyeAlpha, b.eyeAlpha, t),
            bodyAlpha: BloubGeometry.lerp(a.bodyAlpha, b.bodyAlpha, t),
            dots: dots,
            arcs: arcs,
            notif: notif,
            dotsBehind: t < 0.5 ? a.dotsBehind : b.dotsBehind
        )
    }

    private static func toCGPoints(_ s: BloubSilhouette, scale: Double) -> [CGPoint] {
        let cr = cos(s.rot)
        let sr = sin(s.rot)
        var pts: [CGPoint] = []
        pts.reserveCapacity(BloubLibrary.sampleCount)
        for i in 0..<BloubLibrary.sampleCount {
            let r = s.radii[i]
            let x = r * BloubLibrary.cosTable[i]
            let y = r * BloubLibrary.sinTable[i]
            let rx = x * cr - y * sr
            let ry = x * sr + y * cr
            pts.append(CGPoint(x: (rx * s.sx + s.cx) * scale, y: (ry * s.sy + s.cy) * scale))
        }
        return pts
    }

    private static func renderArc(seed: BloubArcSeed, t: Double, scale: Double, id: String, opacity: Double) -> BloubArcRender {
        let rx = seed.a * scale
        let ry = rx * seed.k
        let cx = seed.cx * scale
        let cy = seed.cy * scale
        let cu = cos(seed.tilt)
        let su = sin(seed.tilt)

        func pt(_ angle: Double) -> CGPoint {
            let x = rx * cos(angle)
            let y = ry * sin(angle)
            return CGPoint(x: cx + x * cu - y * su, y: cy + x * su + y * cu)
        }

        var from = (seed.phase + t * seed.speed * BloubGeometry.tau).truncatingRemainder(dividingBy: BloubGeometry.tau)
        if from < 0 { from += BloubGeometry.tau }
        let end = from + seed.sweep * BloubGeometry.tau

        var segments: [BloubArcSegment] = []
        var half = Int(floor(from / Double.pi))
        while from < end {
            let to = min(end, Double(half + 1) * Double.pi)
            let steps = max(8, Int(ceil((to - from) / 0.12)))
            var pts: [CGPoint] = []
            pts.reserveCapacity(steps + 1)
            for s in 0...steps {
                let a = from + (to - from) * (Double(s) / Double(steps))
                pts.append(pt(a))
            }
            let isBack = seed.k < 1 && (half % 2 != 0)
            segments.append(BloubArcSegment(points: pts, isBack: isBack))
            from = to
            half += 1
        }

        let gx = cu * rx
        let gy = su * rx
        return BloubArcRender(
            id: id,
            segments: segments,
            width: seed.width * scale,
            opacity: opacity,
            gradStart: CGPoint(x: cx - gx, y: cy - gy),
            gradEnd: CGPoint(x: cx + gx, y: cy + gy),
            stops: [
                BloubLibrary.wheelRGB(seed.hue),
                BloubLibrary.wheelRGB(seed.hue + seed.hueSpan * 0.5),
                BloubLibrary.wheelRGB(seed.hue + seed.hueSpan),
            ]
        )
    }
}


/// Per-mounted-view storage. Static artwork only holds the last immutable geometry sample;
/// no shared dictionary, timers, images, or live animation engine is needed for a shelf badge.
@MainActor
final class BloubRenderFrames {
    private struct Key: Equatable {
        let state: BloubStateId
        let shape: BloubShapeId
        let expression: BloubExpressionId
        let time: Double
    }

    private var last: (key: Key, frame: BloubFrame)?
    private(set) var currentEngine: BloubBotEngine?

    func live(state: BloubStateId, shape: BloubShapeId, expression: BloubExpressionId) -> BloubBotEngine {
        if let currentEngine { return currentEngine }
        let engine = BloubBotEngine(initial: state, shape: shape, expression: expression)
        currentEngine = engine
        return engine
    }

    func still(state: BloubStateId, shape: BloubShapeId, expression: BloubExpressionId, time: Double) -> BloubFrame {
        let key = Key(state: state, shape: shape, expression: expression, time: time)
        if let last, last.key == key { return last.frame }
        // Fresh local origin intentionally ignores the live engine's transition/look/blink state.
        // Canvas continues to apply size, color, accessibility, theme and interaction overlays.
        let frame = BloubBotEngine(initial: state, shape: shape, expression: expression).sample(now: time)
        last = (key, frame)
        return frame
    }

    func discardStill() { last = nil }
    func discardLive() { currentEngine = nil }
}
