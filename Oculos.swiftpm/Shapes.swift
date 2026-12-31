import ARKit
import SceneKit
import UIKit

enum Shapes {
    static func paint(_ c: UIColor, lit: Bool = false, glow: CGFloat = 0, alpha: CGFloat = 1, add: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = lit ? .lambert : .constant
        m.diffuse.contents = c; m.isDoubleSided = true; m.transparency = alpha
        if glow > 0 { m.emission.contents = c; m.emission.intensity = glow }
        if add { m.blendMode = .add; m.writesToDepthBuffer = false }
        return m
    }

    static func mesh(_ v: [V3], normals: [V3]? = nil, uv: [CGPoint]? = nil, _ index: [Int32], _ kind: SCNGeometryPrimitiveType = .triangles) -> SCNGeometry {
        var s = [SCNGeometrySource(vertices: v.map { SCNVector3($0) })]
        if let normals { s.append(SCNGeometrySource(normals: normals.map { SCNVector3($0) })) }
        if let uv { s.append(SCNGeometrySource(textureCoordinates: uv)) }
        return SCNGeometry(sources: s, elements: [SCNGeometryElement(indices: index, primitiveType: kind)])
    }

    /// A round line through points.
    static func tube(_ pts: [V3], _ r: Float, sides: Int = 8, closed: Bool = false) -> SCNGeometry? {
        guard pts.count > 1 else { return nil }
        let n = pts.count
        var v: [V3] = [], nor: [V3] = [], idx: [Int32] = [], up = V3(0, 1, 0)
        for i in 0..<n {
            let a = closed ? pts[(i + n - 1) % n] : pts[max(0, i - 1)], b = closed ? pts[(i + 1) % n] : pts[min(n - 1, i + 1)]
            var d = b - a; d = simd_length(d) < 1e-6 ? V3(0, 0, 1) : simd_normalize(d)
            var x = simd_cross(up, d); if simd_length(x) < 0.05 { x = simd_cross(V3(1, 0, 0), d) }; if simd_length(x) < 0.05 { x = simd_cross(V3(0, 0, 1), d) }
            x = simd_normalize(x); up = simd_cross(d, x) // carried along, so the line does not twist
            for j in 0..<sides {
                let t = Float(j) / Float(sides) * 2 * .pi, o = x * cos(t) + up * sin(t)
                v.append(pts[i] + o * r); nor.append(o)
            }
        }
        for i in 0..<(closed ? n : n - 1) {
            for j in 0..<sides {
                let k = (i + 1) % n, a = Int32(i * sides + j), b = Int32(i * sides + (j + 1) % sides), c = Int32(k * sides + j), d = Int32(k * sides + (j + 1) % sides)
                idx += [a, c, b, b, c, d]
            }
        }
        return mesh(v, normals: nor, idx)
    }

    /// A ramp: low at the front, full height at the back.
    static func wedge(_ s: V3) -> SCNGeometry {
        let x = s.x / 2, y = s.y / 2, z = s.z / 2
        let a = V3(-x, -y, z), b = V3(x, -y, z), c = V3(x, -y, -z), d = V3(-x, -y, -z), e = V3(-x, y, -z), f = V3(x, y, -z)
        var v: [V3] = [], n: [V3] = [], idx: [Int32] = []
        func face(_ p: [V3]) { // corners counter-clockwise from outside; each face has its own, so edges stay sharp
            let k = Int32(v.count), out = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
            v += p; n += p.map { _ in out }; for i in 1..<Int32(p.count - 1) { idx += [k, k + i, k + i + 1] }
        }
        face([a, b, f, e]); face([d, c, b, a]); face([c, d, e, f]); face([b, c, f]); face([d, a, e])
        return mesh(v, normals: n, idx)
    }

    /// Square grid of lines on the floor.
    static func grid(_ n: Int, _ c: UIColor) -> SCNGeometry {
        var v: [V3] = []; let m = Float(n)
        for i in -n...n { let k = Float(i); v += [V3(k, 0, -m), V3(k, 0, m), V3(-m, 0, k), V3(m, 0, k)] }
        let g = mesh(v, (0..<Int32(v.count)).map { $0 }, .line); g.firstMaterial = paint(c); return g
    }

