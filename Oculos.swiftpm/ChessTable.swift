import SceneKit
import UIKit

/// The shapes of the pieces, in squares of the board.
enum Staunton {
    /// Heads that cannot be turned on a lathe: knight, bishop, rook, queen, king.
    private static func heads() -> [SCNGeometry] {
        guard let d = Kept.data("Pecas", "bin") else { return [] }
        var at = 0, out: [SCNGeometry] = []
        func word() -> Int { let v = d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }; at += 4; return Int(v) }
        while at + 8 < d.count, out.count < 5 {
            let n = word(), m = word(); guard at + n * 6 + m * 2 <= d.count else { break }
            var v: [V3] = [], idx: [Int32] = []; v.reserveCapacity(n); idx.reserveCapacity(m)
            d.withUnsafeBytes { b in
                for i in 0..<n {
                    let x = b.loadUnaligned(fromByteOffset: at + i * 6, as: Int16.self), y = b.loadUnaligned(fromByteOffset: at + i * 6 + 2, as: Int16.self), z = b.loadUnaligned(fromByteOffset: at + i * 6 + 4, as: Int16.self)
                    v.append(V3(Float(x), Float(y), Float(z)) / 20000)
                }
                for i in 0..<m { idx.append(Int32(b.loadUnaligned(fromByteOffset: at + n * 6 + i * 2, as: UInt16.self))) }
            }
            at += n * 6 + m * 2; out.append(Shapes.mesh(v, normals: soft(v, idx), uv: Shapes.grain(v), idx))
        }
        return out
    }

    /// Normals that go over the edges smoothly.
    static func soft(_ v: [V3], _ idx: [Int32]) -> [V3] {
        var n = [V3](repeating: V3(), count: v.count)
        for i in stride(from: 0, to: idx.count - 2, by: 3) {
            let a = Int(idx[i]), b = Int(idx[i + 1]), c = Int(idx[i + 2]), f = simd_cross(v[b] - v[a], v[c] - v[a])
            n[a] += f; n[b] += f; n[c] += f
        }
        return n.map { let l = simd_length($0); return l > 0 ? $0 / l : V3(0, 1, 0) }
    }

    private static func line(_ p: [(Float, Float)], _ k: Float = 1, _ up: Float = 1) -> [SIMD2<Float>] { Shapes.smooth(p.map { SIMD2($0.0 * k, $0.1 * up) }, 2) }
    private static let foot: [(Float, Float)] = [(0, 0), (0.33, 0), (0.355, 0.01), (0.36, 0.04), (0.36, 0.09), (0.345, 0.125), (0.31, 0.14), (0.315, 0.16), (0.30, 0.20), (0.26, 0.23), (0.225, 0.26)]

    /// Body and head of each kind, 1...6, with how high the head sits.
    static func build() -> [(body: SCNGeometry, head: SCNGeometry?, up: Float, tall: Float)] {
        let h = heads(); func head(_ i: Int) -> SCNGeometry? { i < h.count ? h[i] : nil }
        let ball: [SIMD2<Float>] = (0...16).map { i in let a: Float = -1.05 + Float(i) / 16 * (1.05 + .pi / 2); return SIMD2(max(0, cos(a)) * 0.168, 0.80 + sin(a) * 0.168) }
        let pawn = line(foot + [(0.16, 0.36), (0.115, 0.5), (0.11, 0.58), (0.19, 0.61), (0.205, 0.63), (0.19, 0.65), (0.10, 0.66)], 0.9) + ball
        let knight = line(foot + [(0.27, 0.27), (0.27, 0.31), (0.22, 0.33), (0, 0.33)], 1)
        let bishop = line(foot + [(0.16, 0.42), (0.12, 0.62), (0.115, 0.76), (0.12, 0.80), (0.21, 0.83), (0.22, 0.85), (0.20, 0.87), (0.14, 0.88), (0.15, 0.91), (0.12, 0.935), (0, 0.94)], 1)
        let rook = line(foot + [(0.215, 0.34), (0.185, 0.48), (0.18, 0.64), (0.195, 0.68), (0.235, 0.695), (0.235, 0.72), (0.2, 0.735), (0, 0.74)], 1.02)
        let queen = line(foot + [(0.18, 0.44), (0.13, 0.72), (0.12, 0.96), (0.13, 1.0), (0.23, 1.03), (0.24, 1.055), (0.22, 1.075), (0.15, 1.085), (0.165, 1.115), (0.14, 1.135), (0, 1.14)], 1.06)
        let king = line(foot + [(0.19, 0.44), (0.14, 0.74), (0.13, 1.02), (0.14, 1.06), (0.245, 1.09), (0.255, 1.115), (0.235, 1.135), (0.16, 1.145), (0.175, 1.175), (0.15, 1.2), (0, 1.205)], 1.08)
        return [(Shapes.turned(pawn), nil, 0, 0.97), (Shapes.turned(knight), head(0), 0.29, 1.15), (Shapes.turned(bishop), head(1), 0.90, 1.44),
                (Shapes.turned(rook), head(2), 0.72, 1.03), (Shapes.turned(queen), head(3), 1.12, 1.55), (Shapes.turned(king), head(4), 1.185, 1.75)]
    }
}

