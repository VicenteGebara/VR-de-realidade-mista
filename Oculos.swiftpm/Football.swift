import SceneKit
import UIKit

/// A player made of simple solids, one unit tall.
final class Figure {
    let node = SCNNode()
    private let tilt = SCNNode(), legs: [SCNNode], arms: [SCNNode], shade: SCNNode
    private var stride: Float = 0, turn: Float

    init(shirt: Int, facing: Float) {
        turn = facing
        func part(_ g: SCNGeometry, _ c: Int, _ p: V3, _ to: SCNNode) { g.firstMaterial = Shapes.paint(Ink.hex(c), lit: true, glow: 0.12); let n = SCNNode(geometry: g); n.simdPosition = p; to.addChildNode(n) }
        let body = tilt, skin = 0xd9a27c, dark = 0x1f1b2a
        part(SCNCapsule(capRadius: 0.098, height: 0.36), shirt, V3(0, 0.66, 0), body)
        part(SCNSphere(radius: 0.075), skin, V3(0, 0.92, 0), body)
        part(SCNCapsule(capRadius: 0.09, height: 0.2), dark, V3(0, 0.49, 0), body)
        legs = [-1, 1].map { (s: Float) -> SCNNode in
            let hip = SCNNode(); hip.simdPosition = V3(s * 0.052, 0.47, 0)
            part(SCNCapsule(capRadius: 0.042, height: 0.42), skin, V3(0, -0.22, 0), hip)
            part(SCNCapsule(capRadius: 0.045, height: 0.2), shirt, V3(0, -0.33, 0), hip)
            part(SCNBox(width: 0.075, height: 0.05, length: 0.16, chamferRadius: 0.02), 0xf2f0f6, V3(0, -0.445, -0.035), hip)
            body.addChildNode(hip); return hip
        }
        arms = [-1, 1].map { (s: Float) -> SCNNode in
            let joint = SCNNode(); joint.simdPosition = V3(s * 0.115, 0.79, 0)
            part(SCNCapsule(capRadius: 0.032, height: 0.33), shirt, V3(s * 0.02, -0.15, 0), joint)
            part(SCNSphere(radius: 0.036), skin, V3(s * 0.025, -0.33, 0), joint)
            body.addChildNode(joint); return joint
        }
        let g = SCNPlane(width: 0.62, height: 0.62), m = Shapes.paint(.white)
        m.diffuse.contents = Shapes.blob; m.blendMode = .alpha; m.writesToDepthBuffer = false; g.firstMaterial = m
        shade = SCNNode(geometry: g); shade.simdEulerAngles.x = -.pi / 2; shade.simdPosition.y = 0.006; shade.renderingOrder = -5
        node.addChildNode(tilt); node.addChildNode(shade)
    }

    func show(_ p: Match.Player, look: V3, dt: Float, keeper: Bool) {
        node.simdPosition = p.at
        let v = simd_length(p.speed), to = !keeper && v > 0.25 ? p.speed : look - p.at
        turn += wrap(yawOf(to) - turn) * min(1, dt * 8); tilt.simdOrientation = simd_quatf(angle: turn, axis: V3(0, 1, 0)) * simd_quatf(angle: keeper ? leaning(p) : 0, axis: V3(0, 0, 1))
        stride += v * dt * 7
        let swing = sin(stride) * min(0.75, v * 0.7), kick = p.kick * 1.1
        legs[0].simdEulerAngles.x = -swing; legs[1].simdEulerAngles.x = swing + kick
        for (i, a) in arms.enumerated() {
            let s: Float = i == 0 ? -1 : 1
            a.simdEulerAngles = keeper ? V3(0.3, 0, s * (0.75 + abs(p.dive) * 1.7)) : V3(s * -swing, 0, s * 0.18)
        }
    }

