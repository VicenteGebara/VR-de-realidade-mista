import SceneKit
import UIKit
import simd

/// What an app may ask of the glasses.
@MainActor
final class Host {
    var toast: (String, TimeInterval) -> Void = { _, _ in }
    var dirty: () -> Void = {}
    var hear: (String, @escaping (String) -> Void) -> Void = { _, _ in }
    var knock: (Int, V3, Float) -> Void = { _, _, _ in }
    var say: (String) -> Void = { _ in }
    /// How far away the first real thing along a line is.
    var solid: (V3, V3) -> Float? = { _, _ in nil }
    var open: (GlassesController.App) -> Void = { _ in }
    /// Asks Claude: who it should be, the question, and what to do with the answer. The flag tells whether it worked.
    var think: (String, String, @escaping (Bool, String) -> Void) -> Void = { _, _, _ in }
    weak var owner: UIViewController?
}

/// What holds something: a pinching hand or a finger on the screen, and the second one when there are two.
struct Grip {
    var line: V3                // from the head through the holder
    var hand: Float?            // how far the hand is; nil for a finger
    var other: V3?              // the second line
    var span: Float?            // between the two holders
    var roll: Float?            // how the hand is turned
}

/// Used only in our own tests: how long things take.
enum Tempo {
    static let on = CommandLine.arguments.contains("-prova")
    static func note(_ s: @autoclosure () -> String) { if on { print("TEMPO " + s()); fflush(stdout) } }
}

/// Where an app's board hangs: at an edge of the picture, or in front.
enum Edge { case left, right, low, centre }

/// One of the larger apps. The glasses give it the head, the hand and the time, and hang its boards.
@MainActor
class World {
    let node = SCNNode(), host: Host
    var head = M4.moved(.zero), floor: Float = -1.2, now: TimeInterval = 0
    /// Two eyes, with the viewer on.
    var stereo = false
    /// Half the width of the view, at one metre. Zero until the first picture. A narrow view, as with the iPad upright, puts things farther.
    var wide: Float = 0 { didSet { if oldValue == 0, wide > 0 { putStand() } } }
    private var narrow: Float { stereo || wide <= 0 ? 1 : max(1, min(1.6, 0.6 / wide)) }

    init(_ host: Host) { self.host = host; node.isHidden = true; stand.addChildNode(turner); node.addChildNode(stand) }

    var boards: [(Panel, Edge)] { [] }
    /// Fills the whole view, so the real room is not shown.
    var fills: Bool { false }
    var light: CGFloat? { nil }
    var shadows: Bool { true }
    func enter() {}
    func leave() {}
    func pause() {}
    func step(_ dt: Float) {}
    func recentre() { putStand() }
    /// A pinch or a touch. False when there is nothing there.
    func press(_ from: V3, _ g: Grip) -> Bool { spinFrom = nil; return true }
    func drag(_ from: V3, _ g: Grip, _ dt: Float) { spin(from, g) }
    func drop() { spinFrom = nil }
    /// What is being pointed at, so that waiting on it can choose it.
    func hover(_ from: V3, _ d: V3?) -> String? { nil }
    func heard(_ t: String) -> String? { nil }
    /// A key of a real keyboard. True when the app wanted it.
    func typed(_ s: Typing.Stroke) -> Bool { false }

    // MARK: a model on a stand that can be turned, moved and made larger

    let stand = SCNNode(), turner = SCNNode()
    var home: (side: Float, up: Float, far: Float) = (0, -0.1, 1.2)
    var yaw: Float = 0, pitch: Float = 0, size: Float = 1, sizes: ClosedRange<Float> = 0.2...8, pitches: ClosedRange<Float> = -1.4...1.4
    private var spinFrom: (line: V3, span: Float?, mid: V3)?

    func putStand() {
        let y = yawOf(head.forward); stand.simdPosition = around(head.origin, yaw: y - home.side, pitch: 0, home.far * narrow) + V3(0, home.up, 0)
        stand.simdOrientation = simd_quatf(angle: y, axis: V3(0, 1, 0)); turn()
    }

    func turn() {
        turner.simdOrientation = simd_quatf(angle: pitch, axis: V3(1, 0, 0)) * simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        turner.simdScale = V3(repeating: size)
    }

    /// One hand turns it; two hands bring it, and make it larger or smaller.
    func spin(_ from: V3, _ g: Grip) {
        let two = g.other != nil, mid = two ? simd_normalize(g.line + (g.other ?? g.line)) : g.line
        guard let old = spinFrom, (old.span != nil) == two else { spinFrom = (g.line, two ? g.span : nil, mid); return }
        if two {
            let far = simd_distance(stand.simdPosition, from), step: V3 = (mid - old.mid) * far
            stand.simdPosition += step
            if let a = old.span, let b = g.span, a > 0.01, b > 0.01 { size = max(sizes.lowerBound, min(sizes.upperBound, size * b / a)) }
        } else {
            let k: Float = g.hand == nil ? 3.2 : 5, back = head.inverse, a = back.direction(old.line), b = back.direction(g.line)
            yaw = wrap(yaw + (b.x - a.x) * k); pitch = max(pitches.lowerBound, min(pitches.upperBound, pitch - (b.y - a.y) * k))
        }
        spinFrom = (g.line, g.span, mid); if !two { spinFrom?.span = nil }
        turn()
    }
}

