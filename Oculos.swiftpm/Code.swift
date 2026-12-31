import Foundation
import JavaScriptCore
import SceneKit
import UIKit
import simd

/// What a program may put in the room.
struct Order: Sendable { var what: String, id: Int, n: [Double], s: String }

/// Runs a program apart from the picture, so a mistake in it never stops the glasses.
final class Runner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oculos.programa", qos: .userInitiated)
    private var context: JSContext?, orders: [Order] = [], next = 1, until: TimeInterval = 0, hasFrame = false, busy = false, stamp = 0, lines = 0
    private let lock = NSLock()
    /// Called on the main thread with what was written and what was built.
    var said: @MainActor (Int, [(String, Bool)]) -> Void = { _, _ in }, built: @MainActor (Int, [Order]) -> Void = { _, _ in }, ended: @MainActor (Int, Bool) -> Void = { _, _ in }

    private static let start = """
    var console={log:function(){__say(Array.prototype.map.call(arguments,__str).join(' '),false)},error:function(){__say(Array.prototype.map.call(arguments,__str).join(' '),true)}};
    console.info=console.warn=console.log;
    function __str(v){ if(typeof v==='string')return v; if(typeof v==='function')return '[função]'; if(v instanceof Error)return String(v); try{var j=JSON.stringify(v);return j===undefined?String(v):j}catch(e){return String(v)} }
    var escreva=console.log;
    function __n(v,d){v=Number(v);return isFinite(v)?v:d}
    function __Peca(id){this.id=id}
    __Peca.prototype={mover:function(x,y,z){__do('move',this.id,[__n(x,0),__n(y,0),__n(z,0)],'');return this},girar:function(x,y,z){__do('turn',this.id,[__n(x,0),__n(y,0),__n(z,0)],'');return this},tamanho:function(k){__do('size',this.id,[__n(k,1)],'');return this},cor:function(c){__do('color',this.id,[],String(c));return this},apagar:function(){__do('gone',this.id,[],'')}};
    function __nova(k,n,s){return new __Peca(__do(k,0,n,s===undefined?'':String(s)))}
    function cubo(x,y,z,t,c){return __nova('box',[__n(x,0),__n(y,0),__n(z,0),__n(t,1)],c)}
    function esfera(x,y,z,r,c){return __nova('ball',[__n(x,0),__n(y,0),__n(z,0),__n(r,0.5)],c)}
    function cilindro(x,y,z,r,h,c){return __nova('can',[__n(x,0),__n(y,0),__n(z,0),__n(r,0.5),__n(h,1)],c)}
    function linha(a,b,c,d,e,f,k){return __nova('line',[__n(a,0),__n(b,0),__n(c,0),__n(d,0),__n(e,0),__n(f,0)],k)}
    function texto(x,y,z,t,c){return __nova('text',[__n(x,0),__n(y,0),__n(z,0)],(c===undefined?'':String(c))+'\\n'+__str(t))}
    function limpar(){__do('clear',0,[],'')}
    var __quadro=null; function cadaQuadro(f){__quadro=f;__frame()}
    """

    func run(_ code: String) -> Int {
        lock.lock(); stamp += 1; let mine = stamp; lock.unlock()
        queue.async { [self] in
            guard mine == now() else { return }
            hasFrame = false; orders = []; next = 1; lines = 0; until = Date().timeIntervalSinceReferenceDate + 4
            guard let c = JSContext() else { return }; context = c; var out: [(String, Bool)] = []
            c.exceptionHandler = { _, e in
                guard let e else { return }; let l = e.objectForKeyedSubscript("line")?.toInt32() ?? 0
                out.append(((e.toString() ?? "Erro") + (l > 0 ? " (linha \(l))" : ""), true))
            }
            var count = 0
            let go: @convention(block) () -> Bool = { [unowned self] in
                count += 1; if count & 255 == 0, Date().timeIntervalSinceReferenceDate > until || mine != now() { let j = JSContext.current(); j?.exception = JSValue(newErrorFromMessage: "O programa demorou demais e foi parado. Veja se algum laço nunca termina.", in: j); return false }
                return true
            }
            let say: @convention(block) (String, Bool) -> Void = { [unowned self] t, bad in lines += 1; if lines <= 500 { out.append((String(t.prefix(400)), bad)) } else if lines == 501 { out.append(("… mais linhas foram deixadas de fora", true)) } }
            let act: @convention(block) (String, Int, [Double], String) -> Int = { [unowned self] w, id, n, s in
                guard next < 4000 || id > 0 else { return 0 }; var i = id; if w == "clear" { orders = [] } else if id == 0 { i = next; next += 1 }
                if orders.count < 12000 { orders.append(Order(what: w, id: i, n: n, s: s)) }; return i
            }
            let frame: @convention(block) () -> Void = { [unowned self] in hasFrame = true }
            for (n, f) in [("__v", go as Any), ("__say", say as Any), ("__do", act as Any), ("__frame", frame as Any)] { c.setObject(f, forKeyedSubscript: n as NSString) }
            c.evaluateScript(Runner.start); let value = c.evaluateScript(Guarded.code(code))
            if let v = value, !v.isUndefined, !v.isNull, v.isNumber || v.isString || v.isBoolean { out.append(("→ " + (v.toString() ?? ""), false)) }
            flush(mine, out); let more = hasFrame; Task { @MainActor in self.ended(mine, more) }
            c.exceptionHandler = { [weak self] _, e in guard let self else { return }; hasFrame = false; let t = e?.toString() ?? "Erro"; Task { @MainActor in self.said(mine, [(t, true)]); self.ended(mine, false) } }
        }
        return mine
    }
    private func now() -> Int { lock.lock(); defer { lock.unlock() }; return stamp }
    private func flush(_ mine: Int, _ out: [(String, Bool)]) { let o = orders; orders = []; Task { @MainActor in if !o.isEmpty { self.built(mine, o) }; if !out.isEmpty { self.said(mine, out) } } }

    /// One more picture of a program that moves.
    func frame(_ t: Double, _ dt: Double) {
        lock.lock(); let wait = busy; if !wait { busy = true }; let mine = stamp; lock.unlock(); guard !wait else { return }
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }; guard mine == now(), hasFrame, let c = context else { return }
            until = Date().timeIntervalSinceReferenceDate + 0.5; c.objectForKeyedSubscript("__quadro")?.call(withArguments: [t, dt]); flush(mine, [])
        }
    }
    func stop() { lock.lock(); stamp += 1; lock.unlock(); queue.async { [self] in hasFrame = false; context = nil; orders = [] } }
}

