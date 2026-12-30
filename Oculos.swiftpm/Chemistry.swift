import SceneKit
import UIKit

/// Atoms that float in front of the person and hold on to each other when they touch.
@MainActor
final class Chemistry {
    enum Event { case joined, made(Known, String), full }

    @MainActor private final class Ball {
        let node: SCNNode, letter: SCNNode, kind: Element
        var at: V3, zoom: Float = 1
        var radius: Float { kind.radius * zoom }
        init(_ e: Element, _ p: V3) {
            kind = e; at = p
            let g = SCNSphere(radius: CGFloat(e.radius)); g.segmentCount = 32; let m = Shapes.paint(Ink.hex(e.colour), lit: true, glow: 0.12)
            m.lightingModel = .physicallyBased; m.metalness.contents = NSNumber(value: 0.05); m.roughness.contents = NSNumber(value: 0.3); g.firstMaterial = m
            node = SCNNode(geometry: g)
            let s = CGFloat(e.radius) * 1.35, p = SCNPlane(width: s, height: s), t = Shapes.paint(.white)
            t.diffuse.contents = Chemistry.letter(e); t.blendMode = .alpha; t.writesToDepthBuffer = false; p.firstMaterial = t
            letter = SCNNode(geometry: p); letter.renderingOrder = 20
        }
    }

    @MainActor private final class Group {
        var m: Molecule, balls: [Ball], rods: [[SCNNode]] = [], shape: [V3], at: V3, turn: simd_quatf
        var known: Known?, label: Panel?, zoom: Float = 1, spins = false, coming: Float = 0
        init(_ m: Molecule, _ balls: [Ball], at: V3, turn: simd_quatf) { self.m = m; self.balls = balls; self.at = at; self.turn = turn; shape = m.shape()
            // Large molecules are drawn smaller, so that they fit in front of the person.
            if m.ready != nil { zoom = min(1, 0.34 / max(0.01, shape.map { simd_length($0) }.max() ?? 0.01)) }
        }
        var size: Float { (shape.map { simd_length($0) }.max() ?? 0) * zoom }
        func place(_ i: Int) -> V3 { at + turn.act(shape[i]) * zoom }
    }

    let node = SCNNode()
    private var groups: [Group] = [], held: Group?, chosen: Group?, grip = 0
    private var distance: Float = 0.8, offset = V3(), start = V3(), handStart: Float?, moved = false, rollAt: Float?, calm: Float = 0, fullAt: Float = 0, clock: Float = 0
    var holding: Bool { held != nil }
    var isEmpty: Bool { groups.isEmpty }
    var canSplit: Bool { (chosen ?? newest).map { $0.balls.count > 1 } ?? false }
    private weak var newest: Group?, shown: Group?
    private var heldFor: Float = 0

    /// What the board tells about the molecule at hand.
    var story: (title: String, formula: String, text: String)? {
        guard let g = held ?? chosen ?? newest, g.balls.count > 1 else { return nil }
        if let k = g.known { return (k.name, k.formula, "Toque nela para ver a ficha.") }
        if g.m.missing == 0 { return ("Fora da minha lista", g.m.formula, "Todas as ligações estão completas, mas não sei dizer se ela existe.") }
        return ("Incompleta", g.m.formula, g.m.missing == 1 ? "Falta 1 ligação." : "Faltam \(g.m.missing) ligações.")
    }

    /// The card about what was touched last.
    var card: (title: String, formula: String, rows: [(String, String)], text: String)? {
        guard let g = chosen else { return nil }
        if g.balls.count == 1 {
            let e = g.balls[0].kind, n = e.hands
            return (e.name, e.symbol, [("Número atômico", "\(e.number)"), ("Massa atômica", "\(e.mass)".replacingOccurrences(of: ".", with: ",")), ("Ligações aqui", "\(n)")], e.fact)
        }
        if let k = g.known { return (k.name, k.formula, k.facts, k.fact) }
        let done = g.m.missing == 0
        return (done ? "Fora da minha lista" : "Incompleta", g.m.formula, [("Átomos", "\(g.balls.count)"), ("Ligações que faltam", "\(g.m.missing)")], done ? "Todas as ligações estão completas, mas não sei dizer se ela existe." : "Junte mais átomos até não faltar nenhuma ligação.")
    }
    var hasCard: Bool { chosen != nil }
    func closeCard() { chosen = nil }
    func openCard() -> Bool { guard let g = newest else { return false }; chosen = g; return true }