    /// Small crosses lying on a surface.
    static func crosses(at p: [V3]) -> SCNGeometry {
        var v: [V3] = [], idx: [Int32] = []
        let s: Float = 0.042, t: Float = 0.0075
        for c in p {
            for a: Float in [0.785, -0.785] {
                let x: V3 = V3(cos(a), 0, sin(a)) * s, z: V3 = V3(-sin(a), 0, cos(a)) * t
                let b = Int32(v.count), low: V3 = c - z, high: V3 = c + z
                v.append(low - x); v.append(low + x); v.append(high + x); v.append(high - x)
                idx += [b, b + 1, b + 2, b, b + 2, b + 3]
            }
        }
        let g = mesh(v, idx); g.firstMaterial = paint(Ink.hex(0x73d9ff)); return g
    }

    /// The inside of a ball, or half of one, that shows part of a film.
    static func dome(degrees: Float, u: ClosedRange<Float>, v part: ClosedRange<Float>, radius: Float = 30) -> SCNGeometry {
        let w = 64, h = 40, span = degrees * .pi / 180
        var v: [V3] = [], uv: [CGPoint] = [], idx: [Int32] = []
        for y in 0...h {
            for x in 0...w {
                let fx = Float(x) / Float(w), fy = Float(y) / Float(h), lon = (fx - 0.5) * span, lat = (0.5 - fy) * .pi
                v.append(V3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat)) * radius)
                let a = u.lowerBound + (u.upperBound - u.lowerBound) * fx, b = part.lowerBound + (part.upperBound - part.lowerBound) * fy
                uv.append(CGPoint(x: CGFloat(a), y: CGFloat(b)))
            }
        }
        for y in 0..<h { for x in 0..<w { let a = Int32(y * (w + 1) + x), b = a + Int32(w + 1); idx += [a, b, a + 1, a + 1, b, b + 1] } }
        return mesh(v, uv: uv, idx)
    }

    /// A cinema screen three metres away that shows part of a film.
    static func board(_ aspect: Float, u: ClosedRange<Float>, v: ClosedRange<Float>) -> SCNGeometry {
        let w = min(3.4, 2.2 * aspect); return sheet(w, w / aspect, z: -3, u: u, v: v)
    }

    static func sheet(_ width: Float, _ height: Float, z: Float, u: ClosedRange<Float>, v: ClosedRange<Float>) -> SCNGeometry {
        let w = width / 2, h = height / 2
        let uv = [CGPoint(x: CGFloat(u.lowerBound), y: CGFloat(v.lowerBound)), CGPoint(x: CGFloat(u.upperBound), y: CGFloat(v.lowerBound)),
                  CGPoint(x: CGFloat(u.upperBound), y: CGFloat(v.upperBound)), CGPoint(x: CGFloat(u.lowerBound), y: CGFloat(v.upperBound))]
        return mesh([V3(-w, h, z), V3(w, h, z), V3(w, -h, z), V3(-w, -h, z)], uv: uv, [0, 3, 1, 1, 3, 2])
    }

    static let blob: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in
        let g = CGGradient(colorsSpace: nil, colors: [UIColor(white: 0, alpha: 0.6).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
        c.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 3, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
    }

    /// Glass: a little of its colour, and the light of the lamps on it.
    static func glass(_ c: Int, _ alpha: CGFloat) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .blinn; m.diffuse.contents = Ink.hex(c, alpha); m.specular.contents = UIColor(white: 0.35, alpha: 1); m.shininess = 0.6
        m.blendMode = .alpha; m.transparencyMode = .aOne; m.writesToDepthBuffer = false; m.isDoubleSided = false; return m
    }

    /// A plain room with soft lamps, only to be seen in things that shine.
    static func studio() -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: f).image { r in
            let c = r.cgContext, tones: [CGColor] = [0xd8d4e0, 0x8f8a9c, 0x55505e, 0x2e2b34].map { Ink.hex($0).cgColor }
            let g = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 0.42, 0.55, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
            for (x, y, w, h) in [(40.0, 50.0, 90.0, 46.0), (230.0, 36.0, 60.0, 60.0), (380.0, 56.0, 100.0, 40.0)] {
                for k in 0..<8 { // soft edges
                    let q = CGFloat(8 - k) * 3; UIColor(white: 1, alpha: 0.2).setFill()
                    UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h).insetBy(dx: -q, dy: -q), cornerRadius: 10 + q).fill()
                }
            }
        }
    }

    static func sky(_ top: Int, _ low: Int, _ ground: Int, stars: Int) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 2048, height: 1024), format: f).image { c in
            let g = CGGradient(colorsSpace: nil, colors: [Ink.hex(top).cgColor, Ink.hex(low).cgColor] as CFArray, locations: [0, 1])!
            c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 512), options: [])
            Ink.hex(ground).setFill(); c.fill(CGRect(x: 0, y: 512, width: 2048, height: 512))
            var seed: UInt64 = 7
            func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            for _ in 0..<stars { let s = 1 + rnd() * 2; UIColor(white: 1, alpha: 0.35 + rnd() * 0.65).setFill(); c.cgContext.fillEllipse(in: CGRect(x: rnd() * 2048, y: rnd() * 470, width: s, height: s)) }
        }
    }
}

