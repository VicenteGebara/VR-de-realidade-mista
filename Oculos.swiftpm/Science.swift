import Foundation

/// Sums written as people write or say them: "2x² + sen(y)", "raiz de x mais 3".
struct Formula {
    struct Fault: Error { let why: String }
    typealias Run = (Double, Double, Double) -> Double
    let run: Run, text: String

    init(_ s: String) throws {
        text = s; var p = Reader(Array(Formula.clean(s))); let r = try p.sum(); p.skip()
        guard p.at == p.c.count else { throw Fault(why: "Não entendi “\(String(p.c[p.at...].prefix(12)))”.") }
        run = r
    }

    /// Words into signs.
    static func clean(_ s: String) -> String {
        var t = " " + s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt-BR")) + " "
        for (a, b) in [("²", "^2"), ("³", "^3"), ("π", "pi"), ("√", " sqrt "), ("×", "*"), ("÷", "/"), ("−", "-"), ("·", "*")] { t = t.replacingOccurrences(of: a, with: b) }
        let words: [(String, String)] = [("ao quadrado", "^2"), ("ao cubo", "^3"), ("elevado (a|ao)", "^"), ("raiz( quadrada)?( de)?", "sqrt "), ("cosseno( de)?|cos de", "cos "), ("seno( de)?|sen( de)?", "sin "), ("tangente( de)?|tg", "tan "), ("logaritmo( de)?", "log "), ("exponencial( de)?", "exp "), ("modulo( de)?", "abs "),
                                         ("dividido por|sobre", "/"), ("vezes", "*"), ("mais", "+"), ("menos", "-"), ("abre parenteses?", "("), ("fecha parenteses?", ")"), ("xis|chis", "x"), ("ipsilon|ipsilone", "y"), ("te|tempo", "t"),
                                         ("um", "1"), ("dois|duas", "2"), ("tres", "3"), ("quatro", "4"), ("cinco", "5"), ("seis", "6"), ("sete", "7"), ("oito", "8"), ("nove", "9"), ("dez", "10"), ("zero", "0"), ("meio", "0.5"), ("(z|quanto e|quanto da|calcule|igual)", " ")]
        for (a, b) in words { t = t.replacingOccurrences(of: "(?<![a-z])(\(a))(?![a-z])", with: b, options: .regularExpression) }
        t = t.replacingOccurrences(of: "([0-9]),([0-9])", with: "$1.$2", options: .regularExpression).replacingOccurrences(of: "=", with: " ")
        return t.replacingOccurrences(of: "[?!]", with: "", options: .regularExpression).replacingOccurrences(of: "\\.\\s*$", with: "", options: .regularExpression)
    }

    private struct Reader {
        let c: [Character]; var at = 0, deep = 0
        init(_ c: [Character]) { self.c = c }
        mutating func skip() { while at < c.count, c[at] == " " { at += 1 } }
        mutating func eat(_ x: Character) -> Bool { skip(); if at < c.count, c[at] == x { at += 1; return true }; return false }
        func peek() -> Character? { var i = at; while i < c.count, c[i] == " " { i += 1 }; return i < c.count ? c[i] : nil }

