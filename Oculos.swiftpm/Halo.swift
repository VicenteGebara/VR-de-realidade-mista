import SceneKit
import UIKit
import simd

/// The assistant's figure of light: thin rings that turn, and a core that answers to the voice.
@MainActor
final class Halo {
    enum Mood: Int { case rest, listen, think, speak }
    let node = SCNNode()
    private var rings: [(SCNNode, V3, Float)] = [], core = SCNNode(), dots = SCNNode(), bars: [SCNNode] = [], beat: Float = 0, clock: Float = 0, mood = Mood.rest
    private let main = Shapes.paint(Ink.hex(0x5fe3f2), alpha: 0.9, add: true), soft = Shapes.paint(Ink.hex(0xb79cff), alpha: 0.55, add: true), inside = Shapes.paint(Ink.hex(0x9ff4ff), alpha: 0.85, add: true)

    init() {
        [main, soft, inside].forEach { $0.readsFromDepthBuffer = false }
        func arc(_ r: Float, _ from: Float, _ to: Float, _ w: Float) -> SCNGeometry? {
            let k = max(3, Int((to - from) * 14)), one = (to - from) / Float(k); var p: [V3] = []
            for i in 0...k { let a: Float = from + one * Float(i); p.append(V3(r * cos(a), r * sin(a), 0)) }
            return Shapes.tube(p, w, sides: 6)
        }
        let ticks: [(Float, Float)] = (0..<36).map { i in let a = Float(i) * 0.1745; return (a, a + 0.06) }
        // Every ring is made of pieces of a circle, each ring its own.
        var plan: [(Float, [(Float, Float)], Float, V3, Float, Bool)] = []
        plan.append((0.118, [(0.1, 2.6), (3.0, 4.1), (4.4, 6.1)], 0.0011, V3(0, 0, 1), 0.35, false))
        plan.append((0.104, ticks, 0.0024, V3(0, 0, -1), 0.22, true))
        plan.append((0.088, [(0, 1.3), (2.1, 3.4), (4.2, 5.5)], 0.0016, V3(0.25, 0.1, 1), -0.8, false))
        plan.append((0.074, [(0.4, 5.6)], 0.0009, V3(1, 0.3, 0.2), 0.9, true))
        plan.append((0.066, [(0, 6.2832)], 0.0007, V3(0.2, 1, 0.1), -0.7, false))
        for (r, cuts, w, axis, speed, second) in plan {
            let n = SCNNode(); for (a, b) in cuts { if let g = arc(r, a, b, w) { g.firstMaterial = second ? soft : main; n.addChildNode(SCNNode(geometry: g)) } }
            n.childNodes.forEach { $0.renderingOrder = 120; $0.castsShadow = false }; let flat = n.flattenedClone(); flat.renderingOrder = 120; flat.castsShadow = false; node.addChildNode(flat); rings.append((flat, simd_normalize(axis), speed))
        }
        // Points on a ball, spread evenly.
        var v: [V3] = [], idx: [Int32] = []; let tiny: Float = 0.0009
        for i in 0..<220 {
            let y: Float = 1 - (Float(i) + 0.5) / 110, a: Float = Float(i) * 2.39996, q: Float = (1 - y * y).squareRoot()
            let c = V3(cos(a) * q, y, sin(a) * q) * 0.05, u: V3 = simd_normalize(simd_cross(c, V3(0.3, 1, 0.2))) * tiny, w: V3 = simd_normalize(simd_cross(c, u)) * tiny, k = Int32(v.count)
            v.append(c - u - w); v.append(c + u - w); v.append(c + u + w); v.append(c - u + w); idx += [k, k + 1, k + 2, k, k + 2, k + 3]
        }
        let g = Shapes.mesh(v, idx); g.firstMaterial = inside; dots.geometry = g; dots.renderingOrder = 121; dots.castsShadow = false; node.addChildNode(dots)
        let s = SCNSphere(radius: 0.02); s.segmentCount = 32; let glow = Shapes.paint(Ink.hex(0x9ff4ff), alpha: 0.5, add: true); glow.readsFromDepthBuffer = false; s.firstMaterial = glow; core.geometry = s; core.renderingOrder = 122; core.castsShadow = false; node.addChildNode(core)
        for i in 0..<28 { let a = Float(i) / 28 * 2 * .pi, b = SCNBox(width: 0.0022, height: 0.012, length: 0.001, chamferRadius: 0); b.firstMaterial = main; let n = SCNNode(geometry: b); n.simdPosition = V3(cos(a), sin(a), 0) * 0.13; n.simdOrientation = simd_quatf(angle: a - .pi / 2, axis: V3(0, 0, 1)); n.renderingOrder = 120; n.castsShadow = false; node.addChildNode(n); bars.append(n) }
        node.isHidden = true
    }