/// Text with a place to write in it, kept as lines.
struct Script {
    var lines = [""], row = 0, col = 0
    init(_ s: String = "") { lines = s.replacingOccurrences(of: "\t", with: "  ").replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") }
    var text: String { lines.joined(separator: "\n") }

    mutating func insert(_ s: String) {
        let part = s.replacingOccurrences(of: "\t", with: "  ").components(separatedBy: "\n"), l = Array(lines[row]), a = String(l[0..<col]), b = String(l[col...])
        if part.count == 1 { lines[row] = a + s + b; col += s.count } else { lines[row] = a + part[0]; lines.insert(contentsOf: part.dropFirst(), at: row + 1); row += part.count - 1; col = lines[row].count; lines[row] += b }
    }
    /// A new line begins as far in as the one before, and further after an opening brace.
    mutating func enter() {
        let l = Array(lines[row]), a = String(l[0..<col]), b = String(l[col...]), lead = String(a.prefix { $0 == " " }), opens = a.trimmingCharacters(in: .whitespaces).last.map { "{([".contains($0) } ?? false
        lines[row] = a; let mine = lead + (opens ? "  " : "")
        if opens, let f = b.trimmingCharacters(in: .whitespaces).first, "})]".contains(f) { lines.insert(contentsOf: [mine, lead + b.trimmingCharacters(in: .whitespaces)], at: row + 1) } else { lines.insert(mine + b.drop { $0 == " " }, at: row + 1) }
        row += 1; col = mine.count
    }
    mutating func back() {
        if col > 0 { var l = Array(lines[row]); let two = col >= 2 && col % 2 == 0 && l[0..<col].allSatisfy { $0 == " " }; l.removeSubrange((col - (two ? 2 : 1))..<col); lines[row] = String(l); col -= two ? 2 : 1 }
        else if row > 0 { let l = lines.remove(at: row); row -= 1; col = lines[row].count; lines[row] += l }
    }
    mutating func move(_ r: Int, _ c: Int) {
        if c < 0 { if col > 0 { col -= 1 } else if row > 0 { row -= 1; col = lines[row].count } } else if c > 0 { if col < lines[row].count { col += 1 } else if row + 1 < lines.count { row += 1; col = 0 } }
        if r != 0 { row = max(0, min(lines.count - 1, row + r)); col = min(col, lines[row].count) }
    }
    mutating func place(_ r: Int, _ c: Int) { row = max(0, min(lines.count - 1, r)); col = max(0, min(lines[row].count, c)) }

    enum Tone { case plain, word, text, number, note, own }
    private static let words: Set<String> = ["var", "let", "const", "function", "return", "if", "else", "for", "while", "do", "break", "continue", "new", "class", "true", "false", "null", "undefined", "of", "in", "this", "switch", "case", "default", "try", "catch", "throw", "typeof"]
    private static let own: Set<String> = ["console", "log", "escreva", "cubo", "esfera", "cilindro", "linha", "texto", "limpar", "cadaQuadro", "mover", "girar", "tamanho", "cor", "apagar", "Math"]
    /// Pieces of a line, each with its colour.
    static func paint(_ s: String) -> [(String, Tone)] {
        let c = Array(s); var out: [(String, Tone)] = [], i = 0
        while i < c.count {
            var j = i + 1; let x = c[i]
            if x == "/", j < c.count, c[j] == "/" { out.append((String(c[i...]), .note)); break }
            if x == "\"" || x == "'" || x == "`" { while j < c.count, c[j] != x { j += c[j] == "\\" ? 2 : 1 }; j = min(c.count, j + 1); out.append((String(c[i..<j]), .text)) }
            else if x.isNumber { while j < c.count, c[j].isNumber || c[j] == "." { j += 1 }; out.append((String(c[i..<j]), .number)) }
            else if x.isLetter || x == "_" { while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" { j += 1 }; let w = String(c[i..<j]); out.append((w, words.contains(w) ? .word : own.contains(w) ? .own : .plain)) }
            else { if out.last?.1 == .plain, let l = out.popLast() { out.append((l.0 + String(x), .plain)) } else { out.append((String(x), .plain)) } }
            i = j
        }
        return out
    }
}

/// Writing programs, running them, and seeing what they build in the room.
@MainActor
final class Studio: World {
    static var folder: URL { let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Projetos"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    private var file = "Meu primeiro.js", script = Script(), past: [Script] = [], later: [Script] = [], top = 0, log: [(String, Bool)] = [], projects: [String] = [], choosing = false, sure: String?, asking = false, saveAt: TimeInterval = 0
    private let keys = Typing(program: true), runner = Runner(), stage = SCNNode(), table = SCNNode()
    private var stamp = 0, running = false, clock = 0.0, pieces: [Int: SCNNode] = [:]
    private static let rows = 15

    override var boards: [(Panel, Edge)] { [(editP, stereo ? .centre : .left), (keys.panel, .low), (outP, .right)] }
    override func enter() {
        keys.send = { [weak self] in self?.stroke($0) }; home = (stereo ? -0.62 : 0, -0.32, 1.35); pitch = 0.2; pitches = -0.2...1.2; putStand()
        let d = SCNCylinder(radius: 0.36, height: 0.012); d.radialSegmentCount = 72; d.firstMaterial = Shapes.real(Ink.hex(0x23262e), metal: 0.4, rough: 0.3, clear: 0.7); table.geometry = d; table.simdPosition.y = -0.007; turner.addChildNode(table)
        let g = SCNNode(geometry: Shapes.grid(8, Ink.hex(0x5fe3f2))); g.simdScale = V3(repeating: 0.06); g.simdPosition.y = 0.001; g.opacity = 0.35; turner.addChildNode(g); turner.addChildNode(stage); stage.simdScale = V3(repeating: 0.06)
        runner.said = { [weak self] n, l in guard let self, n == stamp else { return }; log = Array((log + l).suffix(300)); outP.stale = true }
        runner.built = { [weak self] n, o in guard let self, n == stamp else { return }; o.forEach(self.obey) }
        runner.ended = { [weak self] n, more in guard let self, n == stamp else { return }; running = more; if !more { log.append(("Fim.", false)) }; host.dirty() }
        list(); if projects.isEmpty { for (n, c) in Studio.samples { try? c.write(to: Studio.folder.appendingPathComponent(n), atomically: true, encoding: .utf8) }; list() }
        open(UserDefaults.standard.string(forKey: "programa").flatMap { projects.contains($0) ? $0 : nil } ?? projects.first ?? file)
        if CommandLine.arguments.contains("-prova") { run() }
    }
    override func leave() { save(); runner.stop() }
    override func pause() { save() }
    private func list() { projects = ((try? FileManager.default.contentsOfDirectory(atPath: Studio.folder.path)) ?? []).filter { $0.hasSuffix(".js") }.sorted() }
    private func save() { saveAt = 0; try? script.text.write(to: Studio.folder.appendingPathComponent(file), atomically: true, encoding: .utf8) }
    private func open(_ n: String) { file = n; script = Script((try? String(contentsOf: Studio.folder.appendingPathComponent(n), encoding: .utf8)) ?? ""); past = []; later = []; top = 0; choosing = false; sure = nil; UserDefaults.standard.set(n, forKey: "programa"); host.dirty() }
    private func fresh() { var i = 1; while projects.contains("Projeto \(i).js") { i += 1 }; save(); let n = "Projeto \(i).js"; try? "// \(n.dropLast(3))\n".write(to: Studio.folder.appendingPathComponent(n), atomically: true, encoding: .utf8); list(); open(n); script.place(1, 0); keys.panel.away = false }
    private func rename() { host.hear("Diga o novo nome do projeto.") { [weak self] t in guard let self else { return }; let n = t.components(separatedBy: CharacterSet(charactersIn: "/\\:.\n")).joined(separator: " ").trimmingCharacters(in: .whitespaces); guard !n.isEmpty, !projects.contains(n + ".js") else { host.toast("Já existe um projeto com esse nome.", 3); return }; save(); try? FileManager.default.moveItem(at: Studio.folder.appendingPathComponent(file), to: Studio.folder.appendingPathComponent(n + ".js")); list(); open(n + ".js") } }

    // MARK: writing

    private func change(_ f: (inout Script) -> Void) { past.append(script); if past.count > 200 { past.removeFirst() }; later = []; f(&script); saveAt = now + 2; follow() }
    private func follow() { if script.row < top { top = script.row }; if script.row >= top + Studio.rows { top = script.row - Studio.rows + 1 }; top = max(0, min(top, script.lines.count - 1)); editP.stale = true }
    private func stroke(_ s: Typing.Stroke) {
        switch s {
        case .text(let t): change { $0.insert(t) }
        case .back: change { $0.back() }
        case .enter: change { $0.enter() }
        case .left: script.move(0, -1); follow()
        case .right: script.move(0, 1); follow()
        case .up: script.move(-1, 0); follow()
        case .down: script.move(1, 0); follow()
        case .done: keys.panel.away = true; host.dirty()
        }
    }
    override func typed(_ s: Typing.Stroke) -> Bool { guard !choosing else { return false }; stroke(s); return true }

    private func run() {
        save(); wipe(); log = []; clock = 0; running = true; stamp = runner.run(script.text); host.dirty()
    }
    private func halt() { runner.stop(); running = false; stamp = -1; log.append(("Parado.", false)); host.dirty() }

    /// Claude writes or mends the program; the old one can be had back with undo.
    private func help(_ ask: String) {
        asking = true; host.dirty(); let bad = log.filter { $0.1 }.map { $0.0 }.joined(separator: "\n")
        let who = "Você escreve programas em JavaScript para um app de óculos. Não há DOM, rede, import nem setTimeout. Existe: escreva(...), console.log(...), cubo(x,y,z,lado,cor), esfera(x,y,z,raio,cor), cilindro(x,y,z,raio,altura,cor), linha(x1,y1,z1,x2,y2,z2,cor), texto(x,y,z,texto,cor), limpar(). Elas devolvem uma peça com mover(x,y,z), girar(grausX,grausY,grausZ), tamanho(k), cor(c), apagar(). cadaQuadro(function(t,dt){...}) roda em cada quadro, com t em segundos. A mesa vai de -5 a 5 em x e z, e y é para cima, de 0 a 8. Cores são \"#ff8800\" ou nomes em português. Responda só com o programa completo, sem explicação e sem marcas de código, com comentários curtos em português."
        host.think(who, "Programa atual:\n\(script.text)\n\n" + (bad.isEmpty ? "" : "Erros da última vez:\n\(bad)\n\n") + "Pedido: \(ask)") { [weak self] ok, t in
            guard let self else { return }; asking = false
            if ok { var c = t.trimmingCharacters(in: .whitespacesAndNewlines); if c.hasPrefix("```") { c = c.components(separatedBy: "\n").dropFirst().joined(separator: "\n"); if let r = c.range(of: "```", options: .backwards) { c = String(c[..<r.lowerBound]) } }; change { $0 = Script(c) }; top = 0; host.toast("Programa escrito. Leia e escolha Rodar. Desfazer traz o anterior.", 5) } else { host.toast(t, 6) }
            host.dirty()
        }
    }

    // MARK: what it builds

    static func colour(_ s: String) -> UIColor {
        let names: [String: Int] = ["vermelho": 0xe23b2e, "verde": 0x35b35a, "azul": 0x2f6fd0, "amarelo": 0xf4c430, "laranja": 0xff8a1e, "roxo": 0x8a4fd0, "rosa": 0xff6fae, "branco": 0xf2f2f2, "preto": 0x18181c, "cinza": 0x8a8f98, "ciano": 0x5fe3f2, "marrom": 0x7a4a26, "red": 0xe23b2e, "green": 0x35b35a, "blue": 0x2f6fd0, "white": 0xf2f2f2, "yellow": 0xf4c430, "orange": 0xff8a1e, "purple": 0x8a4fd0]
        let t = s.lowercased().trimmingCharacters(in: .whitespaces); if let n = names[t] { return Ink.hex(n) }
        var h = t.hasPrefix("#") ? String(t.dropFirst()) : t; if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }; return h.count == 6 ? Int(h, radix: 16).map { Ink.hex($0) } ?? Ink.hex(0xc4a6ff) : Ink.hex(0xc4a6ff)
    }
    private func wipe() { stage.childNodes.forEach { $0.removeFromParentNode() }; pieces = [:] }
    private func obey(_ o: Order) {
        func at(_ i: Int) -> Float { i < o.n.count ? Float(max(-1000, min(1000, o.n[i]))) : 0 }; let p = V3(at(0), at(1), at(2))
        if o.what == "clear" { wipe(); return }
        if let n = pieces[o.id] {
            switch o.what {
            case "move": n.simdPosition = p
            case "turn": let k = Float.pi / 180; n.simdOrientation = simd_quatf(angle: p.y * k, axis: V3(0, 1, 0)) * simd_quatf(angle: p.x * k, axis: V3(1, 0, 0)) * simd_quatf(angle: p.z * k, axis: V3(0, 0, 1))
            case "size": n.simdScale = V3(repeating: max(0.001, at(0)))
            case "color": n.geometry?.firstMaterial?.diffuse.contents = Studio.colour(o.s)
            case "gone": n.removeFromParentNode(); pieces[o.id] = nil
            default: break
            }
            return
        }
        let n: SCNNode, m = Shapes.real(Studio.colour(o.s), metal: 0.05, rough: 0.3, clear: 0.6)
        switch o.what {
        case "box": let s = CGFloat(max(0.01, at(3))), b = SCNBox(width: s, height: s, length: s, chamferRadius: s * 0.05); b.chamferSegmentCount = 3; b.firstMaterial = m; n = SCNNode(geometry: b)
        case "ball": let b = SCNSphere(radius: CGFloat(max(0.01, at(3)))); b.segmentCount = 28; b.firstMaterial = m; n = SCNNode(geometry: b)
        case "can": let b = SCNCylinder(radius: CGFloat(max(0.01, at(3))), height: CGFloat(max(0.01, at(4)))); b.radialSegmentCount = 36; b.firstMaterial = m; n = SCNNode(geometry: b)
        case "line": let a = p, b = V3(at(3), at(4), at(5)); let g = Shapes.tube([a, b], 0.04, sides: 8); g?.firstMaterial = m; n = SCNNode(geometry: g); stage.addChildNode(n); pieces[o.id] = n; return
        case "text": let q = o.s.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init); n = words(q.count > 1 && !q[1].isEmpty ? String(q[1].prefix(80)) : " ", 0.7, q[0].isEmpty ? .white : Studio.colour(q[0]), bold: true); n.constraints = [SCNBillboardConstraint()]
        default: return
        }
        n.simdPosition = p; stage.addChildNode(n); pieces[o.id] = n
    }

    override func step(_ dt: Float) {
        if running { clock += Double(dt); runner.frame(clock, Double(dt)) }
        if saveAt > 0, now > saveAt { save() }
    }

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("^(rod|execut)") { run(); return "Rodando." }; if has("^(pare|parar)") { halt(); return "Parado." }; if has("novo projeto") { fresh(); return "Projeto novo." }; if has("desfaz") { undo(); return "Desfeito." }
        if has("^(escrev|cri|faz|faca|corrij|mud|programe)") { help(t); return "Escrevendo o programa…" }
        return nil
    }
    private func undo() { if let s = past.popLast() { later.append(script); script = s; saveAt = now + 2; follow() } }
    private func redo() { if let s = later.popLast() { past.append(script); script = s; saveAt = now + 2; follow() } }

