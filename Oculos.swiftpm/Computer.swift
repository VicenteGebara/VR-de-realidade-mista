import Metal
import SceneKit
import UIKit

/// A screen that is flat, or bent around whoever sits in front of it. Its top edge is at `top`.
struct Shell {
    var width: Float = 1.2, height: Float = 0.675, radius: Float?, top: Float = 0
    /// How far around it goes, in radians.
    var bend: Float { radius.map { width / $0 } ?? 0 }
    /// A place on it: `u` from 0 left to 1 right, `v` from 0 top to 1 bottom.
    func at(_ u: Float, _ v: Float) -> V3 {
        let y = top - v * height, x = (u - 0.5) * width
        guard let r = radius else { return V3(x, y, 0) }
        return V3(r * sin(x / r), y, r - r * cos(x / r))
    }
    /// The other way round, and how far in front of the screen the point is.
    func over(_ p: V3) -> (SIMD2<Float>, Float) {
        let v = (top - p.y) / height
        guard let r = radius else { return (SIMD2(p.x / width + 0.5, v), p.z) }
        return (SIMD2(atan2(p.x, r - p.z) * r / width + 0.5, v), r - simd_length(SIMD2(p.x, r - p.z)))
    }
    /// Where a line meets it, and how far away.
    func hit(_ o: V3, _ d: V3) -> (SIMD2<Float>, Float)? {
        var ways: [Float] = []
        if let r = radius {
            let a = d.x * d.x + d.z * d.z, b = o.x * d.x + (o.z - r) * d.z, c = o.x * o.x + (o.z - r) * (o.z - r) - r * r, q = b * b - a * c
            guard a > 1e-6, q >= 0 else { return nil }
            ways = [(-b - q.squareRoot()) / a, (-b + q.squareRoot()) / a]
        } else if abs(d.z) > 0.0001 { ways = [-o.z / d.z] }
        for t in ways where t > 0 { let at = over(o + d * t).0; if at.x >= 0, at.x <= 1, at.y >= 0, at.y <= 1 { return (at, t) } }
        return nil
    }
}

/// One monitor of the computer: its share of the picture on a screen of its own.
@MainActor
final class Face {
    /// The three kinds of screen. All are equally tall when the picture has the shape they are made for.
    enum Form: Int, CaseIterable {
        case normal, wide, ultra
        var name: String { ["Normal", "Largo", "Ultralargo"][rawValue] }
        var width: Float { [1.2, 1.575, 2.4][rawValue] }
        var radius: Float? { [nil, 2.2, 1.6][rawValue] }
        /// The one a picture is made for.
        nonisolated static func made(for s: CGSize) -> Form { let a = s.width / max(1, s.height); return a > 2.9 ? .ultra : a > 2 ? .wide : .normal }
    }
    let node = SCNNode(), part: Int
    private(set) var shell: Shell
    /// Chosen by the person, or else what suits the picture.
    var chosen: Form?
    private(set) var form = Form.normal
    fileprivate let paper = SCNMaterial(), top: Float

    init(_ part: Int, top: Float) {
        self.part = part; self.top = top; shell = Shell(top: top)
        paper.lightingModel = .constant; paper.isDoubleSided = true; paper.readsFromDepthBuffer = false; paper.writesToDepthBuffer = false
        paper.diffuse.mipFilter = .linear; paper.diffuse.maxAnisotropy = 4; node.castsShadow = false
    }

    /// `s` is the size of the picture of this monitor, `area` its place in the whole one, from 0 to 1.
    fileprivate func hang(_ s: CGSize, _ contents: Any?, area: CGRect) {
        form = chosen ?? Form.made(for: s)
        shell = Shell(width: form.width, height: form.width * Float(s.height / s.width), radius: form.radius, top: top)
        // A bent screen is made of narrow flat strips.
        let n = shell.radius == nil ? 1 : 48
        var points: [SCNVector3] = [], marks: [CGPoint] = [], index: [Int32] = []
        for i in 0...n {
            let u = Float(i) / Float(n), x = area.minX + CGFloat(u) * area.width
            points += [SCNVector3(shell.at(u, 0)), SCNVector3(shell.at(u, 1))]; marks += [CGPoint(x: x, y: area.minY), CGPoint(x: x, y: area.maxY)]
            if i < n { let k = Int32(i * 2); index += [k, k + 1, k + 3, k, k + 3, k + 2] }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(textureCoordinates: marks)], elements: [SCNGeometryElement(indices: index, primitiveType: .triangles)])
        g.firstMaterial = paper; node.geometry = g; paper.diffuse.contents = contents
    }
}

