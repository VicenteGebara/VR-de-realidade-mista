import AVFoundation
import SceneKit
import UIKit

/// Lines drawn in the air.
final class Painting {
    static let inks = [0xffffff, 0xff2436, 0xff8a1e, 0xffe52e, 0x2fff4e, 0x2ff0f4, 0x3f56ff, 0xe02ae6]
    static let styles = ["Tinta", "Tubo", "Brilho"], sizes: [Float] = [0.0035, 0.0075, 0.015]
    let node = SCNNode()
    var ink = 7, style = 1, size = 1
    private final class Line {
        let node = SCNNode(), ink: Int, style: Int, size: Int
        var pts: [V3]
        init(_ p: [V3], _ ink: Int, _ style: Int, _ size: Int) { pts = p; self.ink = ink; self.style = style; self.size = size }
    }
    private var lines: [Line] = [], now: Line?, soft = V3()
    var isEmpty: Bool { lines.isEmpty }

    private func begin(_ p: V3) {
        let l = Line([p], ink, style, size); node.addChildNode(l.node); lines.append(l); now = l; soft = p
        if lines.count > 120 { lines.removeFirst().node.removeFromParentNode() }
    }

    func draw(_ p: V3, head: V3) {
        guard let l = now else { begin(p); return }
        soft = mix3(soft, p, 0.5)
        guard let last = l.pts.last, simd_distance(last, soft) > 0.006 * max(0.6, simd_distance(soft, head)) else { return }
        l.pts.append(soft); shape(l)
        if l.pts.count > 260 { let p = soft; end(); begin(p) }
    }

    private func shape(_ l: Line) {
        let c = Ink.hex(Painting.inks[l.ink]), r = Painting.sizes[l.size]
        var layers: [(Float, SCNMaterial)] = []
        switch l.style {
        case 0: layers.append((0.8, Shapes.paint(c)))
        case 1: layers.append((1, Shapes.paint(c, lit: true, glow: 0.35)))
        default:
            layers.append((4, Shapes.paint(c, alpha: 0.22, add: true)))
            layers.append((2.2, Shapes.paint(c, alpha: 0.45, add: true)))
            layers.append((0.7, Shapes.paint(.white, alpha: 0.9, add: true)))
        }
        while l.node.childNodes.count < layers.count { l.node.addChildNode(SCNNode()) }
        for (i, y) in layers.enumerated() { let g = Shapes.tube(l.pts, r * y.0); g?.firstMaterial = y.1; l.node.childNodes[i].geometry = g }
    }

    func end() { if let l = now, l.pts.count < 2 { l.node.removeFromParentNode(); lines.removeAll { $0 === l } }; now = nil }
    func undo() { end(); lines.popLast()?.node.removeFromParentNode() }
    func clear() { now = nil; lines.forEach { $0.node.removeFromParentNode() }; lines = [] }

    var kept: [Room.Line] { lines.filter { $0.pts.count > 1 }.map { l in Room.Line(points: l.pts.flatMap { [$0.x, $0.y, $0.z] }, ink: l.ink, style: l.style, size: l.size) } }

    func restore(_ list: [Room.Line]) {
        clear()
        for k in list where Painting.inks.indices.contains(k.ink) && Painting.sizes.indices.contains(k.size) && k.points.count > 5 {
            let pts = stride(from: 0, to: k.points.count - 2, by: 3).map { V3(k.points[$0], k.points[$0 + 1], k.points[$0 + 2]) }
            let l = Line(pts, k.ink, k.style, k.size); node.addChildNode(l.node); lines.append(l); shape(l)
        }
    }
}

/// Orbs ride the rails to four rings; be there when they arrive.
final class OrbRush {
    enum State { case ready, play, pause, end }
    private struct Ring { let at: V3, from: V3, colour: UIColor, fill: SCNMaterial }
    private struct Orb { let ring: Int, node: SCNNode; var t: Float }
    let node = SCNNode()
    private(set) var state = State.ready, score = 0, combo = 0, time: Float = 0, word = ""
    private var rings: [Ring] = [], orbs: [Orb] = [], next: Float = 0, wordTime: Float = 0
    var changed: () -> Void = {}