/// Files that travel with the app.
enum Kept {
    static func data(_ name: String, _ type: String) -> Data? {
        if let u = Bundle.main.url(forResource: name, withExtension: type) { return try? Data(contentsOf: u) }
        // Some versions of Swift Playgrounds put them in a bundle of their own.
        let inside = (try? FileManager.default.contentsOfDirectory(at: Bundle.main.bundleURL, includingPropertiesForKeys: nil)) ?? []
        for b in inside where b.pathExtension == "bundle" {
            if let u = Bundle(url: b)?.url(forResource: name, withExtension: type) { return try? Data(contentsOf: u) }
            let flat = b.appendingPathComponent(name + "." + type); if let d = try? Data(contentsOf: flat) { return d }
        }
        return nil
    }
    static func picture(_ name: String) -> UIImage? { (data(name, "jpg") ?? data(name, "png")).flatMap { UIImage(data: $0) } }
}

extension Shapes {
    /// A material that takes light and reflections as real things do.
    static func real(_ c: UIColor, metal: CGFloat = 0, rough: CGFloat = 0.4, clear: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = c
        m.metalness.contents = UIColor(white: metal, alpha: 1); m.roughness.contents = UIColor(white: rough, alpha: 1)
        if clear > 0 { m.clearCoat.contents = UIColor(white: clear, alpha: 1); m.clearCoatRoughness.contents = UIColor(white: 0.08, alpha: 1) }
        return m
    }

    /// A turned thing: the outline (radius, height) goes round the upright axis. Corners sharper than about 40 degrees stay sharp.
    static func turned(_ line: [SIMD2<Float>], sides: Int = 40) -> SCNGeometry {
        var v: [V3] = [], n: [V3] = [], idx: [Int32] = []
        func across(_ i: Int) -> SIMD2<Float> { let d = line[i + 1] - line[i], l = max(simd_length(d), 1e-6); return SIMD2(d.y / l, -d.x / l) }
        for i in 0..<(line.count - 1) {
            let here = across(i); var a = here, b = here
            if i > 0 { let p = across(i - 1); if simd_dot(p, here) > 0.76 { a = simd_normalize(p + here) } }
            if i + 2 < line.count { let q = across(i + 1); if simd_dot(q, here) > 0.76 { b = simd_normalize(q + here) } }
            let base = Int32(v.count)
            for j in 0...sides {
                let t = Float(j) / Float(sides) * 2 * .pi, c = cos(t), s = sin(t)
                v.append(V3(line[i].x * c, line[i].y, line[i].x * s)); n.append(V3(a.x * c, a.y, a.x * s))
                v.append(V3(line[i + 1].x * c, line[i + 1].y, line[i + 1].x * s)); n.append(V3(b.x * c, b.y, b.x * s))
            }
            for j in 0..<Int32(sides) { let k = base + j * 2; idx += [k, k + 1, k + 2, k + 2, k + 1, k + 3] }
        }
        return mesh(v, normals: n, uv: grain(v), idx)
    }
    /// Where a picture of wood or stone falls on a solid thing, as if it had been cut out of one block.
    static func grain(_ v: [V3]) -> [CGPoint] { v.map { p in let a: Float = p.x * 0.45 + p.z * 0.3 + 0.5, b: Float = p.y * 0.5 + p.z * 0.12; return CGPoint(x: CGFloat(a), y: CGFloat(b)) } }

    /// Rounds an outline by cutting its corners a few times.
    static func smooth(_ p: [SIMD2<Float>], _ times: Int = 2) -> [SIMD2<Float>] {
        var p = p
        for _ in 0..<times {
            var q = [p[0]]
            for i in 0..<(p.count - 1) { q.append(p[i] * 0.75 + p[i + 1] * 0.25); q.append(p[i] * 0.25 + p[i + 1] * 0.75) }
            q.append(p[p.count - 1]); p = q
        }
        return p
    }
}

/// Where a line meets a ball, or nil.
func meets(_ from: V3, _ d: V3, _ centre: V3, _ r: Float) -> Float? {
    let o = from - centre, b = simd_dot(o, d), c = simd_dot(o, o) - r * r, k = b * b - c
    guard k >= 0 else { return nil }
    let t = -b - k.squareRoot(); return t > 0 ? t : nil
}