/// The connection to another computer, its monitors, and the mouse and keys that go back to it.
@MainActor
final class Computer {
    private(set) var faces: [Face] = []
    /// Where each monitor is in the picture.
    private(set) var cuts = [Cut(x: 0, y: 0, w: 1, h: 1)]
    var parts: Int { cuts.count }
    /// What was found by looking at the picture, and the number of equal monitors that the person asked for instead.
    private var found: [Cut] = [], later: [Cut]?
    private(set) var own: Int?
    private var contents: Any?, note = true
    var changed: () -> Void = {}, told: (String) -> Void = { _ in }
    private enum State { case off, trying, on, failed }
    private var state = State.off, screen: RemoteScreen?, size = CGSize.zero, host = ""
    private let page: CGSize, top: Float
    private var tries = 0, again: TimeInterval = 0, passing = false, clock: TimeInterval = 0
    private var mouse = (0, 0), down = false, hovered: TimeInterval = 0, turned: Float = 0, last: (at: (Int, Int), when: TimeInterval)?

    /// What the owner asked to find already filled in. Anything typed on the home screen takes its place.
    nonisolated private static let usual = (address: "", password: "")
    nonisolated static var address: String { get { let a = Settings.shared.pc ?? ""; return a.isEmpty ? usual.address : a } set { Settings.shared.pc = newValue; Settings.shared.save() } }
    nonisolated static var password: String { get { let p = Assistant.secret("computador"); return p.isEmpty ? usual.password : p } set { Assistant.keep(newValue, "computador") } }

    init(_ page: CGSize, top: Float) { self.page = page; self.top = top }

    // MARK: monitors

    /// The iPad takes pictures of up to 16384 points across, which is 8 monitors of 1920.
    nonisolated static let most = 8
    /// Monitors side by side make one very wide picture.
    nonisolated static func guess(_ s: CGSize) -> Int { let a = s.width / max(1, s.height); return a < 2.9 ? 1 : max(2, min(most, Int((a / 1.7).rounded()))) }
    var guessed: Int { Computer.guess(size) }
    /// Cuts into so many equal monitors, or as found when there is no number.
    func split(_ n: Int?) {
        guard state == .on else { return }
        release(); own = n.map { max(1, min(Computer.most, $0)) }; cut(own.map(even) ?? found)
    }
    /// The next way of cutting: as found, and then one, two, three…
    func turn() {
        let ways = (1...max(4, guessed)).filter { found != even($0) }
        if let o = own { split(ways.first { $0 > o }) } else { split(ways.first) }
    }
    /// How it is cut now, in words.
    var said: String {
        let n = parts == 1 ? "uma tela só" : "\(parts) monitores"
        if own == nil { return "Automático: \(n)." }
        return parts == 1 ? "Uma tela só." : "\(n) iguais, lado a lado."
    }
    private func even(_ n: Int) -> [Cut] { Cut.even(n, Int(size.width), Int(size.height)) }
    private func cut(_ c: [Cut]) { guard c != cuts else { return }; cuts = c; last = nil; faces.forEach { $0.chosen = nil }; hang(); changed() }
    /// The picture has been looked at. Nothing moves while something is being dragged.
    private func learn(_ c: [Cut], _ s: CGSize) {
        guard state == .on, s == size else { return }
        if down { later = c; return }
        later = nil; found = given.isEmpty || Helper.size(given) != size ? c : given; if own == nil { cut(found) }
    }
    func shape(_ f: Face, _ to: Face.Form) { f.chosen = to; hang(f); changed() }
    var ready: Bool { state == .on }
    func face(_ part: Int) -> Face { if let f = faces.first(where: { $0.part == part }) { return f }; let f = Face(part, top: top); faces.append(f); hang(f); return f }
    func drop(_ f: Face) { release(); f.node.removeFromParentNode(); faces.removeAll { $0 === f } }
    private func place(_ part: Int) -> Cut { cuts[max(0, min(part, cuts.count - 1))] }
    private func hang(_ f: Face) {
        guard !note else { f.hang(page, contents, area: CGRect(x: 0, y: 0, width: 1, height: 1)); return }
        let c = place(f.part), w = size.width, h = size.height
        f.hang(CGSize(width: c.w, height: c.h), contents, area: CGRect(x: CGFloat(c.x) / w, y: CGFloat(c.y) / h, width: CGFloat(c.w) / w, height: CGFloat(c.h) / h))
    }
    private func hang() { faces.forEach(hang) }

    var title: String { host.isEmpty ? "Computador" : host }

    // MARK: more and fewer monitors