        mutating func sum() throws -> Run {
            deep += 1; defer { deep -= 1 }; guard deep < 60 else { throw Fault(why: "Conta funda demais.") }
            var a = try product()
            while true {
                if eat("+") { let l = a, r = try product(); a = { l($0, $1, $2) + r($0, $1, $2) } } else if eat("-") { let l = a, r = try product(); a = { l($0, $1, $2) - r($0, $1, $2) } } else { return a }
            }
        }
        mutating func product() throws -> Run {
            var a = try sign()
            while let n = peek() {
                if n == "*" { _ = eat("*"); let l = a, r = try sign(); a = { l($0, $1, $2) * r($0, $1, $2) } }
                else if n == "/" { _ = eat("/"); let l = a, r = try sign(); a = { l($0, $1, $2) / r($0, $1, $2) } }
                else if n.isLetter || n.isNumber || n == "(" { let l = a, r = try power(); a = { l($0, $1, $2) * r($0, $1, $2) } } else { break }
            }
            return a
        }
        mutating func sign() throws -> Run {
            deep += 1; defer { deep -= 1 }; guard deep < 60 else { throw Fault(why: "Conta funda demais.") }
            if eat("-") { let r = try sign(); return { -r($0, $1, $2) } }; if eat("+") { return try sign() }; return try power()
        }
        mutating func power() throws -> Run {
            let b = try unit(); guard eat("^") else { return b }
            let e = try sign(); return { pow(b($0, $1, $2), e($0, $1, $2)) }
        }
        mutating func unit() throws -> Run {
            skip(); guard at < c.count else { throw Fault(why: "A conta terminou antes da hora.") }
            if eat("(") { let r = try sum(); guard eat(")") else { throw Fault(why: "Falta fechar um parêntese.") }; return r }
            var s = ""
            if c[at].isNumber || c[at] == "." { while at < c.count, c[at].isNumber || c[at] == "." { s.append(c[at]); at += 1 }; guard let v = Double(s) else { throw Fault(why: "Número estranho: \(s).") }; return { _, _, _ in v } }
            while at < c.count, c[at].isLetter { s.append(c[at]); at += 1 }
            switch s {
            case "x": return { x, _, _ in x }
            case "y": return { _, y, _ in y }
            case "t": return { _, _, t in t }
            case "r": return { x, y, _ in (x * x + y * y).squareRoot() }
            case "pi": return { _, _, _ in Double.pi }
            case "e": return { _, _, _ in M_E }
            case "": throw Fault(why: "Não entendi “\(c[at])”.")
            default: break
            }
            let all: [String: (Double) -> Double] = ["sin": { Foundation.sin($0) }, "cos": { Foundation.cos($0) }, "tan": { Foundation.tan($0) }, "sqrt": { $0.squareRoot() }, "abs": { Swift.abs($0) }, "exp": { Foundation.exp($0) }, "ln": { Foundation.log($0) }, "log": { Foundation.log10($0) }, "sinh": { Foundation.sinh($0) }, "cosh": { Foundation.cosh($0) }, "tanh": { Foundation.tanh($0) }, "asin": { Foundation.asin($0) }, "acos": { Foundation.acos($0) }, "atan": { Foundation.atan($0) }, "floor": { Foundation.floor($0) }]
            guard let f = all[s] else { // letters written together: xy
                if s.count > 1, s.allSatisfy({ "xytr".contains($0) }) { at -= s.count - 1; var q = Reader([s.first!]); return try q.unit() }
                throw Fault(why: "Não conheço “\(s)”.")
            }
            deep += 1; defer { deep -= 1 }; guard deep < 60 else { throw Fault(why: "Conta funda demais.") }
            let a = try power(); return { f(a($0, $1, $2)) }
        }
    }
}

/// Two arms, one hanging from the other, by their exact equations.
struct TwoArms {
    var a = SIMD4<Double>(2.2, 2.6, 0, 0)       // both angles from straight down, both speeds
    var l1 = 0.3, l2 = 0.3, m1 = 1.0, m2 = 1.0, g = 9.81

