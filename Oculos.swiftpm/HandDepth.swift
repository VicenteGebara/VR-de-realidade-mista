import ARKit
import simd

/// The LiDAR's picture: metres away from the camera for each point. The pointers live only while the picture is locked.
struct DepthView {
    let metres: UnsafeRawPointer, row: Int, width: Int, height: Int
    var trust: UnsafeRawPointer?, trustRow = 0  // 0 low, 1 medium, 2 high

    /// One reading, nil where the LiDAR is not sure.
    @inline(__always)
    func at(_ x: Int, _ y: Int) -> Float? {
        if let trust, trust.load(fromByteOffset: y * trustRow + x, as: UInt8.self) < 1 { return nil }
        let d = metres.load(fromByteOffset: y * row + x * 4, as: Float.self)
        return d.isFinite && d > 0.1 ? d : nil
    }

    /// Good readings around a spot; `spot` runs from 0 to 1 from the top left corner.
    func read(_ spot: SIMD2<Float>, reach: Int = 1) -> [Float] {
        guard spot.x.isFinite, spot.y.isFinite, abs(spot.x) < 2, abs(spot.y) < 2 else { return [] }
        let cx = Int(spot.x * Float(width)), cy = Int(spot.y * Float(height)); var out: [Float] = []
        for y in max(0, cy - reach)..<max(0, min(height, cy + reach + 1)) {
            for x in max(0, cx - reach)..<max(0, min(width, cx + reach + 1)) {
                if let d = at(x, y), d < 1.5 { out.append(d) }
            }
        }
        return out
    }
}

extension DepthView {
    /// Both pictures must stay locked while this is used.
    init?(_ deep: ARDepthData) {
        let map = deep.depthMap, w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32, let p = CVPixelBufferGetBaseAddress(map) else { return nil }
        self.init(metres: UnsafeRawPointer(p), row: CVPixelBufferGetBytesPerRow(map), width: w, height: h)
        if let t = deep.confidenceMap, CVPixelBufferGetWidth(t) == w, CVPixelBufferGetHeight(t) == h, let q = CVPixelBufferGetBaseAddress(t) {
            trust = UnsafeRawPointer(q); trustRow = CVPixelBufferGetBytesPerRow(t)
        }
    }
}

/// A hand as the camera sees it, and how far each part of it is.
struct HandSight {
    static let fingers = 5
    var rays: [V3] = []             // 21 directions from the camera, one metre deep
    var spots: [SIMD2<Float>] = []  // the same points in the picture, from 0 to 1
    var far: Float = 0.5            // the palm, in metres
    var bend = [Float](repeating: 0, count: HandSight.fingers) // how much nearer (minus) or further each fingertip is than the palm
    var measured = false
    var right: Bool?                // which hand the iPad takes it for
    var ratio: Float?               // measured distance against the guess for an ordinary palm

    /// A palm is about 9 cm from wrist to middle knuckle, so its size in the picture tells how far it is.
    /// The widest of two measures, because a tilted palm looks short.
    var guess: Float { 1 / max(0.01, simd_distance(rays[0], rays[9]) / 0.09, simd_distance(rays[5], rays[17]) / 0.062) }

    private static func middle(_ a: [Float]) -> Float { let s = a.sorted(); return s[s.count / 2] }

    /// `scale` is how large this person's palm is, against an ordinary one.
    func placed(_ view: DepthView?, _ scale: Float) -> HandSight {
        var h = self; let plain = guess, mine = plain * scale
        h.far = max(0.18, min(0.85, mine)); h.measured = false; h.ratio = nil; h.bend = [Float](repeating: 0, count: HandSight.fingers)
        guard let view else { return h }
        // Points well inside the palm, away from its edge, where the wall behind would mix in.
        let centre = (spots[0] + spots[5] + spots[17]) / 3
        let deep = [0, 5, 9, 13, 17].flatMap { view.read(centre + (spots[$0] - centre) * 0.6) } + view.read(centre)
        guard deep.count >= 12 else { return h }
        let d = HandSight.middle(deep)
        // Something else is in front or behind when it is nowhere near what the size says. A tilted palm looks further than it is.
        guard d > mine * 0.5, d < mine * 1.5 else { return h }
        h.far = d; h.measured = true; h.ratio = d / plain
        for f in 0..<HandSight.fingers {
            let tip = 4 + f * 4, a = view.read(spots[tip] + (spots[tip - 1] - spots[tip]) * 0.25)
            guard a.count >= 4 else { continue }
            let off = HandSight.middle(a) - d
            if abs(off) < 0.13 { h.bend[f] = off } // further off than a finger is long, so not the finger
        }
        return h
    }

    /// Distance of one of the 21 points. The palm is flat and each finger leaves it evenly.
    func depth(_ i: Int) -> Float { i == 0 ? far : far + bend[(i - 1) / 4] * (Float((i - 1) % 4) / 3) }
}

extension Hand {
    init(sight s: HandSight, pose: M4) {
        self.init(joints: Hand.lay(s, pose))
        sight = s; self.pose = pose
        // Taken from the picture, because the LiDAR is too coarse to tell two fingertips apart.
        gap = simd_distance(s.rays[4], s.rays[8]) / max(0.02 / s.far, simd_distance(s.rays[0], s.rays[9]))
    }

    private static func lay(_ s: HandSight, _ pose: M4) -> [V3] { s.rays.indices.map { pose.point(s.rays[$0] * s.depth($0)) } }

    /// Calms the small shaking of the distance, but follows a real move at once.
    mutating func settle(after old: Hand) {
        func calm(_ a: Float, _ b: Float) -> Float { a + (b - a) * max(0.45, min(1, abs(b - a) / 0.03)) }
        gap = old.gap + (gap - old.gap) * 0.6
        guard sight.measured else { return }
        // The old distance counts from where the camera is now.
        if old.sight.measured {
            let was = -pose.inverse.point(old.wrist).z
            if was > 0.1 { sight.far = calm(was, sight.far) }
            for f in sight.bend.indices { sight.bend[f] = calm(old.sight.bend[f], sight.bend[f]) }
        }
        joints = Hand.lay(sight, pose)
    }
}

/// How large this person's palm is. Learnt while the LiDAR sees it, and used when it does not.
struct PalmSize {
    private(set) var scale: Float = 1
    private var seen: [Float] = []

    mutating func learn(_ r: Float) {
        guard r > 0.5, r < 1.5 else { return }
        seen.append(r); if seen.count > 90 { seen.removeFirst() }
        guard seen.count >= 20 else { return }
        // A tilted palm looks smaller than it is, so the larger values are the honest ones.
        scale = max(0.7, min(1.35, seen.sorted()[seen.count * 3 / 4]))
    }
}