    /// Said by the helper on the computer: where each monitor is.
    private var given: [Cut] = [], wish: (id: Int, until: TimeInterval, size: CGSize)?

    /// Asks the helper on the computer for one monitor more or one less.
    func ask(_ by: Int) {
        guard state == .on else { return }
        guard wish == nil else { told("Um momento, o computador ainda está mudando os monitores."); return }
        if by > 0, parts >= Computer.most { told("São \(Computer.most) monitores, o máximo que o iPad consegue mostrar."); return }
        let id = Int.random(in: 1000...999_999); wish = (id, clock + 25, size); own = nil
        told(by > 0 ? "Criando mais um monitor no Windows…" : "Tirando um monitor…")
        screen?.copy(Helper.ask(by, id))
    }

    private func answered(_ r: Helper.Answer) {
        guard let w = wish, w.id == r.id else { return }
        wish = nil
        if let e = r.trouble { told(e); return }
        given = r.cuts
        if Helper.size(given) == size { learn(given, size) }
        told(given.count == 1 ? "Pronto: um monitor." : "Pronto: \(given.count) monitores.")
    }

    // MARK: connecting

    func start() { tries = 0; connect() }

    private func connect() {
        screen?.stop(); screen = nil; down = false; last = nil
        guard !Computer.address.isEmpty else { state = .failed; passing = false; say("Falta dizer qual é o computador.\n\nSaia para a tela inicial do Óculos e preencha a parte “Computador”: endereço e senha do TightVNC."); return }
        state = .trying; if tries == 0 { say("Conectando a \(Computer.address)…") }
        let s = Computer.link(); screen = s
        let sheet = Sheet(), finder = MonitorFinder()
        // These come from the thread of the connection. Only the first and last words need the main one.
        s.started = { [weak self, weak s] c, name in
            let t = sheet.make(c)
            DispatchQueue.main.async { [weak self, weak s] in MainActor.assumeIsolated { if let self, let s, self.screen === s { self.show(t, c.width, c.height, name) } } }
        }
        s.drew = { [weak self, weak s] c, x, y, w, h in
            sheet.put(c, x, y, w, h)
            finder.changed(c) { [weak self, weak s] cuts in
                let all = CGSize(width: c.width, height: c.height)
                DispatchQueue.main.async { [weak self, weak s] in MainActor.assumeIsolated { if let self, let s, self.screen === s { self.learn(cuts, all) } } }
            }
        }
        s.heard = { [weak self, weak s] t in
            guard let r = Helper.read(t) else { return }
            DispatchQueue.main.async { [weak self, weak s] in MainActor.assumeIsolated { if let self, let s, self.screen === s { self.answered(r) } } }
        }
        s.ended = { [weak self, weak s] e in DispatchQueue.main.async { [weak self, weak s] in MainActor.assumeIsolated { if let self, let s, self.screen === s { self.fail(e) } } } }
        s.start(Computer.address, password: Computer.password)
    }

    nonisolated static func link() -> RemoteScreen {
        RemoteScreen { data, place, w, h, stride in
            guard let i = UIImage(data: data)?.cgImage, i.width == w, i.height == h,
                  let c = CGContext(data: place, width: w, height: h, bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            c.setBlendMode(.copy); c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }
    }

    func stop() { screen?.stop(); screen = nil; state = .off }

    private func show(_ t: MTLTexture?, _ w: Int, _ h: Int, _ name: String) {
        guard let t else { fail(RemoteTrouble(text: "O iPad não tem memória para uma tela desse tamanho.", passing: false)); return }
        state = .on; tries = 0; host = name; let s = CGSize(width: w, height: h); if s != size { size = s; own = nil; later = nil; found = !given.isEmpty && Helper.size(given) == s ? given : even(Computer.guess(s)); cuts = found }
        mouse = (w / 2, h / 2); contents = t; note = false; hang(); changed()
    }

    private func fail(_ e: RemoteTrouble) {
        screen?.stop(); screen = nil; state = .failed; passing = e.passing && tries < 5; again = clock + Double(3 << tries); tries += 1; down = false
        say(e.text + (passing ? "\n\nTentando de novo…" : "\n\nToque aqui para tentar de novo.")); changed()
    }

    /// Words on the board while there is no picture.
    private func say(_ t: String) {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let p = page, i = UIGraphicsImageRenderer(size: p, format: f).image { c in
            Ink.hex(0x24222b).setFill(); c.fill(CGRect(origin: .zero, size: p))
            let st = NSMutableParagraphStyle(); st.lineSpacing = 8
            (t as NSString).draw(with: CGRect(x: 110, y: 190, width: p.width - 220, height: p.height - 230), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: UIFont.systemFont(ofSize: 36), .foregroundColor: Ink.text, .paragraphStyle: st], context: nil)
        }
        contents = i; note = true; hang()
    }

