import SceneKit
import UIKit

/// The human body, at its real size, to look into and take apart.
@MainActor
final class BodyRoom: World {
    private enum View: Int, CaseIterable {
        case all, bones, joints, muscles, digestive, breathing, blood, nerves, urinary, glands
        var name: String { ["Tudo", "Ossos", "Ligamentos", "Músculos", "Digestório", "Respiratório", "Circulatório", "Nervoso", "Urinário", "Glândulas"][rawValue] }
    }
    private var model: BodyModel?, loading = false
    private let inner = SCNNode(), loose = SCNNode()
    private var nodes: [SCNNode] = [], kinds: [SCNMaterial] = [], sources: [SCNGeometrySource] = []
    private var view = View.all, on = [false, true, true, true, true, true, true], ghost = false     // layers; ghost: the skin as glass
    private var hidden: Set<Int> = [], picked: Int?, pulled: [Int: SCNNode] = [:], alone = false, open: Float = 0, openTo: Float = 0
    private var aimed: Int?, aimAt: TimeInterval = 0, carry: (part: Int, far: Float, off: V3)?, started: V3?, quiz: Int?, right = 0, asked = 0, found: [Int] = [], reading = false

    override var boards: [(Panel, Edge)] { [(leftP, .left), (rightP, .right)] }

