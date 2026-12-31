import SceneKit
import UIKit
import simd

/// Things to work out and take apart: 3D graphs, machines, a bridge, physics and measuring.
@MainActor
final class Lab: World {
    enum Mode: Int, CaseIterable { case graph, engine, gears, bridge, arms, charges, shot, measure
        var name: String { ["Gráficos", "Motor", "Engrenagens", "Ponte", "Pêndulo", "Cargas", "Lançamento", "Medir"][rawValue] }
        var icon: String { ["function", "engine.combustion.fill", "gearshape.2.fill", "building.columns.fill", "circle.dotted", "bolt.fill", "scope", "ruler.fill"][rawValue] } }
    private var mode = Mode.graph, stage = SCNNode(), running = true, clock: Double = 0
    private let keys = Typing(program: false)

    override var boards: [(Panel, Edge)] { [(leftP, .left), (rightP, .right), (keys.panel, .low)] }
    override func enter() {
        if let s = UserDefaults.standard.string(forKey: "lab.conta"), let f = try? Formula(s) { formula = f; writing = s }
        turner.addChildNode(stage); keys.send = { [weak self] in self?.type($0) }
        if CommandLine.arguments.contains("-prova"), let i = CommandLine.arguments.firstIndex(of: "-modo"), i + 1 < CommandLine.arguments.count, let n = Int(CommandLine.arguments[i + 1]), let m = Mode(rawValue: n) { mode = m }
        go(mode)
    }
    override func leave() { wipe() }
    private func wipe() { stage.childNodes.forEach { $0.removeFromParentNode() }; probe.removeFromParentNode(); marks.childNodes.forEach { $0.removeFromParentNode() }; marks.removeFromParentNode() }

    private func go(_ m: Mode) {
        wipe(); mode = m; size = 1; yaw = 0; pitch = 0; clock = 0; running = true; picked = nil; keys.panel.away = true; apart = 0; apartNow = 0
        switch m {
        case .graph: home = (0, -0.22, 1.25); pitch = 0.25; yaw = 0.5; buildGraph()
        case .engine: home = (0, -0.2, 0.95); pitch = 0.15; yaw = 0.6; buildEngine()
        case .gears: home = (0, -0.05, 0.95); buildGears()
        case .bridge: home = (0, -0.18, 1.3); pitch = 0.15; yaw = 0.3; buildBridge()
        case .arms: home = (0, 0.1, 1.5); buildArms()
        case .charges: home = (0, -0.05, 1.2); buildCharges()
        case .shot: home = (0, -0.3, 1.7); buildShot()
        case .measure: node.addChildNode(marks); drawMarks()
        }
        putStand(); host.dirty()
    }

    override func step(_ dt: Float) {
        if running { clock += Double(dt) }
        apartNow += (apart - apartNow) * (1 - exp(-dt * 6))
        switch mode {
        case .graph: moveGraph()
        case .engine: moveEngine(dt)
        case .gears: moveGears(dt)
        case .bridge: moveBridge(dt)
        case .arms: moveArms(dt)
        case .charges: moveCharges(dt)
        case .shot: moveShot(dt)
        case .measure: moveMeasure()
        }
    }

    // MARK: hands

    private var picked: String?, info: [String: (String, String)] = [:]
    private func name(of n: SCNNode?) -> String? { var n = n; while let q = n { if let s = q.name, info[s] != nil { return s }; n = q.parent }; return nil }

    override func hover(_ from: V3, _ d: V3?) -> String? {
        guard let d else { probe.isHidden = true; aim = nil; return nil }
        aim = (from, d)
        if mode == .engine || mode == .gears { return touches(stage, from, d).flatMap { name(of: $0.node) } }
        return nil
    }
    override func press(_ from: V3, _ g: Grip) -> Bool {
        _ = super.press(from, g); held = nil
        switch mode {
        case .engine, .gears: if let h = touches(stage, from, g.line), let s = name(of: h.node) { picked = picked == s ? nil : s; host.dirty() }
        case .arms:
            let (o, d) = into(stage, from, g.line); let (a, b) = armPlaces(arms); let ways = [(0, a), (1, b)].map { ($0.0, simd_length(simd_cross(d, $0.1 - o))) }.min { $0.1 < $1.1 }
            if let w = ways, w.1 < 0.07 { held = w.0; trail = [] }
        case .charges:
            let (o, d) = into(stage, from, g.line); if let w = charges.indices.map({ ($0, simd_length(simd_cross(d, charges[$0].at - o))) }).min(by: { $0.1 < $1.1 }), w.1 < 0.08 { held = w.0; reach = simd_dot(charges[w.0].at - o, d); hand0 = g.hand }
        case .measure: mark(from, g.line); return false
        default: break
        }
        return true
    }
    override func drag(_ from: V3, _ g: Grip, _ dt: Float) {
        guard let i = held, g.other == nil else { if mode != .measure { super.drag(from, g, dt) }; return }
        let (o, d) = into(stage, from, g.line)
        if mode == .arms {
            guard abs(d.z) > 1e-4 else { return }; let p = o + d * (-o.z / d.z), base: V3 = i == 0 ? V3() : armPlaces(arms).0, v = p - base
            arms.a[i] = Double(atan2(v.x, -v.y)); arms.a[2] = 0; arms.a[3] = 0; twin = arms; twin.a[0] += 0.001; trail = []; placeArms()
        } else if mode == .charges {
            var far = reach; if let a = hand0, let b = g.hand { far *= 1 + (b - a) * 3 }
            let p = o + d * max(0.2, far); charges[i].at = simd_clamp(p, V3(repeating: -0.45), V3(repeating: 0.45)); fieldStale = true
        }
    }
    override func drop() { super.drop(); held = nil }
    private var held: Int?, reach: Float = 1, hand0: Float?, aim: (V3, V3)?
    private func into(_ n: SCNNode, _ p: V3, _ d: V3) -> (V3, V3) { let m = n.simdWorldTransform.inverse; return (m.point(p), simd_normalize(m.direction(d))) }

    private func part(_ id: String, _ title: String, _ what: String) -> SCNNode { info[id] = (title, what); let n = SCNNode(); n.name = id; return n }
    private func add(_ g: SCNGeometry?, _ m: SCNMaterial, to n: SCNNode, at p: V3 = V3(), turn: simd_quatf? = nil) { g?.firstMaterial = m; let q = SCNNode(geometry: g); q.simdPosition = p; if let turn { q.simdOrientation = turn }; n.addChildNode(q) }
    private func box(_ x: Float, _ y: Float, _ z: Float, _ r: Float = 0.002) -> SCNGeometry { let b = SCNBox(width: CGFloat(x), height: CGFloat(y), length: CGFloat(z), chamferRadius: CGFloat(r)); b.chamferSegmentCount = 3; return b }
    private func rod(_ r: Float, _ h: Float) -> SCNGeometry { let c = SCNCylinder(radius: CGFloat(r), height: CGFloat(h)); c.radialSegmentCount = 40; return c }
    private let alongX = simd_quatf(angle: .pi / 2, axis: V3(0, 0, 1)), alongZ = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
    private let steel = Shapes.real(Ink.hex(0xb9bec6), metal: 1, rough: 0.28), darkSteel = Shapes.real(Ink.hex(0x5a5f68), metal: 1, rough: 0.35), brass = Shapes.real(Ink.hex(0xd2a24a), metal: 1, rough: 0.25), blue = Shapes.real(Ink.hex(0x2f6fd0), metal: 0.6, rough: 0.3, clear: 0.8), red = Shapes.real(Ink.hex(0xc23b2e), metal: 0.3, rough: 0.35, clear: 0.8)

    // MARK: 3D graphs

