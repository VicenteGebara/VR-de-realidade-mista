import Foundation
import simd

enum Element: Int, CaseIterable, Comparable {
    case h, c, n, o, cl, na, s
    /// The ones to build with; sulphur only comes with molecules of the catalogue.
    static let palette: [Element] = [.h, .c, .n, .o, .cl, .na]
    static func < (a: Element, b: Element) -> Bool { a.rawValue < b.rawValue }
    var symbol: String { ["H", "C", "N", "O", "Cl", "Na", "S"][rawValue] }
    var name: String { ["Hidrogênio", "Carbono", "Nitrogênio", "Oxigênio", "Cloro", "Sódio", "Enxofre"][rawValue] }
    /// How many bonds it makes.
    var hands: Int { [1, 4, 3, 2, 1, 1, 2][rawValue] }
    /// The usual colours of model kits.
    var colour: Int { [0xf4f4f6, 0x4a4a52, 0x3f6bff, 0xf0302c, 0x35d04a, 0xa45cf0, 0xe8c51c][rawValue] }
    /// Metres in the room. Only the order of the sizes means something.
    var radius: Float { [0.034, 0.048, 0.046, 0.044, 0.058, 0.066, 0.056][rawValue] }
    var number: Int { [1, 6, 7, 8, 17, 11, 16][rawValue] }
    /// Standard atomic weight.
    var mass: Double { [1.008, 12.011, 14.007, 15.999, 35.45, 22.990, 32.06][rawValue] }
    var fact: String {
        ["É o elemento mais comum do universo.", "Liga-se a si mesmo em longas cadeias. É a base de toda a vida que conhecemos.", "Está no ar, nas proteínas e no DNA.",
         "É o elemento mais abundante da crosta da Terra.", "Está no sal de cozinha.", "Metal macio, que reage com força quando toca a água.", "Sólido amarelo, comum perto de vulcões."][rawValue]
    }
    /// Sodium gives its electron away, so here it only goes with what takes it.
    func likes(_ e: Element) -> Bool { (self != .na || e == .cl || e == .o) && (e != .na || self == .cl || self == .o) }
}

/// Atoms held together by bonds, without rings.
struct Molecule {
    struct Bond { let a: Int, b: Int; var order = 1 }
    private(set) var atoms: [Element], bonds: [Bond] = []
    /// Bonds that are still missing before every atom is satisfied.
    private(set) var missing = 0
    /// Molecules with rings, or that break the simple count, come ready from the catalogue and take no more atoms.
    private(set) var ready: (key: String, places: [V3])?

    init(ready key: String, _ atoms: [Element], _ bonds: [Bond], _ places: [V3]) { self.atoms = atoms; self.bonds = bonds; ready = (key, places) }

    var mass: Double { atoms.reduce(0) { $0 + $1.mass } }

    init(_ e: Element) { atoms = [e]; settle() }

    func links(_ i: Int) -> Int { bonds.reduce(0) { $0 + ($1.a == i || $1.b == i ? 1 : 0) } }
    func open(_ i: Int) -> Bool { ready == nil && links(i) < atoms[i].hands }

    static func canJoin(_ x: Molecule, _ i: Int, _ y: Molecule, _ j: Int) -> Bool {
        x.open(i) && y.open(j) && x.atoms[i].likes(y.atoms[j]) && x.atoms.count + y.atoms.count <= 24 && (x.atoms + y.atoms).filter { $0 != .h }.count <= 9
    }

    /// The other atoms come after these, in the same order.
    mutating func join(_ i: Int, _ other: Molecule, _ j: Int) {
        let n = atoms.count; atoms += other.atoms
        bonds += other.bonds.map { Bond(a: $0.a + n, b: $0.b + n) }; bonds.append(Bond(a: i, b: j + n)); settle()
    }

    /// Free places on neighbours pair up into double and triple bonds.
    private mutating func settle() {
        for i in bonds.indices { bonds[i].order = 1 }
        // Two well known molecules do not follow the simple count.
        if bonds.count == 1, atoms.sorted() == [.c, .o] { bonds[0].order = 3; missing = 0; return }
        if atoms == [.o, .o, .o] { bonds[0].order = 2; missing = 0; return }
        var free = atoms.indices.map { atoms[$0].hands - links($0) }
        let edges = bonds.indices.filter { free[bonds[$0].a] > 0 && free[bonds[$0].b] > 0 }
        var best = 0, plan = [Int](repeating: 0, count: edges.count), now = plan
        let most = free.reduce(0, +) / 2
        func seek(_ k: Int, _ sum: Int) {
            if sum > best { best = sum; plan = now }
            guard k < edges.count, best < most else { return }
            let e = bonds[edges[k]], top = min(2, free[e.a], free[e.b])
            for x in stride(from: top, through: 0, by: -1) {
                now[k] = x; free[e.a] -= x; free[e.b] -= x; seek(k + 1, sum + x); free[e.a] += x; free[e.b] += x
            }
            now[k] = 0
        }
        seek(0, 0)
        missing = free.reduce(0, +) - best * 2
        for (k, e) in edges.enumerated() { bonds[e].order += plan[k] }
    }