    init() {
        let spots: [(Float, Float, Int)] = [(-0.78, 0.3, 0xd12a9c), (-0.29, -0.08, 0x3fae49), (0.29, -0.08, 0xf2b01e), (0.78, 0.3, 0x23b5c4)]
        for (x, y, c) in spots {
            let at = V3(x, y, -1.7), from = V3(x * 0.35, y * 0.3 + 0.35, -15), look = facing(from: at, to: V3())
            let t = SCNTorus(ringRadius: 0.228, pipeRadius: 0.02); t.ringSegmentCount = 56; t.firstMaterial = Shapes.paint(Ink.hex(c), alpha: 0.85)
            let r = SCNNode(geometry: t); r.simdPosition = at; r.simdOrientation = look * simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0)); node.addChildNode(r)
            let fill = Shapes.paint(Ink.hex(c), alpha: 0.001); fill.writesToDepthBuffer = false
            let d = SCNCylinder(radius: 0.205, height: 0.002); d.firstMaterial = fill
            let f = SCNNode(geometry: d); f.simdTransform = r.simdTransform; node.addChildNode(f)
            if let g = Shapes.tube([at, from], 0.008, sides: 6) { g.firstMaterial = Shapes.paint(Ink.hex(0x4059c8)); node.addChildNode(SCNNode(geometry: g)) }
            rings.append(Ring(at: at, from: from, colour: Ink.hex(c), fill: fill))
        }
    }

    func place(_ head: M4) { node.simdPosition = head.origin; node.simdOrientation = simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0)) }
    func start(_ head: M4) { clear(); place(head); state = .play; time = 0; score = 0; combo = 0; next = 0.8; word = ""; changed() }
    func pause() { if state == .play { state = .pause; changed() } }
    func resume() { if state == .pause { state = .play; changed() } }
    func leave() { clear(); state = .ready; word = "" }
    private func clear() { orbs.forEach { $0.node.removeFromParentNode() }; orbs = [] }

    /// `aims` are lines from the head, in the room: where one looks and where the hands are.
    func step(_ dt: Float, aims: [V3], sound: (Bool) -> Void) {
        rings.forEach { $0.fill.transparency = max(0.001, $0.fill.transparency * 0.88) }
        guard state == .play else { return }
        let second = Int(time); time += dt; if Int(time) != second { changed() }
        if time > next, time < 57 {
            let i = Int.random(in: 0..<4), g = SCNSphere(radius: 0.06); g.segmentCount = 20; g.firstMaterial = Shapes.paint(rings[i].colour)
            let n = SCNNode(geometry: g); n.simdPosition = rings[i].from; node.addChildNode(n)
            orbs.append(Orb(ring: i, node: n, t: 0)); next = time + max(0.5, 1.05 - time * 0.009)
        }
        let back = node.simdOrientation.inverse, local = aims.map { back.act($0) }
        orbs = orbs.compactMap { o in
            var o = o; o.t += dt
            let r = rings[o.ring], late = o.t - 1.9; o.node.simdPosition = mix3(r.from, r.at, min(1.12, o.t / 1.9))
            guard late > -0.24 else { return o }
            let near = atan(0.25 / simd_length(r.at)), hit = local.contains { angle($0, r.at) < near }, good = abs(late) < 0.13
            if hit, good || late > 0, late < 0.24 {
                combo += 1; score += (good ? 100 : 50) * min(4, 1 + combo / 8); word = good ? "Perfeito" : "Bom"; wordTime = 1; r.fill.transparency = 0.85; sound(good)
            } else if late > 0.24 { combo = 0; word = "Passou"; wordTime = 0.7 } else { return o }
            o.node.removeFromParentNode(); changed(); return nil
        }
        if wordTime > 0 { wordTime -= dt; if wordTime <= 0 { word = ""; changed() } }
        if time > 60 { clear(); state = .end; if score > Settings.shared.best { Settings.shared.best = score; Settings.shared.save() }; changed() }
    }
}

/// A film all around or on a big screen, with or without depth.
@MainActor
final class Film {
    enum Format: Int, CaseIterable {
        case round, roundTop, half, flat, flatSide, flatTop, relief
        var name: String { ["360", "360 em 3D", "VR180 em 3D", "Tela 2D", "Tela 3D lado a lado", "Tela 3D em cima e embaixo", "Tela 2D com efeito 3D"][rawValue] }
    }

    let node = SCNNode()
    private(set) var player: AVPlayer?
    private let screen = Shapes.paint(.black), red = Shapes.paint(.black), blue = Shapes.paint(.black)
    var single = false          // one picture for both eyes
    var found: (Deep.Kept) -> Void = { _ in }
    private var ended: NSObjectProtocol?, shape = CGSize.zero
    var playing: Bool { (player?.rate ?? 0) > 0 }
    var hall: Cinema.Seat?      // in the cinema, on its screen
    private var probe: AVPlayerItemVideoOutput?, tone = V3(0.35, 0.4, 0.55), toneAt: TimeInterval = 0
    var format: Format {
        if hall != nil { return Format(rawValue: Settings.shared.reel ?? Settings.shared.format ?? 3).flatMap { $0.rawValue >= Format.flat.rawValue ? $0 : nil } ?? .flat }
        return Settings.videoURL == nil ? .round : Format(rawValue: Settings.shared.format ?? 0) ?? .round
    }

