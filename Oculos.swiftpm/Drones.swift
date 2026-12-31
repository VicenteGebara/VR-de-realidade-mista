import AudioToolbox
import SceneKit
import UIKit
import simd

/// A game in the real room: machines come out of rings of light, and one shoots them, dodges and blocks.
@MainActor
final class Drones: World {
    private final class Drone { let node = SCNNode(), body = SCNNode(), eye: SCNMaterial; var home = V3(), t: Float = 0, life: Float, fire: Float, kind: Int, born: Float = 0, hurt: Float = 0, at = V3(); init(_ k: Int, _ e: SCNMaterial) { kind = k; eye = e; life = [2, 1, 6][k]; fire = .random(in: 2...4.5) } }
    private struct Shot { let node: SCNNode; var at: V3, v: V3, mine: Bool, left: Float }
    private struct Chip { let node: SCNNode; var v: V3, turn: V3, left: Float }
    private struct Ring { let node: SCNNode; var left: Float }
    private enum State { case ready, play, pause, over }
    private var state = State.ready, all: [Drone] = [], shots: [Shot] = [], chips: [Chip] = [], rings: [Ring] = [], wave = 0, score = 0, best = 0, lives = 5, spawn = 0, wait: Float = 0, cool: Float = 0, held = false, aim = V3(0, 0, -1), streak = 0, side = 0, flash: Float = 0, safe: Float = 0, clock: Float = 0
    private let glow = SCNNode(), veil = SCNNode(), shield = SCNNode()

    override var boards: [(Panel, Edge)] { [(startP, .centre), (barP, .low)] }
    override func enter() {
        best = UserDefaults.standard.integer(forKey: "drones"); let l = SCNLight(); l.type = .omni; l.intensity = 0; l.attenuationStartDistance = 0.2; l.attenuationEndDistance = 3; glow.light = l; node.addChildNode(glow)
        let p = SCNPlane(width: 1.4, height: 1.4), m = Shapes.paint(Ink.hex(0xff2a1e), alpha: 0); m.blendMode = .alpha; m.writesToDepthBuffer = false; m.readsFromDepthBuffer = false; p.firstMaterial = m; veil.geometry = p; veil.renderingOrder = 90; veil.castsShadow = false; node.addChildNode(veil)
        boardsNow(); if CommandLine.arguments.contains("-prova") { start() }
    }
    override func leave() { clear() }
    override func pause() { if state == .play { state = .pause; boardsNow() } }
    override func recentre() {}
    private func boardsNow() { startP.away = state == .play; barP.away = state != .play; host.dirty() }
    private func clear() { all.forEach { $0.node.removeFromParentNode() }; shots.forEach { $0.node.removeFromParentNode() }; chips.forEach { $0.node.removeFromParentNode() }; rings.forEach { $0.node.removeFromParentNode() }; all = []; shots = []; chips = []; rings = [] }
    private func start() { clear(); wave = 0; score = 0; lives = 5; streak = 0; spawn = 0; wait = 1; state = .play; flash = 0; safe = 0; boardsNow(); next() }
    private func next() { wave += 1; spawn = 2 + wave * 2; wait = 1.6; host.toast("Onda \(wave)", 2); host.dirty() }

    // MARK: building

