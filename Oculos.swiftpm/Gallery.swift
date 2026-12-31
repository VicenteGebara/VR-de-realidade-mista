import AVFoundation
import CoreVideo
import ImageIO
import PhotosUI
import SceneKit
import UIKit

/// Reading pictures of every kind, also those with two eyes or with depth.
enum Pictures {
    /// How a file shows itself.
    enum Kind: String, Codable, CaseIterable { case flat, pair, beside, stacked, depth, round, wide, film, spatial
        var name: String { ["flat": "Foto", "pair": "Foto espacial", "beside": "3D lado a lado", "stacked": "3D em cima e embaixo", "depth": "Com profundidade", "round": "360°", "wide": "Panorama", "film": "Vídeo", "spatial": "Vídeo espacial"][rawValue] ?? "" } }

    static func shrink(_ d: Data, _ side: Int, _ index: Int = 0) -> UIImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), index < CGImageSourceGetCount(s) else { return nil }
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(s, index, how as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// The two pictures of a spatial photo, as the iPhone and the Vision Pro keep them.
    static func eyes(_ d: Data) -> (left: Int, right: Int)? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let p = CGImageSourceCopyProperties(s, nil) as? [CFString: Any], let groups = p[kCGImagePropertyGroups] as? [[CFString: Any]] else { return nil }
        for g in groups where (g[kCGImagePropertyGroupType] as? String) == (kCGImagePropertyGroupTypeStereoPair as String) { if let l = g[kCGImagePropertyGroupImageIndexLeft] as? Int, let r = g[kCGImagePropertyGroupImageIndexRight] as? Int { return (l, r) } }
        return nil
    }

    /// How near each place is, 0 far to 1 near, from a portrait photo. Rows from the top.
    static func depth(_ d: Data, _ w: Int, _ h: Int) -> [Float]? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        for type in [kCGImageAuxiliaryDataTypeDisparity, kCGImageAuxiliaryDataTypeDepth] {
            guard let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(s, 0, type) as? [AnyHashable: Any], var data = try? AVDepthData(fromDictionaryRepresentation: info) else { continue }
            if let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let o = (p[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value, let side = CGImagePropertyOrientation(rawValue: o) { data = data.applyingExifOrientation(side) }
            let m = data.converting(toDepthDataType: kCVPixelFormatType_DisparityFloat32).depthDataMap; CVPixelBufferLockBaseAddress(m, .readOnly); defer { CVPixelBufferUnlockBaseAddress(m, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(m) else { continue }
            let mw = CVPixelBufferGetWidth(m), mh = CVPixelBufferGetHeight(m), row = CVPixelBufferGetBytesPerRow(m); var out = [Float](repeating: 0, count: w * h)
            for y in 0..<h {
                let line: Int = (y * (mh - 1) / max(1, h - 1)) * row
                for x in 0..<w { let across: Int = x * (mw - 1) / max(1, w - 1); let v: Float = base.load(fromByteOffset: line + across * 4, as: Float.self); out[y * w + x] = v.isFinite ? v : 0 }
            }
            let all = out.sorted(), lo = all[all.count / 50], hi = all[all.count * 49 / 50]; guard hi - lo > 0.01 else { return nil }
            return out.map { max(0, min(1, ($0 - lo) / (hi - lo))) }
        }
        return nil
    }

    static func kind(_ d: Data, name: String) -> Kind {
        if eyes(d) != nil { return .pair }
        guard let i = shrink(d, 256)?.cgImage else { return .flat }
        let a = Double(i.width) / Double(max(1, i.height)); if abs(a - 2) < 0.02 { return .round }
        if let k = Deep.kept(name: name) { return k == .beside ? .beside : .stacked }
        if a > 2.3 { return .wide }
        return depth(d, 8, 8) != nil ? .depth : .flat
    }
}

/// The person's own pictures and films, hung in the room.
@MainActor
final class Gallery: World, PHPickerViewControllerDelegate {
    struct Piece: Codable, Equatable { var file: String, kind: Pictures.Kind, name: String }
    static var folder: URL { let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Galeria"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    private var all: [Piece] = [], frames: [SCNNode] = [], first = 0, shown: Int?, big = SCNNode(), wall = SCNNode(), dark = SCNNode(), aimed: Int?, around = false, coming = 0, ticket = 0, sure = false
    private var player: AVPlayer?, spatial: Spatial?, ended: NSObjectProtocol?, playing = true
    private static let hold = 10

    override var boards: [(Panel, Edge)] { [(barP, .low)] }
    override var shadows: Bool { false }

    override func enter() {
        if let d = UserDefaults.standard.data(forKey: "galeria"), let a = try? JSONDecoder().decode([Piece].self, from: d) { all = a.filter { FileManager.default.fileExists(atPath: Gallery.folder.appendingPathComponent($0.file).path) } }
        [wall, big, dark].forEach(node.addChildNode); sizes = 0.4...6; pitches = 0...0
        let s = SCNSphere(radius: 45), m = Shapes.paint(Ink.hex(0x08080c)); s.firstMaterial = m; dark.geometry = s; dark.isHidden = true; dark.renderingOrder = -60; m.writesToDepthBuffer = false
        hang(); if all.isEmpty { host.toast("Escolha fotos e vídeos para montar a sua galeria.", 5) }
    }
    override func leave() { close() }
    override func pause() { player?.pause(); playing = false }
    override func recentre() { if shown == nil { hang() } else { front() } }
    private func save() { if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: "galeria") } }

    // MARK: the wall

    /// Frames in two rows, bent around the person.
    private func hang() {
        ticket += 1; let mine = ticket; frames.forEach { $0.removeFromParentNode() }; frames = []; wall.isHidden = shown != nil
        wall.simdPosition = head.origin; wall.simdOrientation = simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0)); if first >= all.count { first = max(0, (all.count - 1) / Gallery.hold * Gallery.hold) }
        for (k, i) in (first..<min(all.count, first + Gallery.hold)).enumerated() {
            let n = SCNNode(), col = k / 2, row = k % 2, cols = (min(all.count - first, Gallery.hold) + 1) / 2, a = (Float(col) - Float(cols - 1) / 2) * 0.36, r: Float = 1.7
            n.simdPosition = V3(sin(a) * r, row == 0 ? 0.27 : -0.27, -cos(a) * r); n.simdOrientation = simd_quatf(angle: -a, axis: V3(0, 1, 0)); wall.addChildNode(n); frames.append(n)
            frame(n, nil, 0.52, 0.42); let p = all[i], u = Gallery.folder.appendingPathComponent(p.file)
            Task { @MainActor [weak self] in
                let i = await Task.detached(priority: .utility) { () -> UIImage? in
                    if p.kind == .film || p.kind == .spatial { let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 512, height: 512); return (try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))).map { UIImage(cgImage: $0.image) } }
                    return (try? Data(contentsOf: u)).flatMap { Pictures.shrink($0, 512) }
                }.value
                guard let self, mine == ticket, let i else { return }
                let s = i.size, k = Float(min(0.52 / s.width, 0.42 / s.height)); n.childNodes.forEach { $0.removeFromParentNode() }; frame(n, i, Float(s.width) * k, Float(s.height) * k)
                if p.kind != .flat { let w = words(p.kind.name, 0.032, Ink.hex(0x5fe3f2), bold: true); w.simdPosition = V3(0, -Float(s.height) * k / 2 - 0.035, 0.01); n.addChildNode(w) }
            }
        }
    }
    private func frame(_ n: SCNNode, _ i: UIImage?, _ w: Float, _ h: Float) {
        let b = SCNBox(width: CGFloat(w + 0.03), height: CGFloat(h + 0.03), length: 0.018, chamferRadius: 0.006); b.chamferSegmentCount = 4; b.firstMaterial = Shapes.real(Ink.hex(0x2a2320), rough: 0.35, clear: 0.7); let f = SCNNode(geometry: b); f.simdPosition.z = -0.0105; n.addChildNode(f)
        let p = SCNPlane(width: CGFloat(w), height: CGFloat(h)), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = i ?? Ink.hex(0x1a1a20); m.diffuse.mipFilter = .linear; p.firstMaterial = m; let q = SCNNode(geometry: p); q.simdPosition.z = 0.001; n.addChildNode(q)
    }

    // MARK: one of them, large

    private func close() {
        player?.pause(); player = nil; spatial = nil; if let e = ended { NotificationCenter.default.removeObserver(e) }; ended = nil
        big.childNodes.forEach { $0.removeFromParentNode() }; shown = nil; around = false; sure = false; dark.isHidden = true; wall.isHidden = false
    }
    private func front() { big.simdOrientation = simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0)); big.simdPosition = around ? head.origin : head.origin + big.simdOrientation.act(V3(0, 0, -1.9)); big.simdScale = V3(repeating: around ? 1 : size) }

    private func open(_ i: Int) {
        guard all.indices.contains(i) else { return }
        close(); shown = i; size = 1; wall.isHidden = true; let p = all[i], u = Gallery.folder.appendingPathComponent(p.file); ticket += 1; let mine = ticket; around = p.kind == .round; dark.isHidden = !(around); front(); host.dirty()
        if p.kind == .film || p.kind == .spatial { film(u, p.kind); return }
        Task { @MainActor [weak self] in
            let got = await Task.detached(priority: .userInitiated) { () -> (UIImage?, UIImage?, [Float]?) in
                guard let d = try? Data(contentsOf: u) else { return (nil, nil, nil) }
                if p.kind == .pair, let e = Pictures.eyes(d) { return (Pictures.shrink(d, 3072, e.left), Pictures.shrink(d, 3072, e.right), nil) }
                return (Pictures.shrink(d, 4096), nil, p.kind == .depth ? Pictures.depth(d, 97, 97) : nil)
            }.value
            guard let self, mine == ticket, let a = got.0 else { return }
            put(p.kind, a, got.1, got.2, a.size)
        }
    }

    private func plate(_ g: SCNGeometry, _ what: Any?, _ mask: Int) { let m = SCNMaterial(); m.lightingModel = .constant; m.isDoubleSided = true; m.diffuse.contents = what; m.diffuse.mipFilter = .linear; g.firstMaterial = m; let n = SCNNode(geometry: g); n.categoryBitMask = mask; big.addChildNode(n) }

    private func put(_ k: Pictures.Kind, _ a: Any?, _ b: Any?, _ deep: [Float]?, _ s: CGSize) {
        func fit(_ aspect: Float) -> (Float, Float) { let h = min(1.1, 1.7 / aspect); return (h * aspect, h) }
        let aspect = Float(s.width / max(1, s.height)), whole: ClosedRange<Float> = 0...1, one: ClosedRange<Float> = 0...0.5, two: ClosedRange<Float> = 0.5...1
        switch k {
        case .pair, .spatial: let (w, h) = fit(aspect); plate(Shapes.sheet(w, h, z: 0, u: whole, v: whole), a, Film.left); plate(Shapes.sheet(w, h, z: 0, u: whole, v: whole), b ?? a, Film.rightEye)
        case .beside: let (w, h) = fit(aspect > 2.6 ? aspect / 2 : aspect); plate(Shapes.sheet(w, h, z: 0, u: one, v: whole), a, Film.left); plate(Shapes.sheet(w, h, z: 0, u: two, v: whole), a, Film.rightEye)
        case .stacked: let (w, h) = fit(aspect < 1.2 ? aspect * 2 : aspect); plate(Shapes.sheet(w, h, z: 0, u: whole, v: one), a, Film.left); plate(Shapes.sheet(w, h, z: 0, u: whole, v: two), a, Film.rightEye)
        case .round: plate(Shapes.dome(degrees: 360, u: whole, v: whole, radius: 30), a, 1)
        case .wide:
            // Bent around, as it was taken.
            let r: Float = 1.9, span = min(2 * Float.pi, 1.15 * aspect * 0.55), h = r * span / aspect, n = 72; var v: [V3] = [], uv: [CGPoint] = [], idx: [Int32] = []
            for i in 0...n { let t = Float(i) / Float(n), x = (t - 0.5) * span; for y in [Float(0), 1] { v.append(V3(sin(x) * r, (0.5 - y) * h, r - cos(x) * r)); uv.append(CGPoint(x: CGFloat(t), y: CGFloat(y))) } }
            for i in 0..<Int32(n) { let q = i * 2; idx += [q, q + 1, q + 2, q + 2, q + 1, q + 3] }; plate(Shapes.mesh(v, uv: uv, idx), a, 1)
        case .depth:
            guard let deep, deep.count == 97 * 97 else { let (w, h) = fit(aspect); plate(Shapes.sheet(w, h, z: 0, u: whole, v: whole), a, 1); return }
            let (w, h) = fit(aspect), n = 96; var v: [V3] = [], uv: [CGPoint] = [], idx: [Int32] = []
            for y in 0...n { for x in 0...n { let fx = Float(x) / Float(n), fy = Float(y) / Float(n), z = deep[y * 97 + x] * 0.30, k = 1 - z * 0.42; v.append(V3((fx - 0.5) * w * k, (0.5 - fy) * h * k, z)); uv.append(CGPoint(x: CGFloat(fx), y: CGFloat(fy))) } }
            for y in 0..<n { for x in 0..<n { let q = Int32(y * 97 + x), r = q + 97; idx += [q, r, q + 1, q + 1, r, r + 1] } }; plate(Shapes.mesh(v, uv: uv, idx), a, 1)
        default: let (w, h) = fit(aspect); plate(Shapes.sheet(w, h, z: 0, u: whole, v: whole), a, 1)
        }
    }

    private func film(_ u: URL, _ k: Pictures.Kind) {
        let mine = ticket; playing = true; try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback); try? AVAudioSession.sharedInstance().setActive(true)
        Task { @MainActor [weak self] in
            let a = AVURLAsset(url: u); var size = CGSize(width: 16, height: 9)
            if let t = try? await a.loadTracks(withMediaType: .video).first, let s = try? await t.load(.naturalSize), let m = try? await t.load(.preferredTransform) { let r = CGRect(origin: .zero, size: s).applying(m); size = CGSize(width: abs(r.width), height: abs(r.height)) }
            guard let self, mine == ticket else { return }
            let item = AVPlayerItem(asset: a), p = AVPlayer(playerItem: item); player = p
            if k == .spatial, #available(iOS 17.2, *), let s = Spatial(p) { spatial = s; put(.spatial, UIColor.black, UIColor.black, nil, size) } else { put(.flat, p, nil, nil, size) }
            ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak p] _ in p?.seek(to: .zero); p?.play() }
            p.play(); host.dirty()
        }
    }

    /// Whether a film was taken with two lenses.
    private static func twoEyes(_ u: URL) async -> Bool {
        guard let t = try? await AVURLAsset(url: u).loadTracks(withMediaCharacteristic: .containsStereoMultiviewVideo) else { return false }; return !t.isEmpty
    }

    override func step(_ dt: Float) {
        if let s = spatial, let (l, r) = s.pictures() { let m = big.childNodes; if m.count > 1 { m[0].geometry?.firstMaterial?.diffuse.contents = l; m[1].geometry?.firstMaterial?.diffuse.contents = r } }
        if around { big.simdPosition = head.origin }; dark.simdPosition = head.origin
        for (i, n) in frames.enumerated() { let to: Float = i == aimed ? 1.08 : 1; n.simdScale = mix3(n.simdScale, V3(repeating: to), 1 - exp(-dt * 12)) }
    }

    // MARK: hands

    private func find(_ from: V3, _ d: V3) -> Int? {
        guard shown == nil else { return nil }
        for (i, n) in frames.enumerated() { let m = n.simdWorldTransform.inverse, o = m.point(from), v = m.direction(d); guard abs(v.z) > 1e-4 else { continue }; let t = -o.z / v.z, p = o + v * t; if t > 0, abs(p.x) < 0.28, abs(p.y) < 0.24 { return i } }
        return nil
    }
    override func hover(_ from: V3, _ d: V3?) -> String? { aimed = d.flatMap { find(from, $0) }; return aimed.map { "f\($0)" } }
    override func press(_ from: V3, _ g: Grip) -> Bool { _ = super.press(from, g); if let i = find(from, g.line) { open(first + i); return false }; return shown != nil }
    override func drag(_ from: V3, _ g: Grip, _ dt: Float) {
        let was = (stand.simdPosition, yaw, size); stand.simdPosition = big.simdPosition; super.drag(from, g, dt)
        if around { big.simdOrientation = simd_quatf(angle: yaw - was.1, axis: V3(0, 1, 0)) * big.simdOrientation; size = 1 } else {
            if g.other != nil { big.simdPosition = stand.simdPosition } else { let far = simd_distance(big.simdPosition, from); let yawNow = yawOf(big.simdPosition - from) - (yaw - was.1) * -0.35; let y = big.simdPosition.y; big.simdPosition = V3(from.x, y, from.z) + V3(-sin(yawNow), 0, -cos(yawNow)) * far; big.simdOrientation = facing(from: big.simdPosition, to: V3(from.x, y, from.z)) }
            big.simdScale = V3(repeating: size)
        }
    }

    // MARK: choosing files

    private func choose() {
        var c = PHPickerConfiguration(); c.filter = .any(of: [.images, .videos]); c.selectionLimit = 30; c.preferredAssetRepresentationMode = .current
        let p = PHPickerViewController(configuration: c); p.delegate = self; host.owner?.present(p, animated: true)
    }
    func picker(_ p: PHPickerViewController, didFinishPicking r: [PHPickerResult]) {
        p.dismiss(animated: true); guard !r.isEmpty else { return }
        coming += r.count; host.toast("Guardando \(r.count) na galeria…", 5); host.dirty()
        for x in r {
            let q = x.itemProvider, video = q.hasItemConformingToTypeIdentifier("public.movie"), name = q.suggestedName ?? "Foto"
            q.loadFileRepresentation(forTypeIdentifier: video ? "public.movie" : "public.image") { u, _ in
                // The file goes away when this ends, so it is copied here.
                var to: URL?
                if let u { let t = Gallery.place(u.pathExtension); if (try? FileManager.default.copyItem(at: u, to: t)) != nil { to = t } }
                let file = to
                Task { @MainActor [weak self] in
                    var kind = Pictures.Kind.flat
                    if let f = file { if video { kind = await Gallery.twoEyes(f) ? .spatial : .film } else { kind = await Task.detached { (try? Data(contentsOf: f)).map { Pictures.kind($0, name: name) } ?? .flat }.value } }
                    self?.arrived(file, kind, name)
                }
            }
        }
    }
    nonisolated private static func place(_ type: String) -> URL { let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Galeria"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d.appendingPathComponent(UUID().uuidString + "." + (type.isEmpty ? "dat" : type)) }
    private func arrived(_ f: URL?, _ k: Pictures.Kind, _ name: String) {
        coming -= 1; if let f { all.append(Piece(file: f.lastPathComponent, kind: k, name: name)); save() }
        if coming == 0 { if shown == nil { first = max(0, (all.count - 1) / Gallery.hold * Gallery.hold); hang() }; host.toast("Galeria pronta.", 2) }; host.dirty()
    }

    private func remove() {
        guard let i = shown else { return }
        guard sure else { sure = true; host.toast("Tire só da galeria do Óculos, a foto continua no app Fotos. Escolha de novo para tirar.", 5); host.dirty(); return }
        try? FileManager.default.removeItem(at: Gallery.folder.appendingPathComponent(all[i].file)); all.remove(at: i); save(); close(); hang(); host.dirty()
    }

    private func turnKind() {
        guard let i = shown, all[i].kind != .film, all[i].kind != .spatial, all[i].kind != .pair else { return }
        let o: [Pictures.Kind] = [.flat, .depth, .beside, .stacked, .round, .wide]; all[i].kind = o[((o.firstIndex(of: all[i].kind) ?? 0) + 1) % o.count]; save(); open(i)
    }

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("proxim|seguinte|outra"), let i = shown { open((i + 1) % all.count); return "Próxima." }; if has("anterior"), let i = shown { open((i + all.count - 1) % all.count); return "Anterior." }
        if has("escolh|adicion|coloc"), has("foto|video") { choose(); return "Escolha as fotos." }; if has("todas|galeria|volt"), shown != nil { close(); hang(); host.dirty(); return "Galeria." }
        return nil
    }

    private lazy var barP = Panel(CGSize(width: 1100, height: 200), width: 1.1) { [unowned self] p in
        if let i = self.shown, self.all.indices.contains(i) {
            let q = self.all[i], film = q.kind == .film || q.kind == .spatial
            p.say(q.name, 40, 50, 32, bold: true, max: 700); p.say("\(i + 1) de \(self.all.count)", 1000, 50, 26, .centre, Ink.soft); p.say([.pair, .beside, .stacked, .spatial].contains(q.kind) && !self.stereo ? "O 3D aparece com o visor" : "", 760, 86, 21, Ink.soft)
            p.pill("all", "Galeria", CGRect(x: 30, y: 106, width: 190, height: 76), on: true, px: 27) { self.close(); self.hang() }
            p.pill("prev", "", CGRect(x: 232, y: 106, width: 90, height: 76), icon: "chevron.left", px: 30) { self.open((i + self.all.count - 1) % self.all.count) }; p.pill("next", "", CGRect(x: 334, y: 106, width: 90, height: 76), icon: "chevron.right", px: 30) { self.open((i + 1) % self.all.count) }
            if film { p.pill("play", self.playing ? "Pausar" : "Tocar", CGRect(x: 436, y: 106, width: 330, height: 76), icon: self.playing ? "pause.fill" : "play.fill", px: 27) { self.playing.toggle(); if self.playing { self.player?.play() } else { self.player?.pause() } } } else { p.pill("kind", q.kind.name, CGRect(x: 436, y: 106, width: 330, height: 76), icon: "view.3d", px: 26) { self.turnKind() } }
            p.pill("dark", "Escuro", CGRect(x: 778, y: 106, width: 150, height: 76), on: !self.dark.isHidden, px: 26) { if !self.around { self.dark.isHidden.toggle() } }; p.pill("bin", self.sure ? "Tirar?" : "", CGRect(x: 940, y: 106, width: 130, height: 76), on: self.sure, icon: self.sure ? nil : "trash.fill", px: 28) { self.remove() }; return
        }
        p.say("Galeria", 40, 52, 36, bold: true); p.say(self.coming > 0 ? "Guardando \(self.coming)…" : self.all.isEmpty ? "Fotos espaciais do iPhone, retratos com profundidade, 360°, panoramas e vídeos" : "\(self.all.count) fotos e vídeos. Escolha um para ver grande.", 210, 54, 26, Ink.soft, max: 860)
        p.pill("add", "Escolher das minhas Fotos", CGRect(x: 30, y: 100, width: 560, height: 80), on: true, icon: "plus", px: 29) { self.choose() }
        if self.all.count > Gallery.hold { p.pill("prev", "", CGRect(x: 610, y: 100, width: 220, height: 80), icon: "chevron.left", px: 30) { self.first = self.first == 0 ? (self.all.count - 1) / Gallery.hold * Gallery.hold : self.first - Gallery.hold; self.hang() }; p.pill("next", "", CGRect(x: 850, y: 100, width: 220, height: 80), icon: "chevron.right", px: 30) { self.first = self.first + Gallery.hold < self.all.count ? self.first + Gallery.hold : 0; self.hang() } }
    }
}

