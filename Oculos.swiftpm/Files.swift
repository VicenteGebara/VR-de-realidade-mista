import AVFoundation
import ModelIO
import PDFKit
import SceneKit
import SceneKit.ModelIO
import UIKit
import UniformTypeIdentifiers
import simd

/// The files kept by the app: see, bring in, send out, name and delete. 3D models stand in the room.
@MainActor
final class Drawer: World {
    private final class Choice: NSObject, UIDocumentPickerDelegate { var got: @MainActor ([URL]) -> Void = { _ in }; func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { got(urls) } }
    private let choice = Choice()
    struct Item { let url: URL, folder: Bool, size: Int, date: Date }
    static var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL }
    private var place = Drawer.root, items: [Item] = [], page = 0, chosen: URL?, sure = false, seen: URL?, words_ = "", wordPage = 0, book: PDFDocument?, leaf = 0, player: AVPlayer?, playing = false, busy = false, ticket = 0
    private let show = SCNNode()
    private static let hold = 8

    override var boards: [(Panel, Edge)] { [(listP, stereo || viewP.away ? .centre : .left), (viewP, .right)] }
    override func enter() { home = (stereo ? -0.6 : -0.12, -0.05, 1.3); turner.addChildNode(show); viewP.away = true; pitches = -1.4...1.4; read(); putStand() }
    override func leave() { close() }
    override func pause() { player?.pause(); playing = false }

    private func read() {
        let k: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], all = (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: Array(k), options: .skipsHiddenFiles)) ?? []
        items = all.map { u in let v = try? u.resourceValues(forKeys: k); return Item(url: u.standardizedFileURL, folder: v?.isDirectory ?? false, size: v?.fileSize ?? 0, date: v?.contentModificationDate ?? Date()) }
        items.sort { a, b in a.folder != b.folder ? a.folder : a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending }
        if page * Drawer.hold >= items.count { page = 0 }; if let c = chosen, !items.contains(where: { $0.url == c }) { chosen = nil }; sure = false; host.dirty()
    }

    static func icon(_ u: URL, _ folder: Bool) -> String {
        if folder { return "folder.fill" }; switch kind(u) { case .image: return "photo.fill"; case .film: return "film.fill"; case .sound: return "waveform"; case .book: return "doc.richtext.fill"; case .model: return "cube.fill"; case .text: return "doc.text.fill"; case .other: return "doc.fill" }
    }
    enum Kind { case image, film, sound, book, model, text, other }
    static func kind(_ u: URL) -> Kind {
        let e = u.pathExtension.lowercased(); if ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply", "scn", "dae", "abc"].contains(e) { return .model }; if e == "pdf" { return .book }; if ["js", "txt", "md", "json", "csv", "swift", "py", "html", "xml", "log"].contains(e) { return .text }
        guard let t = UTType(filenameExtension: e) else { return .other }
        return t.conforms(to: .image) ? .image : t.conforms(to: .movie) ? .film : t.conforms(to: .audio) ? .sound : t.conforms(to: .text) ? .text : .other
    }
    private static func big(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    // MARK: seeing

    private func close() { ticket += 1; player?.pause(); player = nil; playing = false; book = nil; words_ = ""; seen = nil; busy = false; show.childNodes.forEach { $0.removeFromParentNode() }; viewP.away = true; host.dirty() }

    private func see(_ u: URL) {
        close(); seen = u; let mine = ticket; size = 1; yaw = 0; pitch = 0; putStand()
        switch Drawer.kind(u) {
        case .image:
            busy = true; Task { @MainActor [weak self] in let i = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: u)).flatMap { Pictures.shrink($0, 3072) } }.value; guard let self, mine == ticket else { return }; busy = false; if let i { board(i, i.size) } else { host.toast("Não consegui abrir esta imagem.", 3) }; host.dirty() }
        case .film:
            Task { @MainActor [weak self] in
                let a = AVURLAsset(url: u); var s = CGSize(width: 16, height: 9); if let t = try? await a.loadTracks(withMediaType: .video).first, let n = try? await t.load(.naturalSize), let m = try? await t.load(.preferredTransform) { let r = CGRect(origin: .zero, size: n).applying(m); s = CGSize(width: abs(r.width), height: abs(r.height)) }
                guard let self, mine == ticket else { return }; let p = AVPlayer(url: u); player = p; board(p, s); p.play(); playing = true; viewP.away = false; host.dirty()
            }
        case .sound: let p = AVPlayer(url: u); player = p; p.play(); playing = true; viewP.away = false
        case .book: if let b = PDFDocument(url: u), b.pageCount > 0 { book = b; leaf = 0; turnLeaf(0); viewP.away = false } else { host.toast("Não consegui abrir este PDF.", 3) }
        case .text: if let d = try? Data(contentsOf: u) { words_ = String(String(decoding: d, as: UTF8.self).prefix(200_000)); wordPage = 0; viewP.away = false }
        case .model:
            busy = true; Task { @MainActor [weak self] in
                let s = await Task.detached(priority: .userInitiated) { Box(Drawer.model(u)) }.value.scene; guard let self, mine == ticket else { return }; busy = false
                guard let s else { host.toast("Não consegui abrir este modelo.", 3); return }
                let n = SCNNode(); s.rootNode.childNodes.forEach(n.addChildNode); let (a, b) = n.boundingBox, lo = V3(a), hi = V3(b), d = hi - lo, k = 0.55 / max(1e-5, max(d.x, max(d.y, d.z))); n.simdScale = V3(repeating: k); n.simdPosition = (lo + hi) * (-0.5 * k); show.addChildNode(n)
                n.enumerateChildNodes { q, _ in q.animationKeys.forEach { q.animationPlayer(forKey: $0)?.play() } }; viewP.away = false; host.dirty()
            }
        case .other: host.toast("Este tipo de arquivo não abre aqui. Dá para mandar para outro app.", 4)
        }
        host.dirty()
    }
    nonisolated private static func model(_ u: URL) -> SCNScene? {
        if ["stl", "ply", "abc"].contains(u.pathExtension.lowercased()) {
            let a = MDLAsset(url: u); guard a.count > 0 else { return nil }; let s = SCNScene(mdlAsset: a)
            s.rootNode.enumerateChildNodes { n, _ in if let g = n.geometry { let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = UIColor(white: 0.75, alpha: 1); m.roughness.contents = 0.4; m.isDoubleSided = true; g.materials = [m] } }; return s
        }
        return try? SCNScene(url: u)
    }
    private struct Box: @unchecked Sendable { let scene: SCNScene?; init(_ s: SCNScene?) { scene = s } }

    private func board(_ what: Any, _ s: CGSize) { show.childNodes.forEach { $0.removeFromParentNode() }; let k = min(1.0 / s.width, 0.75 / s.height), g = SCNPlane(width: s.width * k, height: s.height * k), m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = what; m.diffuse.mipFilter = .linear; m.isDoubleSided = true; g.firstMaterial = m; show.addChildNode(SCNNode(geometry: g)) }
    private func turnLeaf(_ by: Int) { guard let b = book else { return }; leaf = max(0, min(b.pageCount - 1, leaf + by)); if let p = b.page(at: leaf) { let r = p.bounds(for: .cropBox), k = 1800 / max(r.width, r.height), i = p.thumbnail(of: CGSize(width: r.width * k, height: r.height * k), for: .cropBox); board(i, i.size) }; host.dirty() }

    // MARK: bringing in and sending out

    private func bring() { let p = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true); p.allowsMultipleSelection = true; choice.got = { [weak self] in self?.take($0) }; p.delegate = choice; host.owner?.present(p, animated: true) }
    private func take(_ urls: [URL]) {
        var n = 0; for u in urls { if (try? FileManager.default.copyItem(at: u, to: free(u.lastPathComponent))) != nil { n += 1 } }; read(); host.toast(n == urls.count ? "\(n) arquivos trazidos." : "\(n) de \(urls.count) arquivos trazidos.", 3)
    }
    private func free(_ name: String) -> URL { var t = place.appendingPathComponent(name), i = 2; let b = (name as NSString).deletingPathExtension, e = (name as NSString).pathExtension; while FileManager.default.fileExists(atPath: t.path) { t = place.appendingPathComponent("\(b) \(i)" + (e.isEmpty ? "" : "." + e)); i += 1 }; return t }
    private func share(_ u: URL) { let s = UIActivityViewController(activityItems: [u], applicationActivities: nil); if let v = host.owner?.view { s.popoverPresentationController?.sourceView = v; s.popoverPresentationController?.sourceRect = CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1) }; host.owner?.present(s, animated: true) }
    private static func clean(_ t: String) -> String { t.components(separatedBy: CharacterSet(charactersIn: "/\\:\n")).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
    private func rename(_ u: URL) { host.hear("Diga o novo nome.") { [weak self] t in guard let self else { return }; let n = Drawer.clean(t), e = u.pathExtension; guard !n.isEmpty else { return }; let to = free(n + (e.isEmpty ? "" : "." + e)); if (try? FileManager.default.moveItem(at: u, to: to)) != nil { if seen == u { seen = to }; chosen = to.standardizedFileURL } else { host.toast("Não consegui mudar o nome.", 3) }; read() } }
    private func folder() { host.hear("Diga o nome da pasta.") { [weak self] t in guard let self else { return }; let n = Drawer.clean(t); if !n.isEmpty { try? FileManager.default.createDirectory(at: free(n), withIntermediateDirectories: false) }; read() } }
    /// The folders of the other apps stay, or those apps would lose their things.
    private func fixed(_ u: URL) -> Bool { place == Drawer.root && ["Galeria", "Projetos"].contains(u.lastPathComponent) }
    private func erase(_ u: URL) { guard sure else { sure = true; host.dirty(); return }; if seen == u { close() }; if (try? FileManager.default.removeItem(at: u)) == nil { host.toast("Não consegui apagar.", 3) }; chosen = nil; read() }

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("traz|import|adicion"), has("arquivo") { bring(); return "Escolha os arquivos." }; if has("nova pasta|criar pasta|crie .*pasta") { folder(); return "Nome da pasta?" }; if has("proxima pagina"), book != nil { turnLeaf(1); return "Página \(leaf + 1)" }; if has("pagina anterior"), book != nil { turnLeaf(-1); return "Página \(leaf + 1)" }
        if has("^abr"), let i = items.first(where: { let n = BodyModel.plain($0.url.deletingPathExtension().lastPathComponent); return n.count > 2 && t.contains(n) }) { choose(i); if !i.folder { see(i.url) }; return "Abrindo." }
        return nil
    }
    private func choose(_ i: Item) { sure = false; if i.folder { place = i.url; chosen = nil; page = 0; read() } else { chosen = i.url }; host.dirty() }

    private lazy var listP = Panel(CGSize(width: 1000, height: 900), width: 0.95, radius: 48) { [unowned self] p in
        let home = self.place.path == Drawer.root.path; p.say(home ? "Arquivos" : self.place.lastPathComponent, home ? 40 : 130, 54, 38, bold: true, max: 420)
        if !home { p.pill("up", "", CGRect(x: 30, y: 20, width: 84, height: 68), icon: "chevron.left", px: 30) { self.place = self.place.deletingLastPathComponent().standardizedFileURL; self.chosen = nil; self.page = 0; self.read() } }
        p.pill("bring", "Trazer", CGRect(x: 580, y: 20, width: 190, height: 68), on: true, icon: "square.and.arrow.down", px: 26) { self.bring() }; p.pill("new", "Pasta", CGRect(x: 780, y: 20, width: 190, height: 68), icon: "folder.badge.plus", px: 26) { self.folder() }
        if self.items.isEmpty { p.text("Nada aqui ainda. Traga fotos, PDFs, músicas, vídeos ou modelos 3D (USDZ, OBJ, STL) do iPad, do iCloud ou de um pendrive.", CGRect(x: 80, y: 340, width: 840, height: 200), 30, Ink.soft) }
        for (k, i) in self.items.dropFirst(self.page * Drawer.hold).prefix(Drawer.hold).enumerated() {
            let r = CGRect(x: 30, y: 106 + CGFloat(k) * 76, width: 940, height: 68), on = self.chosen == i.url, hot = p.area("i\(k)", r) { self.choose(i) }; p.fill(r, on ? Ink.hex(0x3a3050) : hot ? Ink.hot : Ink.button, 22)
            if i.folder, !self.fixed(i.url) { p.pill("o\(k)", "", CGRect(x: 876, y: r.minY + 6, width: 84, height: 56), on: on, icon: "ellipsis", px: 26) { self.sure = false; self.chosen = on ? nil : i.url } }
            p.icon(Drawer.icon(i.url, i.folder), 74, r.midY, 32, Ink.lilac); p.say(i.url.lastPathComponent, 118, r.midY, 27, .left, bold: true, max: 620); p.say(i.folder ? "" : Drawer.big(i.size), 860, r.midY, 23, .centre, Ink.soft, max: 180)
        }
        let pages = max(1, (self.items.count + Drawer.hold - 1) / Drawer.hold); if pages > 1 { p.pill("pp", "", CGRect(x: 370, y: 722, width: 90, height: 56), icon: "chevron.left", px: 26) { self.page = (self.page + pages - 1) % pages }; p.say("\(self.page + 1) de \(pages)", 510, 750, 25, .centre, Ink.soft); p.pill("pn", "", CGRect(x: 560, y: 722, width: 90, height: 56), icon: "chevron.right", px: 26) { self.page = (self.page + 1) % pages } }
        guard let c = self.chosen else { p.say("Escolha um arquivo para ver, enviar, mudar o nome ou apagar.", 500, 836, 25, .centre, Ink.soft, max: 920); return }
        p.pill("see", self.busy ? "Abrindo…" : c.hasDirectoryPath ? "Abrir" : "Ver", CGRect(x: 30, y: 798, width: 220, height: 76), on: true, icon: "eye.fill", px: 26) { if let i = self.items.first(where: { $0.url == c }), i.folder { self.choose(i) } else { self.see(c) } }; p.pill("send", "Enviar", CGRect(x: 262, y: 798, width: 220, height: 76), icon: "square.and.arrow.up", px: 26) { self.share(c) }
        p.pill("name", "Nome", CGRect(x: 494, y: 798, width: 220, height: 76), icon: "pencil", px: 26) { self.rename(c) }; p.pill("bin", self.sure ? "Apagar mesmo?" : "Apagar", CGRect(x: 726, y: 798, width: 244, height: 76), on: self.sure, icon: self.sure ? nil : "trash.fill", px: 26) { self.erase(c) }
    }

    private lazy var viewP = Panel(CGSize(width: 620, height: 700), width: 0.6, radius: 40) { [unowned self] p in
        p.say(self.seen?.lastPathComponent ?? "", 34, 50, 27, bold: true, max: 460); p.pill("x", "", CGRect(x: 520, y: 18, width: 74, height: 62), icon: "xmark", px: 26) { self.close() }
        if !self.words_.isEmpty {
            // Whole lines, cut where they are too long, so that the pages are always the same.
            var l: [String] = []; for s in self.words_.components(separatedBy: "\n") { var c = Substring(s); repeat { l.append(String(c.prefix(46))); c = c.dropFirst(46) } while !c.isEmpty; if l.count > 4000 { break } }
            let hold = 19, pages = max(1, (l.count + hold - 1) / hold), f = UIFont.monospacedSystemFont(ofSize: 20, weight: .regular); self.wordPage = max(0, min(pages - 1, self.wordPage))
            for (i, s) in l.dropFirst(self.wordPage * hold).prefix(hold).enumerated() { (s as NSString).draw(at: CGPoint(x: 30, y: 96 + CGFloat(i) * 27), withAttributes: [.font: f, .foregroundColor: Ink.text]) }
            p.pill("wb", "", CGRect(x: 30, y: 622, width: 170, height: 60), icon: "chevron.up", px: 26) { self.wordPage -= 1 }; p.say("\(self.wordPage + 1) de \(pages)", 310, 652, 25, .centre, Ink.soft); p.pill("wn", "", CGRect(x: 420, y: 622, width: 170, height: 60), icon: "chevron.down", px: 26) { self.wordPage += 1 }; return
        }
        if let b = self.book { p.text("Uma mão move a página, duas aumentam.", CGRect(x: 34, y: 110, width: 550, height: 90), 26, Ink.soft); p.pill("lb", "", CGRect(x: 30, y: 230, width: 170, height: 80), icon: "chevron.left", px: 30) { self.turnLeaf(-1) }; p.say("\(self.leaf + 1) de \(b.pageCount)", 310, 270, 30, .centre, bold: true); p.pill("ln", "", CGRect(x: 420, y: 230, width: 170, height: 80), icon: "chevron.right", px: 30) { self.turnLeaf(1) }; return }
        if self.player != nil { p.pill("pl", self.playing ? "Pausar" : "Tocar", CGRect(x: 30, y: 120, width: 560, height: 90), on: true, icon: self.playing ? "pause.fill" : "play.fill", px: 30) { self.playing.toggle(); if self.playing { if let i = self.player?.currentItem, i.duration.isNumeric, i.currentTime() >= i.duration { self.player?.seek(to: .zero) }; self.player?.play() } else { self.player?.pause() } }; return }
        p.text("Uma mão gira o modelo, duas aumentam e trazem para perto.", CGRect(x: 34, y: 110, width: 550, height: 120), 26, Ink.soft); p.pill("big", "Tamanho original", CGRect(x: 30, y: 250, width: 560, height: 76), px: 27) { if let n = self.show.childNodes.first, n.simdScale.x > 0 { self.size = max(0.02, min(40, 1 / n.simdScale.x)); self.turn() } }
    }
}