    /// Leans the way it dives, seen from the pitch. A keeper that faces the other way leans the other way round.
    private func leaning(_ p: Match.Player) -> Float { -p.dive * 0.95 * (cos(turn) < 0 ? -1 : 1) }
}

/// The pitch in the room, with the match that is played on it.
final class Football {
    let node = SCNNode()
    private(set) var match = Match(.small, .easy), paused = false
    private let pitch = SCNNode(), ball = SCNNode(), shade = SCNNode(), spots = [SCNNode(), SCNNode()], hides = [SCNNode(), SCNNode()], prints = SCNNode()
    private let mate = Figure(shirt: 0xa98bff, facing: .pi), target = SCNNode(), cones = (0..<4).map { _ in SCNNode() }
    private let rival = Figure(shirt: 0xff4d8d, facing: .pi), keepers = [Figure(shirt: 0xffa01e, facing: .pi), Figure(shirt: 0xa98bff, facing: 0)]
    private var yaw: Float = 0, centre = V3()
    var running: Bool { match.state != .idle && match.state != .end }

    init() {
        let g = SCNSphere(radius: CGFloat(Match.radius)); g.segmentCount = 36; g.firstMaterial = Shapes.paint(.white, lit: true); g.firstMaterial?.diffuse.contents = Football.leather
        ball.geometry = g
        let s = SCNPlane(width: 0.34, height: 0.34), m = Shapes.paint(.white); m.diffuse.contents = Shapes.blob; m.blendMode = .alpha; m.writesToDepthBuffer = false; s.firstMaterial = m
        shade.geometry = s; shade.simdEulerAngles.x = -.pi / 2; shade.renderingOrder = -4
        for n in [pitch, ball, shade, rival.node, mate.node, target] + cones + keepers.map(\.node) { node.addChildNode(n) }
        let unseen = SCNMaterial(); unseen.lightingModel = .constant; unseen.colorBufferWriteMask = []
        for i in 0..<2 {
            let ring = SCNTorus(ringRadius: 0.085, pipeRadius: 0.005); ring.firstMaterial = Shapes.paint(Ink.lilac, alpha: 0.9); spots[i].geometry = ring; spots[i].isHidden = true; prints.addChildNode(spots[i])
            // An unseen shoe, so that the ball goes behind the real one.
            let shoe = SCNCapsule(capRadius: 0.045, height: 0.27); shoe.firstMaterial = unseen; hides[i].geometry = shoe; hides[i].renderingOrder = -20; hides[i].isHidden = true; prints.addChildNode(hides[i])
        }
        for (i, c) in cones.enumerated() { // the gate to pass now, then the one after it
            let k = SCNCone(topRadius: 0.012, bottomRadius: 0.055, height: 0.2); k.firstMaterial = i < 2 ? Shapes.paint(Ink.hex(0xff8a1e), lit: true, glow: 0.6) : Shapes.paint(Ink.hex(0x7a5a3a), lit: true); c.geometry = k
        }
        node.isHidden = true
    }

    /// Feet and marks are placed in the room, not on the pitch.
    var ground: SCNNode { prints }

    func place(_ head: M4, floor: Float) {
        let way = FeetTracker.ahead(head); yaw = yawOf(way); centre = V3(head.origin.x, floor, head.origin.z) + way * 0.9
        node.simdPosition = centre; node.simdOrientation = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
    }

    func start(_ size: Match.Size, _ level: Match.Level, _ drill: Match.Drill?, head: M4, floor: Float) {
        match = Match(size, level, drill); draw(); place(head, floor: floor); match.start(); paused = false
    }
    func pause() { if running { paused = true } }
    func resume() { paused = false }
    func leave() { match = Match(match.size, match.level, match.drill); paused = false; hideFeet() }
    func hideFeet() { (spots + hides).forEach { $0.isHidden = true } }