    /// The same text for the same structure, whichever way it was put together.
    var code: String {
        if let ready { return ready.key }
        var near = [[Int]](repeating: [], count: atoms.count)
        for b in bonds { near[b.a].append(b.b); near[b.b].append(b.a) }
        func from(_ i: Int, _ before: Int) -> String {
            let next = near[i].filter { $0 != before }, arms: [String] = next.map { (k: Int) -> String in "(\(from(k, i)))" }
            return atoms[i].symbol + arms.sorted().joined()
        }
        return atoms.indices.map { from($0, -1) }.min() ?? ""
    }

    var formula: String {
        let order: [Element] = atoms.contains(.c) ? [.na, .c, .h, .n, .cl, .o, .s] : [.na, .n, .h, .cl, .s, .o]
        return order.map { e in let n = atoms.filter { $0 == e }.count; return n == 0 ? "" : n == 1 ? e.symbol : e.symbol + Molecule.small(n) }.joined()
    }
    static func small(_ n: Int) -> String { String(String(n).unicodeScalars.map { Character(UnicodeScalar($0.value - 48 + 0x2080)!) }) }

    // MARK: shape

    static func length(_ a: Element, _ b: Element) -> Float { a.radius + b.radius + 0.032 }

    /// Where each atom sits: bonds keep as far apart as they can, counting the pairs of electrons that are not shared.
    func shape() -> [V3] {
        if let ready { return ready.places }
        var at = [V3](repeating: V3(), count: atoms.count), near = [[(Int, Int)]](repeating: [], count: atoms.count)
        for b in bonds { near[b.a].append((b.b, b.order)); near[b.b].append((b.a, b.order)) }
        func ways(_ i: Int) -> Int { 4 - near[i].reduce(0) { $0 + $1.1 - 1 } }
        /// `a` points back to where one came from, and `r` is across it.
        func rest(_ n: Int, _ a: V3, _ r: V3) -> [V3] {
            if n <= 2 { return [-a] }
            if n == 3 { return [a * -0.5 + r * 0.866, a * -0.5 - r * 0.866] }
            let s = simd_cross(a, r)
            return [0, 2.0944, 4.1888].map { (f: Float) -> V3 in a * -0.3333 + (r * cos(f) + s * sin(f)) * 0.9428 }
        }
        func grow(_ i: Int, _ before: Int, _ a: V3, _ r: V3) {
            // The longest arm goes first, so that chains stretch out.
            let next = near[i].filter { $0.0 != before }.sorted { near[$0.0].count > near[$1.0].count }, n = ways(i)
            for (k, d) in zip(next, rest(n, a, r)) {
                at[k.0] = at[i] + d * Molecule.length(atoms[i], atoms[k.0])
                let side = n <= 2 ? (near[i].allSatisfy { $0.1 == 2 } ? simd_cross(a, r) : r) : simd_normalize(d * simd_dot(a, d) - a)
                grow(k.0, i, -d, side)
            }
        }
        guard atoms.count > 1, let first = atoms.indices.max(by: { near[$0].count < near[$1].count }), let one = near[first].max(by: { near[$0.0].count < near[$1.0].count }) else { return at }
        let a = V3(1, 0, 0), r = V3(0, 1, 0)
        at[one.0] = a * Molecule.length(atoms[first], atoms[one.0]); grow(one.0, first, -a, -r)
        grow(first, one.0, a, r)
        let mid = at.reduce(V3(), +) / Float(at.count); return at.map { $0 - mid }
    }
}

/// Molecules the app can name.
struct Known {
    let id: Int, name: String, formula: String, group: Int, melts: Double?, boils: Double?, state: String, fact: String
    /// Puts it together from its atoms.
    let build: () -> Molecule

    static func find(_ m: Molecule) -> Known? { m.missing == 0 && m.atoms.count > 1 ? all[m.code] : nil }

    static let list: [Known] = Catalog.text.split(separator: "\n").enumerated().compactMap { i, l in read(i, l.trimmingCharacters(in: .whitespaces)) }
    private static let all: [String: Known] = Dictionary(list.map { ($0.build().code, $0) }, uniquingKeysWith: { a, _ in a })

