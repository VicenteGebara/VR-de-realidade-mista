import SceneKit
import UIKit

/// Everything that can be held in the room: solids that fall and stack, and cut-outs of real objects.
@MainActor
final class Things {
    enum Kind: String, CaseIterable {
        case cube, ball, can, cone, brick, ramp, ring, pyramid, pill, domino, balloon, lamp
        var name: String {
            switch self {
            case .cube: return "Cubo"; case .ball: return "Bola"; case .can: return "Cilindro"; case .cone: return "Cone"
            case .brick: return "Tijolo"; case .ramp: return "Rampa"; case .ring: return "Rosca"; case .pyramid: return "Pirâmide"
            case .pill: return "Cápsula"; case .domino: return "Dominós"; case .balloon: return "Balão"; case .lamp: return "Lâmpada"
            }
        }
        var icon: String {
            switch self {
            case .cube: return "cube.fill"; case .ball: return "circle.fill"; case .can: return "cylinder.fill"; case .cone: return "cone.fill"
            case .brick: return "rectangle.fill"; case .ramp: return "triangle.fill"; case .ring: return "circle.circle"; case .pyramid: return "pyramid.fill"
            case .pill: return "capsule.fill"; case .domino: return "rectangle.split.3x1.fill"; case .balloon: return "balloon.fill"; case .lamp: return "lightbulb.fill"
            }
        }
        /// Width, height and depth when the size is 1.
        var shape: V3 {
            switch self {
            case .brick: return V3(1.3, 0.4, 0.65)
            case .ramp: return V3(1, 0.6, 1.5)
            case .can: return V3(0.8, 1, 0.8)
            case .ring: return V3(1, 0.3, 1)
            case .pill: return V3(0.5, 1, 0.5)
            case .domino: return V3(0.5, 1, 0.15)
            default: return V3(1, 1, 1)
            }
        }
        /// How it sounds when it hits something.
        var pitch: Int {
            switch self {
            case .cube, .brick, .ramp: return 210; case .domino: return 900; case .ball, .balloon: return 140; case .lamp: return 1300; default: return 420
            }
        }
    }

    static let finishes = ["Cor", "Metal", "Vidro"]

    final class Thing {
        let node = SCNNode(), shade: SCNNode, paint: SCNMaterial, kind: Kind?
        let picture: UIImage?, form: V3
        var side: Float, ink: Int, fixed = false, finish = 0, asleep: Float = 0
        init(kind: Kind?, picture: UIImage?, form: V3, side: Float, ink: Int, shade: SCNNode) {
            self.kind = kind; self.picture = picture; self.form = form; self.side = side; self.ink = ink; self.shade = shade
            paint = Shapes.paint(Ink.hex(ink), lit: picture == nil)
            if let picture { paint.diffuse.contents = picture; paint.blendMode = .alpha }
        }
        var size: V3 { form * side }
        /// From the middle to the lowest point, whichever way it is turned.
        var drop: Float {
            let m = node.simdTransform, s = size
            return (abs(m.columns.0.y) * s.x + abs(m.columns.1.y) * s.y + abs(m.columns.2.y) * s.z) / 2
        }
        var reach: Float { simd_length(size) / 2 }
    }

    let node = SCNNode()
    private(set) var selected: Thing?
    private var all: [Thing] = [], held: Thing?, hover: Thing?
    private var start = V3(), offset = V3(), distance: Float = 1, handStart: Float?, moved = false
    private var last = V3(), speed = V3(), turnAt: (Float, simd_quatf)?, pair: (V3, Float, simd_quatf)?
    private unowned let world: SCNPhysicsWorld
    private let bumps = Bumps()
    private static let loose = 1, carried = 8
    nonisolated static let orange = 0xffa01e

    var holding: Bool { held != nil }
    var isEmpty: Bool { all.isEmpty }

    init(_ w: SCNPhysicsWorld) { world = w; w.contactDelegate = bumps }

    // MARK: making

    func add(_ kind: Kind, at p: V3, yaw: Float = .random(in: 0...1.5), ink: Int = Things.orange, side: Float = 0.2, finish: Int = 0) {
        let t = Thing(kind: kind, picture: nil, form: kind.shape, side: side, ink: ink, shade: shadow()); t.finish = finish
        place(t, p, yaw)
    }