    /// Red for one eye and blue for the other, on one picture.
    private var paper: Bool { hall != nil && single && Settings.shared.paper ?? false && format != .flat }
    private var kept: Deep.Kept {
        guard let u = Settings.videoURL, Settings.shared.keptOf == u.lastPathComponent else { return .one }
        return Deep.Kept(rawValue: Settings.shared.kept ?? 0) ?? .one
    }
    /// The cinema shows depth now.
    var deep: Bool { hall != nil && format != .flat && (!single || paper) }

    /// Turns depth on or off. A film that has it shows its own, and another one gets a little by guessing.
    func setDeep(_ on: Bool) {
        Settings.shared.reel = (on ? own ?? .relief : .flat).rawValue
        if single { Settings.shared.paper = on }
        Settings.shared.save(); build()
    }
    private var own: Format? { kept == .beside ? .flatSide : kept == .stacked ? .flatTop : nil }

    /// Finds out once for each film whether it is in 3D.
    private func examine() {
        guard hall != nil, let u = Settings.videoURL, Settings.shared.keptOf != u.lastPathComponent else { return }
        let name = u.lastPathComponent
        Task { @MainActor [weak self] in
            let k = await Deep.look(u)
            guard let self, Settings.videoURL?.lastPathComponent == name, Settings.shared.keptOf != name else { return }
            let was = deep
            Settings.shared.kept = k.rawValue; Settings.shared.keptOf = name
            Settings.shared.reel = (own ?? (was ? .relief : .flat)).rawValue; Settings.shared.save()
            if hall != nil { build(); found(k) }
        }
    }
    static let left = 4, rightEye = 8