    func slope(_ s: SIMD4<Double>) -> SIMD4<Double> {
        let d = s[0] - s[1], q = 2 * m1 + m2 - m2 * cos(2 * d)
        let u1 = -g * (2 * m1 + m2) * sin(s[0]) - m2 * g * sin(s[0] - 2 * s[1])
        let u2 = -2 * sin(d) * m2 * (s[3] * s[3] * l2 + s[2] * s[2] * l1 * cos(d))
        let w = 2 * sin(d) * (s[2] * s[2] * l1 * (m1 + m2) + g * (m1 + m2) * cos(s[0]) + s[3] * s[3] * l2 * m2 * cos(d))
        return SIMD4(s[2], s[3], (u1 + u2) / (l1 * q), w / (l2 * q))
    }
    mutating func step(_ dt: Double) {
        let n = max(1, Int((dt / 0.001).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n { let k1 = slope(a), k2 = slope(a + k1 * (h / 2)), k3 = slope(a + k2 * (h / 2)), k4 = slope(a + k3 * h); let k: SIMD4<Double> = k1 + k2 * 2 + k3 * 2 + k4; a += k * (h / 6) }
    }
    var energy: Double {
        let v1 = l1 * l1 * a[2] * a[2], v2: Double = v1 + l2 * l2 * a[3] * a[3] + 2 * l1 * l2 * a[2] * a[3] * cos(a[0] - a[1])
        return 0.5 * m1 * v1 + 0.5 * m2 * v2 - (m1 + m2) * g * l1 * cos(a[0]) - m2 * g * l2 * cos(a[1])
    }
}

/// A bridge of straight bars joined by pins, solved by the stiffness method.
struct Truss {
    enum Kind: Int, CaseIterable { case warren, pratt, howe; var name: String { ["Warren", "Pratt", "Howe"][rawValue] } }
    var nodes: [SIMD2<Double>] = [], bars: [(Int, Int)] = [], kind: Kind
    let panels: Int, span: Double, high: Double
    var stiff = 200e9 * 0.006                 // steel, 60 cm² in each bar
    private(set) var moved: [SIMD2<Double>] = [], force: [Double] = [], reaction: (Double, Double) = (0, 0)

    init(_ k: Kind, panels n: Int = 6, span: Double = 30, high: Double = 5) {
        kind = k; panels = n; self.span = span; self.high = high; let w = span / Double(n)
        nodes = (0...n).map { SIMD2(Double($0) * w, 0) }
        for i in 0..<n { bars.append((i, i + 1)) }
        if k == .warren {
            let top = nodes.count; nodes += (0..<n).map { SIMD2((Double($0) + 0.5) * w, high) }
            for i in 0..<n { bars += [(i, top + i), (top + i, i + 1)]; if i + 1 < n { bars.append((top + i, top + i + 1)) } }
        } else {
            let top = nodes.count - 1; nodes += (1..<n).map { SIMD2(Double($0) * w, high) }      // top + i is above i
            bars += [(0, top + 1), (n, top + n - 1)]
            for i in 1..<n { bars.append((i, top + i)); if i + 1 < n { bars.append((top + i, top + i + 1)) } }
            for i in 1..<(n - 1) { let left = i < n / 2; bars.append(left == (k == .pratt) ? (top + i, i + 1) : (i, top + i + 1)) }
        }
        moved = nodes.map { _ in .zero }; force = bars.map { _ in 0 }
    }

    /// `load` in newtons, `at` from 0 to 1 along the road; `own` is the weight of the bridge itself.
    mutating func solve(load: Double, at: Double, own: Double = 120_000) {
        let n = nodes.count * 2; var k = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (a, b) in bars {
            let d = nodes[b] - nodes[a], l = (d.x * d.x + d.y * d.y).squareRoot(), c = d / l, s = stiff / l, i = [a * 2, a * 2 + 1, b * 2, b * 2 + 1], v = [-c.x, -c.y, c.x, c.y]
            for p in 0..<4 { for q in 0..<4 { k[i[p]][i[q]] += s * v[p] * v[q] } }
        }
        for i in 0...panels { k[i * 2 + 1][n] -= own / Double(panels + 1) }
        let x = max(0, min(1, at)) * Double(panels), i = min(panels - 1, Int(x)), f = x - Double(i)
        k[i * 2 + 1][n] -= load * (1 - f); k[i * 2 + 3][n] -= load * f
        // One end is held, the other may slide.
        for q in [0, 1, panels * 2 + 1] { for j in 0..<n { k[q][j] = 0; k[j][q] = 0 }; k[q][q] = 1; k[q][n] = 0 }
        for c in 0..<n {
            var best = c; for r in c..<n where abs(k[r][c]) > abs(k[best][c]) { best = r }; k.swapAt(c, best)
            guard abs(k[c][c]) > 1e-9 else { return }
            for r in (c + 1)..<n where k[r][c] != 0 { let m = k[r][c] / k[c][c]; for j in c...n { k[r][j] -= m * k[c][j] } }
        }
        var u = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) { var s = k[r][n]; for j in (r + 1)..<max(n, r + 1) { s -= k[r][j] * u[j] }; u[r] = s / k[r][r] }
        moved = nodes.indices.map { SIMD2(u[$0 * 2], u[$0 * 2 + 1]) }
        force = bars.map { a, b in let d = nodes[b] - nodes[a], l = (d.x * d.x + d.y * d.y).squareRoot(), c = d / l, m = moved[b] - moved[a]; return stiff / l * (m.x * c.x + m.y * c.y) }
        reaction = (own / 2 + load * (1 - at), own / 2 + load * at)
    }
}

/// A crank, a rod and a piston.
struct Crank {
    var r = 0.045, l = 0.14
    /// How high the piston pin is above the crank's axis.
    func pin(_ a: Double) -> Double { r * cos(a) + (l * l - r * r * sin(a) * sin(a)).squareRoot() }
    /// How far the rod leans.
    func lean(_ a: Double) -> Double { asin(r * sin(a) / l) }
}

/// A sun, planets and a ring, one of them held still.
struct Epicycle {
    var sun = 20, planet = 16; var ring: Int { sun + 2 * planet }
    enum Held: Int, CaseIterable { case ring, sun, arm; var name: String { ["Coroa parada", "Sol parado", "Braço parado"][rawValue] } }
    /// Turns of each part for one turn of what drives it.
    func turns(_ h: Held) -> (sun: Double, planet: Double, ring: Double, arm: Double) {
        let s = Double(sun), r = Double(ring), p = Double(planet); var a = 0.0, b = 0.0, c = 0.0
        switch h { case .ring: a = 1; c = s / (s + r); case .sun: b = 1; c = r / (s + r); case .arm: a = 1; b = -s / r }
        return (a, c - (a - c) * s / p, b, c)
    }
    func ratio(_ h: Held) -> Double { let t = turns(h); switch h { case .ring: return t.sun / t.arm; case .sun: return t.ring / t.arm; case .arm: return t.sun / t.ring } }
}

/// Keeps a program from running for ever: every loop asks first whether it may go on.
enum Guarded {
    private static let openers = Set<Character>("(,=:[!&|?{};+-*%<>~^")
    /// After these a slash begins a pattern, not a division.
    private static func opens(_ x: Character) -> Bool { openers.contains(x) }
    static func code(_ s: String) -> String {
        let c = Array(s); var out: [Character] = [], i = 0, prev: Character = "\n", regexOK = true
        func word(at k: Int, _ w: String) -> Bool {
            let a = Array(w); guard k + a.count <= c.count, Array(c[k..<(k + a.count)]) == a else { return false }
            func part(_ x: Character) -> Bool { x.isLetter || x.isNumber || x == "_" || x == "$" }
            return !(k > 0 && (part(c[k - 1]) || c[k - 1] == ".")) && !(k + a.count < c.count && part(c[k + a.count]))
        }
        /// The end of a string, a comment or a pattern that begins at k; nil when none begins there.
        func past(_ k: Int, _ mayBePattern: Bool) -> Int? {
            let q = c[k]
            if q == "\"" || q == "'" || q == "`" { var j = k + 1; while j < c.count, c[j] != q { j += c[j] == "\\" ? 2 : 1 }; return min(c.count, j + 1) }
            guard q == "/", k + 1 < c.count else { return nil }
            if c[k + 1] == "/" { var j = k; while j < c.count, !c[j].isNewline { j += 1 }; return j }
            if c[k + 1] == "*" { var j = k + 2; while j + 1 < c.count, !(c[j] == "*" && c[j + 1] == "/") { j += 1 }; return min(c.count, j + 2) }
            if mayBePattern { var j = k + 1, set = false; while j < c.count, !c[j].isNewline, c[j] != "/" || set { if c[j] == "\\" { j += 1 } else if c[j] == "[" { set = true } else if c[j] == "]" { set = false }; j += 1 }; return min(c.count, j + 1) }
            return nil
        }
        while i < c.count {
            if let e = past(i, regexOK) { let comment = c[i] == "/" && i + 1 < c.count && (c[i + 1] == "/" || c[i + 1] == "*"); out += c[i..<e]; if !comment { regexOK = false }; i = e; prev = "\""; continue }
            let isWhile = word(at: i, "while"), isFor = word(at: i, "for")
            if isWhile || isFor {
                var j = i + (isWhile ? 5 : 3); while j < c.count, c[j].isWhitespace { j += 1 }
                if j < c.count, c[j] == "(" {
                    var k = j + 1, deep = 1, cuts: [Int] = [], pat = true
                    while k < c.count {
                        if let e = past(k, pat) { k = e; pat = false; continue }
                        let x: Character = c[k]
                        if x == "(" || x == "[" || x == "{" { deep += 1 }
                        else if x == ")" || x == "]" || x == "}" { deep -= 1; if deep == 0 { break } }
                        else if x == ";", deep == 1 { cuts.append(k) }
                        if !x.isWhitespace { pat = opens(x) }
                        k += 1
                    }
                    if k < c.count {
                        func inside(_ a: Int, _ b: Int) -> String { code(String(c[a..<b])) }
                        if isWhile {
                            let m: String = inside(j + 1, k)
                            out += Array("while(__v()&&("); out += Array(m); out += Array("))"); i = k + 1; prev = ")"; regexOK = true; continue
                        }
                        if cuts.count == 2 {
                            let first: String = inside(j + 1, cuts[0]), last: String = inside(cuts[1] + 1, k); var m: String = inside(cuts[0] + 1, cuts[1])
                            if m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { m = "true" }
                            out += Array("for("); out += Array(first); out += Array(";__v()&&("); out += Array(m); out += Array(");"); out += Array(last); out += Array(")")
                            i = k + 1; prev = ")"; regexOK = true; continue
                        }
                    }
                }
            }
            let x = c[i]; out.append(x); if !x.isWhitespace { regexOK = Guarded.opens(x); prev = x }; i += 1
        }
        _ = prev; return String(out)
    }
}