    /// Dominoes standing one behind the other, on whatever is under the point.
    func row(at p: V3, yaw: Float, floor: Float) {
        let y = ray(p, p - V3(0, 3, 0)).map { Float($0.worldCoordinates.y) } ?? floor, way = V3(cos(yaw), 0, -sin(yaw))
        for i in 0..<9 {
            var q = p + way * (Float(i) - 4) * 0.075; q.y = y + 0.075
            add(.domino, at: q, yaw: yaw + .pi / 2, ink: Painting.inks[1 + i % 7], side: 0.14)
        }
    }

    /// `size` is the width and height the real object seemed to have, in metres.
    func add(cutout: UIImage, size: SIMD2<Float>, at p: V3, yaw: Float) {
        let side = max(0.05, max(size.x, size.y)), form = V3(size.x / side, size.y / side, max(0.12, size.x / side * 0.4))
        place(Thing(kind: nil, picture: cutout, form: form, side: side, ink: 0xffffff, shade: shadow()), p, yaw)
    }

    private func place(_ t: Thing, _ p: V3, _ yaw: Float) {
        if all.count >= 40, let old = all.first(where: { $0 !== held && $0 !== selected }) { remove(old) }
        t.node.simdPosition = p; t.node.simdOrientation = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        build(t); body(t, .dynamic); all.append(t); node.addChildNode(t.node); node.addChildNode(t.shade)
    }

    private func shadow() -> SCNNode {
        let g = SCNPlane(width: 1.7, height: 1.7), m = Shapes.paint(.white)
        m.diffuse.contents = Shapes.blob; m.blendMode = .alpha; m.writesToDepthBuffer = false; g.firstMaterial = m
        let n = SCNNode(geometry: g); n.simdEulerAngles.x = -.pi / 2; n.renderingOrder = -5; return n
    }

    func restart(head: M4, floor: Float) {
        clear(); let y = yawOf(head.forward)
        let spots: [(Float, Float)] = [(0.22, 1.15), (-0.2, 1.05), (0, 1.4)]
        for (a, d) in spots { var p = around(head.origin, yaw: y + a, pitch: 0, d); p.y = max(floor + 0.3, head.origin.y - 0.25); add(.cube, at: p) }
    }

    func clear() { held = nil; pair = nil; hover = nil; selected = nil; all.forEach { $0.node.removeFromParentNode(); $0.shade.removeFromParentNode() }; all = [] }

    private func remove(_ t: Thing) {
        if held === t { held = nil }; if hover === t { hover = nil }; if selected === t { selected = nil }
        t.node.removeFromParentNode(); t.shade.removeFromParentNode(); all.removeAll { $0 === t }
    }

    private func solid(_ t: Thing) -> SCNGeometry {
        let s = t.size, w = CGFloat(s.x), h = CGFloat(s.y), l = CGFloat(s.z)
        switch t.kind {
        case .ball: let g = SCNSphere(radius: w / 2); g.segmentCount = 32; return g
        case .can: return SCNCylinder(radius: w / 2, height: h)
        case .cone: return SCNCone(topRadius: 0, bottomRadius: w / 2, height: h)
        case .ramp: return Shapes.wedge(s)
        case .ring: let g = SCNTorus(ringRadius: w / 2 - h / 2, pipeRadius: h / 2); g.ringSegmentCount = 48; return g
        case .pyramid: return SCNPyramid(width: w, height: h, length: l)
        case .pill: return SCNCapsule(capRadius: w / 2, height: h)
        case .balloon, .lamp: let g = SCNSphere(radius: w / 2); g.segmentCount = 40; return g
        default: return SCNBox(width: w, height: h, length: l, chamferRadius: t.kind == nil ? 0 : min(h, l) * 0.03)
        }
    }

    private func build(_ t: Thing) {
        let g = t.picture == nil ? solid(t) : SCNPlane(width: CGFloat(t.size.x), height: CGFloat(t.size.y))
        if t.picture == nil { finish(t) }
        g.firstMaterial = t.paint; t.node.geometry = g; t.node.name = String(t.kind?.pitch ?? 300)
        if t.kind == .lamp, t.node.light == nil {
            let l = SCNLight(); l.type = .omni; l.intensity = 500; l.attenuationStartDistance = 0.2; l.attenuationEndDistance = 2.2; t.node.light = l
        }
        tint(t)
    }