    // MARK: making

    /// The atoms come from all around and find their places in front of the person.
    func assemble(_ k: Known, head: M4) {
        held = nil; chosen = nil
        // The last one from the catalogue leaves, unless it was taken up in the meantime.
        if let old = groups.firstIndex(where: { $0.spins }) { remove(groups[old]); groups.remove(at: old) }
        let m = k.build(), yaw = yawOf(head.forward), p = around(head.origin, yaw: yaw - 0.1, pitch: -0.04, 0.95)
        let balls = m.atoms.map { e -> Ball in
            let b = Ball(e, around(p, yaw: .random(in: 0...6.28), pitch: .random(in: -1...1), .random(in: 0.5...0.9))); node.addChildNode(b.node); node.addChildNode(b.letter); return b
        }
        let g = Group(m, balls, at: p, turn: simd_quatf(angle: yaw, axis: V3(0, 1, 0)))
        balls.forEach { $0.zoom = m.ready == nil ? 1 : g.zoom * 0.8; $0.node.simdScale = V3(repeating: $0.zoom); $0.letter.simdScale = V3(repeating: $0.zoom) }
        g.spins = true; g.coming = 1.6
        // Makes room for it.
        let side = V3(cos(yaw), 0, -sin(yaw)), room = g.size + 0.16
        for other in groups {
            let d = other.at - p, l = simd_length(d); guard l < room + other.size else { continue }
            other.at += (simd_dot(d, side) < 0 ? -side : side) * (room + other.size - l)
        }
        groups.append(g); newest = g; build(g)
    }

    func restart(head: M4, floor: Float) {
        clear()
        let set: [Element] = [.h, .h, .h, .h, .c, .o, .o, .n, .h, .h, .cl, .na], yaw = yawOf(head.forward)
        for (i, e) in set.enumerated() {
            // A little to the right, because the board hangs on the left.
            let side = (Float(i % 4) - 1.5) * 0.18 + 0.12, up = 0.14 - Float(i / 4) * 0.18
            groups.append(make(e, around(head.origin, yaw: yaw - side, pitch: up, 0.85)))
        }
    }

    func clear() { groups.forEach(remove); groups = []; held = nil; chosen = nil; newest = nil }

    func add(_ e: Element, head: M4) {
        guard groups.reduce(0, { $0 + $1.balls.count }) < 120 else { return }
        let yaw = yawOf(head.forward)
        // Looks for an empty spot.
        for _ in 0..<12 {
            let p = around(head.origin, yaw: yaw + .random(in: -0.42...0.12), pitch: .random(in: -0.25...0.2), .random(in: 0.75...0.9))
            if groups.allSatisfy({ $0.balls.allSatisfy { simd_distance($0.at, p) > 0.14 } }) { groups.append(make(e, p)); return }
        }
        groups.append(make(e, around(head.origin, yaw: yaw + .random(in: -0.4...0.1), pitch: 0.3, .random(in: 0.7...0.9))))
    }

    private func make(_ e: Element, _ p: V3) -> Group {
        let b = Ball(e, p); node.addChildNode(b.node); node.addChildNode(b.letter)
        return Group(Molecule(e), [b], at: p, turn: simd_quatf(angle: .random(in: 0...6), axis: V3(0, 1, 0)))
    }

    private func remove(_ g: Group) {
        g.balls.forEach { $0.node.removeFromParentNode(); $0.letter.removeFromParentNode() }; g.rods.joined().forEach { $0.removeFromParentNode() }; g.label?.node.removeFromParentNode()
    }

    /// Back to loose atoms.
    func split() {
        guard let g = chosen ?? newest, g.balls.count > 1, let i = groups.firstIndex(where: { $0 === g }) else { return }
        held = nil; chosen = nil; newest = nil; groups.remove(at: i)
        g.rods.joined().forEach { $0.removeFromParentNode() }; g.label?.node.removeFromParentNode()
        for (k, b) in g.balls.enumerated() {
            let out = b.at - g.at, l = simd_length(out)
            b.zoom = 1; b.node.simdScale = V3(repeating: 1); b.letter.simdScale = V3(repeating: 1)
            groups.append(Group(Molecule(b.kind), [b], at: g.at + (l > 0.01 ? out / l : V3(0, 1, 0)) * (l / g.zoom * 1.3 + 0.08), turn: simd_quatf(angle: Float(k), axis: V3(0, 1, 0))))
        }
    }

