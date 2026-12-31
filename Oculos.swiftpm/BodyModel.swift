import Foundation
import simd

/// The human body as it is kept in Corpo.bin: every structure with its name, its system and its own triangles.
/// Z-Anatomy (CC BY-SA 4.0), made from BodyParts3D, made smaller for the iPad.
final class BodyModel: @unchecked Sendable {
    struct Part { let name: String, known: String, layer: Int, kind: Int, first: Int, count: Int, low: V3, high: V3; var middle: V3 { (low + high) / 2 }; var size: V3 { high - low } }
    let parts: [Part], kinds: [String], spots: [V3], normals: [V3], index: [UInt32]
    static let layers = ["Pele", "Músculos", "Esqueleto", "Órgãos", "Artérias", "Veias", "Nervos"]

    init?(_ d: Data) {
        guard d.count > 12 else { return nil }
        func word(_ at: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }) }
        let h = word(0), nv = word(4), ni = word(8), a = 12 + h, b = a + nv * 8
        guard h > 0, d.count >= b + ni * 2, let top = try? JSONSerialization.jsonObject(with: d.subdata(in: 12..<a)) as? [String: Any], let k = top["kinds"] as? [String], let list = top["parts"] as? [[Any]] else { return nil }
        var v = [V3](repeating: V3(), count: nv), n = v, idx = [UInt32](repeating: 0, count: ni)
        d.withUnsafeBytes { raw in
            v.withUnsafeMutableBufferPointer { v in n.withUnsafeMutableBufferPointer { n in
                for i in 0..<nv {
                    let p = raw.loadUnaligned(fromByteOffset: a + i * 8, as: SIMD4<Int16>.self)
                    v[i] = V3(Float(p.x), Float(p.y), Float(p.z)) * Float(1.0 / 16000)
                    // Two bytes tell a direction: the ball was folded into a square.
                    let w = Int(p.w), x0 = Int8(truncatingIfNeeded: w), y0 = Int8(truncatingIfNeeded: w >> 8)
                    let x = Float(x0) / 127, y = Float(y0) / 127, z = 1 - abs(x) - abs(y), t = max(-z, 0)
                    n[i] = simd_normalize(V3(x + (x >= 0 ? -t : t), y + (y >= 0 ? -t : t), z))
                }
            } }
            idx.withUnsafeMutableBufferPointer { idx in
                for p in list {
                    guard p.count >= 8, let first = p[4] as? Int, let from = p[6] as? Int, let count = p[7] as? Int, from + count <= ni else { continue }
                    for i in from..<(from + count) { idx[i] = UInt32(first) + UInt32(raw.loadUnaligned(fromByteOffset: b + i * 2, as: UInt16.self)) }
                }
            }
        }
        var out: [Part] = []
        for p in list {
            guard p.count >= 8, let name = p[0] as? String, let known = p[1] as? String, let layer = p[2] as? Int, let kind = p[3] as? Int, let at = p[4] as? Int, let n = p[5] as? Int, let from = p[6] as? Int, let count = p[7] as? Int, n > 0, at + n <= nv, from + count <= ni else { return nil }
            var lo = v[at], hi = lo
            v.withUnsafeBufferPointer { v in for i in at..<(at + n) { lo = simd_min(lo, v[i]); hi = simd_max(hi, v[i]) } }
            out.append(Part(name: name, known: known, layer: layer, kind: kind, first: from, count: count, low: lo, high: hi))
        }
        parts = out; kinds = k; spots = v; normals = n; index = idx
    }

    /// Which way a part goes when the body comes apart.
    static func way(_ p: Part) -> V3 {
        let c = p.middle, limb = abs(c.x) > 0.2 || c.y < 0.85
        // Arms and legs open around their own middle, the trunk around the spine.
        let axis = limb ? V3(c.x > 0 ? max(0.1, c.x * 0.75) : min(-0.1, c.x * 0.75), 0, 0) : V3(0, 0, -0.02)
        let out = V3(c.x - axis.x, (c.y - 0.95) * 0.25, c.z - axis.z)
        return out * 1.6 + V3(c.x * 0.5, 0, 0)
    }

    /// The nearest part that a line meets, among those that count.
    func hit(_ o: V3, _ d: V3, open: Float, _ counts: (Int) -> Bool) -> (part: Int, far: Float)? {
        var near: [(Int, Float)] = []; let inv = V3(1 / (abs(d.x) < 1e-7 ? 1e-7 : d.x), 1 / (abs(d.y) < 1e-7 ? 1e-7 : d.y), 1 / (abs(d.z) < 1e-7 ? 1e-7 : d.z))
        for i in parts.indices where counts(i) {
            let p = parts[i], off = open > 0 ? BodyModel.way(p) * open : V3(), a = (p.low + off - o) * inv, b = (p.high + off - o) * inv
            let t0 = simd_reduce_max(simd_min(a, b)), t1 = simd_reduce_min(simd_max(a, b)); if t1 >= max(t0, 0) { near.append((i, max(t0, 0))) }
        }
        near.sort { $0.1 < $1.1 }
        var best: (part: Int, far: Float)?
        for (i, t0) in near {
            if let best, best.far < t0 { break }
            let p = parts[i], off = open > 0 ? BodyModel.way(p) * open : V3(), s = o - off
            spots.withUnsafeBufferPointer { v in index.withUnsafeBufferPointer { x in
                var k = p.first; let end = p.first + p.count
                while k + 2 < end {
                    let a = v[Int(x[k])], e = v[Int(x[k + 1])] - a, f = v[Int(x[k + 2])] - a, h = simd_cross(d, f), det = simd_dot(e, h); k += 3
                    if abs(det) < 1e-12 { continue }
                    let g = 1 / det, w = s - a, u = simd_dot(w, h) * g; if u < 0 || u > 1 { continue }
                    let q = simd_cross(w, e), r = simd_dot(d, q) * g; if r < 0 || u + r > 1 { continue }
                    let t = simd_dot(f, q) * g; if t > 0, t < best?.far ?? 1e9 { best = (i, t) }
                }
            } }
        }
        return best
    }

    /// Structures whose name holds all the words, the shortest name first.
    func named(_ said: String) -> [Int] {
        let skip: Set<String> = ["o", "a", "os", "as", "do", "da", "dos", "das", "de", "me", "mostre", "mostra", "mostrar", "onde", "fica", "esta", "ver", "quero", "osso", "musculo", "e", "um", "uma", "isole", "isolar", "ache", "encontre", "procure", "abra"]
        let w = BodyModel.plain(said).split(separator: " ").map(String.init).filter { !skip.contains($0) }; guard !w.isEmpty else { return [] }
        return parts.indices.filter { i in let n = " " + BodyModel.plain(parts[i].name); return w.allSatisfy { n.contains(" " + $0) } }.sorted { (parts[$0].name.count, parts[$0].layer) < (parts[$1].name.count, parts[$1].layer) }
    }
    static func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt-BR")).map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() }

    /// What the best known structures do.
    static let about: [String: String] = [
        "Femur": "O osso mais longo e mais forte do corpo. Liga o quadril ao joelho e sustenta o peso ao andar.", "Tibia": "O osso maior da perna, o da canela. Leva o peso do joelho ao tornozelo.", "Fibula": "Osso fino ao lado da tíbia. Prende músculos e forma o lado de fora do tornozelo.",
        "Patella": "Osso dentro do tendão do quadríceps. Protege o joelho e dá mais força para esticar a perna.", "Humerus": "O osso do braço, do ombro ao cotovelo.", "Radius": "Osso do antebraço do lado do polegar. Gira em volta da ulna quando a mão vira.", "Ulna": "Osso do antebraço do lado do dedo mínimo. A sua ponta é o cotovelo.",
        "Scapula": "Osso plano das costas onde o braço se encaixa.", "Clavicle": "Liga o ombro ao esterno. É um dos ossos que mais se quebram.", "Mandible": "O único osso do rosto que se move. Segura os dentes de baixo.", "Hip bone": "Formado por ílio, ísquio e púbis, que se juntam na adolescência.",
        "Sacrum": "Cinco vértebras unidas. Leva o peso da coluna para o quadril.", "Atlas (C1)": "A primeira vértebra. Sustenta a cabeça e permite dizer que sim.", "Axis (C2)": "A segunda vértebra. O seu pino deixa a cabeça girar para dizer que não.", "Stapes": "O menor osso do corpo. Leva o som para o ouvido interno.", "Calcaneus": "O osso do calcanhar, o maior do pé.", "Hyoid bone": "Osso da garganta que não toca nenhum outro osso. Ajuda a engolir e a falar.",
        "Frontal bone": "O osso da testa e do teto das órbitas.", "Occipital bone": "A parte de trás do crânio. A medula passa pela sua abertura.", "Body of sternum": "O osso do meio do peito, onde se prendem as costelas.",
        "Right ventricle": "Bombeia o sangue pobre em oxigênio para os pulmões.", "Left ventricle": "A parte mais forte do coração. Bombeia o sangue com oxigênio para o corpo todo.", "Right atrium": "Recebe das veias cavas o sangue que volta do corpo.", "Left atrium": "Recebe dos pulmões o sangue com oxigênio.",
        "Liver": "O maior órgão interno. Produz bile, guarda energia e limpa o sangue.", "Stomach": "Mistura a comida com ácido e começa a digerir as proteínas.", "Pancreas": "Produz sucos da digestão e a insulina, que controla o açúcar do sangue.", "Spleen": "Filtra o sangue, retira glóbulos velhos e ajuda nas defesas.", "Kidney": "Filtra o sangue o dia todo e produz a urina.", "Gallbladder": "Guarda a bile do fígado e a solta quando há gordura na comida.",
        "Duodenum": "O começo do intestino delgado. Recebe a bile e o suco do pâncreas.", "Jejunum": "Parte do intestino delgado que absorve a maior parte dos nutrientes.", "Vermiform appendix": "Pequeno tubo ligado ao intestino grosso. A sua inflamação é a apendicite.", "Transverse colon": "Parte do intestino grosso, que absorve água e sais.", "Urinary bladder": "Guarda a urina até a hora de sair.", "Trachea": "O tubo que leva o ar aos pulmões. Os seus anéis o mantêm aberto.", "Oesophagus": "Leva a comida da garganta ao estômago, com ondas dos seus músculos.",
        "Superior lobe of right lung": "O pulmão direito tem três lobos. Nele o sangue recebe oxigênio e solta gás carbônico.", "Superior lobe of left lung": "O pulmão esquerdo tem dois lobos, porque o coração ocupa parte do seu lugar.", "Thyroid gland": "Regula com os seus hormônios a velocidade com que o corpo gasta energia.", "Suprarenal gland": "Fica sobre o rim e produz adrenalina e cortisol.", "Adenohypophysis": "Parte da hipófise, a glândula que comanda várias outras.", "Tongue": "Músculos que movem a comida, formam a fala e levam os sensores do gosto.", "Lens": "Foca a imagem na retina, mudando de forma.", "Retina": "Transforma a luz em sinais para o cérebro.",
        "Diaphragm": "O principal músculo da respiração. Quando desce, o ar entra nos pulmões.", "Rectus abdominis muscle": "Os músculos do “tanquinho”. Dobram o tronco para a frente.", "Gluteus maximus muscle": "O maior músculo do corpo. Estica o quadril ao subir, correr e levantar.", "Soleus muscle": "Músculo da panturrilha que mantém o corpo em pé e ajuda o sangue a voltar.", "Sartorius muscle": "O músculo mais longo do corpo, do quadril ao lado de dentro do joelho.", "Temporalis muscle": "Fecha a boca com força ao mastigar.", "Sternocleidomastoid muscle": "Gira e inclina a cabeça.", "Latissimus dorsi muscle": "O músculo largo das costas. Puxa o braço para baixo, como em uma barra.", "Brachialis muscle": "Fica sob o bíceps e é o que mais dobra o cotovelo.", "Calcaneal tendon": "O tendão de Aquiles, o mais grosso do corpo. Liga a panturrilha ao calcanhar.", "Supraspinatus muscle": "Começa a levantar o braço. É o que mais se machuca no ombro.",
        "Ascending aorta": "A maior artéria. Sai do ventrículo esquerdo e dá origem a todas as outras.", "Aortic arch": "Dela saem as artérias da cabeça e dos braços.", "Superior vena cava": "Traz o sangue da cabeça e dos braços de volta ao coração.", "Femoral artery": "A principal artéria da coxa.", "Internal carotid artery": "Leva sangue ao cérebro e aos olhos.", "Great saphenous vein": "A veia mais longa do corpo, do pé à virilha.", "Hepatic portal vein": "Leva ao fígado o que o intestino absorveu.",
        "Sciatic nerve": "O nervo mais grosso do corpo. Desce das costas até a perna.", "Vagus nerve (X)": "Controla o coração, os pulmões e a digestão sem que se pense nisso.", "Optic nerve (II)": "Leva ao cérebro o que o olho vê.", "Median nerve": "Passa pelo punho. Apertado ali, causa a síndrome do túnel do carpo.", "Ulnar nerve": "O nervo do choque no cotovelo.", "Hippocampus": "Forma memórias novas e guarda mapas de lugares.", "Thalamus": "Recebe quase todos os sentidos e os distribui pelo cérebro.", "Hypothalamus": "Controla fome, sede, temperatura e hormônios.", "Corpus callosum": "Liga as duas metades do cérebro com milhões de fibras.", "Pons": "Liga o cérebro ao cerebelo e ajuda a controlar a respiração.", "Medulla oblongata": "Controla a respiração e as batidas do coração.", "Precentral gyrus": "Comanda os movimentos voluntários.", "Postcentral gyrus": "Sente o toque, a dor e a temperatura.", "Amygdaloid body": "Participa do medo e das emoções fortes.",
        "Medial meniscus": "Amortece o joelho entre o fêmur e a tíbia.", "Anterior cruciate ligament": "Impede que a tíbia escorregue para a frente. Rompe-se em muitas lesões do esporte.", "skin": "O maior órgão do corpo. Protege, sente e regula a temperatura."]
}