/// Pictures of wood and marble, made here, so that nothing has to be downloaded.
enum Stuff {
    private static func wave(_ x: Float, _ y: Float) -> Float { // smooth noise, 0 to 1
        func h(_ i: Int, _ j: Int) -> Float { var n = UInt32(truncatingIfNeeded: i &* 374761393 &+ j &* 668265263); n = (n ^ (n >> 13)) &* 1274126177; return Float((n ^ (n >> 16)) & 0xffff) / 65535 }
        let i = Int(x.rounded(.down)), j = Int(y.rounded(.down)), a = x - Float(i), b = y - Float(j), u = a * a * (3 - 2 * a), v = b * b * (3 - 2 * b)
        let p = h(i, j) + (h(i + 1, j) - h(i, j)) * u, q = h(i, j + 1) + (h(i + 1, j + 1) - h(i, j + 1)) * u
        return p + (q - p) * v
    }
    static func cloud(_ x: Float, _ y: Float) -> Float {
        var s: Float = 0, k: Float = 0.5, f: Float = 1
        for _ in 0..<5 { s += wave(x * f + 31 * k, y * f + 17 * k) * k; k *= 0.5; f *= 2.03 }
        return s
    }

    static func picture(_ w: Int, _ h: Int, _ at: (Float, Float) -> V3) -> UIImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let c = at(Float(x) / Float(w), Float(y) / Float(h)), i = (y * w + x) * 4
            b[i] = UInt8(max(0, min(255, c.x * 255))); b[i + 1] = UInt8(max(0, min(255, c.y * 255))); b[i + 2] = UInt8(max(0, min(255, c.z * 255)))
        } }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let give = CGDataProvider(data: Data(b) as CFData),
              let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: give, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: i)
    }

    static func wood(_ light: V3, _ dark: V3, seed: Float = 0, _ size: Int = 256) -> UIImage {
        picture(size, size) { x, y in
            let bend: Float = cloud(x * 2 + seed, y * 0.7 + seed) * 5, ring: Float = abs(sin((x * 7 + bend) * .pi)), fine: Float = cloud(x * 70 + seed, y * 3)
            let k: Float = min(1, ring * 0.5 + fine * 0.55); return dark + (light - dark) * k
        }
    }
    static func marble(_ base: V3, _ vein: V3, seed: Float = 0, _ size: Int = 256) -> UIImage {
        picture(size, size) { x, y in
            let c: Float = cloud(x * 4 + seed, y * 4 + seed), s: Float = abs(sin((x * 2 + y * 3 + c * 5) * .pi)), k: Float = pow(1 - s, 5) * 0.8 + c * 0.2
            return base + (vein - base) * min(1, k)
        }
    }
}

/// Chess on a board in the room.
@MainActor
final class ChessTable: World {
    private struct Look { let name: String, squares: (UIImage, UIImage), frame: UIImage, pieces: (SCNMaterial, SCNMaterial) }
    private struct Kept2: Codable { var game: String, two: Bool, level: Int, black: Bool, look: Int }

    private var game = ChessGame(), pieces: [Int: SCNNode] = [:], shapes: [(body: SCNGeometry, head: SCNGeometry?, up: Float, tall: Float)] = []
    private var two = false, level = 2, black = false, look = 0           // two people; the machine's level; the person plays black
    private var picked: Int?, held = false, lift: V3 = V3(), aimed: Int?, choice: [ChessMove] = []
    private let marks = SCNNode(), ghost = SCNNode(), board = SCNNode(), gone = SCNNode()
    private var moving: [(node: SCNNode, from: V3, to: V3, t: Float, hop: Float, after: (() -> Void)?)] = []
    private let mind = ChessMind(), judge = ChessMind(); private var busy = false, turnOf = 0, judging = false
    private var score: Int?, best: ChessMove?, line = "", hinting = false, helping = false, page = 0, setting = false

    override var boards: [(Panel, Edge)] { [(leftP, .left), (rightP, .right), (pickP, .centre)] }

    // MARK: coming and going

    override func enter() {
        home = (0, -0.36, 0.95); sizes = 0.35...12; pitches = 0...1.25; size = 1; pitch = stereo ? 0.3 : 0.38
        shapes = Staunton.build(); turner.addChildNode(board); turner.addChildNode(gone); turner.addChildNode(marks); turner.addChildNode(ghost)
        if let d = UserDefaults.standard.data(forKey: "xadrez"), let k = try? JSONDecoder().decode(Kept2.self, from: d), let g = ChessGame(text: k.game) { game = g; two = k.two; level = k.level; black = k.black; look = k.look }
        if black, !two { yaw = .pi }
        if CommandLine.arguments.contains("-prova") { look = UserDefaults.standard.integer(forKey: "modo") }
        dress(); putStand(); reply(); judgeNow()
    }
    override func leave() { save(); mind.cancel(); judge.cancel(); turnOf += 1 }
    override func pause() { save() }
    private func save() { if let d = try? JSONEncoder().encode(Kept2(game: game.text, two: two, level: level, black: black, look: look)) { UserDefaults.standard.set(d, forKey: "xadrez") } }