    // MARK: holding

    private func nearest(from o: V3, _ d: V3, slack: Float) -> (Group, Int)? {
        var best: (Group, Int, Float)?
        for g in groups {
            for (i, b) in g.balls.enumerated() {
                let far = max(0.1, simd_distance(b.at, o)), size = atan(b.radius / far), a = angle(b.at - o, d)
                guard a < size + slack else { continue }
                let score = max(0, a - size) * 10 + far * 0.1
                if best == nil || score < best!.2 { best = (g, i, score) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    func take(from o: V3, _ d: V3, slack: Float, hand: Float?) -> Bool {
        guard let (g, i) = nearest(from: o, d, slack: slack) else { chosen = nil; return false }
        held = g; grip = i; heldFor = 0; g.coming = 0; start = d; handStart = hand; moved = false; rollAt = nil
        distance = max(0.25, simd_distance(g.balls[i].at, o)); offset = g.balls[i].at - (o + d * distance); return true
    }

    func move(from o: V3, _ d: V3, hand: Float?, roll: (Float, V3)?, dt: Float, tell: (Event, V3) -> Void) {
        guard let g = held else { return }
        // A quick tap may shake a little.
        heldFor += dt
        if !moved { if angle(d, start) < (heldFor < 0.35 ? 0.06 : 0.025) { return }; moved = true; g.spins = false }
        if let r = roll { if let was = rollAt { g.turn = simd_normalize(simd_quatf(angle: wrap(r.0 - was) * 0.8, axis: r.1) * g.turn) }; rollAt = r.0 }
        offset *= exp(-dt * 3)
        var far = distance
        if let hand, let h0 = handStart, h0 > 0.05 { far = max(0.25, min(2.5, distance * pow(max(0.4, hand / h0), 1.7))) }
        // Slides nearer or further to meet the atom that lies behind or in front, because depth is hard to judge.
        if let to = groups.filter({ $0 !== g }).flatMap(\.balls).filter({ angle($0.at - o, d) < 0.09 && abs(simd_distance($0.at, o) - far) < 0.7 }).min(by: { angle($0.at - o, d) < angle($1.at - o, d) }) {
            let want = simd_distance(to.at, o)
            if hand == nil { distance += (want - distance) * min(1, dt * 9); far = distance } else { far += (want - far) * 0.8 }
        }
        let p = o + d * far + offset
        g.at += p - g.place(grip); calm -= dt
        if calm <= 0 { meet(g, tell) }
    }

    private func meet(_ g: Group, _ tell: (Event, V3) -> Void) {
        var best: (Group, Int, Int, Float)?, blocked: V3?
        for other in groups where other !== g {
            guard simd_distance(other.at, g.at) < 1.2 else { continue }
            for i in g.balls.indices {
                let p = g.place(i)
                for j in other.balls.indices {
                    let gap = simd_distance(p, other.balls[j].at) - g.balls[i].radius - other.balls[j].radius
                    guard gap < 0.045 else { continue }
                    if Molecule.canJoin(g.m, i, other.m, j) { if best == nil || gap < best!.3 { best = (other, i, j, gap) } } else if gap < 0.005 { blocked = p }
                }
            }
        }
        guard let (other, i, j, _) = best else { if let blocked, clock > fullAt { fullAt = clock + 5; tell(.full, blocked) }; return }
        let hold = g.place(grip), n = g.balls.count, way = other.balls[j].at - g.place(i)
        g.m.join(i, other.m, j); g.balls += other.balls; g.shape = g.m.shape()
        g.rods.joined().forEach { $0.removeFromParentNode() }; other.rods.joined().forEach { $0.removeFromParentNode() }; other.label?.node.removeFromParentNode()
        groups.removeAll { $0 === other }; if chosen === other { chosen = nil }
        // Turned so that the new bond points the way the two atoms met.
        let a = simd_normalize(g.turn.act(g.shape[n + j] - g.shape[i])), b = simd_length(way) > 0.001 ? simd_normalize(way) : a
        if simd_dot(a, b) > -0.99 { g.turn = simd_normalize(simd_quatf(from: a, to: b) * g.turn) }
        g.at += hold - g.place(grip); calm = 0.6; newest = g; build(g); tell(.joined, g.place(i))
        if let k = g.known { tell(.made(k, g.m.code), g.at) }
    }

    /// True when it was only touched, which chooses it.
    @discardableResult
    func drop() -> Bool {
        guard let g = held else { return false }
        held = nil; if !moved { chosen = chosen === g ? nil : g }; return true
    }

    private func build(_ g: Group) {
        g.known = Known.find(g.m); g.rods = g.m.bonds.map { b in
            (0..<b.order).map { _ in
                let c = SCNCylinder(radius: CGFloat((b.order == 1 ? 0.011 : 0.007) * g.zoom), height: 1); c.radialSegmentCount = 14; c.firstMaterial = Shapes.paint(Ink.hex(0xc9c4d6), lit: true, glow: 0.1)
                let n = SCNNode(geometry: c); node.addChildNode(n); return n
            }
        }
        g.label?.node.removeFromParentNode(); g.label = nil
        for b in g.balls where g.balls.count > 40 { (b.node.geometry as? SCNSphere)?.segmentCount = 18 }
        guard let k = g.known else { return }
        let formula = k.formula
        let l = Panel(CGSize(width: 620, height: 130), width: 0.3, back: Ink.panel.withAlphaComponent(0.88), radius: 65, order: 95) { p in
            p.say(k.name, 310, 44, 40, .centre, bold: true, max: 560); p.say(formula, 310, 94, 34, .centre, Ink.lilac)
        }
        l.shown = true; node.addChildNode(l.node); g.label = l
    }

    func step(_ dt: Float, head: M4) {
        clock += dt
        for (k, g) in groups.enumerated() {
            g.coming = max(0, g.coming - dt)
            if g.spins, g !== held { g.turn = simd_normalize(simd_quatf(angle: dt * 0.45, axis: V3(0, 1, 0)) * g.turn) }
            // Slow at first, while the atoms come together.
            let pull: Float = g.coming > 0 ? 1.5 + (1.6 - g.coming) * 5 : g === held && g.balls.count == 1 ? 25 : 14
            let sway = g === held ? V3() : V3(0, sin(clock * 0.9 + Float(k) * 1.7) * 0.006, 0)
            for (i, b) in g.balls.enumerated() {
                b.at = mix3(b.at, g.place(i) + sway, 1 - exp(-dt * pull)); b.node.simdPosition = b.at
                let look = simd_normalize(head.origin - b.at); b.letter.simdPosition = b.at + look * (b.radius + 0.002); b.letter.simdOrientation = facing(from: b.at, to: head.origin)
                b.node.geometry?.firstMaterial?.emission.contents = g === held ? Ink.hex(0x35e0ee) : g === chosen ? Ink.lilac : Ink.hex(b.kind.colour)
                b.node.geometry?.firstMaterial?.emission.intensity = g === held || g === chosen ? 0.35 : 0.12
            }
            for (r, bond) in zip(g.rods, g.m.bonds) {
                let a = g.balls[bond.a].at, b = g.balls[bond.b].at, d = b - a
                var side = simd_cross(d, head.origin - a); side = simd_length(side) > 0.0001 ? simd_normalize(side) : V3(0, 1, 0)
                for (i, n) in r.enumerated() { let off = side * ((Float(i) - Float(r.count - 1) / 2) * 0.02 * g.zoom); HandView.lay(n, a + off, b + off); n.isHidden = simd_length(d) > 0.3 }
            }
            if let l = g.label {
                let top = g.balls.map { $0.at.y + $0.radius }.max() ?? g.at.y, p = V3(g.at.x, top + 0.06, g.at.z)
                l.node.simdPosition = p; l.node.simdOrientation = facing(from: p, to: head.origin); l.refresh()
            }
        }
    }

    private static var letters: [Element: UIImage] = [:]
    private static func letter(_ e: Element) -> UIImage {
        if let i = letters[e] { return i }
        let i = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { _ in
            let t = e.symbol as NSString, a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 74, weight: .medium), .foregroundColor: e == .h ? Ink.dark : UIColor.white]
            let s = t.size(withAttributes: a); t.draw(at: CGPoint(x: 64 - s.width / 2, y: 64 - s.height / 2), withAttributes: a)
        }
        letters[e] = i; return i
    }
}