    func step(_ now: TimeInterval, seen: Bool) {
        clock = now; screen?.wake(seen)
        if let w = wish, now > w.until {
            wish = nil
            // The answer can be lost when the connection starts again with the new monitors.
            told(size != w.size ? "Pronto." : "O ajudante do Windows não respondeu. Instale no computador o “Oculos Monitores”, uma vez só.")
        }
        if state == .failed, passing, seen, now > again { passing = false; connect() }
    }

    // MARK: mouse and keys

    /// From a place on one monitor, 0 to 1, to a point of the whole picture.
    nonisolated static func point(_ at: SIMD2<Float>, in c: Cut) -> (Int, Int) {
        let u = Double(max(0, min(0.99999, at.x))), v = Double(max(0, min(0.99999, at.y)))
        return (c.x + Int(u * Double(c.w)), c.y + Int(v * Double(c.h)))
    }
    private func point(_ at: SIMD2<Float>, _ part: Int) -> (Int, Int) { Computer.point(at, in: place(part)) }
    private func send(_ p: (Int, Int), _ buttons: UInt8) { mouse = p; screen?.mouse(p.0, p.1, buttons) }

    func click(_ at: SIMD2<Float>, _ part: Int, right: Bool = false) {
        guard state == .on else { if state == .failed { start() }; return }
        var p = point(at, part);
        let b: UInt8 = right ? 4 : 1; var times = 1
        // Two slow taps in one place are a double click, which Windows only takes when it is fast and does not wander.
        if !right, let l = last, clock - l.when < 1, hypot(Double(l.at.0 - p.0), Double(l.at.1 - p.1)) < Double(place(part).w) * 0.02 {
            p.0 = l.at.0; p.1 = l.at.1; times = clock - l.when < 0.4 ? 1 : 2; last = nil
        } else { last = right ? nil : ((p.0, p.1), clock) }
        send((p.0, p.1), 0); for _ in 0..<times { send((p.0, p.1), b); send((p.0, p.1), 0) }
    }

    func press(_ at: SIMD2<Float>, _ part: Int) { guard state == .on else { return }; let p = point(at, part); send((p.0, p.1), 0); send((p.0, p.1), 1); down = true; last = nil }
    func move(_ at: SIMD2<Float>, _ part: Int) { guard down else { return }; let p = point(at, part); if (p.0, p.1) != mouse { send((p.0, p.1), 1) } }
    func release() { if down { down = false; send(mouse, 0) }; if let c = later { learn(c, size) } }

    func hover(_ at: SIMD2<Float>, _ part: Int, _ now: TimeInterval) {
        guard state == .on, !down, now - hovered > 0.06 else { return }
        let p = point(at, part); if abs(p.0 - mouse.0) + abs(p.1 - mouse.1) > 3 { hovered = now; send((p.0, p.1), 0) }
    }

    /// The page goes with the hand: down shows what is above.
    func wheel(_ at: SIMD2<Float>, _ part: Int, _ by: Float) {
        guard state == .on, !down else { return }
        let p = point(at, part); turned += by / 0.06
        while abs(turned) >= 1 { let up = turned < 0; send((p.0, p.1), up ? 8 : 16); send((p.0, p.1), 0); turned += up ? 1 : -1 }
    }

    func key(_ code: UInt32) { if state == .on { screen?.key(code) } }
    func write(_ t: String) -> Bool { guard state == .on else { return false }; screen?.type(t); return true }
}

/// The picture on the graphics side. Changed parts go in straight from the thread of the connection, so the room never waits.
private final class Sheet: @unchecked Sendable {
    private let device = MTLCreateSystemDefaultDevice(), queue: MTLCommandQueue?
    private var texture: MTLTexture?
    init() { queue = device?.makeCommandQueue() }

    func make(_ c: Canvas) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: c.width, height: c.height, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]; texture = device?.makeTexture(descriptor: d); put(c, 0, 0, c.width, c.height); return texture
    }

    func put(_ c: Canvas, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        guard let texture, texture.width == c.width, texture.height == c.height else { return }
        texture.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: c.base + y * c.width + x, bytesPerRow: c.stride)
        // Smaller copies keep small letters from flickering when the window is far away.
        if texture.mipmapLevelCount > 1, let b = queue?.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: texture); e.endEncoding(); b.commit() }
    }
}