    func local(_ p: V3) -> V3 { let d = p - centre; return V3(d.x * cos(yaw) - d.z * sin(yaw), d.y, d.x * sin(yaw) + d.z * cos(yaw)) }
    func world(_ p: V3) -> V3 { centre + V3(p.x * cos(yaw) + p.z * sin(yaw), p.y, -p.x * sin(yaw) + p.z * cos(yaw)) }
    /// Above the goal to attack.
    var boardPlace: V3 { world(V3(0, match.size.goal.y + 0.45, -match.halfLong - 0.2)) }

    /// `finger` is a place on the floor under the finger on the screen, which counts as a foot.
    func step(_ dt: Float, head: M4, floor: Float, feet: [Foot], swings: [FeetTracker.Swing], finger: Foot?, sound: (Match.Event, V3) -> Void) {
        node.isHidden = !running
        centre.y += (floor - centre.y) * min(1, dt * 4); node.simdPosition = centre
        show(feet, floor)
        guard running, !paused else { return }
        for s in swings { match.swing(from: (local(s.from.toe), local(s.from.heel)), to: (local(s.to.toe), local(s.to.heel)), speed: turned(s.to.speed)) }
        for f in feet where simd_length(f.speed) < 0.5 { match.touch(local(f.toe), local(f.heel), V3()) }
        if let f = finger { let b = local(f.toe), a = b - turned(f.speed) * dt; match.swing(from: (a, a), to: (b, b), speed: turned(f.speed)) }
        let was = match.ball
        match.step(dt, me: local(head.origin))
        for e in match.take() { sound(e, world(match.ball)) }
        let p = match.ball, d = V3(p.x - was.x, 0, p.z - was.z), l = simd_length(d)
        ball.simdPosition = p; shade.simdPosition = V3(p.x, 0.008, p.z); shade.opacity = CGFloat(max(0.2, 1 - p.y))
        if l > 0.0001, l < 1 { ball.simdOrientation = simd_normalize(simd_quatf(angle: l / Match.radius, axis: simd_normalize(simd_cross(V3(0, 1, 0), d))) * ball.simdOrientation) }
        (match.drill == .pass ? mate : rival).show(match.rival, look: p, dt: dt, keeper: false)
        if match.drill == .aim { target.simdPosition = match.target }
        for (i, c) in cones.enumerated() {
            let g = match.gate + i / 2; c.isHidden = g >= match.gates.count
            if !c.isHidden { let q = match.gates[g]; c.simdPosition = q.at + V3(i % 2 == 0 ? -q.half : q.half, 0.1, 0) }
        }
        for i in 0..<2 { keepers[i].show(match.keepers[i], look: V3(p.x, 0, p.z), dt: dt, keeper: true) }
    }

    private func turned(_ v: V3) -> V3 { V3(v.x * cos(yaw) - v.z * sin(yaw), v.y, v.x * sin(yaw) + v.z * cos(yaw)) }

    private func show(_ feet: [Foot], _ floor: Float) {
        for i in 0..<2 {
            spots[i].isHidden = i >= feet.count; hides[i].isHidden = i >= feet.count
            guard i < feet.count else { continue }
            let f = feet[i], mid = (f.toe + f.heel) / 2, d = f.heel - f.toe
            spots[i].simdPosition = V3(f.toe.x, floor + 0.01, f.toe.z); hides[i].simdPosition = V3(mid.x, floor + 0.05, mid.z)
            if simd_length(d) > 0.01 { hides[i].simdOrientation = simd_quatf(from: V3(0, 1, 0), to: simd_normalize(d)) }
        }
    }