    // MARK: how it looks

    private static let square: Float = 0.052
    private func place(_ s: Int) -> V3 { V3((Float(s & 7) - 3.5) * Self.square, 0, (3.5 - Float(s >> 3)) * Self.square) }

    private func looks() -> Look {
        func skin(_ i: UIImage, metal: CGFloat = 0, rough: CGFloat, clear: CGFloat) -> SCNMaterial { let m = Shapes.real(.white, metal: metal, rough: rough, clear: clear); m.diffuse.contents = i; m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat; return m }
        switch look {
        case 1:
            let a = Stuff.marble(V3(0.93, 0.92, 0.90), V3(0.55, 0.55, 0.58)), b = Stuff.marble(V3(0.10, 0.13, 0.12), V3(0.55, 0.62, 0.58), seed: 4)
            return Look(name: "Mármore", squares: (a, b), frame: b, pieces: (Shapes.real(Ink.hex(0xefebe3), rough: 0.22, clear: 0.8), Shapes.real(Ink.hex(0x16201c), rough: 0.18, clear: 0.8)))
        case 2:
            let a = Stuff.marble(V3(0.55, 0.57, 0.62), V3(0.7, 0.72, 0.76)), b = Stuff.marble(V3(0.05, 0.055, 0.07), V3(0.12, 0.13, 0.16), seed: 2)
            return Look(name: "Metal", squares: (a, b), frame: b, pieces: (Shapes.real(Ink.hex(0xf1f1f4), metal: 1, rough: 0.16), Shapes.real(Ink.hex(0xc98b3a), metal: 1, rough: 0.2)))
        default:
            let a = Stuff.wood(V3(0.90, 0.74, 0.52), V3(0.72, 0.52, 0.32)), b = Stuff.wood(V3(0.42, 0.24, 0.14), V3(0.20, 0.10, 0.06), seed: 3)
            return Look(name: "Madeira", squares: (a, b), frame: Stuff.wood(V3(0.36, 0.19, 0.11), V3(0.16, 0.08, 0.05), seed: 7), pieces: (skin(Stuff.wood(V3(0.93, 0.79, 0.57), V3(0.80, 0.61, 0.39), seed: 9), rough: 0.35, clear: 0.7), skin(Stuff.wood(V3(0.30, 0.15, 0.09), V3(0.11, 0.05, 0.035), seed: 5), rough: 0.3, clear: 0.7)))
        }
    }
    private var sides: (SCNMaterial, SCNMaterial)?