/// The place behind the door: a night road of blue steps between glowing pillars.
final class OtherWorld {
    let scene = SCNScene(), root = SCNNode()

    init() {
        scene.background.contents = Shapes.sky(0x08061a, 0x2a0d4c, 0x05040a, stars: 420)
        scene.fogColor = Ink.hex(0x0b0616); scene.fogStartDistance = 9; scene.fogEndDistance = 32
        let light = SCNNode(); light.light = SCNLight(); light.light?.type = .ambient; light.light?.intensity = 700; scene.rootNode.addChildNode(light)
        let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.intensity = 500; sun.simdEulerAngles = V3(-1, 0.5, 0); scene.rootNode.addChildNode(sun)
        scene.rootNode.addChildNode(root)
        root.addChildNode(SCNNode(geometry: Shapes.grid(32, Ink.hex(0x4a3f96))))
        for i in 0..<26 {
            let b = SCNBox(width: 0.95, height: 0.05, length: 0.42, chamferRadius: 0.01); b.firstMaterial = Shapes.paint(Ink.hex(0x3f7fe8), lit: true, glow: 0.35)
            let n = SCNNode(geometry: b); n.simdPosition = V3(0, 0.03, -0.9 - Float(i) * 0.85); root.addChildNode(n)
        }
        let c = [0x5fe3f2, 0xff4d8d, 0xd84fe0, 0x8f3fe8]
        for i in 0..<34 {
            let k = Float((i * 37) % 100) / 100, h = 1.2 + Float((i * 53) % 100) / 100 * 3.4, side: Float = i % 2 == 0 ? 1 : -1
            let b = SCNBox(width: 0.32, height: CGFloat(h), length: 0.32, chamferRadius: 0); b.firstMaterial = Shapes.paint(Ink.hex(c[i % 4]), lit: true, glow: 0.4)
            let n = SCNNode(geometry: b); n.simdPosition = V3(side * (1.7 + k * 7.5), h / 2, 3 - Float(i) * 0.95); root.addChildNode(n)
        }
    }

    func put(_ d: Door) { root.simdPosition = d.centre; root.simdOrientation = simd_quatf(angle: d.yaw, axis: V3(0, 1, 0)) }
}

/// Real surfaces found by the iPad: what things rest on, and the blue crosses.
final class Surfaces {
    private struct Item { let node: SCNNode; let marks: SCNNode; let body: SCNNode; let hide: SCNNode; var size: SIMD2<Float>; var centre: V3; var turn: Float }
    let node = SCNNode()
    private var items: [UUID: Item] = [:]
    private(set) var floor: Float?
    var marks = false { didSet {
        // The crosses are only worked out while they show.
        for id in Array(items.keys) { items[id]?.marks.isHidden = !marks; if marks { items[id]?.size = .zero } }
    } }
    var count: Int { items.count }
    static let category = 2
    /// Drawn without colour, so that a real table top covers what is under it.
    private let unseen: SCNMaterial = { let m = SCNMaterial(); m.lightingModel = .constant; m.colorBufferWriteMask = []; m.isDoubleSided = true; return m }()