    private lazy var editP = Panel(CGSize(width: 1000, height: 900), width: 0.95, radius: 44) { [unowned self] p in
        let mono = UIFont.monospacedSystemFont(ofSize: 27, weight: .regular), w = ("0" as NSString).size(withAttributes: [.font: mono]).width
        p.pill("files", self.file.replacingOccurrences(of: ".js", with: ""), CGRect(x: 24, y: 20, width: 330, height: 64), on: self.choosing, icon: "folder.fill", px: 25) { self.choosing.toggle(); self.list() }
        p.pill("undo", "", CGRect(x: 364, y: 20, width: 70, height: 64), icon: "arrow.uturn.backward", px: 26) { self.undo() }; p.pill("redo", "", CGRect(x: 442, y: 20, width: 70, height: 64), icon: "arrow.uturn.forward", px: 26) { self.redo() }
        p.pill("keys", "", CGRect(x: 520, y: 20, width: 70, height: 64), on: !self.keys.panel.away, icon: "keyboard", px: 26) { self.keys.panel.away.toggle() }
        p.pill("ai", self.asking ? "Pensando…" : "Claude", CGRect(x: 598, y: 20, width: 190, height: 64), on: self.asking, icon: "sparkles", px: 25) { if !self.asking { self.host.hear("Diga o que o programa deve fazer, ou o que mudar.") { self.help($0) } } }
        p.pill("run", self.running ? "Parar" : "Rodar", CGRect(x: 796, y: 20, width: 180, height: 64), on: true, icon: self.running ? "stop.fill" : "play.fill", px: 26) { if self.running { self.halt() } else { self.run() } }
        if self.choosing {
            p.pill("new", "Novo projeto", CGRect(x: 24, y: 110, width: 300, height: 66), on: true, icon: "plus", px: 26) { self.fresh() }; p.pill("name", "Mudar o nome", CGRect(x: 334, y: 110, width: 300, height: 66), icon: "mic.fill", px: 26) { self.rename() }
            for (i, n) in self.projects.prefix(9).enumerated() {
                let r = CGRect(x: 24, y: 196 + CGFloat(i) * 74, width: 800, height: 66), hot = p.area("f\(n)", r) { self.save(); self.open(n) }; p.fill(r, hot ? Ink.hot : n == self.file ? Ink.hex(0x3a3050) : Ink.button, 24); p.say(String(n.dropLast(3)), 52, r.midY, 28, bold: true, max: 740)
                p.pill("d\(n)", self.sure == n ? "Apagar?" : "", CGRect(x: 836, y: r.minY, width: 140, height: 66), on: self.sure == n, icon: self.sure == n ? nil : "trash.fill", px: 24) { if self.sure == n { try? FileManager.default.removeItem(at: Studio.folder.appendingPathComponent(n)); self.list(); self.sure = nil; if n == self.file { if let f = self.projects.first { self.open(f); self.choosing = true } else { self.fresh() } } } else { self.sure = n } }
            }
            return
        }
        p.fill(CGRect(x: 20, y: 98, width: 960, height: 720), Ink.hex(0x0e0f14), 26); let tall: CGFloat = 46, x0: CGFloat = 92, cols = max(20, Int(870 / w)), first = self.script.col > cols - 3 ? self.script.col - cols + 3 : 0
        for k in 0..<Studio.rows where self.top + k < self.script.lines.count {
            let i = self.top + k, y = 112 + CGFloat(k) * tall, l = self.script.lines[i], here = i == self.script.row, cut = here ? first : 0
            // Pointing at a line puts the mark there; the nearest third of it is near enough, arrows do the rest.
            for q in 0..<12 { let a = CGRect(x: q == 0 ? 20 : x0 + CGFloat(q) * w * 4.5, y: y, width: q == 0 ? x0 - 20 + w * 4.5 : w * 4.5, height: tall); if p.area("e\(k)-\(q)", a, { self.script.place(i, q == 0 ? 0 : cut + Int(Double(q) * 4.5 + 2)); self.keys.panel.away = false; self.follow() }) { p.fill(CGRect(x: a.minX + (q == 0 ? x0 - 20 : 0), y: y + 4, width: 3, height: tall - 8), Ink.soft, 1) } }
            if here { p.fill(CGRect(x: 28, y: y, width: 944, height: tall), Ink.hex(0x23263a, 0.6), 10) }
            p.say("\(i + 1)", 60, y + tall / 2, 20, .centre, Ink.hex(0x6a6f80)); var x = x0
            for (s, tone) in Script.paint(String(l.dropFirst(cut).prefix(cols))) {
                let c: Int = switch tone { case .plain: 0xe6e3ee; case .word: 0xc4a6ff; case .text: 0xa5e075; case .number: 0xffc46b; case .note: 0x7d8496; case .own: 0x5fe3f2 }
                (s as NSString).draw(at: CGPoint(x: x, y: y + 6), withAttributes: [.font: mono, .foregroundColor: Ink.hex(c)]); x += CGFloat(s.count) * w
            }
            if here { p.fill(CGRect(x: x0 + CGFloat(self.script.col - cut) * w - 1, y: y + 5, width: 4, height: tall - 10), Ink.hex(0xffd36b), 2) }
        }
        p.pill("up", "", CGRect(x: 24, y: 830, width: 100, height: 54), icon: "chevron.up", px: 24) { self.top = max(0, self.top - Studio.rows + 3) }; p.pill("down", "", CGRect(x: 132, y: 830, width: 100, height: 54), icon: "chevron.down", px: 24) { self.top = min(max(0, self.script.lines.count - 4), self.top + Studio.rows - 3) }
        p.say("Linha \(self.script.row + 1) de \(self.script.lines.count)   ·   JavaScript   ·   salvo sozinho", 260, 857, 23, Ink.soft)
    }