    private var formula = (try? Formula("sin(3r - 2t) / (r + 1)")) ?? (try! Formula("x")), writing = "sin(3r - 2t) / (r + 1)", wrong = "", reachX = 5.0, tall = 1.0, graph = SCNNode(), graphAt: Double = -1, probe = SCNNode(), probeText = "", probeSaid = ""
    private static let samples: [(String, String)] = [("Onda na água", "sin(3r - 2t) / (r + 1)"), ("Duas fontes", "sin(5sqrt((x-2)^2+y^2)-4t)/3 + sin(5sqrt((x+2)^2+y^2)-4t)/3"), ("Sela", "(x^2 - y^2) / 8"), ("Montanha", "3 exp(-r^2 / 4)"), ("Caixa de ovos", "sin(x) cos(y)"), ("Sela de macaco", "(x^3 - 3x y^2) / 40"), ("Cone", "r"), ("Campo de ondas", "sin(x + t) + cos(2y - t) / 2")]
    private static let n = 72, side: Float = 0.8

    private func buildGraph() {
        graph = SCNNode(); stage.addChildNode(graph); let s = Lab.side / 2, m = Shapes.paint(Ink.hex(0x8fa3c8))
        for (a, b, t) in [(V3(-s, 0, s), V3(s * 1.12, 0, s), "x"), (V3(-s, 0, s), V3(-s, 0, -s * 1.12), "y"), (V3(-s, -0.25, s), V3(-s, 0.32, s), "z")] {
            stage.addChildNode(SCNNode(geometry: Shapes.tube([a, b], 0.0018))); stage.childNodes.last?.geometry?.firstMaterial = m
            let w = words(t, 0.05, Ink.hex(0x5fe3f2), bold: true); w.simdPosition = b + simd_normalize(b - a) * 0.03; face(w); stage.addChildNode(w)
        }
        let grid = SCNNode(geometry: Shapes.grid(10, Ink.hex(0x5c6c90))); grid.simdScale = V3(repeating: Lab.side / 10); grid.simdPosition.y = -0.001; grid.opacity = 0.5; stage.addChildNode(grid)
        for i in 0...2 { let v = (Double(i) - 1) * reachX, k = (Float(i) - 1) * s; for (p, q) in [(V3(k, -0.02, s + 0.04), "x"), (V3(-s - 0.04, -0.02, -k), "y")] { _ = q; let w = words(Lab.short(v), 0.03, .white); w.simdPosition = p; face(w); stage.addChildNode(w) } }
        let dot = SCNSphere(radius: 0.008); dot.firstMaterial = Shapes.paint(Ink.hex(0xffd36b)); probe = SCNNode(geometry: dot); probe.isHidden = true; stage.addChildNode(probe)
        graphAt = -1; measureTall(); moveGraph()
    }
    private func face(_ n: SCNNode) { n.constraints = [SCNBillboardConstraint()] }
    static func number(_ v: Double) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "pt-BR"); f.maximumFractionDigits = 4; return f.string(from: NSNumber(value: v)) ?? "" }
    static func short(_ v: Double) -> String { let s = abs(v) >= 1000 || abs(v) < 0.01 && v != 0 ? String(format: "%.1e", v) : String(format: abs(v) < 10 ? "%.2f" : "%.1f", v); return s.replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: ",00", with: "") }

    /// Finds how high the surface goes, leaving out the few points that go to infinity.
    private func measureTall() {
        var a: [Double] = []; for t in stride(from: 0.0, to: 3, by: 0.75) { for i in 0...20 { for j in 0...20 { let v = formula.run((Double(i) / 10 - 1) * reachX, (Double(j) / 10 - 1) * reachX, t); if v.isFinite { a.append(abs(v)) } } } }
        a.sort(); tall = a.isEmpty ? 1 : max(1e-9, a[Int(Double(a.count - 1) * 0.97)])
    }
    private func height(_ x: Float, _ z: Float) -> Float { // stage units in and out
        let k = reachX / Double(Lab.side / 2), v = formula.run(Double(x) * k, Double(-z) * k, clock) / tall * 0.24; return v.isFinite ? Float(max(-1, min(1, v))) : .nan
    }
    private func moveGraph() {
        let live = formula.text.contains("t") && Formula.clean(formula.text).range(of: "(?<![a-z])t(?![a-z])", options: .regularExpression) != nil
        if graphAt < 0 || live && running && clock - graphAt > 0.045 {
            graphAt = clock; let n = Lab.n, s = Lab.side / 2; var v: [V3] = [], nor: [V3] = [], col: [SIMD4<Float>] = [], idx: [Int32] = []; v.reserveCapacity((n + 1) * (n + 1))
            var h = [Float](repeating: 0, count: (n + 1) * (n + 1)); let d = Lab.side / Float(n)
            for j in 0...n { for i in 0...n { h[j * (n + 1) + i] = height(Float(i) * d - s, Float(j) * d - s) } }
            func at(_ i: Int, _ j: Int) -> Float { let q = h[max(0, min(n, j)) * (n + 1) + max(0, min(n, i))]; return q.isFinite ? q : 0 }
            for j in 0...n { for i in 0...n {
                let c0 = j * (n + 1) + i, y = h[c0], ok = y.isFinite && abs(y) < 0.6, flat: Float = ok ? y : 0
                v.append(V3(Float(i) * d - s, flat, Float(j) * d - s))
                let nx: Float = at(i - 1, j) - at(i + 1, j), nz: Float = at(i, j - 1) - at(i, j + 1); nor.append(simd_normalize(V3(nx, 2 * d, nz)))
                let warm: Float = flat * 2 + 0.5; col.append(Lab.heat(max(0, min(1, warm))))
                guard i < n, j < n else { continue }
                let q: [Float] = [y, h[c0 + 1], h[c0 + n + 1], h[c0 + n + 2]]
                if q.allSatisfy({ $0.isFinite && abs($0) < 0.6 }) { let k = Int32(c0), r = k + Int32(n + 1); idx += [k, r, k + 1, k + 1, r, r + 1] }
            } }
            let colours = SCNGeometrySource(data: col.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .color, vectorCount: col.count, usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v.map { SCNVector3($0) }), SCNGeometrySource(normals: nor.map { SCNVector3($0) }), colours], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            let old = graph.geometry?.firstMaterial; if let old { g.firstMaterial = old } else { let m = Shapes.real(.white, metal: 0.1, rough: 0.35, clear: 0.5); m.isDoubleSided = true; g.firstMaterial = m }; graph.geometry = g
        }
        // What is pointed at tells its place and height.
        probe.isHidden = true; probeText = ""
        if let (f, d) = aim { let (o, v) = into(stage, f, d), s = Lab.side / 2; var last: Float?; var t: Float = 0.1
            while t < 3 { let p = o + v * t; if abs(p.x) <= s, abs(p.z) <= s, abs(p.y) < 0.6 { let h = height(p.x, p.z), e = p.y - h; if let l = last, l * e <= 0 { probe.isHidden = false; probe.simdPosition = V3(p.x, h, p.z); let k = reachX / Double(s), x = Double(p.x) * k, y = Double(-p.z) * k; probeText = "x \(Lab.short(x))   y \(Lab.short(y))   z \(Lab.short(formula.run(x, y, clock)))"; break }; last = e.isFinite ? e : nil } else { last = nil }; t += 0.012 } }
        if probeText != probeSaid { probeSaid = probeText; rightP.stale = true }
    }
    private static func heat(_ c: Float) -> SIMD4<Float> {
        let s: [V3] = [V3(0.05, 0.08, 0.42), V3(0.02, 0.36, 0.75), V3(0.03, 0.62, 0.55), V3(0.85, 0.66, 0.08), V3(0.85, 0.13, 0.07)], q = c * 4, i = min(3, Int(q)); return SIMD4(mix3(s[i], s[i + 1], q - Float(i)), 1)
    }
    private func use(_ s: String) {
        writing = s; do { formula = try Formula(s); wrong = ""; UserDefaults.standard.set(s, forKey: "lab.conta"); clock = 0; if mode == .graph { wipe(); buildGraph() } } catch { wrong = (error as? Formula.Fault)?.why ?? "Não entendi." }; host.dirty()
    }
    private func type(_ s: Typing.Stroke) {
        switch s { case .text(let t): writing += t; case .back: if !writing.isEmpty { writing.removeLast() }; case .done, .enter: use(writing); if wrong.isEmpty { keys.panel.away = true }; default: break }; host.dirty()
    }
    override func typed(_ s: Typing.Stroke) -> Bool { guard mode == .graph else { return false }; if keys.panel.away { keys.panel.away = false }; type(s); return true }

    // MARK: an engine with four cylinders

    private let crank = Crank(); private var turn: Double = 0, rate = 1.0, apart: Float = 0, apartNow: Float = 0
    private var pistons: [SCNNode] = [], rods: [SCNNode] = [], shaft = SCNNode(), cams: [SCNNode] = [], valves: [(SCNNode, Int, Bool)] = [], fires: [SCNNode] = [], blockN = SCNNode(), headN = SCNNode(), sparks: [SCNNode] = [], pulley = SCNNode()
    private static let order: [Double] = [0, 540, 180, 360] // when each cylinder begins, in degrees: it fires 1, 3, 4, 2

    private func buildEngine() {
        pistons = []; rods = []; cams = []; valves = []; fires = []; sparks = []; info = [:]; let r = Float(crank.r), gap: Float = 0.1, x = { (i: Int) -> Float in (Float(i) - 1.5) * gap }
        shaft = part("virabrequim", "Virabrequim", "Transforma o sobe e desce dos pistões em giro. É ele que leva a força até as rodas, passando pelo câmbio."); stage.addChildNode(shaft)
        for i in 0...4 { add(rod(0.022, 0.03), steel, to: shaft, at: V3((Float(i) - 2) * gap, 0, 0), turn: alongX) }
        for i in 0..<4 {
            let up: Float = i == 0 || i == 3 ? 1 : -1; add(rod(0.019, 0.034), steel, to: shaft, at: V3(x(i), r * up, 0), turn: alongX)
            for s in [Float(-1), 1] { let web = Shapes.smooth([SIMD2(-0.03, -0.055), SIMD2(0.03, -0.055), SIMD2(0.052, -0.03), SIMD2(0.022, 0.03), SIMD2(0.02, 0.066), SIMD2(-0.02, 0.066), SIMD2(-0.022, 0.03), SIMD2(-0.052, -0.03), SIMD2(-0.03, -0.055)], 2).dropLast(); add(Shapes.plate(Array(web), web.map { $0 * 0.001 }, thick: 0.014, soft: true), darkSteel, to: shaft, at: V3(x(i) + s * 0.026, 0, 0), turn: simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0)) * simd_quatf(angle: up > 0 ? 0 : .pi, axis: V3(0, 0, 1))) }
        }
        let fly = part("volante", "Volante", "Um disco pesado que guarda giro. Sem ele o motor andaria aos trancos, porque só um cilindro empurra de cada vez."); shaft.addChildNode(fly); add(Shapes.plate(Shapes.teeth(72, module: 0.0036), Shapes.round(0.02, 72 * 14), thick: 0.022), darkSteel, to: fly, at: V3(0.245, 0, 0), turn: simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0)))
        pulley = part("correia", "Polias do comando", "Uma correia liga o virabrequim aos comandos. A polia de cima tem o dobro dos dentes: gira uma vez a cada duas voltas."); stage.addChildNode(pulley)
        let profile = Shapes.smooth([SIMD2(0, 0.034), SIMD2(0.034, 0.032), SIMD2(0.0385, 0.029), SIMD2(0.0385, -0.03), SIMD2(0.034, -0.032), SIMD2(0.03, -0.032), SIMD2(0.03, 0.016), SIMD2(0, 0.02)], 1)
        for i in 0..<4 {
            let p = part("pistao\(i)", "Pistão \(i + 1)", "O gás quente empurra o pistão para baixo com a força de toneladas. Os três anéis vedam o cilindro e raspam o óleo."); add(Shapes.turned(Array(profile.reversed()), sides: 48), steel, to: p); for k in 0..<3 { let t = SCNTorus(ringRadius: 0.0382, pipeRadius: 0.0011); add(t, darkSteel, to: p, at: V3(0, 0.024 - Float(k) * 0.006, 0)) }; add(rod(0.009, 0.066), brass, to: p, turn: alongX); stage.addChildNode(p); pistons.append(p)
            let b = part("biela\(i)", "Biela \(i + 1)", "Liga o pistão ao virabrequim. Em cada volta é esticada e apertada, por isso é de aço forjado."); let l = Float(crank.l), side = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0))
            add(Shapes.plate(Shapes.round(0.031, 48), Shapes.round(0.0195, 48), thick: 0.024, soft: true), steel, to: b, turn: side); add(Shapes.plate(Shapes.round(0.0165, 40), Shapes.round(0.0092, 40), thick: 0.022, soft: true), steel, to: b, at: V3(0, l, 0), turn: side)
            add(box(0.008, l - 0.044, 0.022, 0.003), steel, to: b, at: V3(0, l / 2 + 0.007, 0)); add(box(0.014, l - 0.046, 0.005, 0.002), steel, to: b, at: V3(0, l / 2 + 0.007, 0.011)); add(box(0.014, l - 0.046, 0.005, 0.002), steel, to: b, at: V3(0, l / 2 + 0.007, -0.011)); stage.addChildNode(b); rods.append(b)
            for (k, intake) in [(Float(-0.021), true), (0.021, false)] {
                let v = part(intake ? "admissao\(i)" : "escape\(i)", intake ? "Válvula de admissão" : "Válvula de escape", intake ? "Abre para entrar ar e combustível. É maior que a de escape, porque encher é mais difícil que esvaziar." : "Abre para sair o gás queimado. Trabalha em brasa, a uns 700 °C."); let w: Float = intake ? 0.0165 : 0.0145
                add(Shapes.turned([SIMD2(0, 0), SIMD2(w, 0), SIMD2(w, 0.002), SIMD2(0.006, 0.009), SIMD2(0.003, 0.016), SIMD2(0.003, 0.075), SIMD2(0, 0.075)], sides: 32), intake ? steel : brass, to: v)
                let spring = (0...90).map { q -> V3 in let a = Float(q) / 90 * 5.5 * 2 * .pi; return V3(cos(a) * 0.0095, 0.034 + Float(q) / 90 * 0.034, sin(a) * 0.0095) }; add(Shapes.tube(spring, 0.0013, sides: 6), darkSteel, to: v); add(rod(0.011, 0.004), darkSteel, to: v, at: V3(0, 0.07, 0))
                v.simdPosition = V3(x(i), 0, k); stage.addChildNode(v); valves.append((v, i, intake))
            }
            let s = part("vela\(i)", "Vela \(i + 1)", "Solta a faísca que queima a mistura, um pouco antes de o pistão chegar em cima."); add(rod(0.006, 0.035), Shapes.real(Ink.hex(0xf2efe6), rough: 0.2, clear: 1), to: s, at: V3(0, 0.03, 0)); add(rod(0.004, 0.02), steel, to: s, at: V3(0, 0.006, 0)); stage.addChildNode(s); sparks.append(s)
            let f = SCNNode(geometry: rod(0.0385, 1)); f.geometry?.firstMaterial = Shapes.paint(.orange, alpha: 0.4, add: false); f.castsShadow = false; f.renderingOrder = 5; f.geometry?.firstMaterial?.writesToDepthBuffer = false; stage.addChildNode(f); fires.append(f)
        }
        for (k, intake) in [(Float(-0.021), true), (0.021, false)] {
            let c = part(intake ? "comandoA" : "comandoE", intake ? "Comando de admissão" : "Comando de escape", "Cada ressalto empurra uma válvula na hora certa. Gira na metade da velocidade do virabrequim."); add(rod(0.008, 0.46), steel, to: c, turn: alongX); c.simdPosition.z = k
            for i in 0..<4 {
                let egg = (0..<48).map { q -> SIMD2<Float> in let a = Float(q) / 48 * 2 * .pi, u = max(0, cos(a)), rr = 0.0125 + 0.0085 * pow(u, 2.6); return SIMD2(sin(a), cos(a)) * rr }.reversed()
                // Its tip points down when the valve is most open.
                let open = (intake ? 90.0 : 630.0) + Lab.order[i]; add(Shapes.plate(Array(egg), egg.map { $0 * 0.001 }, thick: 0.013, soft: true), brass, to: c, at: V3(x(i), 0, 0), turn: simd_quatf(angle: .pi - Float(open / 2 * .pi / 180), axis: V3(1, 0, 0)) * simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0)))
            }
            add(Shapes.plate(Shapes.round(0.02, 36), Shapes.round(0.006, 36), thick: 0.016), darkSteel, to: c, at: V3(-0.24, 0, 0), turn: simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0))); stage.addChildNode(c); cams.append(c)
        }
        blockN = part("bloco", "Bloco", "O corpo do motor. Aqui aparece como vidro. Em volta dos cilindros corre água para tirar o calor."); let glass = Shapes.real(Ink.hex(0x9fc4e8), rough: 0.08, clear: 1); glass.transparency = 0.16; glass.blendMode = .alpha; glass.writesToDepthBuffer = false; glass.isDoubleSided = true
        for i in 0..<4 { add(Shapes.plate(Shapes.round(0.0445, 56), Shapes.round(0.0395, 56), thick: 0.115, soft: true), glass, to: blockN, at: V3(x(i), 0.155, 0), turn: alongZ) }; add(box(0.42, 0.012, 0.11), glass, to: blockN, at: V3(0, 0.215, 0)); blockN.castsShadow = false; blockN.childNodes.forEach { $0.castsShadow = false; $0.renderingOrder = 6 }; stage.addChildNode(blockN)
        turn = 0; stage.simdPosition = V3(0, -0.06, 0); moveEngine(0)
    }
    private func moveEngine(_ dt: Float) {
        if running { turn += Double(dt) * rate * 2 * .pi }; if turn > 4 * .pi { turn -= 4 * .pi }
        let e = apartNow, top: Float = 0.232, gap: Float = 0.1; shaft.simdOrientation = simd_quatf(angle: Float(turn), axis: V3(1, 0, 0)); shaft.simdPosition = V3(0, -0.12 * e, 0)
        for i in 0..<4 {
            let ph = turn - Lab.order[i] * .pi / 180, x = (Float(i) - 1.5) * gap, pin = Float(crank.pin(ph)), mod = (ph * 180 / .pi).truncatingRemainder(dividingBy: 720), deg = mod < 0 ? mod + 720 : mod
            // The crank turns about x, so its pin goes to z = r sin.
            let c = V3(x, Float(crank.r * cos(ph)), Float(crank.r * sin(ph))); pistons[i].simdPosition = V3(x, pin + 0.13 * e, 0); rods[i].simdPosition = c + V3(0, 0.02 * e, 0); rods[i].simdOrientation = simd_quatf(angle: -Float(crank.lean(ph)), axis: V3(1, 0, 0))
            let crown = pin + 0.034, roof: Float = 0.222, f = fires[i]; f.isHidden = e > 0.03; f.simdPosition = V3(x, (crown + roof) / 2, 0); f.simdScale = V3(1, max(0.001, roof - crown), 1)
            let (c1, a1): (Int, CGFloat) = deg < 180 ? (0x4aa3ff, 0.30) : deg < 360 ? (0xffd36b, CGFloat(0.25 + (deg - 180) / 180 * 0.3)) : deg < 540 ? (0xff5a1e, CGFloat(0.95 - (deg - 360) / 180 * 0.6)) : (0x8a8a92, 0.35); f.geometry?.firstMaterial?.diffuse.contents = Ink.hex(c1); f.geometry?.firstMaterial?.transparency = a1
            sparks[i].simdPosition = V3(x, top - 0.012 + 0.42 * e, 0)
        }
        for (v, i, intake) in valves { let d = (turn * 180 / .pi - Lab.order[i]).truncatingRemainder(dividingBy: 720), deg = d < 0 ? d + 720 : d, from = intake ? 0.0 : 540.0, q = (deg - from) / 180, lift: Float = q > 0 && q < 1 ? Float(pow(sin(q * .pi), 2)) * 0.009 : 0; v.simdPosition.y = top - 0.013 - lift + 0.27 * e }
        for (k, c) in cams.enumerated() { c.simdPosition = V3(0, top + 0.0795 + 0.36 * e, k == 0 ? -0.021 - 0.03 * e : 0.021 + 0.03 * e); c.simdOrientation = simd_quatf(angle: Float(turn / 2), axis: V3(1, 0, 0)) }
        blockN.simdPosition = V3(0, 0, 0.32 * e); blockN.opacity = 1
        let stroke = Int(turn / .pi) % 4; if stroke != strokeSaid { strokeSaid = stroke; leftP.stale = true }
    }
    private var strokeSaid = -1

    // MARK: gears

    private var set = Epicycle(), still = Epicycle.Held.ring, sunN = SCNNode(), ringN = SCNNode(), armN = SCNNode(), planetN: [SCNNode] = [], gearTurn: Double = 0
    private static let sets: [(Int, Int)] = [(20, 16), (12, 18), (30, 12)]
    private func buildGears() {
        info = [:]; planetN = []; let m: Float = 0.42 / Float(set.ring + 6), z = SCNNode(); stage.simdPosition = V3(); stage.addChildNode(z)
        sunN = part("sol", "Engrenagem solar", "\(set.sun) dentes. Fica no centro e toca as três planetas."); add(Shapes.plate(Shapes.teeth(set.sun, module: m), Shapes.round(0.012, set.sun * 14), thick: 0.03), brass, to: sunN); add(rod(0.012, 0.12), steel, to: sunN, turn: alongZ); add(box(0.005, 0.03, 0.002), red, to: sunN, at: V3(0, 0.026, 0.0155))
        ringN = part("coroa", "Coroa", "\(set.ring) dentes por dentro. Se ficar parada, o braço gira devagar e com mais força."); let inner = Shapes.teeth(set.ring, module: m, inside: true), out = inner.map { simd_normalize($0) * (m * Float(set.ring) / 2 + 0.028) }; add(Shapes.plate(out, inner, thick: 0.03), darkSteel, to: ringN); add(box(0.008, 0.02, 0.002), red, to: ringN, at: V3(0, m * Float(set.ring) / 2 + 0.017, 0.0155))
        armN = part("braco", "Braço", "Leva os eixos das três planetas. É a saída de força nas caixas automáticas."); let far = m * Float(set.sun + set.planet) / 2
        for i in 0..<3 {
            let p = part("planeta\(i)", "Planeta", "\(set.planet) dentes. Gira em torno do próprio eixo e em volta do sol."); add(Shapes.plate(Shapes.teeth(set.planet, module: m), Shapes.round(0.009, set.planet * 14), thick: 0.028), steel, to: p); add(box(0.004, 0.02, 0.002), red, to: p, at: V3(0, m * Float(set.planet) / 2 * 0.6, 0.0145)); z.addChildNode(p); planetN.append(p)
            let a = Float(i) * 2 * .pi / 3, at = V3(cos(a), sin(a), 0) * far; add(rod(0.0088, 0.06), steel, to: armN, at: at + V3(0, 0, -0.005), turn: alongZ); add(box(far, 0.03, 0.01, 0.004), blue, to: armN, at: at / 2 + V3(0, 0, -0.032), turn: simd_quatf(angle: a, axis: V3(0, 0, 1)))
        }
        [sunN, ringN, armN].forEach(z.addChildNode); moveGears(0)
    }
    private func moveGears(_ dt: Float) {
        if running { gearTurn += Double(dt) * rate * 0.9 }; let t = set.turns(still), s = Float(set.sun), p = Float(set.planet), r = Float(set.ring), far = 0.42 / (r + 6) * (s + p) / 2, e = apartNow
        let sunA = Float(gearTurn * t.sun), armA = Float(gearTurn * t.arm), first: Float = .pi - .pi / p, ringA = Float(gearTurn * t.ring) + p * first / r
        sunN.simdOrientation = simd_quatf(angle: sunA, axis: V3(0, 0, 1)); sunN.simdPosition.z = 0.14 * e; ringN.simdOrientation = simd_quatf(angle: ringA, axis: V3(0, 0, 1)); ringN.simdPosition.z = -0.12 * e; armN.simdOrientation = simd_quatf(angle: armA, axis: V3(0, 0, 1)); armN.simdPosition.z = -0.26 * e
        for (i, n) in planetN.enumerated() { let a = armA + Float(i) * 2 * .pi / 3; n.simdPosition = V3(cos(a) * far, sin(a) * far, 0.03 * e); n.simdOrientation = simd_quatf(angle: a + first + s / p * (a - sunA), axis: V3(0, 0, 1)) }
    }

    // MARK: a bridge

    private var truss = Truss(.warren), weight = 40.0, truck = SCNNode(), beams: [[SCNNode]] = [[], []], deck: [SCNNode] = [], place = 0.0, loudest = 0.0, bridgeAt = -1.0, barHeat: [SCNMaterial] = []
    private let zoom: Float = 0.032
    private func buildBridge() {
        info = [:]; beams = [[], []]; deck = []; barHeat = []; let s = zoom, h = Float(truss.span) * s / 2; stage.simdPosition = V3(-h, 0, 0)
        for _ in truss.bars { barHeat.append(Shapes.real(.white, metal: 0.5, rough: 0.35)) }
        for k in 0..<2 { for i in truss.bars.indices { let n = SCNNode(geometry: rod(0.0052, 1)); n.geometry?.firstMaterial = barHeat[i]; stage.addChildNode(n); beams[k].append(n) } }
        for _ in 0..<truss.panels { let n = SCNNode(geometry: box(1, 0.006, 0.15, 0.001)); n.geometry?.firstMaterial = Shapes.real(Ink.hex(0x3c4048), rough: 0.9); stage.addChildNode(n); deck.append(n) }
        for x in [Float(0), h * 2] { add(box(0.05, 0.16, 0.22, 0.006), Shapes.real(Ink.hex(0x9a958c), rough: 0.95), to: stage, at: V3(x + (x == 0 ? -0.012 : 0.012), -0.095, 0)) }
        truck = SCNNode(); stage.addChildNode(truck); add(box(0.115, 0.042, 0.046, 0.004), Shapes.real(Ink.hex(0xe8e6e0), rough: 0.4, clear: 0.6), to: truck, at: V3(-0.018, 0.037, 0)); add(box(0.032, 0.034, 0.044, 0.007), red, to: truck, at: V3(0.062, 0.032, 0)); add(box(0.004, 0.014, 0.036, 0.001), Shapes.real(Ink.hex(0x101820), rough: 0.05, clear: 1), to: truck, at: V3(0.077, 0.038, 0))
        for x in [Float(-0.06), -0.042, 0.02, 0.06] { for z in [Float(-0.02), 0.02] { add(rod(0.0095, 0.008), Shapes.real(Ink.hex(0x15151a), rough: 0.8), to: truck, at: V3(x, 0.0095, z), turn: alongZ) } }
        bridgeAt = -1; moveBridge(0)
    }
    private func moveBridge(_ dt: Float) {
        if running { place += Double(dt) * 0.09; if place > 1 { place = 0 } }
        guard bridgeAt != place else { return }; bridgeAt = place; truss.solve(load: weight * 9810 / 2, at: place) // two trusses share it
        let s = zoom, big: Double = 30, p = truss.nodes.indices.map { i -> V3 in let q = truss.nodes[i] + truss.moved[i] * big; return V3(Float(q.x) * s, Float(q.y) * s, 0) }
        for (i, b) in truss.bars.enumerated() { for k in 0..<2 { let z = V3(0, 0, k == 0 ? -0.075 : 0.075); HandView.lay(beams[k][i], p[b.0] + z, p[b.1] + z) }; let f = truss.force[i] / 1.0e6, c = Float(min(1, abs(f) / 0.9)); let pull = SIMD4<Float>(0.12, 0.42, 1, 1), push = SIMD4<Float>(1, 0.2, 0.1, 1), q = SIMD4<Float>(0.8, 0.8, 0.8, 1) * (1 - c) + (f > 0 ? pull : push) * c; barHeat[i].diffuse.contents = UIColor(red: CGFloat(q.x), green: CGFloat(q.y), blue: CGFloat(q.z), alpha: 1) }
        for i in 0..<truss.panels { let a = p[i], b = p[i + 1], n = deck[i]; n.simdPosition = (a + b) / 2 + V3(0, 0.006, 0); n.simdScale = V3(simd_distance(a, b), 1, 1); n.simdOrientation = simd_quatf(angle: atan2(b.y - a.y, b.x - a.x), axis: V3(0, 0, 1)) }
        let x = place * Double(truss.panels), i = min(truss.panels - 1, Int(x)), f = Float(x - Double(i)); truck.simdPosition = mix3(p[i], p[i + 1], f) + V3(0, 0.009, 0); truck.simdOrientation = deck[i].simdOrientation
        let top = truss.force.map { abs($0) }.max() ?? 0; if abs(top - loudest) > 8000 { loudest = top; rightP.stale = true }
    }

    // MARK: two arms

    private var arms = TwoArms(), twin = TwoArms(), trail: [V3] = [], armN2: [SCNNode] = [], trailN = SCNNode(), world2 = 0
    private static let worlds: [(String, Double)] = [("Terra", 9.81), ("Lua", 1.62), ("Marte", 3.71), ("Júpiter", 24.8)]
    private func armPlaces(_ q: TwoArms) -> (V3, V3) { let a = V3(Float(sin(q.a[0]) * q.l1), Float(-cos(q.a[0]) * q.l1), 0); return (a, a + V3(Float(sin(q.a[1]) * q.l2), Float(-cos(q.a[1]) * q.l2), 0)) }
    private func buildArms() {
        info = [:]; stage.simdPosition = V3(); armN2 = []; trail = []; arms.a = SIMD4(2.2, 2.6, 0, 0); arms.g = Lab.worlds[world2].1; twin = arms; twin.a[0] += 0.001
        for k in 0..<2 {
            let ghost = k == 1, m = ghost ? Shapes.paint(Ink.hex(0xff8a5c), alpha: 0.5) : brass, r = ghost ? Shapes.paint(Ink.hex(0xff8a5c), alpha: 0.35) : steel
            for _ in 0..<2 { let n = SCNNode(geometry: rod(0.004, 1)); n.geometry?.firstMaterial = r; stage.addChildNode(n); armN2.append(n) }; for _ in 0..<2 { let g = SCNSphere(radius: 0.026); g.segmentCount = 40; g.firstMaterial = m; let n = SCNNode(geometry: g); stage.addChildNode(n); armN2.append(n) }
        }
        add(rod(0.012, 0.05), darkSteel, to: stage, turn: alongZ); trailN = SCNNode(); stage.addChildNode(trailN); placeArms()
    }
    private func placeArms() { for (k, q) in [arms, twin].enumerated() { let (a, b) = armPlaces(q), z = V3(0, 0, k == 0 ? 0 : -0.012); HandView.lay(armN2[k * 4], z, a + z); HandView.lay(armN2[k * 4 + 1], a + z, b + z); armN2[k * 4 + 2].simdPosition = a + z; armN2[k * 4 + 3].simdPosition = b + z } }
    private func moveArms(_ dt: Float) {
        guard running, held == nil else { return }; arms.step(Double(dt)); twin.step(Double(dt)); placeArms(); let b = armPlaces(arms).1; if trail.last.map({ simd_distance($0, b) > 0.008 }) ?? true { trail.append(b); if trail.count > 420 { trail.removeFirst(trail.count - 420) } }
        if trail.count > 2 { let g = Shapes.mesh(trail, (0..<Int32(trail.count - 1)).flatMap { [$0, $0 + 1] }, .line); g.firstMaterial = Shapes.paint(Ink.hex(0x5fe3f2)); trailN.geometry = g }
        let d = abs(arms.a[1] - twin.a[1]), say = d < 0.02 ? 0 : d < 0.5 ? 1 : 2; if say != gapSaid { gapSaid = say; rightP.stale = true }
    }
    private var gapSaid = 0

    // MARK: electric charges

    private struct Charge { var at: V3, q: Float, node: SCNNode }
    private var charges: [Charge] = [], lines = SCNNode(), fieldStale = true, fieldAt = 0.0
    private func buildCharges() { info = [:]; stage.simdPosition = V3(); charges = []; lines = SCNNode(); stage.addChildNode(lines); newCharge(1, V3(-0.18, 0, 0)); newCharge(-1, V3(0.18, 0, 0)) }
    private func newCharge(_ q: Float, _ at: V3? = nil) {
        guard charges.count < 8 else { host.toast("Até oito cargas.", 3); return }; let g = SCNSphere(radius: 0.028); g.segmentCount = 40; g.firstMaterial = q > 0 ? red : blue; let n = SCNNode(geometry: g), w = words(q > 0 ? "+" : "−", 0.06, .white, bold: true); w.simdPosition.z = 0; face(w); w.geometry?.firstMaterial?.readsFromDepthBuffer = false; n.addChildNode(w); stage.addChildNode(n)
        charges.append(Charge(at: at ?? V3(.random(in: -0.3...0.3), .random(in: -0.25...0.25), .random(in: -0.2...0.2)), q: q, node: n)); fieldStale = true
    }
    private func field(_ p: V3) -> V3 { var e = V3(); for c in charges { let d = p - c.at, r = max(simd_length(d), 0.01); e += d * (c.q / (r * r * r)) }; return e }
    private func moveCharges(_ dt: Float) {
        for c in charges { c.node.simdPosition = c.at }; guard fieldStale, now - fieldAt > 0.05 else { return }; fieldStale = false; fieldAt = now; var v: [V3] = [], idx: [Int32] = []; let n = 26
        // Lines leave the positive charges; when there are none, they are followed backwards from the negative ones.
        let way: Float = charges.contains { $0.q > 0 } ? 1 : -1
        for c in charges where c.q * way > 0 {
            for i in 0..<n {
                let y = 1 - 2 * (Float(i) + 0.5) / Float(n), a = Float(i) * 2.39996, q = (1 - y * y).squareRoot(); var p = c.at + V3(cos(a) * q, y, sin(a) * q) * 0.029, first = true
                for _ in 0..<120 { let e = field(p), l = simd_length(e); if l < 1e-5 { break }; let mid = p + e / l * way * 0.006, e2 = field(mid), l2 = max(simd_length(e2), 1e-6); p += e2 / l2 * way * 0.012; if !first { idx += [Int32(v.count - 1), Int32(v.count)] }; v.append(p); first = false; if simd_length(p) > 0.8 || charges.contains(where: { $0.q * way < 0 && simd_distance($0.at, p) < 0.028 }) { break } }
            }
        }
        guard !idx.isEmpty else { lines.geometry = nil; return }; let g = Shapes.mesh(v, idx, .line); g.firstMaterial = Shapes.paint(Ink.hex(0xffd36b), alpha: 0.85); lines.geometry = g
    }

    // MARK: throwing

    private var speed = 20.0, angle = 45.0, air = false, ball: (p: SIMD2<Double>, v: SIMD2<Double>, t: Double, top: Double)?, ballN = SCNNode(), path: [V3] = [], pathN = SCNNode(), shots: [String] = [], barrel = SCNNode()
    private func buildShot() {
        info = [:]; stage.simdPosition = V3(-0.6, 0, 0); shots = []; ball = nil; path = []; add(box(1.7, 0.01, 0.3, 0.003), Shapes.real(Ink.hex(0x4e7a45), rough: 0.95), to: stage, at: V3(0.75, -0.006, 0))
        for i in 0...7 { let w = words("\(i * 10) m", 0.028); w.simdPosition = V3(Float(i) * 0.2, 0.02, 0.17); face(w); stage.addChildNode(w); add(box(0.002, 0.002, 0.3, 0), Shapes.paint(.white), to: stage, at: V3(Float(i) * 0.2, 0, 0)) }
        barrel = SCNNode(); add(rod(0.016, 0.1), darkSteel, to: barrel, at: V3(0.035, 0, 0), turn: alongX); stage.addChildNode(barrel); for z in [Float(-0.024), 0.024] { add(rod(0.03, 0.01), Shapes.real(Ink.hex(0x6b4526), rough: 0.7), to: stage, at: V3(0, 0.005, z), turn: alongZ) }
        ballN = SCNNode(geometry: SCNSphere(radius: 0.011)); ballN.geometry?.firstMaterial = red; ballN.isHidden = true; stage.addChildNode(ballN); pathN = SCNNode(); stage.addChildNode(pathN)
    }
    private func fire() { let a = angle * .pi / 180; if !path.isEmpty { let old = pathN.clone(); old.geometry = pathN.geometry?.copy() as? SCNGeometry; old.geometry?.firstMaterial = Shapes.paint(Ink.hex(0x8a93a8), alpha: 0.5); stage.addChildNode(old) }; ball = (SIMD2(0, 0), SIMD2(cos(a), sin(a)) * speed, 0, 0); path = [V3()]; pathN.geometry = nil; host.knock(180, stage.simdWorldPosition, 0.8) }
    private func moveShot(_ dt: Float) {
        barrel.simdOrientation = simd_quatf(angle: Float(angle * .pi / 180), axis: V3(0, 0, 1)); guard var b = ball, running else { return }; let g = Lab.worlds[world2].1, n = 8, h = Double(dt) / Double(n); var done = false
        for _ in 0..<n where !done { // a football: 0,43 kg, 22 cm across
            let drag = air ? 0.5 * 1.2 * 0.25 * 0.038 / 0.43 : 0; func f(_ v: SIMD2<Double>) -> SIMD2<Double> { let s = (v.x * v.x + v.y * v.y).squareRoot(); return SIMD2(0, -g) - v * (drag * s) }
            let a = f(b.v), mid = b.v + a * (h / 2), old = b.p; b.p += mid * h; b.v += f(mid) * h; b.t += h; b.top = max(b.top, b.p.y)
            if b.p.y < 0, b.t > 0.02 { let k = old.y / max(1e-9, old.y - b.p.y); b.p = old + (b.p - old) * k; b.t -= h * (1 - k); done = true }
        }
        let q = V3(Float(b.p.x), Float(b.p.y), 0) * 0.02; ballN.isHidden = false; ballN.simdPosition = q; path.append(q); let pg = Shapes.mesh(path, (0..<Int32(path.count - 1)).flatMap { [$0, $0 + 1] }, .line); pg.firstMaterial = Shapes.paint(Ink.hex(0xffd36b)); pathN.geometry = pg
        if done { ball = nil; shots.insert("\(Lab.worlds[world2].0)\(air ? ", com ar" : ""): \(Lab.short(b.p.x)) m, \(Lab.short(b.t)) s, alto \(Lab.short(b.top)) m", at: 0); shots = Array(shots.prefix(6)); host.knock(120, ballN.simdWorldPosition, 0.6); host.dirty() } else { ball = b }
    }

    // MARK: measuring the real room

    private let marks = SCNNode(); private var spots: [V3] = [], liveN = SCNNode(), liveSaid = "", liveAt: TimeInterval = 0
    private func mark(_ from: V3, _ d: V3) { guard let f = host.solid(from, d) else { host.toast("Ainda não vejo uma superfície aí. Aponte devagar para a parede, a mesa ou o chão.", 4); return }; spots.append(from + d * f); host.knock(900, from + d * f, 0.4); drawMarks(); host.dirty() }
    private func drawMarks() {
        marks.childNodes.forEach { $0.removeFromParentNode() }; marks.addChildNode(liveN); let m = Shapes.paint(Ink.hex(0xffd36b)); m.readsFromDepthBuffer = false
        for p in spots { let g = SCNSphere(radius: 0.008); g.firstMaterial = m; let n = SCNNode(geometry: g); n.simdPosition = p; n.renderingOrder = 30; marks.addChildNode(n) }
        for i in stride(from: 1, to: spots.count, by: 2) { let a = spots[i - 1], b = spots[i], n = SCNNode(geometry: rod(0.003, 1)); n.geometry?.firstMaterial = m; n.renderingOrder = 30; HandView.lay(n, a, b); marks.addChildNode(n); let w = words(Lab.length(simd_distance(a, b)), 0.055, .white, bold: true); w.simdPosition = (a + b) / 2 + V3(0, 0.04, 0); w.geometry?.firstMaterial?.readsFromDepthBuffer = false; face(w); marks.addChildNode(w) }
    }
    static func length(_ m: Float) -> String { m < 1 ? String(format: "%.1f cm", m * 100).replacingOccurrences(of: ".", with: ",") : String(format: "%.2f m", m).replacingOccurrences(of: ".", with: ",") }
    /// While the second end is being chosen, the length so far is shown.
    private func moveMeasure() {
        guard now - liveAt > 0.12 else { return }; liveAt = now; let d = aim?.1 ?? head.forward, from = head.origin; var say = ""; liveN.childNodes.forEach { $0.removeFromParentNode() }
        if let f = host.solid(from, d) { let p = from + d * f; say = "Até aqui: \(Lab.length(f))"; if spots.count % 2 == 1, let a = spots.last { say = Lab.length(simd_distance(a, p)); let n = SCNNode(geometry: rod(0.0016, 1)); n.geometry?.firstMaterial = Shapes.paint(.white, alpha: 0.7); HandView.lay(n, a, p); liveN.addChildNode(n) } }
        if say != liveSaid { liveSaid = say; rightP.stale = true }
    }

    // MARK: voice

    override func heard(_ s: String) -> String? {
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has("desmont|separ") { apart = 1; return "Desmontado." }; if has("^mont|junt") { apart = 0; return "Montado." }; if has("paus|pare") { running = false; return "Parado." }; if has("continu|^gir|anda") { running = true; return "Andando." }
        for m in Mode.allCases where has(BodyModel.plain(m.name).dropLast(1).description) { go(m); return m.name }
        if has("grafico|funcao") { go(.graph); return "Gráficos" }; if has("med(ir|e|ida)") { go(.measure); return "Medir" }
        return nil
    }
    private func say() { host.hear("Diga a conta, como “seno de x vezes cosseno de y”.") { [weak self] t in self?.use(Formula.clean(t).trimmingCharacters(in: .whitespaces)); if let w = self?.wrong, !w.isEmpty { self?.host.toast(w, 4) } } }

    // MARK: boards

    private lazy var leftP = Panel(CGSize(width: 480, height: 820), width: 0.5) { [unowned self] p in
        for (i, m) in Mode.allCases.enumerated() { p.pill("m\(i)", m.name, CGRect(x: 26 + CGFloat(i % 2) * 218, y: 26 + CGFloat(i / 2) * 70, width: 210, height: 62), on: self.mode == m, icon: m.icon, px: 23) { self.go(m) } }
        p.pill("mol", "Moléculas", CGRect(x: 26, y: 306, width: 428, height: 58), icon: "atom", px: 24) { self.host.open(.chem) }
        @MainActor func run(_ y: CGFloat) { p.pill("run", self.running ? "Pausar" : "Continuar", CGRect(x: 26, y: y, width: 428, height: 66), on: !self.running, icon: self.running ? "pause.fill" : "play.fill", px: 26) { self.running.toggle() } }
        @MainActor func rates(_ y: CGFloat) { for (i, r) in [("Lento", 0.25), ("Normal", 1.0), ("Rápido", 3.0)].enumerated() { p.pill("r\(i)", r.0, CGRect(x: 26 + CGFloat(i) * 145, y: y, width: 138, height: 60), on: self.rate == r.1, px: 24) { self.rate = r.1 } } }
        @MainActor func planets(_ y: CGFloat, _ then: @escaping @MainActor () -> Void) { for (i, w) in Lab.worlds.enumerated() { p.pill("w\(i)", w.0, CGRect(x: 26 + CGFloat(i % 2) * 218, y: y + CGFloat(i / 2) * 66, width: 210, height: 58), on: self.world2 == i, px: 24) { self.world2 = i; then() } } }
        switch self.mode {
        case .graph: for (i, s) in Lab.samples.enumerated() { p.pill("s\(i)", s.0, CGRect(x: 26 + CGFloat(i % 2) * 218, y: 392 + CGFloat(i / 2) * 68, width: 210, height: 60), on: self.formula.text == s.1, px: 22) { self.use(s.1) } }; run(690)
        case .engine: p.pill("ap", self.apart > 0 ? "Montar" : "Desmontar", CGRect(x: 26, y: 392, width: 428, height: 66), on: true, icon: "square.3.layers.3d.down.right", px: 26) { self.apart = self.apart > 0 ? 0 : 1 }; run(470); rates(548); p.say("Cilindro 1", 34, 644, 25, Ink.soft); p.say(["Admissão", "Compressão", "Explosão", "Escape"][max(0, self.strokeSaid)], 34, 686, 38, bold: true); for (i, c) in [0x4aa3ff, 0xffd36b, 0xff5a1e, 0x8a8a92].enumerated() { p.fill(CGRect(x: 34 + CGFloat(i) * 104, y: 726, width: 96, height: 16), Ink.hex(c, i == self.strokeSaid ? 1 : 0.25), 8) }
        case .gears: p.pill("ap", self.apart > 0 ? "Montar" : "Desmontar", CGRect(x: 26, y: 392, width: 428, height: 66), on: true, px: 26) { self.apart = self.apart > 0 ? 0 : 1 }; run(470); rates(548); for (i, h) in Epicycle.Held.allCases.enumerated() { p.pill("h\(i)", h.name, CGRect(x: 26 + CGFloat(i) * 145, y: 626, width: 138, height: 60), on: self.still == h, px: 20) { self.still = h } }; for (i, q) in Lab.sets.enumerated() { p.pill("g\(i)", "\(q.0) e \(q.1)", CGRect(x: 26 + CGFloat(i) * 145, y: 704, width: 138, height: 60), on: self.set.sun == q.0, px: 23) { self.set.sun = q.0; self.set.planet = q.1; self.stage.childNodes.forEach { $0.removeFromParentNode() }; self.buildGears() } }
        case .bridge: for (i, k) in Truss.Kind.allCases.enumerated() { p.pill("k\(i)", k.name, CGRect(x: 26 + CGFloat(i) * 145, y: 392, width: 138, height: 62), on: self.truss.kind == k, px: 24) { self.truss = Truss(k); self.stage.childNodes.forEach { $0.removeFromParentNode() }; self.buildBridge() } }; p.say("Peso do caminhão", 34, 494, 25, Ink.soft); for (i, w) in [10.0, 40, 120, 250].enumerated() { p.pill("t\(i)", "\(Int(w)) t", CGRect(x: 26 + CGFloat(i) * 109, y: 520, width: 102, height: 62), on: self.weight == w, px: 24) { self.weight = w; self.bridgeAt = -1 } }; run(606)
        case .arms: planets(392) { self.arms.g = Lab.worlds[self.world2].1; self.twin.g = self.arms.g }; run(540); p.pill("again", "Soltar de novo", CGRect(x: 26, y: 618, width: 428, height: 62), px: 25) { self.stage.childNodes.forEach { $0.removeFromParentNode() }; self.buildArms() }
        case .charges: p.pill("pos", "Carga +", CGRect(x: 26, y: 392, width: 210, height: 72), on: true, icon: "plus", px: 26) { self.newCharge(1) }; p.pill("neg", "Carga −", CGRect(x: 244, y: 392, width: 210, height: 72), on: true, icon: "minus", px: 26) { self.newCharge(-1) }; p.pill("pop", "Tirar a última", CGRect(x: 26, y: 480, width: 428, height: 62), px: 25) { if let c = self.charges.popLast() { c.node.removeFromParentNode(); self.fieldStale = true } }
        case .shot: p.say("Velocidade: \(Int(self.speed)) m/s", 34, 410, 27, bold: true); p.pill("v-", "", CGRect(x: 300, y: 384, width: 74, height: 56), icon: "minus", px: 26) { self.speed = max(2, self.speed - 2) }; p.pill("v+", "", CGRect(x: 380, y: 384, width: 74, height: 56), icon: "plus", px: 26) { self.speed = min(60, self.speed + 2) }
            p.say("Ângulo: \(Int(self.angle))°", 34, 478, 27, bold: true); p.pill("a-", "", CGRect(x: 300, y: 452, width: 74, height: 56), icon: "minus", px: 26) { self.angle = max(5, self.angle - 5) }; p.pill("a+", "", CGRect(x: 380, y: 452, width: 74, height: 56), icon: "plus", px: 26) { self.angle = min(90, self.angle + 5) }
            planets(526) {}; p.pill("air", "Com ar", CGRect(x: 26, y: 664, width: 210, height: 62), on: self.air, px: 25) { self.air.toggle() }; p.pill("fire", "Lançar", CGRect(x: 244, y: 664, width: 210, height: 62), on: true, icon: "scope", px: 26) { self.fire() }
        case .measure: p.pill("undo", "Desfazer", CGRect(x: 26, y: 392, width: 210, height: 66), px: 25) { if !self.spots.isEmpty { self.spots.removeLast(); self.drawMarks() } }; p.pill("clear", "Limpar", CGRect(x: 244, y: 392, width: 210, height: 66), px: 25) { self.spots = []; self.drawMarks() }
        }
    }

    private lazy var rightP = Panel(CGSize(width: 480, height: 620), width: 0.48) { [unowned self] p in
        @MainActor func body(_ t: String, _ y: CGFloat = 96, _ h: CGFloat = 330) { p.text(t, CGRect(x: 34, y: y, width: 412, height: h), 26, Ink.soft) }
        switch self.mode {
        case .graph:
            p.say("z =", 34, 52, 34, bold: true); let r = CGRect(x: 26, y: 84, width: 428, height: 120), hot = p.area("edit", r) { self.keys.panel.away.toggle() }; p.fill(r, hot ? Ink.hot : Ink.hex(0x0f0e13), 24); p.text(self.writing + (self.keys.panel.away ? "" : "|"), r.insetBy(dx: 18, dy: 14), 29)
            if !self.wrong.isEmpty { p.say(self.wrong, 34, 226, 22, Ink.hex(0xffb09a), max: 412) }
            p.pill("write", "Escrever", CGRect(x: 26, y: 246, width: 210, height: 66), on: !self.keys.panel.away, icon: "keyboard", px: 24) { self.keys.panel.away.toggle() }; p.pill("say", "Falar", CGRect(x: 244, y: 246, width: 210, height: 66), icon: "mic.fill", px: 24) { self.say() }
            p.say("De −\(Lab.short(self.reachX)) a \(Lab.short(self.reachX))", 34, 354, 26, max: 250); p.pill("z-", "", CGRect(x: 300, y: 326, width: 74, height: 56), icon: "minus.magnifyingglass", px: 26) { self.reachX = min(50, self.reachX * 1.6); self.wipe(); self.buildGraph() }; p.pill("z+", "", CGRect(x: 380, y: 326, width: 74, height: 56), icon: "plus.magnifyingglass", px: 26) { self.reachX = max(0.5, self.reachX / 1.6); self.wipe(); self.buildGraph() }
            p.say(self.probeText.isEmpty ? "Aponte para a superfície e leia o valor." : self.probeText, 34, 424, 24, .left, bold: !self.probeText.isEmpty, self.probeText.isEmpty ? Ink.soft : Ink.hex(0xffd36b), max: 412); p.text("Use x, y, r (distância do centro) e t (tempo). A altura é ajustada para caber.", CGRect(x: 34, y: 456, width: 412, height: 120), 23, Ink.soft)
        case .engine, .gears:
            if let s = self.picked, let q = self.info[s] { p.say(q.0, 34, 54, 35, bold: true, max: 412); body(q.1) } else if self.mode == .engine { p.say("Motor de quatro tempos", 34, 54, 32, bold: true, max: 412); body("Quatro cilindros em linha, que explodem na ordem 1, 3, 4, 2. Curso de 9 cm e bielas de 14 cm, em tamanho real.\n\nEscolha uma peça para saber o que ela faz.") } else { p.say("Engrenagens planetárias", 34, 54, 31, bold: true, max: 412); body("Com a mesma peça se fazem marchas diferentes, só mudando o que fica parado. Os dentes têm perfil de involuta, como os de verdade.\n\nAs marcas vermelhas ajudam a contar as voltas.") }
            if self.mode == .gears { let r = self.set.ratio(self.still); p.say("Redução", 34, 470, 25, Ink.soft); p.say("\(Lab.short(abs(r))) para 1", 34, 512, 40, bold: true); p.say(r < 0 ? "A saída gira ao contrário." : "A saída gira para o mesmo lado.", 34, 556, 23, Ink.soft) }
        case .bridge:
            let mpa = self.loudest / 0.006 / 1e6, low = (self.truss.moved.map { $0.y }.min() ?? 0) * -1000; p.say("Ponte \(self.truss.kind.name)", 34, 54, 35, bold: true); body("Azul: barra esticada. Vermelho: barra apertada. Vão de 30 m, aço, barras de 60 cm². O balanço está 30 vezes maior que o real.", 90, 190)
            p.say("Barra mais carregada", 34, 306, 24, Ink.soft); p.say("\(Int(self.loudest / 9810)) t, \(Int(mpa)) MPa", 34, 346, 36, bold: true); p.say("Desce \(Lab.short(low)) mm", 34, 394, 27, Ink.soft)
            let bad = mpa > 250; p.fill(CGRect(x: 26, y: 430, width: 428, height: 76), Ink.hex(bad ? 0x7a2019 : 0x1f5a3c), 24); p.say(bad ? "Passa do limite do aço (250 MPa)" : "Aguenta: \(Lab.short(250 / max(1, mpa))) vezes de folga", 240, 468, 25, .centre, bold: true, .white, max: 400); p.text("Não conta a flambagem, quando uma barra fina apertada entorta.", CGRect(x: 34, y: 522, width: 412, height: 80), 21, Ink.soft)
        case .arms: p.say("Pêndulo duplo", 34, 54, 35, bold: true); body("Dois pêndulos quase iguais: o laranja começou com 0,06° de diferença. As contas são as mesmas, e mesmo assim cada um acaba indo para um lado. Isso é o caos.\n\nSegure uma bola para puxar."); p.say(["Ainda juntos", "Começando a se separar", "Cada um para o seu lado"][self.gapSaid], 34, 470, 28, bold: true, max: 412)
        case .charges: p.say("Campo elétrico", 34, 54, 35, bold: true); body("As linhas saem das cargas positivas, em vermelho, e chegam às negativas, em azul. Onde estão juntas, a força é maior.\n\nSegure uma carga e leve para outro lugar. Com a mão, dá para afastar e aproximar.")
        case .shot: p.say("Lançamento", 34, 54, 35, bold: true); if self.shots.isEmpty { body("Escolha a velocidade, o ângulo e o planeta. Com o ar ligado, a bola é uma de futebol e o ar é o da Terra.\n\nEm que ângulo ela vai mais longe? E com ar?") }; for (i, s) in self.shots.enumerated() { p.text(s, CGRect(x: 34, y: 96 + CGFloat(i) * 82, width: 412, height: 78), 24, i == 0 ? Ink.text : Ink.soft) }
        case .measure: p.say("Medir a sala", 34, 54, 35, bold: true); body("Marque dois pontos em coisas reais: a medida aparece entre eles. Num iPad com LiDAR o erro costuma ser de 1 ou 2 cm. Sem ele, pode ser maior.", 90, 220); p.say(self.liveSaid.isEmpty ? "Procurando uma superfície…" : self.liveSaid, 34, 350, 36, .left, bold: true, Ink.hex(0xffd36b), max: 412); p.say("Medidas: \(self.spots.count / 2)", 34, 410, 26, Ink.soft)
        }
    }
}
