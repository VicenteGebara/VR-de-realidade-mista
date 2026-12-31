import SceneKit
import UIKit

/// The planetarium: the Solar System as it is on any date, tonight's sky, a table to play with gravity, and the galaxy.
@MainActor
final class Space: World {
    private enum Mode: Int, CaseIterable { case planets, sky, pull, galaxy; var name: String { ["Sistema Solar", "Céu", "Gravidade", "Galáxia"][rawValue] }; var icon: String { ["globe.europe.africa.fill", "sparkles", "circle.dotted.circle", "hurricane"][rawValue] } }
    private static let speeds: [(String, Double)] = [("Pausa", 0), ("Real", 1.0 / 86400), ("1 h/s", 1.0 / 24), ("1 dia/s", 1), ("1 mês/s", 30.4), ("1 ano/s", 365.25)]
    private static let towns: [(String, Double, Double)] = [("Madri", 40.42, -3.70), ("Lisboa", 38.72, -9.14), ("São Paulo", -23.55, -46.63), ("Recife", -8.05, -34.9), ("Buenos Aires", -34.6, -58.38), ("Nova York", 40.71, -74.0), ("Tóquio", 35.68, 139.69), ("Sydney", -33.87, 151.21)]

    private var mode = Mode.planets, t = Sky.days(Date()), speed = 3, back = false, far = false, town = 0
    private let system = SCNNode(), close = SCNNode(), dome = SCNNode(), lines = SCNNode(), names = SCNNode(), table = SCNNode(), galaxy = SCNNode(), ground = SCNNode(), wanderers = SCNNode(), lamp = SCNNode()
    private var globes: [String: SCNNode] = [:], tags: [SCNNode] = [], orbits: [SCNNode] = [], picked: String?, globe: SCNNode?, circling: [(Sky.Moon, SCNNode)] = [], spun: Double = 0
    private var stars: [(way: V3, mag: Float, colour: Float)] = [], known: [Int: (name: String, home: String, far: Int, kind: String)] = [:], shapes: [(String, [Int])] = [], star: Int?
    private var events: [Sky.Event] = [], showEvents = false, credits = false, shown = 0
    private var pull = Pull(), balls: [Int: SCNNode] = [:], trails: [Int: [V3]] = [:], trailNodes: [Int: SCNNode] = [:], serial = 0, kind = 0, rate = 0.5, aimFrom: V3?, aimTo: V3?, tick = 0
    private let arrow = SCNNode()

    override var fills: Bool { true }
    override var shadows: Bool { false }
    override var light: CGFloat? { 45 }
    override var boards: [(Panel, Edge)] { [(leftP, .left), (rightP, .right)] }

    // MARK: building

    override func enter() {
        sizes = 0.15...40; pitches = -1.5...1.5; pitch = 0.42; home = (0, -0.12, 2.1)
        node.addChildNode(dome); dome.addChildNode(lines); dome.addChildNode(names); node.addChildNode(ground); node.addChildNode(wanderers)
        [system, close, table, galaxy].forEach(turner.addChildNode)
        let l = SCNLight(); l.type = .omni; l.intensity = 1150; l.attenuationStartDistance = 0; l.attenuationEndDistance = 0; lamp.light = l; turner.addChildNode(lamp)
        let zone = TimeZone.current.identifier
        if let i = [("Lisbon", 1), ("Sao_Paulo", 2), ("Recife", 3), ("Buenos", 4), ("New_York", 5), ("Tokyo", 6), ("Sydney", 7)].first(where: { zone.contains($0.0) })?.1 { town = i }
        read(); makeStars(); makeSystem(); putStand(); go(.planets)
        if CommandLine.arguments.contains("-prova") { switch UserDefaults.standard.integer(forKey: "modo") { case 1: visit("earth"); case 2: go(.sky); case 3: go(.pull); case 4: go(.galaxy); case 5: visit("saturn"); default: break } }
        let from = Date(); DispatchQueue.global(qos: .utility).async { let e = Sky.events(after: from); DispatchQueue.main.async { [weak self] in self?.events = e; self?.host.dirty() } }
    }