    /// Opens in front of where the person looks.
    func open(_ head: M4) {
        hall = nil; node.simdPosition = head.origin; node.simdOrientation = simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0))
        start()
    }

    /// Opens on the screen of the cinema.
    func open(on pose: M4, _ seat: Cinema.Seat) { hall = seat; node.simdTransform = pose; start() }
    func move(to pose: M4, _ seat: Cinema.Seat) { hall = seat; node.simdTransform = pose }

    private func start() {
        build(); examine(); guard player == nil else { player?.play(); return }
        guard let u = Settings.videoURL else { screen.diffuse.contents = Shapes.sky(0x071022, 0x1c3550, 0x04080d, stars: 700); return }
        let p = AVPlayer(url: u); player = p
        // A tiny copy of the picture tells which light the screen throws into the hall.
        let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA), kCVPixelBufferWidthKey as String: 16, kCVPixelBufferHeightKey as String: 9]); p.currentItem?.add(o); probe = o
        screen.diffuse.contents = p; if paper { build() }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak p] _ in Task { @MainActor in p?.seek(to: .zero); p?.play() } }
        try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(true)
        p.play()
    }

    /// The mean colour of the picture, a few times a second.
    func colour(_ now: TimeInterval) -> V3 {
        guard let player, let item = player.currentItem, let probe else { return V3(0.12, 0.16, 0.3) }
        guard now > toneAt else { return tone }
        toneAt = now + 0.15
        guard let b = probe.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { return tone }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b) else { return tone }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), sx = max(1, w / 16), sy = max(1, h / 9)
        var sum = V3(), n: Float = 0
        for y in stride(from: 0, to: h, by: sy) { for x in stride(from: 0, to: w, by: sx) {
            let q = p.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self); sum += V3(Float(q[2]), Float(q[1]), Float(q[0])); n += 255
        } }
        tone = mix3(tone, sum / max(1, n), 0.4); return tone
    }

    var time: Double { player.map { $0.currentTime().seconds } ?? 0 }
    var length: Double { let d = player?.currentItem?.duration.seconds ?? 0; return d.isFinite ? d : 0 }
    func seek(_ part: Double) { player?.seek(to: CMTime(seconds: length * max(0, min(1, part)), preferredTimescale: 600), toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)) }

    /// The next way to show a film on the screen of the cinema.
    func changeReel() { let r = format.rawValue; Settings.shared.reel = r >= Format.allCases.count - 1 ? Format.flat.rawValue : r + 1; Settings.shared.save(); build() }

    func change() {
        let all = Format.allCases.filter { $0 != .relief }; Settings.shared.format = all[(format.rawValue + 1) % all.count].rawValue; Settings.shared.save(); build()
    }

    func step(_ head: V3) {
        // A picture all around goes with the head; a screen stays in its place.
        if hall == nil, format.rawValue < Format.flat.rawValue { node.simdPosition = head }
        if let s = player?.currentItem?.presentationSize, s.width > 0, s != shape { shape = s; build() }
    }

    private func build() {
        node.childNodes.forEach { $0.removeFromParentNode() }
        // In the hall the walls are behind the picture and the seats before it.
        screen.readsFromDepthBuffer = hall != nil; screen.writesToDepthBuffer = hall != nil
        let paper = self.paper
        for m in [red, blue] {
            m.readsFromDepthBuffer = hall != nil; m.writesToDepthBuffer = hall != nil
            if paper { m.diffuse.contents = player } else { m.diffuse.contents = UIColor.black }
        }
        red.colorBufferWriteMask = [.red, .alpha]; blue.colorBufferWriteMask = [.green, .blue]
        func add(_ g: SCNGeometry, _ mask: Int, _ m: SCNMaterial? = nil) { g.firstMaterial = m ?? screen; let n = SCNNode(geometry: g); n.categoryBitMask = mask; n.renderingOrder = hall == nil ? -50 : 0; node.addChildNode(n) }
        // Each eye gets its own part of the film. Side by side starts with the left eye, and so does top and bottom.
        func both(_ left: SCNGeometry, _ right: SCNGeometry) {
            guard paper else { add(left, Film.left); add(right, Film.rightEye); return }
            add(left, 1, red); add(right, 1, blue)
            // A little in front, so that the second one is not hidden by the first.
            node.childNodes.last?.simdPosition = V3(0, 0, 0.004)
        }
        func pair(_ make: (_ u: ClosedRange<Float>, _ v: ClosedRange<Float>) -> SCNGeometry, stacked: Bool) {
            both(stacked ? make(0...1, 0...0.5) : make(0...0.5, 0...1), stacked ? make(0...1, 0.5...1) : make(0.5...1, 0...1))
        }
        let whole = shape.height > 0 ? Float(shape.width / shape.height) : 16 / 9
        func board(_ a: Float, _ u: ClosedRange<Float>, _ v: ClosedRange<Float>) -> SCNGeometry {
            guard hall != nil else { return Shapes.board(a, u: u, v: v) }
            let s = Cinema.size(a); return Shapes.sheet(s.x, s.y, z: 0, u: u, v: v)
        }
        switch format {
        case .round: add(Shapes.dome(degrees: 360, u: 0...1, v: 0...1), 1)
        case .roundTop: pair({ Shapes.dome(degrees: 360, u: $0, v: $1) }, stacked: true)
        case .half: pair({ Shapes.dome(degrees: 180, u: $0, v: $1) }, stacked: false)
        case .flat:
            // A 3D film without depth is the picture of one eye.
            if hall != nil, kept == .beside { add(board(sideShape(whole), 0...0.5, 0...1), 1) }
            else if hall != nil, kept == .stacked { add(board(stackShape(whole), 0...1, 0...0.5), 1) }
            else { add(board(whole, 0...1, 0...1), 1) }
        case .relief:
            let s = Cinema.size(whole), k: Float = paper ? 3 : 1
            both(Deep.relief(s.x, s.y, left: true, strong: k), Deep.relief(s.x, s.y, left: false, strong: k))
        // Some films squeeze both eyes into the normal shape and some keep them whole, twice as wide or twice as tall.
        case .flatSide: let a = sideShape(whole); pair({ board(a, $0, $1) }, stacked: false)
        case .flatTop: let a = stackShape(whole); pair({ board(a, $0, $1) }, stacked: true)
        }
    }

    private func sideShape(_ w: Float) -> Float { w > 2.8 ? w / 2 : w }
    private func stackShape(_ w: Float) -> Float { w < 1.25 ? w * 2 : w }

    func jump(_ s: Double) { guard let p = player else { return }; p.seek(to: CMTimeAdd(p.currentTime(), CMTime(seconds: s, preferredTimescale: 600))) }
    func toggle() { playing ? player?.pause() : player?.play() }
    func pause() { player?.pause() }
    func close() { player?.pause(); if let e = ended { NotificationCenter.default.removeObserver(e) }; ended = nil; probe = nil; for m in [screen, red, blue] { m.diffuse.contents = UIColor.black }; player = nil; shape = .zero }
}
