import simd
import Foundation

typealias V3 = SIMD3<Float>
typealias M4 = simd_float4x4

extension M4 {
    var origin: V3 { V3(columns.3.x, columns.3.y, columns.3.z) }
    var forward: V3 { -V3(columns.2.x, columns.2.y, columns.2.z) }
    var right: V3 { V3(columns.0.x, columns.0.y, columns.0.z) }
    func point(_ p: V3) -> V3 { let r = self * SIMD4(p, 1); return V3(r.x, r.y, r.z) }
    func direction(_ d: V3) -> V3 { let r = self * SIMD4(d, 0); return V3(r.x, r.y, r.z) }

    static func moved(_ p: V3) -> M4 { var m = matrix_identity_float4x4; m.columns.3 = SIMD4(p, 1); return m }

    /// Symmetric perspective. SceneKit takes the OpenGL depth range.
    static func perspective(tanV: Float, aspect: Float, near: Float, far: Float) -> M4 {
        M4(columns: (SIMD4(1 / (tanV * aspect), 0, 0, 0), SIMD4(0, 1 / tanV, 0, 0),
                     SIMD4(0, 0, -(far + near) / (far - near), -1), SIMD4(0, 0, -2 * far * near / (far - near), 0)))
    }
}

func yawOf(_ d: V3) -> Float { atan2(-d.x, -d.z) }
func angle(_ a: V3, _ b: V3) -> Float { acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b))))) }
func wrap(_ a: Float) -> Float { atan2(sin(a), cos(a)) }
func mix3(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }

/// A point at a direction and distance around a centre.
func around(_ c: V3, yaw: Float, pitch: Float, _ dist: Float) -> V3 {
    c + V3(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)) * dist
}

/// Turns the +Z side of an upright thing towards a point.
func facing(from p: V3, to c: V3) -> simd_quatf {
    let z = simd_normalize(c - p)
    var x = simd_cross(V3(0, 1, 0), z)
    x = simd_length(x) < 0.001 ? V3(1, 0, 0) : simd_normalize(x)
    return simd_quatf(simd_float3x3(columns: (x, simd_cross(z, x), z)))
}

/// A doorway: an outline on an upright plane. `u` runs along the floor, `y` is the height in the room.
struct Door {
    var centre: V3          // on the floor, middle of the door
    var yaw: Float
    var outline: [SIMD2<Float>]

    var along: V3 { V3(cos(yaw), 0, -sin(yaw)) }
    var normal: V3 { V3(sin(yaw), 0, cos(yaw)) } // towards the person who made it
    var low: Float { outline.map(\.x).min() ?? 0 }
    var high: Float { outline.map(\.x).max() ?? 0 }
    var corners: [V3] { outline.map { centre + along * $0.x + V3(0, $0.y, 0) } }

    static func plain(centre: V3, yaw: Float) -> Door {
        Door(centre: centre, yaw: yaw, outline: [SIMD2(-0.5, 0), SIMD2(0.5, 0), SIMD2(0.5, 2.05), SIMD2(-0.5, 2.05)])
    }

    /// Enlarges what was sketched near the hand into a door that stands on the floor further away.
    static func from(sketch: [V3], head: V3, floor: Float, distance: Float = 1.8) -> Door? {
        guard sketch.count > 7 else { return nil }
        let mid = sketch.reduce(V3(), +) / Float(sketch.count) - head
        let flat = V3(mid.x, 0, mid.z)
        guard simd_length(flat) > 0.05 else { return nil }
        let n = simd_normalize(flat), yaw = atan2(-n.x, -n.z), along = V3(cos(yaw), 0, -sin(yaw))
        let base = V3(head.x, floor, head.z) + n * distance
        var pts: [SIMD2<Float>] = sketch.compactMap { p in
            let d = p - head, k = simd_dot(d, n)
            guard k > 0.05 else { return nil }
            let q = head + d * (distance / k) - base
            return SIMD2(simd_dot(q, along), q.y)
        }
        guard pts.count > 7, let a = pts.map(\.x).min(), let b = pts.map(\.x).max(), let lo = pts.map(\.y).min(), let hi = pts.map(\.y).max(),
              b - a > 0.3, hi - lo > 0.4 else { return nil }
        // The lowest part of the drawing reaches the floor, so that one can walk through.
        for i in pts.indices { if pts[i].y < lo + (hi - lo) * 0.18 { pts[i].y = 0 } else { pts[i].y = max(0, pts[i].y) } }
        let shift = (a + b) / 2
        let step = max(1, pts.count / 40)
        pts = stride(from: 0, to: pts.count, by: step).map { SIMD2(pts[$0].x - shift, pts[$0].y) }
        return Door(centre: base + along * shift, yaw: yaw, outline: pts)
    }

    /// True when a step from a to b goes through the opening.
    func crossed(_ a: V3, _ b: V3) -> Bool {
        let da = simd_dot(a - centre, normal), db = simd_dot(b - centre, normal)
        guard (da > 0) != (db > 0), abs(da - db) < 0.8 else { return false }
        let p = mix3(a, b, da / (da - db)), u = simd_dot(p - centre, along)
        return u > low && u < high
    }
}