    private static func read(_ id: Int, _ line: String) -> Known? {
        let f = line.components(separatedBy: "|"); guard f.count == 10, let group = Int(f[3]) else { return nil }
        let skeleton = f[0], atoms = f[8], bonds = f[9]
        return Known(id: id, name: f[1], formula: f[2], group: group, melts: Double(f[4]), boils: Double(f[5]), state: f[6], fact: f[7]) {
            switch skeleton {
            case "*": return ready("*\(id)", atoms, bonds)
            case "!CO": return chain([.c, .o])
            case "!O3": return chain([.o, .o, .o])
            default: return read(skeleton)
            }
        }
    }

    private static func chain(_ e: [Element]) -> Molecule {
        var m = Molecule(e[0]); for i in 1..<e.count { m.join(i - 1, Molecule(e[i]), 0) }; return m
    }

    /// Places are in hundredths of an angstrom; an angstrom is shown as 9.5 cm.
    private static func ready(_ key: String, _ atoms: String, _ bonds: String) -> Molecule {
        var kinds: [Element] = [], at: [V3] = [], links: [Molecule.Bond] = []
        for a in atoms.split(separator: ";") {
            let p = a.split(separator: ","); guard p.count == 4, let e = Element.allCases.first(where: { $0.symbol == p[0] }) else { continue }
            let n = p.dropFirst().map { Float($0) ?? 0 }; kinds.append(e); at.append(V3(n[0], n[1], n[2]) * 0.00095)
        }
        for b in bonds.split(separator: ";") { let n = b.split(separator: ",").compactMap { Int($0) }; if n.count == 3 { links.append(Molecule.Bond(a: n[0], b: n[1], order: n[2])) } }
        return Molecule(ready: key, kinds, links, at)
    }

    /// The one that is named in a sentence without accents. The longest name wins, so that peróxido de hidrogênio is not hidrogênio.
    static func named(in said: String) -> Known? {
        list.filter { said.contains($0.name.folding(options: .diacriticInsensitive, locale: nil).lowercased()) }.max { $0.name.count < $1.name.count }
    }

    /// What the card shows, line by line.
    var facts: [(String, String)] {
        let m = build()
        func t(_ x: Double) -> String { (abs(x) >= 200 || x == x.rounded() ? String(Int(x.rounded())) : String(format: "%.1f", x)).replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−") + " °C" }
        var out = [("Massa molar", String(format: "%.2f g/mol", m.mass).replacingOccurrences(of: ".", with: ",")), ("Átomos", Known.count(m)), ("A 25 °C", state)]
        // Large solids of life often break up while they melt.
        if let x = melts { out.append((group >= 4 && x >= 180 ? "Funde ou se decompõe" : "Funde a", t(x))) }
        if let x = boils { out.append(("Ferve a", t(x))) }
        return out
    }
    private static func count(_ m: Molecule) -> String {
        Element.allCases.compactMap { e in let n = m.atoms.filter { $0 == e }.count; return n == 0 ? nil : "\(n) \(e.symbol)" }.joined(separator: ", ")
    }

    /// L stands for chlorine and M for sodium. Signs for double and triple bonds only say how many hydrogens are left out.
    static func read(_ s: String) -> Molecule {
        var m: Molecule?, extra: [Int] = [], last = 0, back: [Int] = [], order = 1
        let kinds: [Character: Element] = ["H": .h, "C": .c, "N": .n, "O": .o, "L": .cl, "M": .na]
        for ch in s {
            switch ch {
            case "(": back.append(last)
            case ")": last = back.removeLast()
            case "=": order = 2
            case "#": order = 3
            default:
                guard let e = kinds[ch] else { continue }
                extra.append(order - 1)
                if m == nil { m = Molecule(e) } else { extra[last] += order - 1; m!.join(last, Molecule(e), 0) }
                last = extra.count - 1; order = 1
            }
        }
        guard var out = m else { return Molecule(.h) }
        for i in extra.indices where out.atoms[i] != .h {
            for _ in 0..<max(0, out.atoms[i].hands - out.links(i) - extra[i]) { out.join(i, Molecule(.h), 0) }
        }
        return out
    }

    /// In the order in which they are asked for.
    static let quests = ["O", "C", "N", "O=C=O", "ML", "OO", "CCO", "C=C", "CC(=O)O", "NC(=O)N", "NCC(=O)O"]
    static func quest(_ i: Int) -> (name: String, formula: String, code: String)? {
        guard quests.indices.contains(i) else { return nil }
        let m = read(quests[i]); return find(m).map { ($0.name, $0.formula, m.code) }
    }
}