    override func enter() {
        sizes = 0.15...30; pitches = -1.3...1.3; size = 1; turner.addChildNode(inner); inner.addChildNode(loose); whole()
        if CommandLine.arguments.contains("-prova"), UserDefaults.standard.integer(forKey: "modo") == 1 { ghost = true; on[0] = false }
        let shade = SCNNode(geometry: SCNPlane(width: 2.4, height: 2.4)), m = SCNMaterial(); m.lightingModel = .shadowOnly; shade.geometry?.firstMaterial = m
        shade.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0)); shade.castsShadow = false; inner.addChildNode(shade)
        guard model == nil, !loading else { return }
        loading = true; host.toast("Montando o corpo humano…", 6)
        DispatchQueue.global(qos: .userInitiated).async {
            let m = Kept.data("Corpo", "bin").flatMap { BodyModel($0) }
            DispatchQueue.main.async { [weak self] in self?.ready(m) }
        }
    }

    private func ready(_ m: BodyModel?) {
        loading = false; guard let m else { host.toast("Não encontrei o arquivo do corpo humano dentro do app.", 8); return }
        model = m; kinds = m.kinds.map(BodyRoom.stuff)
        var way = [CGPoint](repeating: .zero, count: m.spots.count), deep = way
        for p in m.parts { let w = BodyModel.way(p); for i in Set(m.index[p.first..<(p.first + p.count)]) { way[Int(i)] = CGPoint(x: CGFloat(w.x), y: CGFloat(w.y)); deep[Int(i)] = CGPoint(x: CGFloat(w.z), y: 0) } }
        sources = [SCNGeometrySource(vertices: m.spots.map { SCNVector3($0) }), SCNGeometrySource(normals: m.normals.map { SCNVector3($0) }), SCNGeometrySource(textureCoordinates: way), SCNGeometrySource(textureCoordinates: deep)]
        nodes = BodyModel.layers.indices.map { _ in let n = SCNNode(); inner.addChildNode(n); return n }
        build(); host.dirty(); host.toast("Toque numa parte para saber o nome. Segure a parte escolhida e puxe para tirá-la.", 7)
    }

    /// Colours and shine of each tissue.
    private static func stuff(_ k: String) -> SCNMaterial {
        let look: (Int, CGFloat, CGFloat)
        switch k {
        case "bone": look = (0xe9dcc0, 0.55, 0.1); case "tooth": look = (0xf6f1e4, 0.2, 0.8); case "cartilage": look = (0xc9d6da, 0.35, 0.4); case "tendon": look = (0xdfd3bd, 0.4, 0.3); case "fat": look = (0xe8c860, 0.4, 0.4)
        case "muscle": look = (0xa23a34, 0.42, 0.35); case "skin": look = (0xd9a58a, 0.5, 0.1); case "artery": look = (0xc7201f, 0.3, 0.6); case "vein": look = (0x2f56a8, 0.3, 0.6); case "nerve": look = (0xecc94b, 0.4, 0.3)
        case "brain": look = (0xd9a7a0, 0.35, 0.6); case "brain_white": look = (0xe9e0d4, 0.4, 0.4); case "heart": look = (0x9c2a2a, 0.3, 0.8); case "valve": look = (0xe6d9c4, 0.35, 0.4); case "lung": look = (0xd58f8f, 0.5, 0.3); case "airway": look = (0xd8cdbb, 0.4, 0.4)
        case "liver": look = (0x7a2f24, 0.25, 0.9); case "gallbladder": look = (0x4f7a3a, 0.25, 0.9); case "stomach": look = (0xcf8d7e, 0.3, 0.7); case "intestine": look = (0xd59a8b, 0.3, 0.7); case "pancreas": look = (0xdcb27a, 0.4, 0.5); case "spleen": look = (0x6e2438, 0.28, 0.8)
        case "kidney": look = (0x8e3b2f, 0.28, 0.8); case "bladder": look = (0xdab08c, 0.35, 0.5); case "gland": look = (0xd9a45c, 0.4, 0.5); case "tongue": look = (0xc4615f, 0.4, 0.5); case "mucosa": look = (0xc9706c, 0.3, 0.7); case "genital": look = (0xcf9a88, 0.45, 0.3)
        case "eye": look = (0xf4f0ea, 0.12, 1); case "iris": look = (0x4b7a9a, 0.2, 1); case "cornea": look = (0xdfeaf0, 0.05, 1); case "duct": look = (0xb9b45a, 0.35, 0.5)
        default: look = (0xd2b8a0, 0.4, 0.4)
        }
        let m = Shapes.real(Ink.hex(look.0), rough: look.1, clear: look.2); m.isDoubleSided = true
        if k == "cornea" { m.transparency = 0.35 }
        BodyRoom.apart(m); return m
    }

    /// Each part carries the way it goes when the body comes apart, so that the graphics chip moves them all at once.
    private static func apart(_ m: SCNMaterial) {
        m.shaderModifiers = [.geometry: "uniform float aberto;\n_geometry.position.xyz += float3(_geometry.texcoords[0].x, _geometry.texcoords[0].y, _geometry.texcoords[1].x) * aberto;"]
        m.setValue(NSNumber(value: 0), forKey: "aberto")
    }

    // MARK: what shows

    private func fits(_ p: BodyModel.Part) -> Bool {
        let k = model?.kinds[p.kind] ?? ""
        switch view {
        case .all: return on[p.layer]
        case .bones: return p.layer == 2 && ["bone", "tooth"].contains(k)
        case .joints: return p.layer == 2
        case .muscles: return p.layer == 1 || p.layer == 2 && k == "bone"
        case .digestive: return p.layer == 3 && ["stomach", "intestine", "liver", "gallbladder", "pancreas", "tongue", "duct", "mucosa"].contains(k)
        case .breathing: return p.layer == 3 && ["lung", "airway", "mucosa"].contains(k) || p.known == "Diaphragm" || p.known.contains("oid cartilage")
        case .blood: return p.layer == 4 || p.layer == 5 || ["heart", "valve"].contains(k)
        case .nerves: return p.layer == 6
        case .urinary: return ["kidney", "bladder"].contains(k) || p.known == "Ureter" || p.known == "Urethra" || p.known == "Renal pelvis"
        case .glands: return k == "gland"
        }
    }

    private func shows(_ i: Int) -> Bool {
        guard let m = model else { return false }
        if alone { return i == picked || pulled[i] != nil }
        return !hidden.contains(i) && (fits(m.parts[i]) || i == picked)
    }

    /// Puts together the triangles that show. The chosen part and those taken out have a node of their own.
    private func build() {
        guard let m = model else { return }
        var lists = [[Int: Data]](repeating: [:], count: nodes.count)
        m.index.withUnsafeBufferPointer { b in
            guard let base = b.baseAddress else { return }
            for i in m.parts.indices where shows(i) && i != picked && pulled[i] == nil {
                let p = m.parts[i]; if ghost, p.layer == 0 { continue }
                lists[p.layer][p.kind, default: Data()].append(UnsafeBufferPointer(start: base + p.first, count: p.count))
            }
        }
        for (l, n) in nodes.enumerated() {
            let ks = lists[l].keys.sorted(); guard !ks.isEmpty else { n.geometry = nil; continue }
            let g = SCNGeometry(sources: sources, elements: ks.map { k in let d = lists[l][k] ?? Data(); return SCNGeometryElement(data: d, primitiveType: .triangles, primitiveCount: d.count / 12, bytesPerIndex: 4) })
            g.materials = ks.map { kinds[$0] }; n.geometry = g
        }
        glass(); spread(); host.dirty()
    }

    /// The skin as thin glass around the rest.
    private let film = SCNNode()
    private func glass() {
        guard let m = model, ghost, !alone, let p = m.parts.first(where: { $0.layer == 0 }) else { film.geometry = nil; return }
        if film.parent == nil { inner.addChildNode(film); film.castsShadow = false; film.renderingOrder = 20 }
        guard film.geometry == nil else { return }
        let g = SCNGeometry(sources: Array(sources.prefix(2)), elements: [piece(p)]), s = Shapes.glass(0xbfe4ff, 0.14); g.firstMaterial = s; film.geometry = g
    }

    private func piece(_ p: BodyModel.Part) -> SCNGeometryElement {
        guard let m = model else { return SCNGeometryElement() }
        let d = m.index.withUnsafeBufferPointer { b in Data(buffer: UnsafeBufferPointer(rebasing: b[p.first..<(p.first + p.count)])) }
        return SCNGeometryElement(data: d, primitiveType: .triangles, primitiveCount: p.count / 3, bytesPerIndex: 4)
    }

    private func own(_ i: Int) -> SCNNode {
        if let n = pulled[i] { return n }
        guard let m = model else { return SCNNode() }
        let g = SCNGeometry(sources: sources, elements: [piece(m.parts[i])]), s = BodyRoom.stuff(m.kinds[m.parts[i].kind]); g.firstMaterial = s
        let n = SCNNode(geometry: g); loose.addChildNode(n); return n
    }
    private var chosen: SCNNode?

    private func pick(_ i: Int?) {
        if i == picked { return }
        if let old = picked { if let n = pulled[old] { glow(n, false) } else { chosen?.removeFromParentNode() } }
        chosen = nil; picked = i
        if let i { let n = own(i); chosen = n; glow(n, true) }
        build()
    }

    private func glow(_ n: SCNNode, _ on: Bool) { n.geometry?.firstMaterial?.emission.contents = on ? Ink.hex(0x1f8fa0) : UIColor.black; n.geometry?.firstMaterial?.emission.intensity = 0.55 }

    private func spread() {
        let v = NSNumber(value: open); for m in kinds { m.setValue(v, forKey: "aberto") }
        for n in loose.childNodes { n.geometry?.firstMaterial?.setValue(v, forKey: "aberto") }
    }

    /// The whole body, standing on the floor.
    private func whole() {
        alone = false; inner.simdPosition = V3(0, -0.88, 0); size = 1; yaw = 0; pitch = 0; home = (0, floor + 0.88 - head.origin.y, stereo ? 1.7 : 1.9); putStand()
    }

    /// One part by itself, large and at the height of the eyes.
    private func isolate() {
        guard let m = model, let i = picked else { return }
        let p = m.parts[i]; alone = true; open = 0; openTo = 0; if let n = pulled[i] { n.simdPosition = V3() }
        inner.simdPosition = -p.middle; size = max(0.6, min(25, 0.42 / max(0.01, simd_reduce_max(p.size)))); home = (0, -0.06, 1.0); pitch = 0; putStand(); build()
    }

    override func recentre() { home.up = alone ? -0.06 : floor + 0.88 - head.origin.y; putStand() }

    // MARK: hands

    private func ray(_ from: V3, _ d: V3) -> (V3, V3) { let m = inner.simdWorldTransform.inverse; return (m.point(from), m.direction(d)) }

    private func find(_ from: V3, _ d: V3) -> (part: Int, far: Float)? {
        guard let m = model else { return nil }
        let (o, v) = ray(from, d), k = simd_length(v), u = v / max(k, 1e-6)
        var best = m.hit(o, u, open: open) { self.shows($0) && self.pulled[$0] == nil && !(self.ghost && m.parts[$0].layer == 0) }
        for (i, n) in pulled where shows(i) { if let h = m.hit(o - n.simdPosition, u, open: open, { $0 == i }), h.far < best?.far ?? 1e9 { best = h } }
        return best.map { ($0.part, $0.far / max(k, 1e-6)) }
    }

    override func hover(_ from: V3, _ d: V3?) -> String? {
        guard let d, model != nil else { aimed = nil; return nil }
        // Looking for what is under the eye is much work, so it is done a few times a second.
        if now > aimAt { aimAt = now + 0.2; let was = aimed; aimed = find(from, d)?.part; if aimed != was { rightP.stale = true } }
        return aimed.map { "p\($0)" }
    }

    override func press(_ from: V3, _ g: Grip) -> Bool {
        _ = super.press(from, g); carry = nil; started = g.line
        guard g.other == nil, let h = find(from, g.line), let m = model else { return true }
        if h.part == picked {
            let n = own(h.part), hit = inner.simdWorldTransform.inverse.point(from + g.line * h.far)
            carry = (h.part, h.far, n.simdPosition - hit); return true
        }
        if let q = quiz {
            let want = m.parts[q], got = m.parts[h.part]
            if want.known == got.known { host.toast("Certo! \(want.name).", 3); host.knock(1200, stand.simdPosition, 0.7); right += 1; ask() } else { host.toast("Essa parte é: \(got.name). Tente de novo.", 4); host.knock(200, stand.simdPosition, 0.5) }
            host.dirty(); return true
        }
        pick(h.part); return true
    }

    override func drag(_ from: V3, _ g: Grip, _ dt: Float) {
        guard let c = carry, g.other == nil, let s = started else { super.drag(from, g, dt); return }
        // A short pinch only chooses; the part comes along once the hand really moves.
        if pulled[c.part] == nil { guard angle(s, g.line) > 0.02, let n = chosen else { return }; pulled[c.part] = n; host.knock(700, stand.simdPosition, 0.4) }
        guard let n = pulled[c.part] else { return }
        let at = inner.simdWorldTransform.inverse.point(from + g.line * c.far) + c.off; n.simdPosition = mix3(n.simdPosition, at, 1 - exp(-dt * 16))
    }
    override func drop() { super.drop(); if carry != nil { host.dirty() }; carry = nil }

    private var going: [Int] = []
    private func giveBack() { going = Array(pulled.keys); hidden = [] ; if alone { whole() }; if going.isEmpty { build() } }

    override func step(_ dt: Float) {
        if abs(open - openTo) > 0.001 { open += (openTo - open) * (1 - exp(-dt * 5)); if abs(open - openTo) < 0.002 { open = openTo }; spread() }
        guard !going.isEmpty else { return }
        for i in going { guard let n = pulled[i] else { continue }; n.simdPosition *= exp(-dt * 7); if simd_length(n.simdPosition) < 0.002 { if i == picked { n.simdPosition = V3() } else { n.removeFromParentNode() }; pulled[i] = nil } }
        going.removeAll { pulled[$0] == nil }; if going.isEmpty { build() }
    }

    // MARK: studying

    private func ask() {
        guard let m = model else { return }
        let good = m.parts.indices.filter { shows($0) && BodyModel.about[m.parts[$0].known] != nil }; guard let i = good.randomElement() else { quiz = nil; host.toast("Mostre mais partes do corpo para eu poder perguntar.", 4); return }
        pick(nil); quiz = i; asked += 1; host.toast("Onde fica: \(plainName(m.parts[i]))?", 5); host.say("Onde fica: \(plainName(m.parts[i]))?"); host.dirty()
    }
    private func plainName(_ p: BodyModel.Part) -> String { p.name.replacingOccurrences(of: " (esquerd[oa]s?|direit[oa]s?)$", with: "", options: .regularExpression) }

    private func search(_ t: String) -> String? {
        guard let m = model else { return nil }
        let list = m.named(t); guard let i = list.first else { return nil }
        if m.parts[i].layer == 0 { on[0] = true } ; hidden.remove(i); quiz = nil; alone = false; found = list; pick(i); isolate(); return m.parts[i].name
    }

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        guard model != nil else { return nil }
        if has("desmont|separ|explod|abr\\w* o corpo") { openTo = 1; if alone { whole(); build() }; return "Desmontando." }
        if has("remont|junt|mont\\w* .*corpo|corpo inteiro|devolv") { openTo = 0; giveBack(); return "Montado." }
        for v in View.allCases where v != .all && has(String(BodyModel.plain(v.name).prefix(6))) { set(v); return v.name }
        if has("isol"), picked != nil, t.split(separator: " ").count < 3 { isolate(); return "Isolado." }
        if has("mostr|onde|isol|ache|encontr|procur|quero ver"), let n = search(t) { return n }
        return nil
    }

    private func set(_ v: View) { view = v; hidden = []; if alone { whole() }; pick(nil); build() }

    // MARK: boards

    private lazy var leftP = Panel(CGSize(width: 480, height: 860), width: 0.5) { [unowned self] p in
        p.say("Corpo humano", 34, 54, 36, bold: true, max: 410)
        for (i, v) in View.allCases.enumerated() { p.pill("v\(i)", v.name, CGRect(x: 26 + CGFloat(i % 2) * 218, y: 96 + CGFloat(i / 2) * 68, width: 210, height: 60), on: self.view == v, px: 25) { self.set(v) } }
        if self.view == .all {
            p.say("Camadas", 34, 462, 26, Ink.soft)
            for (i, n) in BodyModel.layers.enumerated() { p.pill("l\(i)", n, CGRect(x: 26 + CGFloat(i % 3) * 145, y: 488 + CGFloat(i / 3) * 62, width: 138, height: 55), on: self.on[i], px: 22) { self.on[i].toggle(); if i == 0 { self.ghost = false }; self.build() } }
        } else { p.text("Escolha “Tudo” para ligar e desligar cada camada.", CGRect(x: 34, y: 470, width: 410, height: 80), 25, Ink.soft) }
        p.pill("ghost", "Pele de vidro", CGRect(x: 172, y: 612, width: 282, height: 55), on: self.ghost, px: 23) { self.ghost.toggle(); if self.ghost { self.on[0] = false }; self.film.geometry = nil; self.build() }
        p.pill("open", self.openTo > 0 ? "Juntar tudo" : "Desmontar", CGRect(x: 26, y: 690, width: 210, height: 70), on: self.openTo > 0, px: 27) { if self.alone { self.whole(); self.build() }; self.openTo = self.openTo > 0 ? 0 : 1 }
        p.pill("back", "Devolver partes", CGRect(x: 244, y: 690, width: 210, height: 70), px: 24) { self.openTo = 0; self.giveBack() }
        p.pill("quiz", self.quiz == nil ? "Testar o que sei" : "Parar o teste", CGRect(x: 26, y: 772, width: 428, height: 66), on: self.quiz != nil, icon: "questionmark.circle.fill", px: 26) { if self.quiz != nil { self.quiz = nil; self.host.toast("Você acertou \(self.right).", 4) } else { self.right = 0; self.asked = 0; if self.alone { self.whole(); self.build() }; self.ask() } }
    }

    private lazy var rightP = Panel(CGSize(width: 500, height: 640), width: 0.5) { [unowned self] p in
        guard let m = self.model else { p.say(self.loading ? "Carregando…" : "Sem modelo", 34, 60, 34, bold: true); return }
        if self.reading {
            p.say("Créditos", 34, 54, 34, bold: true)
            p.text("Modelos: Z-Anatomy, de Gauthier Kervyn e Marcin Zielinski, licença CC BY-SA 4.0, feitos a partir de BodyParts3D, © The Database Center for Life Science, licença CC BY-SA 2.1 Japão. As malhas foram simplificadas e os nomes traduzidos para este app, e continuam na licença CC BY-SA 4.0. Serve para estudar, não para decisões médicas.", CGRect(x: 34, y: 96, width: 432, height: 420), 25, Ink.soft)
            p.pill("ok", "Voltar", CGRect(x: 30, y: 544, width: 440, height: 70), px: 27) { self.reading = false }; return
        }
        if let q = self.quiz {
            p.say("Teste", 34, 54, 34, bold: true); p.text("Onde fica: \(self.plainName(m.parts[q]))?", CGRect(x: 34, y: 100, width: 432, height: 150), 34); p.say("Certas: \(self.right)", 34, 290, 28, Ink.soft)
            p.pill("skip", "Mostrar a resposta", CGRect(x: 30, y: 450, width: 440, height: 74), px: 27) { self.quiz = nil; self.pick(q) }; p.pill("other", "Outra pergunta", CGRect(x: 30, y: 536, width: 440, height: 74), px: 27) { self.ask() }; return
        }
        guard let i = self.picked else {
            let n = m.parts.indices.reduce(0) { $0 + (self.shows($1) ? 1 : 0) }
            p.say(self.aimed.map { m.parts[$0].name } ?? "Escolha uma parte", 34, 60, 34, bold: true, max: 432); p.text("\(n) estruturas à vista, de \(m.parts.count). Toque em uma para saber o nome. Duas mãos aumentam o modelo.", CGRect(x: 34, y: 110, width: 432, height: 170), 27, Ink.soft)
            p.pill("say", "Procurar pela voz", CGRect(x: 30, y: 458, width: 440, height: 74), on: true, icon: "mic.fill", px: 27) { self.listen() }; p.pill("credit", "Créditos dos modelos", CGRect(x: 30, y: 544, width: 440, height: 66), px: 25) { self.reading = true }; return
        }
        let q = m.parts[i], cm = q.size * 100
        p.text(q.name, CGRect(x: 34, y: 30, width: 432, height: 96), 34); p.say("\(BodyModel.layers[q.layer]) · \(q.known)", 34, 146, 23, Ink.soft, max: 432)
        p.text(BodyModel.about[q.known] ?? "", CGRect(x: 34, y: 172, width: 432, height: 160), 26)
        p.say(String(format: "Medidas: %.1f × %.1f × %.1f cm", cm.x, cm.y, cm.z).replacingOccurrences(of: ".", with: ","), 34, 352, 24, Ink.soft, max: 432)
        p.pill("alone", self.alone ? "Ver no corpo" : "Isolar", CGRect(x: 30, y: 382, width: 216, height: 70), on: self.alone, px: 27) { if self.alone { self.whole(); self.build() } else { self.isolate() } }
        p.pill("hide", "Esconder", CGRect(x: 254, y: 382, width: 216, height: 70), px: 27) { self.hidden.insert(i); if self.alone { self.whole() }; if let n = self.pulled[i] { n.removeFromParentNode(); self.pulled[i] = nil }; self.pick(nil); self.build() }
        p.pill("hear", "Ouvir", CGRect(x: 30, y: 462, width: 216, height: 70), icon: "speaker.wave.2.fill", px: 27) { self.host.say(q.name + ". " + (BodyModel.about[q.known] ?? "")) }
        p.pill("say", "Procurar", CGRect(x: 254, y: 462, width: 216, height: 70), icon: "mic.fill", px: 27) { self.listen() }
        p.pill("none", "Pronto", CGRect(x: 30, y: 542, width: 440, height: 70), px: 27) { if self.alone { self.whole() }; self.pick(nil); self.build() }
    }

    private func listen() { host.hear("Diga o nome, como “fêmur esquerdo” ou “nervo mediano”.") { [weak self] t in guard let self else { return }; if search(t) == nil { host.toast("Não encontrei “\(t)” no modelo.", 4) } } }
}