    private func draw() {
        pitch.childNodes.forEach { $0.removeFromParentNode() }
        let l = match.halfLong, w = match.halfWide, y: Float = 0.006
        func line(_ p: [V3], _ r: Float, _ c: Int, closed: Bool = false) { if let g = Shapes.tube(p, r, sides: 6, closed: closed) { g.firstMaterial = Shapes.paint(Ink.hex(c)); pitch.addChildNode(SCNNode(geometry: g)) } }
        line([V3(-w, y, -l), V3(w, y, -l), V3(w, y, l), V3(-w, y, l)], 0.008, 0xc4a7ff, closed: true); line([V3(-w, y, 0), V3(w, y, 0)], 0.005, 0xc4a7ff)
        let round = (0..<40).map { i -> V3 in let a = Float(i) / 40 * 2 * .pi; return V3(cos(a) * w * 0.35, y, sin(a) * w * 0.35) }; line(round, 0.005, 0xc4a7ff, closed: true)
        let d = match.drill
        if d?.shoots ?? true { goal(-1) }; if d == nil { goal(1) }
        for k in keepers + [rival, mate] { k.node.simdScale = V3(repeating: match.size.tall) }
        rival.node.isHidden = d != nil; mate.node.isHidden = d != .pass; keepers[0].node.isHidden = d != nil && d != .keeper; keepers[1].node.isHidden = d != nil
        target.isHidden = d != .aim; let r = CGFloat(match.targetSize)
        let ring = SCNTorus(ringRadius: r, pipeRadius: 0.018); ring.firstMaterial = Shapes.paint(Ink.hex(0xffe52e), lit: true, glow: 0.7); target.geometry = ring
        target.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
    }

    private func goal(_ e: Float) {
        let g = match.size.goal, x = g.x / 2, z = e * match.halfLong, back = z + e * 0.42
        if let f = Shapes.tube([V3(-x, 0, z), V3(-x, g.y, z), V3(x, g.y, z), V3(x, 0, z)], 0.022, sides: 10) { f.firstMaterial = Shapes.paint(.white, lit: true, glow: 0.35); pitch.addChildNode(SCNNode(geometry: f)) }
        // The net slopes from the bar to the floor behind.
        var v: [V3] = []
        for i in 0...12 { let a = -x + g.x * Float(i) / 12; v += [V3(a, g.y, z), V3(a, 0, back)] }
        for i in 0...8 { let t = Float(i) / 8, h = g.y * (1 - t), q = z + (back - z) * t; v += [V3(-x, h, q), V3(x, h, q)] }
        for s: Float in [-x, x] { for i in 1...5 { let t = Float(i) / 6; v += [V3(s, 0, z + (back - z) * t), V3(s, g.y * (1 - t), z + (back - z) * t)] } }
        let net = Shapes.mesh(v, (0..<Int32(v.count)).map { $0 }, .line); net.firstMaterial = Shapes.paint(Ink.hex(0xd8d2e6)); pitch.addChildNode(SCNNode(geometry: net))
    }

    /// Two shoe prints on the floor.
    static func outline(_ p: V3, _ way: V3) -> SCNNode {
        let side = V3(-way.z, 0, way.x)
        let pts = (0..<32).map { i -> V3 in let a = Float(i) / 32 * 2 * .pi; return p + side * (cos(a) * 0.055) + way * (sin(a) * 0.15) + V3(0, 0.01, 0) }
        let g = Shapes.tube(pts, 0.006, sides: 6, closed: true); g?.firstMaterial = Shapes.paint(Ink.lilac); return SCNNode(geometry: g)
    }

    /// White with twelve dark patches.
    private static let leather: UIImage = {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 512), format: f).image { c in
            UIColor(white: 0.96, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 512)); Ink.hex(0x241a38).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 1024, height: 58)); c.fill(CGRect(x: 0, y: 454, width: 1024, height: 58))
            let w: CGFloat = 130, h: CGFloat = 116 // wider than tall, because the map is squeezed away from its middle
            for i in 0..<6 {
                let x = CGFloat(i) * 204.8
                c.cgContext.fillEllipse(in: CGRect(x: x - w / 2, y: 180 - h / 2, width: w, height: h)); c.cgContext.fillEllipse(in: CGRect(x: x - 102.4 - w / 2, y: 332 - h / 2, width: w, height: h))
            }
        }
    }()
}
