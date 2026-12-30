import simd
import Foundation

/// What the fingers are doing, besides the pinch.
enum HandShape { case other, point, two, fist, palm }

extension Hand {
    /// How far a fingertip reaches from the wrist, against its own middle joint. Above one is a straight finger.
    private func reach(_ tip: Int) -> Float { simd_distance(joints[tip], wrist) / max(0.01, simd_distance(joints[tip - 2], wrist)) }

    /// The knuckles as the camera sees them: near 1 when the hand is flat to it one way, near -1 the other way, 0 on its edge.
    /// It is above zero for the palm of a right hand and for the back of a left one.
    var flat: Float {
        guard sight.rays.count > 17 else { return 0 }
        let o = sight.rays[0], a = sight.rays[5] - o, b = sight.rays[17] - o, l = sqrt((a.x * a.x + a.y * a.y) * (b.x * b.x + b.y * b.y))
        return l > 0.000001 ? max(-1, min(1, (a.x * b.y - a.y * b.x) / l / 0.55)) : 0
    }
    /// How far the wrist is turned, in radians. It grows clockwise for either hand.
    var turn: Float { asin(flat) }
    /// Above zero with the palm to the camera, below with the back. Zero until it is clear which hand it is.
    var facing: Float { abs(vote) < 1.5 ? 0 : vote > 0 ? flat : -flat }

    var shape: HandShape {
        let i = reach(8), m = reach(12), r = reach(16), l = reach(20)
        let straight: Float = 1.12, bent: Float = 0.98
        if m < bent, r < bent, l < bent {
            // In a pinch the index finger is only half bent, so a fist asks for more.
            if i < 0.85 { return .fist }
            return i > straight && !pinch ? .point : .other
        }
        if i > straight, m > straight, r < bent, l < bent, !pinch { return .two }
        return open && !pinch ? .palm : .other
    }
}

/// A shape counts only after it has lasted a moment, because one bad picture is common.
struct ShapeReader {
    private(set) var now = HandShape.other
    private var next = HandShape.other, time: Float = 0

    mutating func read(_ s: HandShape?, _ dt: Float) {
        guard let s else { self = ShapeReader(); return }
        if s == now { next = s; time = 0; return }
        if s != next { next = s; time = 0 }
        time += dt; if time >= 0.12 { now = s; time = 0 }
    }
}

/// Choosing by keeping the finger still on something. It must move away before it can choose again.
struct StillFinger {
    private var at: V3?, time: Float = 0, spent = false
    private(set) var part: Float = 0

    mutating func reset() { self = StillFinger() }
    /// After any other choice, so that the same spot is not chosen twice.
    mutating func spend(_ d: V3) { at = d; time = 0; part = 0; spent = true }

    /// True once, when the finger has rested for `need` seconds.
    mutating func rest(_ d: V3, _ dt: Float, need: Float) -> Bool {
        guard let a = at else { at = d; return false }
        let off = angle(a, d)
        if spent { if off > 0.035 { spent = false; at = d; time = 0 }; part = 0; return false }
        if off > 0.022 { at = d; time = 0; part = 0; return false }
        at = simd_normalize(mix3(a, d, 0.1)); time += dt; part = min(1, time / need)
        if time >= need { spend(d); return true }
        return false
    }
}

/// A fingertip going through a board, from the front to the back.
struct Poke {
    private var ready = false
    /// `z` is the distance in front of the board in metres, or nil when the finger is not over it.
    mutating func touch(_ z: Float?) -> Bool {
        guard let z, z < 0.12, z > -0.06 else { ready = false; return false }
        if z > 0.015 { ready = true; return false }
        if z < 0, ready { ready = false; return true }
        return false
    }
}