    func clear() { items.values.forEach { $0.node.removeFromParentNode() }; items = [:]; floor = nil }

    func update(_ anchors: [ARPlaneAnchor], head: Float) {
        let ids = Set(anchors.map(\.identifier))
        for (id, i) in items where !ids.contains(id) { i.node.removeFromParentNode(); items[id] = nil }
        var best: (Float, Bool)?
        for a in anchors {
            let size = SIMD2(a.planeExtent.width, a.planeExtent.height), turn = a.planeExtent.rotationOnYAxis, level = a.alignment == .horizontal
            var i = items[a.identifier] ?? make(a.identifier, level)
            i.node.simdTransform = a.transform
            if simd_distance(i.size, size) > 0.05 || simd_distance(i.centre, a.center) > 0.03 || abs(i.turn - turn) > 0.05 {
                i.size = size; i.centre = a.center; i.turn = turn
                let box = SCNBox(width: CGFloat(max(0.05, size.x)), height: 0.04, length: CGFloat(max(0.05, size.y)), chamferRadius: 0)
                i.body.simdPosition = a.center - V3(0, 0.02, 0); i.body.simdOrientation = simd_quatf(angle: turn, axis: V3(0, 1, 0))
                let b = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(geometry: box, options: nil)); b.friction = 0.9; b.categoryBitMask = Surfaces.category
                i.body.physicsBody = b
                let top = SCNPlane(width: CGFloat(size.x), height: CGFloat(size.y)); top.firstMaterial = unseen; i.hide.geometry = top
                i.hide.simdPosition = a.center - V3(0, 0.015, 0)
                i.hide.simdOrientation = simd_quatf(angle: turn, axis: V3(0, 1, 0)) * simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))
                if marks { i.marks.geometry = Shapes.crosses(at: spots(a)) }
            }
            i.hide.isHidden = !level || floor.map { a.transform.point(a.center).y < $0 + 0.2 } ?? true
            i.body.physicsBody?.resetTransform()
            items[a.identifier] = i
            if level {
                let y = a.transform.point(a.center).y, sure: Bool
                if case .floor = a.classification { sure = true } else { sure = false }
                // The floor is the lowest wide level well below the iPad, or what the system itself calls floor.
                if sure || (size.x * size.y > 0.25 && y < head - 0.5) { if best == nil || (sure && !best!.1) || (sure == best!.1 && y < best!.0) { best = (y, sure) } }
            }
        }
        if let b = best { floor = floor.map { abs($0 - b.0) < 0.15 ? $0 + (b.0 - $0) * 0.2 : b.0 } ?? b.0 }
    }

    private func make(_ id: UUID, _ level: Bool) -> Item {
        let n = SCNNode(), m = SCNNode(), b = SCNNode(); m.isHidden = !marks; m.simdPosition.y = 0.004
        let h = SCNNode(); h.isHidden = true; h.renderingOrder = -15
        n.addChildNode(m); n.addChildNode(b); n.addChildNode(h); node.addChildNode(n)
        return Item(node: n, marks: m, body: b, hide: h, size: .zero, centre: .zero, turn: 0)
    }

    private func spots(_ a: ARPlaneAnchor) -> [V3] {
        let e = a.geometry.boundaryVertices; guard e.count > 2 else { return [] }
        let xs = e.map(\.x), zs = e.map(\.z), g: Float = 0.24
        var out: [V3] = []
        for x in stride(from: (xs.min()! / g).rounded(.up) * g, through: xs.max()!, by: g) {
            for z in stride(from: (zs.min()! / g).rounded(.up) * g, through: zs.max()!, by: g) where out.count < 500 {
                var inside = false, j = e.count - 1
                for i in e.indices { if (e[i].z > z) != (e[j].z > z), x < (e[j].x - e[i].x) * (z - e[i].z) / (e[j].z - e[i].z) + e[i].x { inside.toggle() }; j = i }
                if inside { out.append(V3(x, 0, z)) }
            }
        }
        return out
    }
}