    private func read() {
        guard let d = Kept.data("Estrelas", "bin"), d.count > 8 else { return }
        func word(_ at: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }) }
        let h = word(0), n = word(4); guard d.count >= 8 + h + n * 16 else { return }
        d.withUnsafeBytes { b in
            for i in 0..<n {
                let s = b.loadUnaligned(fromByteOffset: 8 + h + i * 16, as: SIMD4<Float>.self)
                stars.append((V3(cos(s.y) * cos(s.x), cos(s.y) * sin(s.x), sin(s.y)), s.z, s.w))
            }
        }
        guard let j = try? JSONSerialization.jsonObject(with: d.subdata(in: 8..<(8 + h))) as? [String: Any] else { return }
        for q in j["names"] as? [[Any]] ?? [] where q.count > 4 { if let i = q[0] as? Int { known[i] = (q[1] as? String ?? "", q[2] as? String ?? "", (q[3] as? NSNumber)?.intValue ?? 0, q[4] as? String ?? "") } }
        for q in j["lines"] as? [[Any]] ?? [] where q.count > 1 { shapes.append((q[0] as? String ?? "", q[1] as? [Int] ?? [])) }
    }

    /// The colour of a star from how much bluer or redder it is.
    private static func tint(_ ci: Float) -> V3 {
        let k = max(-0.3, min(1.8, ci))
        return k < 0.4 ? mix3(V3(0.62, 0.74, 1), V3(1, 0.98, 0.97), (k + 0.3) / 0.7) : mix3(V3(1, 0.98, 0.95), V3(1, 0.62, 0.36), (k - 0.4) / 1.4)
    }

    /// Small lights as real shapes: points of one pixel are not drawn on every iPad. On the dome they face its middle; elsewhere each is a tiny solid.
    private static func dots(_ p: [V3], _ c: [V3], _ r: Float, dome: Bool) -> SCNGeometry {
        var v: [V3] = [], col: [SIMD4<Float>] = [], uv: [CGPoint] = [], idx: [Int32] = []; let each = 4; v.reserveCapacity(p.count * each); col.reserveCapacity(p.count * each)
        // Step by step and with every type written: one long line here took the compiler 16 seconds.
        let solid: [V3] = [V3(1, 1, 1), V3(1, -1, -1), V3(-1, 1, -1), V3(-1, -1, 1)]
        let corner: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        func join(_ b: Int32, _ x: Int32, _ y: Int32, _ z: Int32) { idx.append(b + x); idx.append(b + y); idx.append(b + z) }
        for i in p.indices {
            let b = Int32(v.count), q: V3 = p[i], k: SIMD4<Float> = SIMD4<Float>(c[i], 1)
            if dome {
                let n: V3 = simd_normalize(q), pole: V3 = n.y > 0.9 || n.y < -0.9 ? V3(1, 0, 0) : V3(0, 1, 0), way: V3 = simd_normalize(simd_cross(pole, n))
                let a: V3 = way * r, u: V3 = simd_cross(n, way) * r, low: V3 = q - u, high: V3 = q + u
                v.append(low - a); v.append(low + a); v.append(high + a); v.append(high - a); uv.append(contentsOf: corner); join(b, 0, 1, 2); join(b, 0, 2, 3)
            } else { for w in solid { let at: V3 = q + w * r; v.append(at) }; join(b, 0, 1, 2); join(b, 0, 2, 3); join(b, 0, 3, 1); join(b, 1, 3, 2) }
            for _ in 0..<each { col.append(k) }
        }
        let d = col.withUnsafeBufferPointer { Data(buffer: $0) }
        var from = [SCNGeometrySource(vertices: v.map { SCNVector3($0) }), SCNGeometrySource(data: d, semantic: .color, vectorCount: col.count, usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)]
        if dome { from.append(SCNGeometrySource(textureCoordinates: uv)) }
        let g = SCNGeometry(sources: from, elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)]), m = SCNMaterial()
        m.lightingModel = .constant; if dome { m.diffuse.contents = spark } else { m.diffuse.contents = UIColor.white }; m.blendMode = .add; m.isDoubleSided = true; m.writesToDepthBuffer = false; g.firstMaterial = m; return g
    }
    private static let spark: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { c in
        UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let tones: [CGColor] = [UIColor.white.cgColor, UIColor(white: 0.85, alpha: 1).cgColor, UIColor(white: 0.16, alpha: 1).cgColor, UIColor.black.cgColor]
        let g = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 0.22, 0.5, 1])!, mid = CGPoint(x: 16, y: 16)
        c.cgContext.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: 16, options: [])
    }

    private func makeStars() {
        let r: Float = 80
        for (lo, hi, size) in [(Float(-9), Float(1.3), Float(0.46)), (1.3, 2.5, 0.33), (2.5, 3.8, 0.24), (3.8, 5, 0.17), (5, 9, 0.12)] {
            let s = stars.filter { $0.mag > lo && $0.mag <= hi }; guard !s.isEmpty else { continue }
            let n = SCNNode(geometry: Space.dots(s.map { $0.way * r }, s.map { Space.tint($0.colour) * max(0.28, min(1, 1.25 - $0.mag * 0.16)) }, size, dome: true)); n.renderingOrder = -40; dome.addChildNode(n)
        }
        // The Milky Way behind them. Its picture lies along the galaxy, so it is turned to the stars.
        if let i = Kept.picture("astro_glow") {
            let g = Shapes.dome(degrees: 360, u: 0...1, v: 0...1, radius: 90), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = i; m.diffuse.intensity = 1.4; m.isDoubleSided = true; m.writesToDepthBuffer = false; g.firstMaterial = m
            let n = SCNNode(geometry: g); n.renderingOrder = -50
            func way(_ ra: Float, _ dec: Float) -> V3 { let a = ra * .pi / 180, d = dec * .pi / 180; return V3(cos(d) * cos(a), cos(d) * sin(a), sin(d)) }
            let centre = way(266.405, -28.936), pole = way(192.859, 27.128); n.simdOrientation = simd_quatf(simd_float3x3(columns: (simd_cross(pole, -centre), pole, -centre))); dome.addChildNode(n)
        }
        var v: [V3] = []
        for (name, e) in shapes {
            var mid = V3(); for i in e where i < stars.count { v.append(stars[i].way * 78); mid += stars[i].way }
            if !e.isEmpty { let w = words(name, 2.1, Ink.hex(0x8fb8ff, 0.9)); w.simdPosition = simd_normalize(mid) * 76; names.addChildNode(w) }
        }
        let g = Shapes.mesh(v, (0..<Int32(v.count)).map { $0 }, .line); g.firstMaterial = Shapes.paint(Ink.hex(0x5c86d8), alpha: 0.55); g.firstMaterial?.writesToDepthBuffer = false; lines.geometry = g; lines.renderingOrder = -30
        for i in stars.indices where stars[i].mag < 1.6 { if let k = known[i] { let w = words(k.name, 1.5, Ink.hex(0xffe9c4, 0.9)); w.simdPosition = stars[i].way * 76 + V3(0, 0, 0); names.addChildNode(w) } }
    }

    /// Room directions for the solar system: the plane of the Earth's orbit lies flat.
    private static func flat(_ p: SIMD3<Double>) -> V3 { V3(Float(p.x), Float(p.z), Float(-p.y)) }
    private func spot(_ p: SIMD3<Double>) -> V3 {
        let v = Space.flat(p), r = simd_length(v); guard r > 0 else { return v }
        return v / r * (far ? r * 0.055 : 0.36 * pow(r, 0.45))
    }

    private static func ball(_ r: Float, _ picture: String?, _ colour: Int = 0xffffff, rough: CGFloat = 0.85) -> SCNNode {
        let s = SCNSphere(radius: CGFloat(r)); s.segmentCount = 64; let m = Shapes.real(Ink.hex(colour), rough: rough); m.lightingModel = .lambert; if let picture, let i = Kept.picture(picture) { m.diffuse.contents = i; m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 4 }
        s.firstMaterial = m; return SCNNode(geometry: s)
    }

    private static let gleam: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
        let g = CGGradient(colorsSpace: nil, colors: [UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 0.95).cgColor, UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 0.28).cgColor, UIColor(red: 1, green: 0.4, blue: 0.1, alpha: 0).cgColor] as CFArray, locations: [0.12, 0.42, 1])!
        c.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 128, options: [])
    }
    private static func star(_ r: Float, _ picture: Bool = true) -> SCNNode {
        let n = ball(r, picture ? "astro_sun" : nil, 0xffd890); if let m = n.geometry?.firstMaterial { m.lightingModel = .constant; if !picture { m.diffuse.contents = Ink.hex(0xffe2a8) } }
        let p = SCNPlane(width: CGFloat(r * 6), height: CGFloat(r * 6)), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = gleam; m.blendMode = .add; m.writesToDepthBuffer = false; m.isDoubleSided = true; p.firstMaterial = m
        let g = SCNNode(geometry: p); g.name = "face"; g.renderingOrder = 10; n.addChildNode(g); return n
    }

    private func makeSystem() {
        let sun = Space.star(0.045); sun.name = "sun"; system.addChildNode(sun); globes["sun"] = sun
        for p in Sky.planets {
            let r = 0.0115 * Float(pow(p.radius / 6371, 0.5)), holder = SCNNode(), n = Space.ball(r, p.picture); n.simdOrientation = simd_quatf(angle: Float(p.lean) * .pi / 180, axis: V3(1, 0, 0)); holder.addChildNode(n)
            if p.id == "saturn" { n.addChildNode(rings(r)) }
            system.addChildNode(holder); globes[p.id] = holder
            let w = words(p.name, 0.03, Ink.hex(0xdfe8ff, 0.95)); system.addChildNode(w); tags.append(w)
        }
        drawOrbits()
    }

    private func drawOrbits() {
        orbits.forEach { $0.removeFromParentNode() }
        orbits = Sky.planets.map { p in
            let pts = Sky.path(p).map(spot), g = Shapes.mesh(pts, (0..<Int32(pts.count)).flatMap { [$0, ($0 + 1) % Int32(pts.count)] }, .line); g.firstMaterial = Shapes.paint(Ink.hex(p.id == picked ? 0x5fe3f2 : 0x6f7fae), alpha: 0.55)
            let n = SCNNode(geometry: g); system.addChildNode(n); return n
        }
    }

    private func rings(_ r: Float) -> SCNNode {
        var v: [V3] = [], uv: [CGPoint] = [], idx: [Int32] = []; let n = 120
        for i in 0...n { let a = Float(i) / Float(n) * 2 * .pi; for (k, q) in [(Float(1.24), 0.0), (2.27, 1.0)] { v.append(V3(cos(a) * r * k, 0, sin(a) * r * k)); uv.append(CGPoint(x: q, y: 0.5)) } }
        for i in 0..<Int32(n) { let a = i * 2; idx += [a, a + 1, a + 2, a + 2, a + 1, a + 3] }
        let g = Shapes.mesh(v, uv: uv, idx), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = Kept.picture("astro_rings"); m.isDoubleSided = true; m.blendMode = .alpha; m.writesToDepthBuffer = false; g.firstMaterial = m; let x = SCNNode(geometry: g); x.renderingOrder = 5; return x
    }

    // MARK: one planet from near

    private func visit(_ id: String?) {
        picked = id; close.childNodes.forEach { $0.removeFromParentNode() }; circling = []; globe = nil; showEvents = false; drawOrbits()
        defer { arrange(); host.dirty() }
        guard let id else { size = 1; pitch = 0.42; home = (0, -0.12, 2.1); putStand(); return }
        size = 1; pitch = 0.12; home = (0, -0.05, 1.35); putStand()
        if id == "sun" { let s = Space.star(0.3); close.addChildNode(s); globe = s; return }
        guard let p = Sky.planets.first(where: { $0.id == id }) else { return }
        let r: Float = p.id == "saturn" ? 0.19 : 0.27, tilt = SCNNode(), n = Space.ball(r, p.picture, rough: p.id == "earth" ? 0.6 : 0.9); (n.geometry as? SCNSphere)?.segmentCount = 120
        tilt.simdOrientation = simd_quatf(angle: -Float(p.lean) * .pi / 180, axis: V3(0, 0, 1)); tilt.addChildNode(n); close.addChildNode(tilt); globe = n
        if p.id == "saturn" { tilt.addChildNode(rings(r)) }
        if p.id == "earth" {
            if let m = n.geometry?.firstMaterial, let night = Kept.picture("astro_earth_night") {
                m.emission.contents = night
                // The lights of the cities only show where it is night.
                m.shaderModifiers = [.surface: "#pragma arguments\nfloat3 sol;\n#pragma body\nfloat3 l = normalize((scn_frame.viewTransform * float4(sol, 0.0)).xyz);\n_surface.emission.rgb *= smoothstep(0.08, -0.22, dot(normalize(_surface.normal), l)) * 1.6;"]
            }
            let c = SCNSphere(radius: CGFloat(r * 1.008)); c.segmentCount = 96; let m = Shapes.real(.white, rough: 1); m.lightingModel = .lambert; m.diffuse.contents = Kept.picture("astro_clouds"); m.blendMode = .alpha; m.writesToDepthBuffer = false; c.firstMaterial = m; let k = SCNNode(geometry: c); k.name = "clouds"; k.renderingOrder = 2; n.addChildNode(k)
        }
        if let air = ["earth": 0x6fb4ff, "venus": 0xffdf9a, "mars": 0xffa878, "uranus": 0xa8f0f0, "neptune": 0x5f8cff][p.id] {
            let s = SCNSphere(radius: CGFloat(r * 1.035)); s.segmentCount = 96; let m = SCNMaterial(); m.lightingModel = .lambert; m.diffuse.contents = UIColor.black; m.emission.contents = Ink.hex(air); m.blendMode = .add; m.writesToDepthBuffer = false
            m.shaderModifiers = [.surface: "#pragma arguments\nfloat3 sol;\n#pragma body\nfloat3 l = normalize((scn_frame.viewTransform * float4(sol, 0.0)).xyz);\nfloat edge = 1.0 - abs(dot(normalize(_surface.normal), normalize(_surface.view)));\n_surface.emission.rgb *= pow(edge, 3.0) * smoothstep(-0.25, 0.35, dot(normalize(_surface.normal), l)) * 0.9;"]
            s.firstMaterial = m; let a = SCNNode(geometry: s); a.renderingOrder = 3; tilt.addChildNode(a)
        }
        for (i, q) in Sky.moons.filter({ $0.of == id }).enumerated() {
            let n = Space.ball(max(0.006, r * Float(q.radius / p.radius)), q.name == "Lua" ? "astro_moon" : nil, q.colour), way = r * 1.5 + 0.10 + Float(i) * 0.10
            n.simdPosition.x = way; close.addChildNode(n); circling.append((q, n))
            let ring = Shapes.mesh((0..<96).map { let a = Float($0) / 96 * 2 * .pi; return V3(cos(a), 0, sin(a)) * way }, (0..<Int32(96)).flatMap { [$0, ($0 + 1) % 96] }, .line); ring.firstMaterial = Shapes.paint(Ink.hex(0x6f7fae), alpha: 0.5); close.addChildNode(SCNNode(geometry: ring))
            let w = words(q.name, 0.026, Ink.hex(0xdfe8ff)); w.name = "tag"; w.simdPosition = V3(0, n.geometry.map { Float(($0 as? SCNSphere)?.radius ?? 0) } ?? 0, 0) + V3(0, 0.024, 0); n.addChildNode(w)
        }
    }

    // MARK: modes

    private func go(_ m: Mode) {
        mode = m; star = nil; showEvents = false; size = 1; yaw = 0
        if m == .planets { visit(nil) } else { picked = nil }
        if m == .pull { home = (0, -0.38, 1.35); pitch = 0.25; putStand(); if pull.bodies.isEmpty { preset(0) } }
        if m == .galaxy { home = (0, -0.1, 2.2); pitch = 0.5; putStand(); makeGalaxy() }
        if m == .sky { makeGround(); if speed > 2 { speed = 1 } } else if m == .planets, speed < 3 { speed = 3 }
        arrange(); host.dirty()
    }

    private func arrange() {
        system.isHidden = mode != .planets || picked != nil; close.isHidden = mode != .planets || picked == nil; table.isHidden = mode != .pull; galaxy.isHidden = mode != .galaxy
        rightP.away = mode == .galaxy; lines.isHidden = mode != .sky; names.isHidden = mode != .sky; ground.isHidden = mode != .sky; wanderers.isHidden = mode != .sky
    }

    private func makeGround() {
        guard ground.childNodes.isEmpty else { return }
        let g = SCNCylinder(radius: 60, height: 0.02), m = Shapes.paint(Ink.hex(0x07090d)); g.firstMaterial = m; let n = SCNNode(geometry: g); n.simdPosition.y = -3; n.renderingOrder = -20; ground.addChildNode(n)
        for (t, a) in [("N", Float(0)), ("NE", 45), ("L", 90), ("SE", 135), ("S", 180), ("SO", 225), ("O", 270), ("NO", 315)] { let w = words(t, t.count == 1 ? 3 : 1.8, Ink.hex(0xff9f6b), bold: true), r = a * .pi / 180; w.simdPosition = V3(sin(r), 0.02, -cos(r)) * 55; ground.addChildNode(w) }
        for p in Sky.planets where p.id != "earth" && p.id != "pluto" { let n = Space.ball(["venus": 0.55, "jupiter": 0.5, "mars": 0.4, "saturn": 0.4][p.id] ?? 0.25, p.picture); n.geometry?.firstMaterial?.lightingModel = .constant; n.name = p.id; wanderers.addChildNode(n); let w = words(p.name, 1.5, Ink.hex(0xffc46b)); w.simdPosition.y = 1.5; w.name = "tag"; n.addChildNode(w) }
        let s = Space.star(0.8); s.name = "sun"; wanderers.addChildNode(s); let sw = words("Sol", 1.6, Ink.hex(0xffc46b)); sw.name = "tag"; sw.simdPosition.y = 2; s.addChildNode(sw)
        let l = Space.ball(0.9, "astro_moon"); l.name = "moon"; wanderers.addChildNode(l); let lw = words("Lua", 1.6, Ink.hex(0xffc46b)); lw.name = "tag"; lw.simdPosition.y = 2; l.addChildNode(lw)
    }

    private func makeGalaxy() {
        guard galaxy.childNodes.isEmpty else { return }
        var p: [V3] = [], c: [V3] = []; var seed: UInt64 = 11
        func rnd() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        func bell() -> Float { (rnd() + rnd() + rnd() + rnd() - 2) }
        for i in 0..<16000 {
            if i < 3600 { let r = abs(bell()) * 0.17, a = rnd() * 2 * .pi, bar: Float = 1.7; p.append(V3(cos(a) * r * bar, bell() * 0.07 * exp(-r * 6), sin(a) * r)); c.append(mix3(V3(1, 0.78, 0.5), V3(1, 0.92, 0.75), rnd()) * (0.35 + rnd() * 0.4)); continue }
            let arm = Float(Int(rnd() * 4)) * .pi / 2, r = 0.13 + 0.87 * pow(rnd(), 0.75), wind = log(r / 0.13) / tan(0.22), off = bell() * (0.10 + 0.05 * r), a = arm + wind
            p.append(V3(cos(a) * r + off * rnd(), bell() * 0.018, sin(a) * r + off)); let young = rnd()
            c.append((young > 0.93 ? V3(1, 0.35, 0.5) : young > 0.5 ? V3(0.6, 0.75, 1) : V3(1, 0.93, 0.8)) * (0.22 + rnd() * 0.5) * (1.15 - r * 0.6))
        }
        let n = SCNNode(geometry: Space.dots(p, c.map { $0 * $0 }, 0.0024, dome: false)); n.name = "disk"; galaxy.addChildNode(n)
        // The Sun is 26,700 light years from the middle, on a disk some 50,000 across from the middle.
        let sun = SCNNode(geometry: SCNSphere(radius: 0.008)); sun.geometry?.firstMaterial = Shapes.paint(Ink.hex(0x5fe3f2)); sun.simdPosition = V3(0.38, 0, 0.38); n.addChildNode(sun)
        let w = words("Você está aqui", 0.05, Ink.hex(0x5fe3f2), bold: true); w.name = "tag"; w.simdPosition.y = 0.05; sun.addChildNode(w)
    }

    // MARK: gravity

    private func add(_ at: SIMD3<Double>, _ go: SIMD3<Double>, _ mass: Double, _ colour: Int) {
        serial += 1; let r = mass >= 0.5 ? 0.04 : mass > 0.01 ? 0.02 : 0.010; pull.bodies.append(Pull.Body(at: at, go: go, mass: mass, size: r, id: serial, colour: colour))
        let n = mass >= 0.5 ? Space.star(Float(r), false) : Space.ball(Float(r), mass > 0.01 ? "astro_jupiter" : ["astro_mars", "astro_mercury", "astro_neptune", "astro_venus"][serial % 4]); table.addChildNode(n); balls[serial] = n; trails[serial] = []
        let t = SCNNode(); table.addChildNode(t); trailNodes[serial] = t
    }
    private func wipe() { for n in balls.values { n.removeFromParentNode() }; for n in trailNodes.values { n.removeFromParentNode() }; balls = [:]; trails = [:]; trailNodes = [:]; pull = Pull() }
    private func preset(_ i: Int) {
        wipe(); let c = [0xffd27a, 0x7ab8ff, 0xff8a7a, 0x9affb0, 0xd9a0ff]
        switch i {
        case 1: let v = 0.5 * (1 / 0.5).squareRoot() * 1.4142; add(SIMD3(-0.25, 0, 0), SIMD3(0, 0, v / 1.4142 * 1.0), 1, c[0]); add(SIMD3(0.25, 0, 0), SIMD3(0, 0, -v / 1.4142 * 1.0), 1, c[1]); add(SIMD3(0.85, 0, 0), SIMD3(0, 0, -(2 / 0.85).squareRoot()), 0.001, c[3])
        case 2:
            // Three equal bodies that chase each other along an eight. Found by Moore, and by Chenciner and Montgomery.
            let s = 0.42, k = 1 / s.squareRoot(), a = SIMD3(-0.97000436, 0, 0.24308753) * s, v = SIMD3(0.93240737, 0, 0.86473146) * k
            add(a, v * -0.5, 1, c[0]); add(a * -1, v * -0.5, 1, c[1]); add(.zero, v, 1, c[2])
        default: add(.zero, .zero, 1, c[0]); for (j, r) in [0.2, 0.33, 0.5, 0.72].enumerated() { let a = Double(j) * 1.9; add(SIMD3(cos(a), 0, sin(a)) * r, SIMD3(-sin(a), 0, cos(a)) * Pull.round(1, r), j == 2 ? 0.02 : 0.0005, c[(j + 1) % 5]) }
        }
        host.dirty()
    }

    private func onTable(_ from: V3, _ d: V3) -> V3? { let m = table.simdWorldTransform.inverse, o = m.point(from), v = m.direction(d); guard abs(v.y) > 1e-4 else { return nil }; let t = -o.y / v.y; guard t > 0 else { return nil }; let p = o + v * t; return simd_length(p) < 1.6 ? p : nil }
    private var masses: [Double] { [0.0005, 0.02, 1] }
    private func launch(_ a: V3, _ b: V3) {
        let at = SIMD3<Double>(Double(a.x), 0, Double(a.z)), pushed = simd_distance(a, b) > 0.03; var v = SIMD3<Double>(Double(b.x - a.x), 0, Double(b.z - a.z)) * 4
        // Just put down, it starts on a round orbit around the heaviest body.
        if !pushed, let big = pull.bodies.max(by: { $0.mass < $1.mass }) { let d = at - big.at, r = simd_length(d); v = big.go + SIMD3(-d.z, 0, d.x) / max(r, 0.01) * Pull.round(big.mass, r) }
        if pull.bodies.count >= 24 { host.toast("São 24 corpos, o máximo. Limpe a mesa para pôr mais.", 3); return }
        add(at, v, masses[kind], [0x9affb0, 0x7ab8ff, 0xffd27a][kind]); host.knock(600, stand.simdPosition, 0.4)
    }

    private func stepPull(_ dt: Float) {
        pull.step(Double(dt) * rate)
        for (a, b) in pull.joined { balls[b]?.removeFromParentNode(); trailNodes[b]?.removeFromParentNode(); balls[b] = nil; trails[b] = nil; trailNodes[b] = nil; if let n = balls[a], let q = pull.bodies.first(where: { $0.id == a }), let s = n.geometry as? SCNSphere { s.radius = CGFloat(q.size) }; host.knock(140, stand.simdPosition, 0.7) }
        for q in pull.bodies where simd_length(q.at) > 12 { balls[q.id]?.removeFromParentNode(); trailNodes[q.id]?.removeFromParentNode(); balls[q.id] = nil; trails[q.id] = nil; trailNodes[q.id] = nil }
        pull.bodies.removeAll { balls[$0.id] == nil }
        tick += 1
        for (k, q) in pull.bodies.enumerated() {
            let p = V3(Float(q.at.x), Float(q.at.y), Float(q.at.z)); balls[q.id]?.simdPosition = p
            guard rate > 0, tick % 2 == 0 else { continue }
            trails[q.id, default: []].append(p); if trails[q.id]!.count > 150 { trails[q.id]!.removeFirst() }
            guard (tick / 2 + k) % 3 == 0, let l = trails[q.id], l.count > 2 else { continue }
            let g = Shapes.mesh(l, (0..<Int32(l.count - 1)).flatMap { [$0, $0 + 1] }, .line); g.firstMaterial = Shapes.paint(Ink.hex(q.colour), alpha: 0.75); trailNodes[q.id]?.geometry = g
        }
    }

    // MARK: every picture

    override func step(_ dt: Float) {
        let v = Space.speeds[speed].1 * (back ? -1 : 1); if mode == .planets || mode == .sky { t += v * Double(dt) }
        dome.simdPosition = head.origin; ground.simdPosition = V3(head.origin.x, floor, head.origin.z); wanderers.simdPosition = head.origin
        switch mode {
        case .planets: planets(dt, v)
        case .sky: sky()
        case .pull: stepPull(dt); lamp.simdPosition = V3(0, 0.6, 0.3)
        case .galaxy: galaxy.childNodes.first?.simdOrientation *= simd_quatf(angle: -dt * 0.03, axis: V3(0, 1, 0))
        }
        if mode != .sky {
            // The plane of the Earth's orbit, with the stars where they are behind it.
            let e: Float = 23.4393 * .pi / 180, x = V3(1, 0, 0), y = V3(0, -sin(e), -cos(e)), z = V3(0, cos(e), -sin(e)); dome.simdOrientation = stand.simdOrientation * simd_quatf(simd_float3x3(columns: (x, y, z)))
        }
        for n in [system, close, galaxy, ground, wanderers, names, table] where !n.isHidden { face(n) }
        let second = Int(now * 2); if second != shown { shown = second; if v != 0 || mode == .planets { leftP.stale = true } }
    }

    /// Words and the glow of the Sun turn to the person.
    private func face(_ n: SCNNode) {
        for c in n.childNodes {
            if c.name == "tag" || c.name == "face" || n === names || tags.contains(where: { $0 === c }) || n === ground && c.simdPosition.y > -1 {
                let w = c.simdWorldPosition, q = n.presentation.simdWorldOrientation; if simd_distance(w, head.origin) > 0.01 { c.simdOrientation = q.inverse * facing(from: w, to: head.origin) }
            } else if !c.childNodes.isEmpty { face(c) }
        }
    }

    private func planets(_ dt: Float, _ v: Double) {
        if let id = picked {
            let p = Sky.planets.first { $0.id == id }
            if let p, let n = globe {
                // Faster than the eye can follow, the turning only says that it turns.
                let want = v * 24 / p.turn * 360, slow = max(-70, min(70, want)); spun += slow * Double(dt); n.simdOrientation = simd_quatf(angle: Float(spun.truncatingRemainder(dividingBy: 360)) * .pi / 180, axis: V3(0, 1, 0))
                n.childNode(withName: "clouds", recursively: false)?.simdOrientation = simd_quatf(angle: Float(spun / 40), axis: V3(0, 1, 0))
                let s = -simd_normalize(Space.flat(Sky.place(p, t))); lamp.simdPosition = s * 30; let w = turner.simdWorldTransform.direction(s), l = simd_normalize(w)
                for m in [n.geometry?.firstMaterial] + (n.parent?.childNodes.map { $0.geometry?.firstMaterial } ?? []) where m?.shaderModifiers != nil { m?.setValue(NSValue(scnVector3: SCNVector3(l)), forKey: "sol") }
                for (q, m) in circling {
                    let a: Double = q.name == "Lua" ? Sky.moon(t).lon * .pi / 180 : (t / q.days).truncatingRemainder(dividingBy: 1) * 2 * .pi, r = simd_length(m.simdPosition)
                    m.simdPosition = V3(Float(cos(a)), 0, Float(-sin(a))) * r; if q.name == "Lua" { m.simdOrientation = simd_quatf(angle: Float(a) + .pi, axis: V3(0, 1, 0)) }
                }
            } else if let n = globe { spun += Double(dt) * 4; n.simdOrientation = simd_quatf(angle: Float(spun) * .pi / 180, axis: V3(0, 1, 0)) }
            return
        }
        lamp.simdPosition = V3()
        for (i, p) in Sky.planets.enumerated() { let q = spot(Sky.place(p, t)); globes[p.id]?.simdPosition = q; tags[i].simdPosition = q + V3(0, 0.035, 0) }
    }

    private func sky() {
        let place = Space.towns[town], date = Sky.date(t), s = Sky.turned(date, lon: place.2), turnIt = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        func way(_ ra: Double, _ dec: Double) -> V3 { turnIt.act(Sky.room(ra: ra, dec: dec, turned: s, lat: place.1)) }
        dome.simdOrientation = simd_quatf(simd_float3x3(columns: (way(0, 0), way(.pi / 2, 0), way(0, .pi / 2)))); ground.simdOrientation = turnIt
        let l = Sky.equator(Sky.sun(t), 0), sun = way(l.ra, l.dec), m = Sky.moon(t), q = Sky.equator(m.lon, m.lat), moon = way(q.ra, q.dec)
        for n in wanderers.childNodes {
            switch n.name ?? "" {
            case "sun": n.simdPosition = sun * 60
            case "moon": n.simdPosition = moon * 58; n.simdOrientation = facing(from: moon, to: V3()); let f = simd_normalize(sun * 390 - moon); lamp.simdWorldPosition = head.origin + moon * 58 + f * 40
            default: if let p = Sky.planets.first(where: { $0.id == n.name }) { let e = Sky.seen(p, t); n.simdPosition = way(e.ra, e.dec) * 59 }
            }
        }
    }

    // MARK: hands

    override func hover(_ from: V3, _ d: V3?) -> String? {
        guard let d else { return nil }
        if mode == .planets, picked == nil { return near(from, d) }
        if mode == .sky { let s = starNear(d); if s != star { star = s; rightP.stale = true } ; return nil }
        return nil
    }
    private func near(_ from: V3, _ d: V3) -> String? {
        var best: (String, Float)?
        for (id, n) in globes { let v = n.simdWorldPosition - from, l = simd_length(v); guard l > 0.05 else { continue }; let a = angle(v, d); if a < max(0.035, 0.03 * size / l), a < best?.1 ?? 9 { best = (id, a) } }
        return best?.0
    }
    private func starNear(_ d: V3) -> Int? {
        let v = dome.simdWorldTransform.inverse.direction(d), u = simd_normalize(v); var best: (Int, Float)?
        for i in known.keys where i < stars.count { let c = simd_dot(stars[i].way, u); if c > 0.9988 { let s = c - stars[i].mag * 0.00012; if s > best?.1 ?? -9 { best = (i, s) } } }
        return best?.0
    }

    override func press(_ from: V3, _ g: Grip) -> Bool {
        _ = super.press(from, g); aimFrom = nil
        if mode == .planets, picked == nil, g.other == nil, let id = near(from, g.line) { visit(id); host.knock(800, stand.simdPosition, 0.4); return false }
        if mode == .sky, let s = starNear(g.line) { star = s; rightP.stale = true }
        if mode == .pull, g.other == nil, let p = onTable(from, g.line) { aimFrom = p; aimTo = p }
        return true
    }
    override func drag(_ from: V3, _ g: Grip, _ dt: Float) {
        if mode == .sky { let w = pitch; super.drag(from, g, dt); pitch = w; return }
        guard let a = aimFrom, g.other == nil else { aimFrom = nil; arrow.removeFromParentNode(); super.drag(from, g, dt); return }
        if let p = onTable(from, g.line) { aimTo = p }
        guard let b = aimTo, simd_distance(a, b) > 0.03 else { return }
        // Where it would go.
        var p = pull, pts = [a]; p.bodies.append(Pull.Body(at: SIMD3(Double(a.x), 0, Double(a.z)), go: SIMD3(Double(b.x - a.x), 0, Double(b.z - a.z)) * 4, mass: masses[kind], size: 0.001, id: -1, colour: 0))
        for _ in 0..<60 { p.step(0.016); guard let q = p.bodies.first(where: { $0.id == -1 }) else { break }; pts.append(V3(Float(q.at.x), 0, Float(q.at.z))) }
        let l = Shapes.mesh(pts, (0..<Int32(max(0, pts.count - 1))).flatMap { [$0, $0 + 1] }, .line); l.firstMaterial = Shapes.paint(Ink.hex(0x5fe3f2)); arrow.geometry = l; if arrow.parent == nil { table.addChildNode(arrow) }
    }
    override func drop() { super.drop(); arrow.removeFromParentNode(); if mode == .pull, let a = aimFrom, let b = aimTo { launch(a, b); host.dirty() }; aimFrom = nil }

    override func heard(_ s: String) -> String? {
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if has("eclipse|fenomeno|proxim"), let e = events.first(where: { !has("eclipse") || $0.name.contains("Eclipse") }) { showEvents = true; return "\(e.name): \(Space.day(e.at))" }
        for p in Sky.planets { if has(BodyModel.plain(p.name)) { if mode != .planets { go(.planets) }; visit(p.id); return p.name } }
        if has("\\bsol\\b") { if mode != .planets { go(.planets) }; visit("sun"); return "Sol" }
        if has("sistema solar|planetas") { go(.planets); return "Sistema Solar" }; if has("ceu|estrelas|constela") { go(.sky); return "Céu de \(Space.towns[town].0)" }; if has("gravidade") { go(.pull); return "Gravidade" }; if has("galaxia|via lactea") { go(.galaxy); return "Galáxia" }
        if has("mais rapido|aceler") { speed = min(5, speed + 1); return Space.speeds[speed].0 }; if has("mais devagar") { speed = max(0, speed - 1); return Space.speeds[speed].0 }; if has("paus|pare o tempo") { speed = 0; return "Tempo parado." }; if has("hoje|agora") { t = Sky.days(Date()); return "Hoje." }
        return nil
    }

    // MARK: boards

    private static func day(_ d: Date, hour: Bool = true) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "pt-BR"); f.dateFormat = hour ? "d MMM yyyy, HH:mm" : "d 'de' MMMM 'de' yyyy"; return f.string(from: d) }

    private lazy var leftP = Panel(CGSize(width: 480, height: 800), width: 0.5) { [unowned self] p in
        for (i, m) in Mode.allCases.enumerated() { p.pill("m\(i)", m.name, CGRect(x: 26 + CGFloat(i % 2) * 218, y: 28 + CGFloat(i / 2) * 76, width: 210, height: 68), on: self.mode == m, px: 25) { self.go(m) } }
        if self.mode == .pull {
            p.say("O que lançar", 34, 212, 27, Ink.soft); for (i, n) in ["Planeta", "Gigante", "Estrela"].enumerated() { p.pill("k\(i)", n, CGRect(x: 26 + CGFloat(i) * 145, y: 240, width: 138, height: 68), on: self.kind == i, px: 25) { self.kind = i } }
            p.text("Pinça na mesa põe em órbita. Segure e puxe para lançar: a linha mostra o caminho.", CGRect(x: 34, y: 322, width: 412, height: 100), 25, Ink.soft)
            p.say("Tempo", 34, 440, 27, Ink.soft); for (i, r) in [("Pausa", 0.0), ("Lento", 0.2), ("Normal", 0.5), ("Rápido", 1.2)].enumerated() { p.pill("r\(i)", r.0, CGRect(x: 26 + CGFloat(i) * 109, y: 466, width: 103, height: 64), on: self.rate == r.1, px: 23) { self.rate = r.1 } }
            for (i, n) in ["Sistema", "Estrela dupla", "Três corpos"].enumerated() { p.pill("p\(i)", n, CGRect(x: 26, y: 552 + CGFloat(i) * 60, width: 428, height: 54), px: 25) { self.preset(i) } }
            p.pill("wipe", "Limpar a mesa", CGRect(x: 26, y: 736, width: 428, height: 50), px: 24) { self.wipe() }; return
        }
        if self.mode == .galaxy { p.text("A Via Láctea tem de 100 a 400 bilhões de estrelas e uns 100 mil anos-luz de largura. Este é um modelo artístico, com 16 mil pontos e quatro braços. O Sol dá uma volta em cerca de 230 milhões de anos.", CGRect(x: 34, y: 200, width: 412, height: 330), 28); return }
        p.say(Space.day(Sky.date(self.t)), 240, 214, 29, .centre, bold: true, max: 420)
        for (i, s) in Space.speeds.enumerated() { p.pill("s\(i)", s.0, CGRect(x: 26 + CGFloat(i % 3) * 145, y: 246 + CGFloat(i / 3) * 68, width: 138, height: 60), on: self.speed == i, px: 24) { self.speed = i } }
        p.pill("back", "Para trás", CGRect(x: 26, y: 388, width: 210, height: 60), on: self.back, px: 25) { self.back.toggle() }; p.pill("now", "Hoje", CGRect(x: 244, y: 388, width: 210, height: 60), px: 25) { self.t = Sky.days(Date()) }
        if self.mode == .planets {
            for (i, q) in ([("sun", "Sol")] + Sky.planets.map { ($0.id, $0.name) }).enumerated() { p.pill("q\(q.0)", q.1, CGRect(x: 26 + CGFloat(i % 3) * 145, y: 468 + CGFloat(i / 3) * 62, width: 138, height: 55), on: self.picked == q.0, px: 23) { self.visit(self.picked == q.0 ? nil : q.0) } }
            p.pill("far", self.picked != nil ? "Ver o sistema todo" : self.far ? "Distâncias reais" : "Distâncias encurtadas", CGRect(x: 172, y: 654, width: 282, height: 55), on: self.far && self.picked == nil, px: 22) { if self.picked != nil { self.visit(nil) } else { self.far.toggle(); self.drawOrbits() } }
        } else {
            p.pill("town", "Visto de \(Space.towns[self.town].0)", CGRect(x: 26, y: 468, width: 428, height: 64), icon: "mappin", px: 26) { self.town = (self.town + 1) % Space.towns.count }
            p.text("Vire o céu com a pinça até o N ficar para o norte de verdade.", CGRect(x: 34, y: 548, width: 412, height: 100), 25, Ink.soft)
        }
        p.pill("ev", "Próximos fenômenos", CGRect(x: 26, y: 724, width: 428, height: 60), on: self.showEvents, icon: "calendar", px: 25) { self.showEvents.toggle(); self.credits = false }
    }

    private lazy var rightP = Panel(CGSize(width: 480, height: 660), width: 0.48) { [unowned self] p in
        if self.credits {
            p.say("Créditos", 34, 50, 34, bold: true); p.text("Imagens dos planetas e da Via Láctea: Solar System Scope, licença CC BY 4.0, reduzidas. Estrelas: HYG Database v4.2, de David Nash, licença CC BY-SA 4.0, cortada na magnitude 6,5. Órbitas: elementos do JPL (E. M. Standish), bons de 1800 a 2050. Lua: termos principais de Meeus. As horas dos eclipses podem errar alguns minutos.", CGRect(x: 34, y: 90, width: 412, height: 460), 25, Ink.soft)
            p.pill("ok", "Voltar", CGRect(x: 26, y: 576, width: 428, height: 62), px: 26) { self.credits = false }; return
        }
        if self.showEvents {
            p.say("Próximos fenômenos", 34, 50, 33, bold: true, max: 412); let list = self.events.filter { $0.at > Date() }.sorted { ($0.name.contains("Eclipse") ? 0 : 1, $0.at) < ($1.name.contains("Eclipse") ? 0 : 1, $1.at) }.prefix(9)
            if list.isEmpty { p.say("Calculando…", 34, 110, 27, Ink.soft) }
            for (i, e) in list.enumerated() { let r = CGRect(x: 20, y: 80 + CGFloat(i) * 62, width: 440, height: 58), hot = p.area("e\(i)", r) { self.t = Sky.days(e.at); self.speed = 0; if self.mode == .planets { self.visit(e.name.contains("Lua") || e.name.contains("Eclipse") ? "earth" : nil) } }; if hot { p.fill(r, Ink.hot, 18) }; p.say(e.name, 34, r.minY + 19, 25, .left, bold: true, max: 412); p.say(Space.day(e.at), 34, r.minY + 44, 21, Ink.soft, max: 412) }
            return
        }
        p.pill("credit", "Créditos", CGRect(x: 320, y: 590, width: 134, height: 50), px: 21) { self.credits = true }
        if self.mode == .sky {
            if let s = self.star, let k = self.known[s] {
                p.say(k.name, 34, 60, 38, bold: true, max: 412); p.say(self.shapes.isEmpty ? "" : "Constelação: \(k.home)", 34, 112, 26, Ink.soft); p.text("Distância: \(k.far) anos-luz. A luz que você vê saiu de lá há \(k.far) anos.\n\nBrilho aparente: \(String(format: "%.1f", self.stars[s].mag).replacingOccurrences(of: ".", with: ","))\nTipo: \(k.kind)", CGRect(x: 34, y: 150, width: 412, height: 260), 27)
            } else { p.text("Aponte para uma estrela para saber o nome, a distância e o tipo. São \(self.stars.count) estrelas, todas as que se veem a olho nu.", CGRect(x: 34, y: 50, width: 412, height: 260), 28) }
            let f = Sky.phase(self.t), lit = Int((1 - cos(f * .pi / 180)) * 50); p.say("Lua: \(lit)% iluminada, \(f < 180 ? "crescendo" : "minguando")", 34, 500, 25, Ink.soft, max: 412); return
        }
        if self.mode == .pull { p.say("Gravidade", 34, 56, 36, bold: true); p.text("Cada corpo puxa todos os outros, pela lei de Newton. Quando dois se tocam, viram um só.\n\nCorpos na mesa: \(self.pull.bodies.count)", CGRect(x: 34, y: 96, width: 412, height: 300), 27); return }
        if self.mode == .galaxy { return }
        guard let id = self.picked else { p.say("Sistema Solar", 34, 56, 36, bold: true); p.text("Escolha um planeta para chegar perto. Uma mão gira, duas aumentam e trazem para perto.\n\nAs posições são as da data ao lado. Os tamanhos dos planetas estão aumentados, senão não daria para vê-los.", CGRect(x: 34, y: 96, width: 412, height: 420), 27); return }
        guard let q = Sky.planets.first(where: { $0.id == id }) else { p.say("Sol", 34, 56, 38, bold: true); p.text("Uma estrela com 99,8% da massa do Sistema Solar. A superfície tem 5.500 °C e o centro, 15 milhões. A luz leva 8 minutos e 20 segundos até a Terra.\n\nDiâmetro: 1.392.700 km, 109 Terras.", CGRect(x: 34, y: 96, width: 412, height: 420), 27); return }
        let sun = simd_length(Sky.place(q, self.t)), earth = simd_length(Sky.place(q, self.t) - Sky.place(Sky.planets[2], self.t)), year = pow(q.a, 1.5) * 365.25
        func big(_ v: Double) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "pt-BR"); f.maximumFractionDigits = v < 100 ? 1 : 0; return f.string(from: NSNumber(value: v)) ?? "" }
        p.say(q.name, 34, 56, 38, bold: true); p.text(q.facts, CGRect(x: 34, y: 92, width: 412, height: 200), 26)
        var rows = [("Diâmetro", "\(big(q.radius * 2)) km"), ("Dia (um giro)", abs(q.turn) > 48 ? "\(big(abs(q.turn) / 24)) dias" : "\(big(abs(q.turn))) h"), ("Ano", year > 800 ? "\(big(year / 365.25)) anos" : "\(big(year)) dias"), ("Do Sol agora", "\(big(sun * 149.6)) mi de km")]
        if q.id != "earth" { rows.append(("Da Terra agora", "\(big(earth * 149.6)) mi de km")); rows.append(("Luz até aqui", "\(big(earth * 8.317)) min")) }
        for (i, r) in rows.enumerated() { p.say(r.0, 34, 330 + CGFloat(i) * 42, 25, Ink.soft); p.say(r.1, 228, 330 + CGFloat(i) * 42, 25, .left, bold: true, max: 220) }
    }
}