/// A few words that float in the room and always face the person.
@MainActor
func words(_ t: String, _ tall: Float, _ c: UIColor = .white, bold: Bool = false) -> SCNNode {
    let f = UIFont.systemFont(ofSize: 48, weight: bold ? .semibold : .medium), s = (t as NSString).size(withAttributes: [.font: f]), size = CGSize(width: s.width + 16, height: s.height + 8)
    let i = UIGraphicsImageRenderer(size: size).image { _ in (t as NSString).draw(at: CGPoint(x: 8, y: 4), withAttributes: [.font: f, .foregroundColor: c]) }
    let g = SCNPlane(width: CGFloat(tall) * size.width / size.height, height: CGFloat(tall)), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = i; m.isDoubleSided = true; m.blendMode = .alpha; m.writesToDepthBuffer = false; m.diffuse.mipFilter = .linear; g.firstMaterial = m
    let n = SCNNode(geometry: g); n.castsShadow = false; n.renderingOrder = 40; return n
}

extension Shapes {
    /// A flat piece cut out of a plate: two outlines with as many points, the inner one being the hole. Sharp edges unless `soft`.
    static func plate(_ outer: [SIMD2<Float>], _ inner: [SIMD2<Float>], thick: Float, soft: Bool = false) -> SCNGeometry {
        var v: [V3] = [], n: [V3] = [], idx: [Int32] = []; let c = outer.count, h = thick / 2
        for (z, s) in [(h, Float(1)), (-h, Float(-1))] {
            let b = Int32(v.count); for i in 0..<c { v.append(V3(outer[i].x, outer[i].y, z)); v.append(V3(inner[i].x, inner[i].y, z)); n.append(V3(0, 0, s)); n.append(V3(0, 0, s)) }
            for i in 0..<c { let a = b + Int32(i * 2), d = b + Int32((i + 1) % c * 2); idx += s > 0 ? [a, d, a + 1, a + 1, d, d + 1] : [a, a + 1, d, a + 1, d + 1, d] }
        }
        for (line, s) in [(outer, Float(1)), (inner, Float(-1))] {
            func out(_ i: Int) -> V3 { let e = line[(i + 1) % c] - line[(i + c) % c], l = max(simd_length(e), 1e-7); return V3(e.y / l * s, -e.x / l * s, 0) }
            for i in 0..<c {
                let j = (i + 1) % c, k = Int32(v.count), here = out(i); let a: V3 = soft ? simd_normalize(here + out((i + c - 1) % c)) : here, b: V3 = soft ? simd_normalize(here + out(j)) : here
                v += [V3(line[i].x, line[i].y, h), V3(line[i].x, line[i].y, -h), V3(line[j].x, line[j].y, h), V3(line[j].x, line[j].y, -h)]; n += [a, a, b, b]
                idx += s > 0 ? [k, k + 1, k + 2, k + 2, k + 1, k + 3] : [k, k + 2, k + 1, k + 2, k + 3, k + 1]
            }
        }
        return mesh(v, normals: n, idx)
    }
    static func round(_ r: Float, _ n: Int) -> [SIMD2<Float>] { (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return SIMD2(cos(a), sin(a)) * r } }

    /// Teeth with involute sides. For a ring with its teeth inside, `inside` is true and this is the edge of the hole.
    static func teeth(_ z: Int, module m: Float, inside: Bool = false) -> [SIMD2<Float>] {
        let rp = m * Float(z) / 2, base = rp * cos(Float(20) * .pi / 180), top = inside ? rp + 1.2 * m : rp + m, low = inside ? rp - 0.9 * m : rp - 1.2 * m, pitch = 2 * Float.pi / Float(z)
        func inv(_ a: Float) -> Float { tan(a) - a }
        func half(_ r: Float) -> Float { let q = min(1, base / max(r, base)); return max(0.004, pitch / 4 + inv(Float(20) * .pi / 180) - inv(acos(q)) - (inside ? -0.0025 : 0.0025)) }
        var out: [SIMD2<Float>] = []; let steps = 6
        for i in 0..<z {
            let a = Float(i) * pitch
            for s in 0...steps { let r = low + (top - low) * Float(s) / Float(steps), t = a - half(r); out.append(SIMD2(cos(t), sin(t)) * r) }
            for s in 0...steps { let r = top - (top - low) * Float(s) / Float(steps), t = a + half(r); out.append(SIMD2(cos(t), sin(t)) * r) }
        }
        return out
    }
}

/// Where a line meets something that was built, and which.
@MainActor
func touches(_ n: SCNNode, _ from: V3, _ d: V3, far: Float = 12) -> SCNHitTestResult? {
    let a = n.simdConvertPosition(from, from: nil), b = n.simdConvertPosition(from + d * far, from: nil)
    return n.hitTestWithSegment(from: SCNVector3(a), to: SCNVector3(b), options: [SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue, SCNHitTestOption.ignoreHiddenNodes.rawValue: true]).first
}