    /// Metal and glass mirror the real room, which ARKit pieces together from the camera.
    private func finish(_ t: Thing) {
        let m = t.paint
        m.lightingModel = t.finish == 0 ? .lambert : .physicallyBased
        m.metalness.contents = NSNumber(value: t.finish == 1 ? 1.0 : 0.1); m.roughness.contents = NSNumber(value: t.finish == 1 ? 0.12 : 0.03)
        m.transparency = t.finish == 2 ? 0.45 : 1; m.blendMode = t.finish == 2 ? .alpha : .replace; m.isDoubleSided = t.finish != 2
    }

    /// Glows while held, pointed at or selected.
    private func tint(_ t: Thing) {
        if t.picture == nil { t.paint.diffuse.contents = Ink.hex(t.ink) }
        t.node.light?.color = Ink.hex(t.ink)
        let c: UIColor? = t === held ? Ink.hex(0x35e0ee) : t === selected ? Ink.lilac : t === hover ? .white : nil
        t.paint.emission.contents = c ?? UIColor.black
        t.paint.emission.intensity = t === held ? 0.5 : t === selected ? 0.4 : 0.18
        if t.kind == .lamp, c == nil { t.paint.emission.contents = Ink.hex(t.ink); t.paint.emission.intensity = 0.8 }
        // A cut-out is see-through around its edge, so it is tinted instead.
        if t.picture != nil { t.paint.multiply.contents = c ?? UIColor.white; t.paint.emission.contents = UIColor.black }
    }

    private func body(_ t: Thing, _ type: SCNPhysicsBodyType) {
        let b = SCNPhysicsBody(type: type, shape: SCNPhysicsShape(geometry: solid(t), options: nil))
        b.mass = CGFloat(max(0.05, pow(t.side / 0.2, 3) * 0.4)); b.friction = 0.8; b.angularDamping = t.kind == .ball ? 0.45 : 0.3
        b.restitution = t.kind == .ball ? 0.6 : 0.12
        b.categoryBitMask = t === held ? Things.carried : Things.loose
        b.collisionBitMask = Things.loose | Things.carried | Surfaces.category
        b.continuousCollisionDetectionThreshold = CGFloat(t.side) * 0.4 // so that a fast throw does not skip through a wall
        if t.picture != nil { b.angularVelocityFactor = SCNVector3(0, 1, 0) } // a cut-out stays upright
        b.contactTestBitMask = Things.loose | Surfaces.category
        if t.kind == .balloon { b.isAffectedByGravity = false; b.damping = 0.6; b.mass = 0.05 }
        t.node.physicsBody = b; t.asleep = 0
    }

    // MARK: choosing

    private func nearest(from o: V3, _ d: V3, slack: Float) -> Thing? {
        var best: (Thing, Float)?
        for t in all {
            let p = t.node.presentation.simdWorldPosition, far = max(0.1, simd_distance(p, o)), size = atan(t.reach * 0.8 / far), a = angle(p - o, d)
            guard a < size + slack else { continue }
            let score = max(0, a - size) * 10 + far * 0.1 // on the line first, then the closest
            if best == nil || score < best!.1 { best = (t, score) }
        }
        return best?.0
    }

    func point(from o: V3, _ d: V3?, slack: Float) {
        let t = held == nil ? d.flatMap { nearest(from: o, $0, slack: slack) } : nil
        guard t !== hover else { return }
        let old = hover; hover = t; if let old { tint(old) }; if let t { tint(t) }
    }

    func select(_ t: Thing?) { let old = selected; selected = t; if let old { tint(old) }; if let t { tint(t) } }

    func take(from o: V3, _ d: V3, slack: Float, hand: Float?) -> Bool {
        guard let t = nearest(from: o, d, slack: slack) else { return false }
        t.node.simdTransform = t.node.presentation.simdTransform
        held = t; hover = nil; start = d; handStart = hand; moved = false
        distance = max(0.2, simd_distance(t.node.simdPosition, o)); offset = t.node.simdPosition - (o + d * distance)
        last = t.node.simdPosition; speed = V3(); turnAt = nil; pair = nil
        body(t, .kinematic); tint(t); return true
    }

    // MARK: holding

    private func ray(_ a: V3, _ b: V3) -> SCNHitTestResult? {
        world.rayTestWithSegment(from: SCNVector3(a), to: SCNVector3(b), options: [.collisionBitMask: Things.loose | Surfaces.category, .searchMode: SCNPhysicsWorld.TestSearchMode.closest]).first
    }