    private static func model(_ k: Int) -> (SCNNode, SCNMaterial) {
        let n = SCNNode(), shell = Shapes.real(Ink.hex([0xd8dde4, 0xe08a2a, 0x6b2f8f][k]), metal: 0.7, rough: 0.25, clear: 1), dark = Shapes.real(Ink.hex(0x23262c), metal: 0.9, rough: 0.4), eye = Shapes.paint(Ink.hex(0xff4a2a)), s: Float = [1, 0.7, 1.7][k]
        func put(_ g: SCNGeometry?, _ m: SCNMaterial, _ p: V3 = V3(), _ q: simd_quatf? = nil) { g?.firstMaterial = m; let c = SCNNode(geometry: g); c.simdPosition = p; if let q { c.simdOrientation = q }; n.addChildNode(c) }
        put(Shapes.turned(Shapes.smooth([SIMD2(0.0001, -0.05), SIMD2(0.05, -0.045), SIMD2(0.092, -0.008), SIMD2(0.092, 0.012), SIMD2(0.055, 0.04), SIMD2(0.0001, 0.052)], 2), sides: 40), shell)
        put(SCNTorus(ringRadius: 0.094, pipeRadius: 0.006), dark); let lens = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0)); let c = SCNCylinder(radius: 0.034, height: 0.03); put(c, dark, V3(0, 0, 0.078), lens); let e = SCNSphere(radius: 0.024); e.segmentCount = 24; put(e, eye, V3(0, 0, 0.088))
        for i in 0..<4 { let a = Float(i) * .pi / 2 + .pi / 4, d = V3(cos(a), 0, sin(a)); let arm = SCNBox(width: 0.075, height: 0.01, length: 0.018, chamferRadius: 0.004); put(arm, dark, d * 0.115, simd_quatf(angle: -a, axis: V3(0, 1, 0))); let t = SCNTorus(ringRadius: 0.034, pipeRadius: 0.005); t.ringSegmentCount = 28; put(t, shell, d * 0.17); let f = SCNCylinder(radius: 0.03, height: 0.001); put(f, Shapes.paint(Ink.hex(0x8fd8ff), alpha: 0.28, add: true), d * 0.17) }
        n.simdScale = V3(repeating: s); return (n, eye)
    }

    private func bear() {
        let k = wave > 2 && spawn % 7 == 0 ? 2 : wave > 1 && spawn % 3 == 0 ? 1 : 0, (m, e) = Drones.model(k), d = Drone(k, e); d.body.addChildNode(m); d.node.addChildNode(d.body)
        // Within a bit more than half a turn ahead, and never behind a real wall.
        // The first ones come where the person is looking; later waves come from farther to the sides.
        let reach: Float = min(0.95, sight * 0.8 + Float(wave - 1) * 0.15), up = Float.random(in: -0.12...min(0.42, 0.2 + Float(wave) * 0.04)); let a = yawOf(head.forward) + .random(in: -reach...reach); let way = simd_normalize(V3(-sin(a), up, -cos(a))); var far = Float.random(in: 2...3.4); if let w = host.solid(head.origin, way) { far = min(far, max(1.1, w - 0.35)) }
        d.home = head.origin + way * far; d.home.y = max(floor + 0.5, d.home.y); d.at = d.home; d.node.simdPosition = d.home; d.node.simdScale = V3(repeating: 0.001); node.addChildNode(d.node); all.append(d)
        let r = SCNNode(geometry: SCNTorus(ringRadius: 0.24, pipeRadius: 0.007)); r.geometry?.firstMaterial = Shapes.paint(Ink.hex(0xb79cff), alpha: 0.95, add: true); r.castsShadow = false; r.simdPosition = d.home; r.simdOrientation = facing(from: d.home, to: head.origin) * simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0)); node.addChildNode(r); rings.append(Ring(node: r, left: 1.1)); host.knock(420, d.home, 0.5)
    }

    /// Half of what the person sees, sideways, in radians.
    private var sight: Float { stereo ? 0.6 : wide > 0 ? atan(wide) : 0.4 }
    /// A machine out of sight does not shoot.
    private func seen(_ d: Drone) -> Bool { let v = head.inverse.point(d.at); return v.z < 0 && abs(atan2(v.x, -v.z)) < sight }
    /// An arrow shows the way to the machines when none can be seen.
    private func lead() {
        var s = 0
        if state == .play, let d = all.first, !all.contains(where: { seen($0) }) { let v = head.inverse.point(d.at); s = v.x < 0 ? -1 : 1 }
        if s != side { side = s; barP.stale = true; host.dirty() }
    }

    private func shoot(_ from: V3, _ way: V3, mine: Bool) {
        let g = SCNCapsule(capRadius: mine ? 0.007 : 0.016, height: mine ? 0.13 : 0.034); g.firstMaterial = Shapes.paint(Ink.hex(mine ? 0x7df3ff : 0xff6a3a), alpha: 0.95, add: true); let n = SCNNode(geometry: g); n.castsShadow = false; n.simdPosition = from; n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: simd_normalize(way + V3(1e-5, 0, 0))); node.addChildNode(n)
        shots.append(Shot(node: n, at: from, v: way * (mine ? 11 : 1.7 + Float(wave) * 0.08), mine: mine, left: mine ? 0.9 : 4))
    }

    private func burst(_ p: V3, _ colour: Int, _ big: Bool) {
        let s = SCNParticleSystem(); s.birthRate = big ? 900 : 260; s.emissionDuration = 0.07; s.loops = false; s.particleLifeSpan = 0.55; s.particleLifeSpanVariation = 0.3; s.particleVelocity = big ? 2.2 : 1.1; s.particleVelocityVariation = 1.2; s.spreadingAngle = 180; s.particleSize = 0.006; s.particleSizeVariation = 0.004; s.particleColor = Ink.hex(colour); s.blendMode = .additive; s.isAffectedByGravity = true; s.stretchFactor = 0.03; s.emitterShape = SCNSphere(radius: 0.03)
        let n = SCNNode(); n.simdPosition = p; node.addChildNode(n); n.addParticleSystem(s); n.runAction(.sequence([.wait(duration: 1.2), .removeFromParentNode()])); glow.simdPosition = p; glow.light?.color = Ink.hex(colour); glow.light?.intensity = big ? 2600 : 900
        guard big else { return }
        for _ in 0..<9 { let q = CGFloat.random(in: 0.012...0.038), g = SCNBox(width: q, height: q * 0.4, length: q * 1.3, chamferRadius: q * 0.08); g.firstMaterial = Shapes.real(Ink.hex(Bool.random() ? 0xc8ced8 : 0x2c3038), metal: 0.8, rough: 0.35); let c = SCNNode(geometry: g); c.simdPosition = p; node.addChildNode(c); chips.append(Chip(node: c, v: V3(.random(in: -1.6...1.6), .random(in: 0.3...2.6), .random(in: -1.6...1.6)), turn: V3(.random(in: -9...9), .random(in: -9...9), .random(in: -9...9)), left: .random(in: 2.5...4))) }
    }

    // MARK: playing

    override func press(_ from: V3, _ g: Grip) -> Bool { held = true; aim = g.line; if state == .play { fire(from) }; return true }
    override func drag(_ from: V3, _ g: Grip, _ dt: Float) { aim = g.line }
    override func drop() { held = false }
    override func hover(_ from: V3, _ d: V3?) -> String? { if let d { aim = d; if state == .play, stereo, all.contains(where: { near($0, from, d) < 0.16 }), cool <= 0 { fire(from) } }; return nil }
    private func near(_ d: Drone, _ from: V3, _ way: V3) -> Float { let r = d.at - from, k = simd_dot(r, way); return k > 0 ? simd_length(r - way * k) : 9 }
    private func fire(_ from: V3) {
        guard cool <= 0 else { return }; cool = 0.2; var way = aim
        // A little help: a shot that would only just miss goes to the machine.
        if let t = all.min(by: { near($0, from, aim) < near($1, from, aim) }), near(t, from, aim) < 0.13 { way = simd_normalize(t.at - from) }
        shoot(from + way * 0.25 + head.direction(V3(0, -0.05, 0)), way, mine: true); host.knock(1400, from + way * 0.4, 0.25)
    }

    override func step(_ dt: Float) {
        glow.light?.intensity *= CGFloat(exp(-dt * 7)); flash = max(0, flash - dt * 0.35); safe = max(0, safe - dt); let red = flash; veil.geometry?.firstMaterial?.transparency = CGFloat(red); veil.isHidden = red <= 0; veil.simdTransform = head * M4.moved(V3(0, 0, -0.4))
        for i in chips.indices.reversed() { chips[i].left -= dt; chips[i].v.y -= 9.8 * dt; let n = chips[i].node; n.simdPosition += chips[i].v * dt; if n.simdPosition.y < floor + 0.01 { n.simdPosition.y = floor + 0.01; chips[i].v = V3(chips[i].v.x * 0.55, abs(chips[i].v.y) * 0.35, chips[i].v.z * 0.55); chips[i].turn *= 0.5 }; n.simdEulerAngles += chips[i].turn * dt; n.opacity = CGFloat(min(1, chips[i].left)); if chips[i].left < 0 { n.removeFromParentNode(); chips.remove(at: i) } }
        for i in rings.indices.reversed() { rings[i].left -= dt; let k = rings[i].left / 1.1; rings[i].node.simdScale = V3(repeating: max(0.01, sin(max(0, min(1, k)) * .pi) * 1.15)); if k < 0 { rings[i].node.removeFromParentNode(); rings.remove(at: i) } }
        guard state == .play else { return }; clock += dt; cool -= dt; wait -= dt; if held { fire(head.origin) }
        if spawn > 0, wait <= 0, all.count < 3 + wave / 2 { spawn -= 1; wait = max(0.5, 1.7 - Float(wave) * 0.1); bear() }; if spawn == 0, all.isEmpty { score += wave * 50; next() }
        lead()
        for d in all {
            d.t += dt; d.born = min(1, d.born + dt * 2.2); d.hurt = max(0, d.hurt - dt * 6); let q = d.t * [0.7, 1.5, 0.35][d.kind]; let to = d.home - head.origin, side = simd_normalize(simd_cross(to, V3(0, 1, 0)))
            d.at = d.home + side * (sin(q) * 0.5) + V3(0, sin(q * 1.7) * 0.16, 0) - simd_normalize(to) * min(0.7, d.t * 0.03); d.node.simdPosition = d.at; d.node.simdScale = V3(repeating: d.born); let face = facing(from: d.at, to: head.origin); d.node.simdOrientation = simd_slerp(d.node.simdOrientation, face, 1 - exp(-dt * 6)); d.body.simdOrientation = simd_quatf(angle: -cos(q) * 0.3, axis: V3(0, 0, 1)); d.body.simdPosition = V3(0, 0, -0.06 * d.hurt)
            d.fire -= dt; d.eye.diffuse.contents = d.hurt > 0.2 ? UIColor.white : Ink.hex(d.fire < 0.6 ? 0xffe08a : 0xff4a2a); if d.fire < 0, !seen(d) { d.fire = 0.7 } else if d.fire < 0 { d.fire = .random(in: 3.6...6.5) / (1 + Float(wave) * 0.07); shoot(d.at, simd_normalize(head.origin + V3(0, -0.04, 0) - d.at), mine: false); host.knock(260, d.at, 0.4) }
        }
        for i in shots.indices.reversed() {
            shots[i].left -= dt; let a = shots[i].at, b = a + shots[i].v * dt; shots[i].at = b; shots[i].node.simdPosition = b; var gone = shots[i].left < 0
            func passes(_ c: V3) -> Float { let s = b - a, k = max(0, min(1, simd_dot(c - a, s) / max(1e-9, simd_dot(s, s)))); return simd_distance(a + s * k, c) }
            if shots[i].mine {
                if let d = all.first(where: { passes($0.at) < [0.14, 0.11, 0.23][$0.kind] }) { gone = true; d.life -= 1; d.hurt = 1; if d.life <= 0 { streak += 1; score += [10, 15, 40][d.kind] * (1 + min(4, streak / 5)); burst(d.at, 0xffa24a, true); host.knock(90, d.at, 1); d.node.removeFromParentNode(); all.removeAll { $0 === d } } else { burst(b, 0x7df3ff, false); host.knock(700, d.at, 0.5) }; host.dirty() }
                else if let j = shots.indices.first(where: { !shots[$0].mine && passes(shots[$0].at) < 0.06 }) { gone = true; shots[j].left = 0; burst(b, 0xff6a3a, false); score += 2 }
            } else if simd_distance(b, head.origin) < 0.14 { gone = true; if safe > 0 { shots[i].node.removeFromParentNode(); shots.remove(at: i); continue }; lives -= 1; streak = 0; flash = 0.2; safe = 1.6; AudioServicesPlaySystemSound(kSystemSoundID_Vibrate); host.knock(70, b, 1); host.dirty(); if lives <= 0 { finish() } }
            if gone, i < shots.count { shots[i].node.removeFromParentNode(); shots.remove(at: i) }
            if state != .play { return }
        }
    }
    private func finish() { state = .over; if score > best { best = score; UserDefaults.standard.set(best, forKey: "drones"); host.toast("Recorde novo: \(best)!", 4) }; clear(); boardsNow() }
    override func heard(_ t: String) -> String? { if t.range(of: "^(comec|jog|inici)", options: .regularExpression) != nil { start(); return "Valendo!" }; if t.contains("paus") { pause(); return "Pausado." }; return nil }

    private lazy var startP = Panel(CGSize(width: 860, height: 500), width: 1.1) { [unowned self] p in
        p.say(self.state == .over ? "Fim de jogo" : self.state == .pause ? "Pausado" : "Invasão", 50, 72, 46, bold: true)
        p.text(self.state == .over ? "Você fez \(self.score) pontos e chegou à onda \(self.wave)." : "Máquinas aparecem na sua sala. Pinça ou dedo na tela atira, e segurar atira sem parar. Os tiros delas são lentos: saia da frente com o corpo, ou acerte-os no ar. Tenha espaço livre em volta.", CGRect(x: 50, y: 122, width: 760, height: 190), 31, Ink.soft); p.say("Recorde \(self.best)", 50, 346, 32, Ink.soft)
        if self.state == .pause { p.pill("go", "Continuar", CGRect(x: 50, y: 388, width: 360, height: 84), on: true) { self.state = .play; self.boardsNow() } }; p.pill("start", self.state == .ready ? "Começar" : "Jogar de novo", CGRect(x: 450, y: 388, width: 360, height: 84), on: self.state != .pause, icon: "play.fill") { self.start() }
    }
    private lazy var barP = Panel(CGSize(width: 760, height: 96), width: 0.72, radius: 48) { [unowned self] p in
        if self.side == 0 { p.say("Onda \(self.wave)", 44, 48, 32, bold: true) } else { p.icon(self.side < 0 ? "arrow.left" : "arrow.right", 64, 48, 40, Ink.hex(0xffd36b)); p.say("Vire", 100, 48, 32, bold: true) }; p.say("\(self.score)", 330, 48, 42, .centre, bold: true, Ink.hex(0x5fe3f2)); for i in 0..<5 { p.icon("heart.fill", 460 + CGFloat(i) * 42, 48, 30, i < self.lives ? Ink.hex(0xff5a5a) : Ink.button) }; p.pill("pause", "", CGRect(x: 676, y: 14, width: 68, height: 68), icon: "pause.fill", px: 28) { self.pause() }
    }
}