    private lazy var outP = Panel(CGSize(width: 620, height: 520), width: 0.58, radius: 40) { [unowned self] p in
        p.say("Console", 34, 48, 30, bold: true); p.pill("wipe", "Limpar", CGRect(x: 456, y: 20, width: 140, height: 54), px: 23) { self.log = []; if !self.running { self.wipe() } }; p.fill(CGRect(x: 20, y: 88, width: 580, height: 412), Ink.hex(0x0e0f14), 24)
        let f = UIFont.monospacedSystemFont(ofSize: 21, weight: .regular), last = self.log.suffix(13); if last.isEmpty { p.text("O que o programa escrever aparece aqui. O que ele construir aparece na mesa.", CGRect(x: 40, y: 108, width: 540, height: 120), 24, Ink.soft) }
        for (i, l) in last.enumerated() { (String(l.0.replacingOccurrences(of: "\n", with: " ").prefix(43)) as NSString).draw(at: CGPoint(x: 36, y: 100 + CGFloat(i) * 30), withAttributes: [.font: f, .foregroundColor: l.1 ? Ink.hex(0xff9a86) : Ink.hex(0xd6d3de)]) }
    }

    private static let samples: [(String, String)] = [
        ("Meu primeiro.js", """
        // Escolha Rodar e olhe para a mesa
        escreva("Olá! Este é o meu primeiro programa.");

        let cores = ["vermelho", "laranja", "amarelo", "verde", "azul", "roxo"];
        for (let i = 0; i < 6; i++) {
          cubo(i * 1.4 - 3.5, 0.5 + i * 0.3, 0, 1, cores[i]);
        }

        texto(0, 4, 0, "Óculos", "ciano");
        escreva("Fiz", cores.length, "cubos.");
        """),
        ("Onda.js", """
        // Bolas que sobem e descem como uma onda
        let bolas = [];
        for (let x = -4; x <= 4; x++) {
          for (let z = -4; z <= 4; z++) {
            bolas.push({ x: x, z: z, peca: esfera(x, 1, z, 0.35, "azul") });
          }
        }

        cadaQuadro(function (t) {
          for (const b of bolas) {
            let d = Math.sqrt(b.x * b.x + b.z * b.z);
            b.peca.mover(b.x, 2 + Math.sin(d * 1.2 - t * 3), b.z);
          }
        });
        """),
        ("Sistema solar.js", """
        // Planetas em volta de uma estrela
        esfera(0, 2, 0, 0.9, "amarelo");
        let planetas = [
          { r: 1.8, v: 2.0, p: esfera(0, 2, 0, 0.2, "cinza") },
          { r: 2.8, v: 1.3, p: esfera(0, 2, 0, 0.35, "azul") },
          { r: 4.2, v: 0.7, p: esfera(0, 2, 0, 0.5, "laranja") }
        ];

        cadaQuadro(function (t) {
          for (const q of planetas) {
            q.p.mover(Math.cos(t * q.v) * q.r, 2, Math.sin(t * q.v) * q.r);
          }
        });
        """),
        ("Numeros primos.js", """
        // Uma torre para cada número: as verdes são primos
        function primo(n) {
          if (n < 2) return false;
          for (let d = 2; d * d <= n; d++) if (n % d === 0) return false;
          return true;
        }

        let achados = [];
        for (let n = 0; n < 100; n++) {
          let x = n % 10 - 4.5, z = Math.floor(n / 10) - 4.5, p = primo(n);
          let h = p ? 2 : 0.4;
          cilindro(x, h / 2, z, 0.4, h, p ? "verde" : "cinza");
          if (p) achados.push(n);
        }
        escreva("Primos até 100:", achados);
        """)]
}