    /// `hand` is how far the holding hand is from the head; nil for a finger on the screen, which slides things along surfaces.
    /// `roll` turns the thing with the hand, and `span` is the line between two hands or fingers.
    func move(from o: V3, _ d: V3, hand: Float?, floor: Float, roll: (Float, V3)?, span: V3?, dt: Float) {
        guard let t = held else { return }
        if !moved { if angle(d, start) < 0.025, span == nil { return }; moved = true }
        if let s = span, simd_length(s) > 0.02 { resize(t, s) } else { pair = nil; if let r = roll { turn(t, r) } }

        offset *= exp(-dt * 3)
        var p = o + d * distance + offset
        if hand == nil, span == nil, let hit = ray(o, o + d * 5) {
            let at = V3(hit.worldCoordinates.x, hit.worldCoordinates.y, hit.worldCoordinates.z), n = V3(hit.worldNormal.x, hit.worldNormal.y, hit.worldNormal.z)
            p = n.y > 0.6 ? at + V3(0, t.drop + 0.004, 0) : at + n * (t.reach * 0.75)
            distance = max(0.2, simd_distance(p, o)); offset = V3()
        } else {
            // Stretching the arm sends it further away than the arm itself goes.
            if let hand, let h0 = handStart, h0 > 0.05 { p = o + d * min(6, distance * pow(max(0.4, hand / h0), 1.7)) + offset }
            let way = p - o, far = simd_length(way)
            if far > 0.1, let hit = ray(o, p) {
                let at = V3(hit.worldCoordinates.x, hit.worldCoordinates.y, hit.worldCoordinates.z)
                p = o + way / far * max(0.15, simd_distance(at, o) - 0.01)
            }
            if let below = ray(p + V3(0, 0.02, 0), p - V3(0, t.drop, 0)) { p.y = below.worldCoordinates.y + t.drop + 0.004 }
        }
        p.y = max(p.y, floor + t.drop)
        t.node.simdPosition = mix3(t.node.simdPosition, p, 1 - exp(-dt * 20))
        speed = mix3(speed, (t.node.simdPosition - last) / max(dt, 0.004), 0.3); last = t.node.simdPosition
    }

    private func resize(_ t: Thing, _ s: V3) {
        turnAt = nil
        guard let f = pair else { pair = (s, t.side, t.node.simdOrientation); return }
        let side = max(0.06, min(1.2, f.1 * simd_length(s) / simd_length(f.0)))
        if abs(side - t.side) > 0.002 { t.side = side; build(t); body(t, .kinematic) }
        let a = simd_normalize(f.0), b = simd_normalize(s)
        if t.picture == nil, simd_dot(a, b) > -0.99 { t.node.simdOrientation = simd_normalize(simd_quatf(from: a, to: b) * f.2) }
    }

    private func turn(_ t: Thing, _ r: (Float, V3)) {
        guard t.picture == nil else { return }
        guard let s = turnAt else { turnAt = (r.0, t.node.simdOrientation); return }
        t.node.simdOrientation = simd_slerp(t.node.simdOrientation, simd_quatf(angle: wrap(r.0 - s.0), axis: r.1) * s.1, 0.25)
    }

    /// Lets go. True when it was only touched, not carried, which means it was chosen.
    @discardableResult
    func drop() -> Bool {
        guard let t = held else { return false }
        held = nil; pair = nil; body(t, t.fixed ? .static : .dynamic)
        if !moved { select(selected === t ? nil : t); tint(t); return true }
        let v = simd_length(speed)
        // A slow release is meant as putting it down, so it does not slide.
        if !t.fixed { t.node.physicsBody?.velocity = SCNVector3(v < 0.25 ? V3() : v > 5 ? speed / v * 5 : speed) }
        tint(t); return false
    }

    // MARK: changing the chosen one

    func colour(_ c: Int) { if let t = selected, t.picture == nil { t.ink = c; tint(t) } }
    func polish() { if let t = selected, t.picture == nil { t.finish = (t.finish + 1) % Things.finishes.count; finish(t); tint(t) } }
    func grow(_ k: Float) { if let t = selected { settle(t); t.side = max(0.06, min(1.2, t.side * k)); build(t); body(t, t.fixed ? .static : .dynamic) } }
    func fix() { if let t = selected { settle(t); t.fixed.toggle(); body(t, t.fixed ? .static : .dynamic) } }
    func erase() { if let t = selected { remove(t) } }
    func stand() { if let t = selected { settle(t); let y = yawOf(t.node.simdTransform.forward); t.node.simdOrientation = simd_quatf(angle: y, axis: V3(0, 1, 0)); t.node.simdPosition.y += 0.05; body(t, t.fixed ? .static : .dynamic) } }