    /// Builds the board and puts every piece in its place.
    private func dress() {
        let l = looks(), q = Self.square, w = q * 8; sides = l.pieces
        board.childNodes.forEach { $0.removeFromParentNode() }
        func flat(_ i: UIImage) -> SCNMaterial { let m = Shapes.real(.white, rough: 0.3, clear: 0.5); m.diffuse.contents = i; m.diffuse.mipFilter = .linear; return m }
        // Each square shows another part of the wood, so that no two are alike.
        for (n, white) in [true, false].enumerated() {
            var v: [V3] = [], nor: [V3] = [], uv: [CGPoint] = [], idx: [Int32] = []
            for s in 0..<64 where ((s & 7 + s >> 3) & 1 == 1) == white {
                let c = place(s), h = q / 2, b = Int32(v.count), u0 = CGFloat((s * 37) % 11) / 16, v0 = CGFloat((s * 53) % 13) / 18
                v += [c + V3(-h, 0, -h), c + V3(-h, 0, h), c + V3(h, 0, h), c + V3(h, 0, -h)]; nor += [V3(0, 1, 0), V3(0, 1, 0), V3(0, 1, 0), V3(0, 1, 0)]
                uv += [CGPoint(x: u0, y: v0), CGPoint(x: u0, y: v0 + 0.25), CGPoint(x: u0 + 0.25, y: v0 + 0.25), CGPoint(x: u0 + 0.25, y: v0)]; idx += [b, b + 1, b + 2, b, b + 2, b + 3]
            }
            let g = Shapes.mesh(v, normals: nor, uv: uv, idx); g.firstMaterial = flat(n == 0 ? l.squares.0 : l.squares.1); let node = SCNNode(geometry: g); node.castsShadow = false; board.addChildNode(node)
        }
        let rim: Float = 0.03, high: Float = 0.022
        for i in 0..<4 {
            let b = SCNBox(width: CGFloat(w + rim * 2), height: CGFloat(high), length: CGFloat(rim), chamferRadius: 0.004); b.chamferSegmentCount = 4; b.firstMaterial = flat(l.frame)
            let n = SCNNode(geometry: b), a = Float(i) * .pi / 2; n.simdOrientation = simd_quatf(angle: a, axis: V3(0, 1, 0)); n.simdPosition = V3(sin(a), 0, cos(a)) * (w / 2 + rim / 2) + V3(0, 0.003 - high / 2, 0); board.addChildNode(n)
        }
        let under = SCNBox(width: CGFloat(w), height: 0.016, length: CGFloat(w), chamferRadius: 0); under.firstMaterial = flat(l.frame); let u = SCNNode(geometry: under); u.simdPosition.y = -0.0095; board.addChildNode(u)
        letters(w, rim)
        // The table under it only shows the shadow.
        let ground = SCNPlane(width: CGFloat(w * 2.2), height: CGFloat(w * 2.2)); let m = SCNMaterial(); m.lightingModel = .shadowOnly; ground.firstMaterial = m
        let gn = SCNNode(geometry: ground); gn.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0)); gn.simdPosition.y = 0.003 - high - 0.001; gn.castsShadow = false; board.addChildNode(gn)
        set()
    }

    private func letters(_ w: Float, _ rim: Float) {
        let side = w + rim * 2, px: CGFloat = 1024, k = px / CGFloat(side)
        let i = UIGraphicsImageRenderer(size: CGSize(width: px, height: px)).image { _ in
            let f = UIFont.systemFont(ofSize: CGFloat(rim) * k * 0.55, weight: .medium)
            func put(_ t: String, _ x: Float, _ z: Float) {
                let s = (t as NSString).size(withAttributes: [.font: f]), p = CGPoint(x: CGFloat(x + side / 2) * k - s.width / 2, y: CGFloat(z + side / 2) * k - s.height / 2)
                (t as NSString).draw(at: p, withAttributes: [.font: f, .foregroundColor: Ink.hex(0xe7cf9e)])
            }
            for n in 0..<8 { let p = place(n * 9); put(String(Array("abcdefgh")[n]), p.x, w / 2 + rim / 2); put("\(n + 1)", -w / 2 - rim / 2, p.z); put(String(Array("abcdefgh")[n]), p.x, -w / 2 - rim / 2); put("\(n + 1)", w / 2 + rim / 2, p.z) }
        }
        let g = SCNPlane(width: CGFloat(side), height: CGFloat(side)), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = i; m.blendMode = .alpha; m.writesToDepthBuffer = false; m.diffuse.mipFilter = .linear; g.firstMaterial = m
        let n = SCNNode(geometry: g); n.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0)); n.simdPosition.y = 0.0036; n.castsShadow = false; board.addChildNode(n)
    }

    private func piece(_ p: UInt8) -> SCNNode {
        let n = SCNNode(), k = ChessBoard.kind(p) - 1, white = ChessBoard.isWhite(p); guard k >= 0, k < shapes.count, let sides else { return n }
        let s = shapes[k], m = white ? sides.0 : sides.1
        for (g, up) in [(s.body, Float(0)), (s.head ?? s.body, s.up)] where g !== s.body || up == 0 {
            guard let c = g.copy() as? SCNGeometry else { continue }
            c.firstMaterial = m; let x = SCNNode(geometry: c); x.simdPosition.y = up; n.addChildNode(x)
        }
        n.simdScale = V3(repeating: Self.square * 0.98); n.simdOrientation = simd_quatf(angle: white ? .pi / 2 : -.pi / 2, axis: V3(0, 1, 0)); return n
    }

    /// Puts all the pieces where the game has them, at once.
    private func set() {
        pieces.values.forEach { $0.removeFromParentNode() }; pieces = [:]; moving = []
        for s in 0..<64 where game.board.cells[s] != 0 { let n = piece(game.board.cells[s]); n.simdPosition = place(s); turner.addChildNode(n); pieces[s] = n }
        taken(); mark(); host.dirty()
    }

    /// The captured pieces stand beside the board.
    private func taken() {
        gone.childNodes.forEach { $0.removeFromParentNode() }
        var left: [UInt8: Int] = [:]
        for c in game.boards[0].cells where c != 0 { left[c, default: 0] += 1 }
        for m in game.moves.indices { if let t = game.boards[m].taken(game.moves[m]) { left[t.piece, default: 0] += 1000 } }
        for white in [true, false] {
            var i = 0
            for k in [5, 4, 3, 2, 1] {
                let p = UInt8(k) | (white ? 0 : 8), n = (left[p] ?? 0) / 1000
                for _ in 0..<n {
                    let x = piece(p), side: Float = white ? -1 : 1, q = Self.square, row = Float(i % 8), far = Float(i / 8); i += 1
                    x.simdScale *= 0.8; x.simdPosition = V3(side * (q * 4 + 0.062 + far * q * 0.75), 0.003 - 0.022, (3.5 - row) * q * 0.85 * -side); gone.addChildNode(x)
                }
            }
        }
    }

    // MARK: playing

    private var mine: Bool { two || game.board.white != black }
    private var over: ChessGame.End? { game.end }

    private func mark() {
        marks.childNodes.forEach { $0.removeFromParentNode() }
        func spot(_ s: Int, _ c: Int, _ r: Float, ring: Bool = false, _ a: CGFloat = 0.85) {
            let g: SCNGeometry = ring ? SCNTorus(ringRadius: CGFloat(r), pipeRadius: 0.0014) : SCNCylinder(radius: CGFloat(r), height: 0.0008); g.firstMaterial = Shapes.paint(Ink.hex(c), alpha: a)
            let n = SCNNode(geometry: g); n.simdPosition = place(s) + V3(0, 0.0012, 0); n.castsShadow = false; marks.addChildNode(n)
        }
        func plate(_ s: Int, _ c: Int, _ a: CGFloat) {
            let g = SCNPlane(width: CGFloat(Self.square), height: CGFloat(Self.square)); g.firstMaterial = Shapes.paint(Ink.hex(c), alpha: a); let n = SCNNode(geometry: g)
            n.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0)); n.simdPosition = place(s) + V3(0, 0.0007, 0); n.castsShadow = false; marks.addChildNode(n)
        }
        if let m = game.moves.last { plate(m.from, 0xffd24a, 0.35); plate(m.to, 0xffd24a, 0.45) }
        if game.board.check { plate(game.board.kings[game.board.white ? 0 : 1], 0xff3b30, 0.6) }
        if hinting, let b = best { plate(b.from, 0x5fe3f2, 0.55); plate(b.to, 0x5fe3f2, 0.75) }
        if let p = picked {
            plate(p, 0x7fdc6a, 0.5)
            for t in Set(game.board.moves.filter { $0.from == p }.map(\.to)) { if game.board.cells[t] != 0 { spot(t, 0xff8a3c, Self.square * 0.44, ring: true) } else { spot(t, 0x5fdc7a, Self.square * 0.15) } }
        }
        if let a = aimed, a != picked { spot(a, 0xffffff, Self.square * 0.46, ring: true, 0.7) }
    }

    /// The square under a line: a piece first, and then the board itself.
    private func square(_ from: V3, _ d: V3, pieces look: Bool = true) -> Int? {
        let m = turner.simdWorldTransform.inverse, o = m.point(from), v = simd_normalize(m.direction(d))
        var best: (Int, Float)?
        if look { for (s, n) in pieces where s != picked || !held {
            let k = ChessBoard.kind(game.board.cells[s]); guard k > 0, k <= shapes.count else { continue }
            let tall = shapes[k - 1].tall * Self.square
            // A few balls along the piece are near enough to its shape.
            for h: Float in [0.15, 0.4, 0.65, 0.9] { if let t = meets(o, v, n.simdPosition + V3(0, tall * h, 0), Self.square * (h < 0.3 ? 0.36 : 0.24)), t < best?.1 ?? 99 { best = (s, t) } }
        } }
        if let best { return best.0 }
        guard v.y < -0.001 else { return nil }
        let p = o + v * (-o.y / v.y), f = Int((p.x / Self.square + 4).rounded(.down)), r = Int((4 - p.z / Self.square).rounded(.down))
        return (0..<8).contains(f) && (0..<8).contains(r) ? r * 8 + f : nil
    }

    override func hover(_ from: V3, _ d: V3?) -> String? {
        guard let d, choice.isEmpty, let s = square(from, d) else { if aimed != nil { aimed = nil; mark() }; return nil }
        if aimed != s { aimed = s; mark() }
        let c = game.board.cells[s], can = picked != nil && game.board.moves.contains { $0.from == picked && $0.to == s } || c != 0 && ChessBoard.isWhite(c) == game.board.white
        return can && mine && over == nil ? "s\(s)" : nil
    }

    override func press(_ from: V3, _ g: Grip) -> Bool {
        _ = super.press(from, g); held = false
        guard choice.isEmpty, g.other == nil, let s = square(from, g.line) else { return true }
        guard over == nil, mine, !busy else { return true }
        let c = game.board.cells[s]
        if c != 0, ChessBoard.isWhite(c) == game.board.white { picked = s; held = true; lift = place(s); aimed = nil; mark(); host.knock(900, stand.simdPosition, 0.25) }
        else if let p = picked { go(p, s) }
        return true
    }

    override func drag(_ from: V3, _ g: Grip, _ dt: Float) {
        guard held, let p = picked, g.other == nil else { if held { held = false; back() }; super.drag(from, g, dt); return }
        // The piece goes along the plane a little above the board.
        let m = turner.simdWorldTransform.inverse, o = m.point(from), v = simd_normalize(m.direction(g.line)), up = Self.square * 0.7
        if v.y < -0.001 { let t = min(3, (up - o.y) / v.y); if t > 0 { lift = o + v * t; let lim = Self.square * 5.5; lift.x = max(-lim, min(lim, lift.x)); lift.z = max(-lim, min(lim, lift.z)) } }
        if let n = pieces[p] { n.simdPosition = mix3(n.simdPosition, lift, 1 - exp(-dt * 18)) }
        let s = under; if s != aimed { aimed = s; mark() }
    }

    /// The square below the piece in the hand.
    private var under: Int? {
        let f = Int((lift.x / Self.square + 4).rounded(.down)), r = Int((4 - lift.z / Self.square).rounded(.down))
        return (0..<8).contains(f) && (0..<8).contains(r) ? r * 8 + f : nil
    }

    override func drop() {
        super.drop(); guard held, let p = picked else { return }
        held = false; aimed = nil
        // Let go on its own square, it stays chosen, and the next choice says where it goes.
        if let s = under, s != p { go(p, s) } else { back() }
    }
    private func back() { if let p = picked, let n = pieces[p] { slide(n, to: place(p), hop: 0) }; mark() }

    private func go(_ a: Int, _ b: Int) {
        let all = game.board.moves.filter { $0.from == a && $0.to == b }
        guard let m = all.first else { back(); picked = nil; mark(); if game.board.check { host.toast("O rei está em xeque. Esse lance não o protege.", 3) } else { host.knock(200, stand.simdPosition, 0.3) }; return }
        if all.count > 1 { choice = all; pickP.away = false; host.dirty(); return }
        play(m)
    }

    private func slide(_ n: SCNNode, to: V3, hop: Float, _ after: (() -> Void)? = nil) { moving.removeAll { $0.node === n }; moving.append((n, n.simdPosition, to, 0, hop, after)) }

    private func play(_ m: ChessMove) {
        let was = game.board; guard game.play(m) else { back(); return }
        picked = nil; held = false; hinting = false; best = nil; choice = []; pickP.away = true
        let q = Self.square, horse = ChessBoard.kind(was.cells[m.from]) == 2
        if let t = was.taken(m), let n = pieces[t.square] { pieces[t.square] = nil; slide(n, to: n.simdPosition + V3(0, -q * 0.2, 0), hop: 0) { [weak self] in n.removeFromParentNode(); self?.taken() } }
        if let n = pieces[m.from] {
            pieces[m.from] = nil; pieces[m.to] = n
            slide(n, to: place(m.to), hop: horse ? q * 1.2 : q * 0.25) { [weak self] in
                guard let self else { return }
                host.knock(320, stand.simdPosition, 0.6)
                if m.becomes > 0, pieces[m.to] === n { n.removeFromParentNode(); let x = piece(game.board.cells[m.to]); if ChessBoard.kind(game.board.cells[m.to]) != 0 { x.simdPosition = place(m.to); turner.addChildNode(x); pieces[m.to] = x } }
            }
        }
        if was.isCastling(m) { let short = m.to > m.from, a = short ? m.to + 1 : m.to - 2, b = short ? m.to - 1 : m.to + 1; if let r = pieces[a] { pieces[a] = nil; pieces[b] = r; slide(r, to: place(b), hop: q * 0.5) } }
        page = 0; mark(); save(); host.dirty()
        if let e = over { host.toast(e.text, 7); host.knock(1200, stand.simdPosition, 0.8) } else if game.board.check { host.toast("Xeque!", 2) }
        reply(); judgeNow()
    }

    /// The machine's turn, worked out away from the picture so that nothing stops.
    private func reply() {
        guard !two, over == nil, game.board.white == black, !busy else { return }
        busy = true; turnOf += 1; let ticket = turnOf, g = game, l = level, m = mind; m.ready(); host.dirty()
        DispatchQueue.global(qos: .userInitiated).async {
            let start = Date(), move = m.choose(g, level: l), rest = max(0, 0.7 - Date().timeIntervalSince(start))
            DispatchQueue.main.asyncAfter(deadline: .now() + rest) { [weak self] in
                guard let self, ticket == turnOf else { return }
                busy = false; if let move { play(move) }; host.dirty()
            }
        }
    }

    /// What the position is worth and the best move, for the bar and the hint.
    private func judgeNow() {
        judge.cancel(); score = nil; best = nil; line = ""
        guard helping || hinting, over == nil else { return }
        judging = true; let g = game, n = g.moves.count, m = judge
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.1) {
            m.ready(); let t = m.think(g.board, before: g.boards.dropLast().map(\.key), depth: 14, seconds: 1.8)
            var b = g.board, names: [String] = []; for x in t.line.prefix(5) where b.moves.contains(x) { names.append(b.said(x)); b.make(x) }
            let text = names.joined(separator: " "), sign = g.board.white ? 1 : -1
            DispatchQueue.main.async { [weak self] in
                guard let self, game.moves.count == n else { return }
                judging = false; score = t.score * sign; best = t.move; line = text; mark(); host.dirty()
            }
        }
    }

    private func undo() {
        guard !game.moves.isEmpty else { return }
        mind.cancel(); turnOf += 1; busy = false; game.back(); if !two, game.board.white == black, !game.moves.isEmpty { game.back() }
        picked = nil; choice = []; pickP.away = true; hinting = false; set(); save(); reply(); judgeNow()
    }

    private func fresh() {
        mind.cancel(); turnOf += 1; busy = false; game = ChessGame(); picked = nil; choice = []; pickP.away = true; hinting = false; setting = false; yaw = black && !two ? .pi : 0; turn(); set(); save(); reply(); judgeNow()
        host.toast(two ? "Partida a dois. As brancas começam." : black ? "Você joga com as pretas." : "Você joga com as brancas. Sua vez.", 4)
    }

    private func hint() { guard over == nil, mine, !busy else { return }; hinting = true; judgeNow(); host.dirty() }

    override func step(_ dt: Float) {
        for i in moving.indices.reversed() {
            var a = moving[i]; a.t = min(1, a.t + dt / 0.38); let k = a.t * a.t * (3 - 2 * a.t)
            a.node.simdPosition = mix3(a.from, a.to, k) + V3(0, sin(k * .pi) * a.hop, 0)
            if a.t >= 1 { moving.remove(at: i); a.after?() } else { moving[i] = a }
        }
    }

    // MARK: voice

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("dica|melhor (jogada|lance)|suger") { hint(); return "Procurando o melhor lance." }
        if has("desfaz|volta.*(lance|jogada)") { undo(); return "Lance desfeito." }
        if has("(nova|recomec|comec).*(partida|jogo|xadrez)") { fresh(); return "Partida nova." }
        if has("gir|vir") , has("tabuleiro") { yaw += .pi; turn(); return "Tabuleiro virado." }
        // "e2 e4", "cavalo f3", "roque"
        let plain = t.replacingOccurrences(of: "([a-h]) ([1-8])", with: "$1$2", options: .regularExpression)
        let words = plain.split(separator: " ").map(String.init), squares = words.compactMap { ChessBoard.square($0) }, all = game.board.moves
        guard mine, !busy, over == nil else { return nil }
        var fits: [ChessMove] = []
        if has("roque") { fits = all.filter { game.board.isCastling($0) && ($0.to > $0.from) != has("grande|maior|longo") } }
        else if squares.count == 2 { fits = all.filter { $0.from == squares[0] && $0.to == squares[1] } }
        else if squares.count == 1 {
            let k = [("cavalo", 2), ("bispo", 3), ("torre", 4), ("dama|rainha", 5), ("rei", 6)].first { has($0.0) }?.1 ?? 1
            fits = all.filter { $0.to == squares[0] && ChessBoard.kind(game.board.cells[$0.from]) == k }
        } else { return nil }
        guard let m = fits.first else { return "Esse lance não vale." }
        if fits.count > 1, m.becomes == 0 { return "Mais de uma peça pode ir para lá. Diga as duas casas, como “b1 d2”." }
        let to = fits.first { $0.becomes == 5 } ?? m, name = game.board.said(to); play(to); return name
    }

    // MARK: boards

    private lazy var leftP = Panel(CGSize(width: 480, height: 830), width: 0.5) { [unowned self] p in
        if self.setting { self.settings(p); return }
        let e = self.over
        p.say(e != nil ? "Fim" : self.busy ? "Pensando…" : self.two ? (self.game.board.white ? "Vez das brancas" : "Vez das pretas") : "Sua vez", 36, 58, 38, bold: true, max: 400)
        p.text(e?.text ?? (self.game.board.check ? "Xeque! Proteja o rei." : self.two ? "Dois jogadores, no mesmo iPad" : "Contra a máquina: \(ChessMind.levels[self.level])"), CGRect(x: 36, y: 92, width: 410, height: 70), 26, Ink.soft)
        // The bar: how much better the position is for white.
        if self.helping {
            let s = self.score ?? 0, mate = abs(s) > 29000, part = CGFloat(1 / (1 + exp(-Float(s) / 250)))
            p.fill(CGRect(x: 36, y: 176, width: 408, height: 34), Ink.hex(0x2b2b30), 17); p.fill(CGRect(x: 36, y: 176, width: max(34, 408 * part), height: 34), Ink.hex(0xf2efe8), 17)
            let words = self.score == nil ? (e == nil ? "Analisando…" : "") : mate ? "Mate em \((ChessMind.mate - abs(s) + 1) / 2) para as \(s > 0 ? "brancas" : "pretas")" : String(format: "%+.1f", Float(s) / 100).replacingOccurrences(of: ".", with: ",")
            p.say(words, 36, 236, 26, bold: true, max: 408); p.say(self.line, 36, 272, 23, Ink.soft, max: 408)
        } else { p.text("Ligue a análise para ver quem está melhor e a sequência recomendada.", CGRect(x: 36, y: 176, width: 408, height: 100), 24, Ink.soft) }
        p.pill("hint", self.judging && self.hinting ? "Procurando…" : "Melhor lance", CGRect(x: 30, y: 306, width: 420, height: 80), on: true, icon: "lightbulb.fill", px: 30) { self.hint() }
        p.pill("judge", "Análise", CGRect(x: 30, y: 398, width: 204, height: 80), on: self.helping, px: 28) { self.helping.toggle(); self.judgeNow() }
        p.pill("undo", "Desfazer", CGRect(x: 246, y: 398, width: 204, height: 80), px: 28) { self.undo() }
        p.pill("turn", "Girar", CGRect(x: 30, y: 490, width: 204, height: 80), icon: "arrow.triangle.2.circlepath", px: 28) { self.yaw = wrap(self.yaw + .pi / 2); self.turn() }
        p.pill("top", self.pitch > 0.9 ? "De lado" : "De cima", CGRect(x: 246, y: 490, width: 204, height: 80), px: 28) { self.pitch = self.pitch > 0.9 ? 0.15 : 1.2; self.turn() }
        for (i, z) in [("Mesa", Float(1)), ("Grande", 2.4), ("Sala", 8)].enumerated() { p.pill("z\(i)", z.0, CGRect(x: 30 + CGFloat(i) * 142, y: 582, width: 136, height: 72), on: abs(self.size - z.1) < 0.05, px: 26) { self.resize(z.1) } }
        p.pill("new", "Nova partida", CGRect(x: 30, y: 666, width: 420, height: 72), icon: "plus", px: 28) { self.setting = true }
        p.text("Pegue a peça e solte na casa. Pinça fora dela gira o tabuleiro.", CGRect(x: 36, y: 748, width: 408, height: 66), 23, Ink.soft)
    }

    private func resize(_ k: Float) {
        size = k; home = k > 5 ? (0, floor - head.origin.y + 0.03, 2.4) : k > 2 ? (0, -0.75, 1.5) : (0, -0.36, 0.95); if k > 5 { pitch = 0 }; putStand()
    }

    private func settings(_ p: Panel) {
        p.say("Nova partida", 36, 58, 38, bold: true)
        p.pill("one", "Máquina", CGRect(x: 30, y: 104, width: 204, height: 80), on: !two, px: 28) { self.two = false }
        p.pill("two", "Dois", CGRect(x: 246, y: 104, width: 204, height: 80), on: two, px: 28) { self.two = true }
        if !two {
            p.say("Você joga com", 36, 218, 27, Ink.soft)
            p.pill("w", "Brancas", CGRect(x: 30, y: 246, width: 204, height: 76), on: !black, px: 28) { self.black = false }
            p.pill("b", "Pretas", CGRect(x: 246, y: 246, width: 204, height: 76), on: black, px: 28) { self.black = true }
            p.say("Nível", 36, 356, 27, Ink.soft)
            for (i, n) in ChessMind.levels.enumerated() { p.pill("l\(i)", n, CGRect(x: 30 + CGFloat(i % 2) * 216, y: 382 + CGFloat(i / 2) * 78, width: 204, height: 70), on: level == i, px: 26) { self.level = i } }
        }
        p.pill("look", "Peças: \(["Madeira", "Mármore", "Metal"][look % 3])", CGRect(x: 30, y: 632, width: 420, height: 72), px: 28) { self.look = (self.look + 1) % 3; self.dress() }
        p.pill("go", "Começar", CGRect(x: 30, y: 724, width: 250, height: 80), on: true, px: 30) { self.fresh() }
        p.pill("no", "Voltar", CGRect(x: 292, y: 724, width: 158, height: 80), px: 28) { self.setting = false }
    }

    private lazy var rightP = Panel(CGSize(width: 440, height: 720), width: 0.44) { [unowned self] p in
        p.say("Lances", 36, 56, 36, bold: true); let names = self.game.names, rows = (names.count + 1) / 2, hold = 10, pages = max(1, (rows + hold - 1) / hold), at = min(self.page, pages - 1), end = max(0, rows - at * hold), start = max(0, end - hold)
        if names.isEmpty { p.text("O histórico aparece aqui, na notação oficial: C cavalo, B bispo, T torre, D dama, R rei.", CGRect(x: 36, y: 110, width: 368, height: 190), 27, Ink.soft) }
        for (k, r) in (start..<end).enumerated() {
            let y = 122 + CGFloat(k) * 48; p.say("\(r + 1).", 36, y, 27, Ink.soft); p.say(names[r * 2], 104, y, 30, bold: true); if r * 2 + 1 < names.count { p.say(names[r * 2 + 1], 262, y, 30, bold: true) }
        }
        if pages > 1 { p.pill("old", "Antes", CGRect(x: 30, y: 616, width: 184, height: 72), px: 26) { self.page = min(pages - 1, at + 1) }; p.pill("late", "Depois", CGRect(x: 226, y: 616, width: 184, height: 72), px: 26) { self.page = max(0, at - 1) } }
    }

    private lazy var pickP: Panel = {
        let q = Panel(CGSize(width: 760, height: 230), width: 0.7) { [unowned self] p in
            p.say("O peão vira:", 380, 46, 32, .centre, bold: true)
            for (i, k) in [(5, "Dama"), (4, "Torre"), (3, "Bispo"), (2, "Cavalo")].enumerated() { p.pill("k\(k.0)", k.1, CGRect(x: 24 + CGFloat(i) * 180, y: 96, width: 172, height: 100), on: i == 0, px: 32) { if let m = self.choice.first(where: { $0.becomes == k.0 }) { self.play(m) } } }
        }
        q.away = true; return q
    }()
}