    /// `level` is how loud the voice is, from 0 to 1.
    func step(_ dt: Float, _ m: Mood, level: Float) {
        mood = m; clock += dt; let want: Float = m == .listen || m == .speak ? max(0.12, level) : m == .think ? 0.35 + 0.25 * sin(clock * 5) : 0.06 + 0.04 * sin(clock * 1.6); beat += (want - beat) * (1 - exp(-dt * 14))
        let fast: Float = m == .think ? 3.2 : m == .rest ? 0.6 : 1.2
        for (n, a, s) in rings { n.simdOrientation = simd_normalize(simd_quatf(angle: s * fast * dt, axis: a) * n.simdOrientation) }
        dots.simdOrientation = simd_normalize(simd_quatf(angle: 0.5 * fast * dt, axis: simd_normalize(V3(0.2, 1, 0.1))) * dots.simdOrientation); dots.simdScale = V3(repeating: 0.86 + 0.5 * beat); core.simdScale = V3(repeating: 0.7 + 1.3 * beat)
        for (i, b) in bars.enumerated() { let k = Float(i), w = abs(sin(k * 1.7 + clock * 9) * sin(k * 0.6 - clock * 4)); b.simdScale = V3(1, m == .rest ? 0.4 : 0.3 + 3.2 * beat * w, 1) }
        let c = m == .think ? 0xffc46b : m == .speak ? 0x8dffcf : 0x5fe3f2; if c != tint { tint = c; main.diffuse.contents = Ink.hex(c) }
    }
    private var tint = 0x5fe3f2
}

/// What the assistant can say by itself, without the internet and without a key.
enum Known2 {
    @MainActor static func answer(_ said: String) -> String? {
        let t = BodyModel.plain(said).trimmingCharacters(in: .whitespaces); func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "pt-BR")
        if has("que horas|^horas") { f.dateFormat = "HH:mm"; return "São \(f.string(from: Date()))." }
        if has("que dia|data de hoje|dia da semana") { f.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy"; return "Hoje é \(f.string(from: Date()))." }
        if has("bateria") { UIDevice.current.isBatteryMonitoringEnabled = true; let b = UIDevice.current.batteryLevel; return b < 0 ? "O iPad não me disse quanto resta de bateria." : "A bateria está em \(Int((b * 100).rounded()))%\(UIDevice.current.batteryState == .charging ? ", carregando" : "")." }
        if has("^(quanto (e|da|sao)|calcul)"), let r = said.range(of: "(quanto (é|e|dá|da|são|sao)|calcul\\w*)\\s+", options: [.regularExpression, .caseInsensitive]) {
            let s = String(said[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ?.!")); if let c = try? Formula(s), Formula.clean(s).range(of: "(?<![a-z])[xyrt](?![a-z])", options: .regularExpression) == nil { let v = c.run(0, 0, 0); if v.isFinite { return "Dá \(Lab.number(v))." } }
        }
        if has("o que voce (faz|sabe)|^ajuda|como (uso|funciona)") { return "Posso abrir qualquer app, janela ou monitor, mudar volume e brilho, dizer as horas, fazer contas, ler e traduzir o que a câmera vê, e conversar sobre o que você quiser. Diga, por exemplo: abrir xadrez, sistema solar, ou o que estou vendo?" }
        return nil
    }
}