    func copy() {
        guard let t = selected else { return }
        settle(t); let p = t.node.simdPosition + V3(0, t.size.y + 0.06, 0), y = yawOf(t.node.simdTransform.forward)
        if let k = t.kind { add(k, at: p, yaw: y, ink: t.ink, side: t.side, finish: t.finish) } else if let i = t.picture { add(cutout: i, size: SIMD2(t.size.x, t.size.y), at: p, yaw: y) }
    }

    /// Takes over the place that gravity gave it, before its body is replaced.
    private func settle(_ t: Thing) { t.node.simdTransform = t.node.presentation.simdTransform }

    func step(floor: Float, dt: Float) {
        for t in all {
            let p = t.node.presentation.simdWorldPosition
            if p.y < floor - 1.5, t !== held { t.node.simdPosition = V3(p.x, floor + 0.4, p.z); body(t, .dynamic) }
            if t.kind == .balloon, t !== held, !t.fixed { // floats up to about the height of a face, then hangs there
                t.node.physicsBody?.applyForce(SCNVector3(0, max(-0.1, min(0.06, (floor + 1.7 - p.y) * 0.06)), 0), asImpulse: false)
            }
            let hit = world.rayTestWithSegment(from: SCNVector3(p), to: SCNVector3(p - V3(0, 3, 0)), options: [.collisionBitMask: Surfaces.category, .searchMode: SCNPhysicsWorld.TestSearchMode.closest]).first
            let y = hit.map { Float($0.worldCoordinates.y) } ?? floor
            if t.asleep > 0 {
                t.asleep -= dt
                if t.asleep <= 0 || t.kind == .balloon || p.y - y < t.drop + 0.06 { body(t, .dynamic) }
            }
            t.shade.simdPosition = V3(p.x, y + 0.004, p.z); t.shade.simdScale = V3(repeating: max(t.size.x, t.size.z))
            t.shade.opacity = CGFloat(max(0.12, min(1, 1 - (p.y - y - t.size.y / 2) * 1.3)))
        }
    }

    /// Fingers that touch a loose thing nudge it along.
    func push(_ tips: [V3]) {
        for t in all where t !== held && !t.fixed {
            let c = t.node.presentation.simdWorldPosition
            guard let b = t.node.physicsBody, let tip = tips.first(where: { simd_distance($0, c) < t.reach * 0.7 }) else { continue }
            var way = c - tip; way.y *= 0.3
            guard simd_length(way) > 0.001 else { continue }
            way = simd_normalize(way); let v = V3(b.velocity.x, b.velocity.y, b.velocity.z)
            if simd_dot(v, way) < 0.6 { b.applyForce(SCNVector3(way * Float(b.mass) * 0.25), asImpulse: true) }
        }
    }

    func knocks() -> [(Int, V3, Float)] { bumps.take().map { (Int($0.name) ?? 300, $0.at, $0.force) } }

    // MARK: keeping

    var kept: [Room.Object] {
        all.filter { $0 !== held }.map { t in
            let m = t.node.presentation.simdWorldTransform
            return Room.Object(kind: t.kind?.rawValue, form: [t.form.x, t.form.y, t.form.z], side: t.side, ink: t.ink, finish: t.finish, fixed: t.fixed, place: m.list, picture: t.picture?.pngData())
        }
    }

    func restore(_ list: [Room.Object]) {
        clear()
        for o in list {
            guard let m = M4(list: o.place), o.form.count == 3 else { continue }
            let kind = o.kind.flatMap(Kind.init(rawValue:)), picture = o.picture.flatMap { UIImage(data: $0) }
            guard kind != nil || picture != nil else { continue }
            let t = Thing(kind: kind, picture: picture, form: V3(o.form[0], o.form[1], o.form[2]), side: o.side, ink: o.ink, shade: shadow())
            t.finish = max(0, min(2, o.finish)); t.fixed = o.fixed
            place(t, m.origin, 0); t.node.simdTransform = m; body(t, .static)
            if !t.fixed { t.asleep = 15 } // waits for the table under it to be found again, so that it does not fall through
        }
    }
}