/// Takes the two pictures out of a film made with two lenses.
@MainActor
final class Spatial {
    private let output: AnyObject, player: AVPlayer, device = MTLCreateSystemDefaultDevice()
    private var cache: CVMetalTextureCache?, kept: [CVMetalTexture] = []

    @available(iOS 17.2, *)
    init?(_ p: AVPlayer) {
        let s = AVVideoOutputSpecification(tagCollections: [.stereoscopicForVideoOutput()])
        if #available(iOS 18.0, *) { s.defaultOutputSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true] }
        let o = AVPlayerVideoOutput(specification: s); p.videoOutput = o; output = o; player = p
        guard let device else { return nil }
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache); if cache == nil { return nil }
    }

    func pictures() -> (MTLTexture, MTLTexture)? {
        guard #available(iOS 17.2, *), let o = output as? AVPlayerVideoOutput, let got = o.taggedBuffers(forHostTime: CMClockGetTime(CMClockGetHostTimeClock())) else { return nil }
        var l: MTLTexture?, r: MTLTexture?, hold: [CVMetalTexture] = []
        for b in got.taggedBufferGroup {
            guard case .pixelBuffer(let p) = b.buffer, let cache else { continue }
            var t: CVMetalTexture?; CVMetalTextureCacheCreateTextureFromImage(nil, cache, p, nil, .bgra8Unorm_srgb, CVPixelBufferGetWidth(p), CVPixelBufferGetHeight(p), 0, &t)
            guard let t, let m = CVMetalTextureGetTexture(t) else { continue }
            hold.append(t); if b.tags.contains(.stereoView(.leftEye)) { l = m } else if b.tags.contains(.stereoView(.rightEye)) { r = m }
        }
        guard let l, let r else { return nil }
        kept = hold; return (l, r)
    }
}
