import SceneKit
import UIKit

/// Pictures that go all the way round, from Wikimedia Commons, each with its author and licence.
struct Panorama: Codable, Equatable, Sendable {
    var title: String, picture: String, small: String, author: String, licence: String, page: String

    private struct Answer: Decodable {
        struct Query: Decodable { let pages: [String: Page]? }
        struct Page: Decodable { let title: String; let index: Int?; let imageinfo: [Info]? }
        struct Info: Decodable {
            let width: Int, height: Int, url: String, thumburl: String?, descriptionurl: String?, extmetadata: [String: Value]?
            enum Keys: String, CodingKey { case width, height, url, thumburl, descriptionurl, extmetadata }
            // An empty list comes instead of an empty table when nothing is known about a picture.
            init(from d: Decoder) throws {
                let c = try d.container(keyedBy: Keys.self); width = (try? c.decode(Int.self, forKey: .width)) ?? 0; height = (try? c.decode(Int.self, forKey: .height)) ?? 0
                url = (try? c.decode(String.self, forKey: .url)) ?? ""; thumburl = try? c.decode(String.self, forKey: .thumburl); descriptionurl = try? c.decode(String.self, forKey: .descriptionurl); extmetadata = try? c.decode([String: Value].self, forKey: .extmetadata)
            }
        }
        struct Value: Decodable { let text: String
            enum Keys: String, CodingKey { case value }
            init(from d: Decoder) throws { let c = try d.container(keyedBy: Keys.self); text = (try? c.decode(String.self, forKey: .value)) ?? "" }
        }
        let query: Query?
    }

    static func ask(_ words: String, _ more: String) -> URL? {
        var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")
        c?.queryItems = [("action", "query"), ("format", "json"), ("generator", "search"), ("gsrsearch", "\(words) \(more) filetype:bitmap"), ("gsrnamespace", "6"), ("gsrlimit", "50"), ("prop", "imageinfo"), ("iiprop", "url|size|extmetadata"),
                         ("iiurlwidth", "3840"), ("iiextmetadatafilter", "LicenseShortName|Artist")].map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }

    /// Only whole balls: exactly twice as wide as high, and sharp enough.
    static func read(_ d: Data) -> [Panorama] {
        guard let a = try? JSONDecoder().decode(Answer.self, from: d), let pages = a.query?.pages else { return [] }
        return pages.values.sorted { ($0.index ?? 999) < ($1.index ?? 999) }.compactMap { p in
            guard let i = p.imageinfo?.first, i.width >= 3000, i.height > 0, abs(Double(i.width) / Double(i.height) - 2) < 0.02 else { return nil }
            let who = plain(i.extmetadata?["Artist"]?.text ?? ""), what = plain(i.extmetadata?["LicenseShortName"]?.text ?? "")
            guard !what.isEmpty else { return nil }
            var t = p.title; for x in ["File:", "Ficheiro:"] where t.hasPrefix(x) { t.removeFirst(x.count) }
            t = (t as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "\\s*\\([^)]*(equirect|spherical|panoram|360)[^)]*\\)", with: "", options: [.regularExpression, .caseInsensitive])
            let big = i.thumburl ?? i.url
            return Panorama(title: t, picture: big, small: big.replacingOccurrences(of: "/3840px-", with: "/500px-"), author: who.isEmpty ? "autor na página" : String(who.prefix(70)), licence: what, page: i.descriptionurl ?? "")
        }
    }
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#160;", with: " ").replacingOccurrences(of: "&quot;", with: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func load(_ u: URL) async throws -> Data {
        var r = URLRequest(url: u, timeoutInterval: 60); r.setValue("Oculos-iPad/3.0 (visor de panoramas 360)", forHTTPHeaderField: "User-Agent")
        let (d, a) = try await URLSession.shared.data(for: r)
        guard (a as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return d
    }

    static func find(_ words: String) async throws -> [Panorama] {
        var out: [Panorama] = [], fault: Error?, any = false
        for more in ["equirectangular", "\"360\" panorama spherical", "incategory:\"360° panoramas with equirectangular projection\""] {
            guard let u = ask(words, more) else { continue }
            do { for p in read(try await load(u)) where !out.contains(where: { $0.title == p.title }) { out.append(p) }; any = true } catch { fault = error }
            if out.count >= 12 { break }
        }
        if !any, let fault { throw fault }
        return out
    }
}

/// Standing in another place: one picture all around.
@MainActor
final class Travel: World {
    private static let places: [(String, String, String)] = [
        ("Paris", "Paris", "building.columns.fill"), ("Roma", "Rome", "building.columns.fill"), ("Veneza", "Venice", "ferry.fill"), ("Londres", "London", "building.2.fill"), ("Nova York", "New York", "building.2.fill"), ("Tóquio", "Tokyo", "building.2.fill"),
        ("Rio de Janeiro", "Rio de Janeiro", "sun.max.fill"), ("Brasil", "Brazil", "leaf.fill"), ("Espanha", "Spain", "sun.max.fill"), ("Portugal", "Portugal", "sailboat.fill"), ("Istambul", "Istanbul", "moon.stars.fill"), ("Egito", "Egypt", "triangle.fill"),
        ("Alpes", "Alps", "mountain.2.fill"), ("Islândia", "Iceland", "snowflake"), ("Cachoeiras", "waterfall", "drop.fill"), ("Praias", "beach", "beach.umbrella.fill"), ("Cavernas", "cave", "circle.bottomhalf.filled"), ("Florestas", "forest", "tree.fill"),
        ("Museus", "museum", "photo.artframe"), ("Igrejas", "church interior", "building.columns.fill"), ("Castelos", "castle", "flag.fill"), ("Bibliotecas", "library", "books.vertical.fill"), ("Observatórios", "observatory ESO", "sparkles"), ("Marte", "Mars rover", "globe.americas.fill")]
    private let ball = SCNNode(), skin = SCNMaterial()
    private var list: [Panorama] = [], now_: Panorama?, asking = false, trouble = "", what = "", page = 0, picking = true, saved: [Panorama] = [], turnBy: Float = 0, tour = false, tourAt: TimeInterval = 0, ticket = 0, barUntil: TimeInterval = 0, own = false

    override var fills: Bool { true }
    override var shadows: Bool { false }
    override var light: CGFloat? { 700 }
    override var boards: [(Panel, Edge)] { [(mapP, .centre), (barP, .low)] }

    private static var folder: URL { let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("viagens"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    override func enter() {
        skin.lightingModel = .constant; skin.isDoubleSided = true; skin.diffuse.contents = Shapes.sky(0x0b1630, 0x35507c, 0x10141c, stars: 300); skin.diffuse.mipFilter = .linear; skin.writesToDepthBuffer = false
        let g = Shapes.dome(degrees: 360, u: 0...1, v: 0...1, radius: 40); g.firstMaterial = skin; ball.geometry = g; ball.renderingOrder = -50; node.addChildNode(ball)
        if let d = UserDefaults.standard.data(forKey: "viagens"), let s = try? JSONDecoder().decode([Panorama].self, from: d) { saved = s }
        turnBy = yawOf(head.forward); show()
    }
    override func leave() { ticket += 1 }
    private func show() { mapP.away = !picking; barP.away = picking || now > barUntil; host.dirty() }

    override func step(_ dt: Float) {
        ball.simdPosition = head.origin; ball.simdOrientation = simd_quatf(angle: turnBy + yaw, axis: V3(0, 1, 0))
        if !picking, barP.away != (now > barUntil) { show() }
        if tour, !picking, !asking, now > tourAt, let at = list.firstIndex(where: { $0 == now_ }), !list.isEmpty { go(list[(at + 1) % list.count]) }
    }
    override func press(_ from: V3, _ g: Grip) -> Bool { _ = super.press(from, g); if !picking { barUntil = barP.away ? now + 7 : 0; show() }; return true }
    override func drag(_ from: V3, _ g: Grip, _ dt: Float) { if g.other == nil { let p = pitch; super.drag(from, g, dt); pitch = p } }
    override func recentre() { turnBy = yawOf(head.forward); yaw = 0 }

    private func search(_ words: String, _ name: String) {
        ticket += 1; let mine = ticket; asking = true; trouble = ""; what = name; list = []; page = 0; own = false; host.dirty()
        Task { @MainActor [weak self] in
            do {
                let l = try await Panorama.find(words); guard let self, mine == ticket else { return }
                list = l; asking = false; if l.isEmpty { trouble = "Não achei fotos em 360° livres para “\(name)”. Tente outro lugar, de preferência com o nome em inglês." }
            } catch { guard let self, mine == ticket else { return }; asking = false; trouble = "Sem resposta do Wikimedia Commons. Confira a internet e tente de novo." }
            self?.host.dirty()
        }
    }

    private func go(_ p: Panorama) {
        guard let u = URL(string: p.picture) else { return }
        ticket += 1; let mine = ticket; asking = true; host.toast("Indo para: \(p.title)…", 6); host.dirty()
        let file = Travel.folder.appendingPathComponent(String(UInt64(bitPattern: Int64(Travel.mark(p.picture)))) + ".jpg")
        Task { @MainActor [weak self] in
            var d = try? Data(contentsOf: file); let kept = d != nil
            if d == nil { d = try? await Panorama.load(u) }
            let i = await Task.detached(priority: .userInitiated) { () -> UIImage? in guard let d else { return nil }; if !kept { try? d.write(to: file) }; return Pictures.shrink(d, 4096) }.value
            guard let self, mine == ticket else { return }
            asking = false
            guard let i else { host.toast("Não consegui baixar essa foto. Tente outra.", 4); host.dirty(); return }
            UserDefaults.standard.set(file.lastPathComponent, forKey: "viagens.ultima"); skin.diffuse.contents = i; now_ = p; picking = false; barUntil = now + 9; tourAt = now + 40; turnBy = yawOf(head.forward); yaw = 0; show()
            host.toast("\(p.title). Foto de \(p.author), \(p.licence).", 7)
        }
    }
    /// The last place that was visited, for the cinema.
    static func last() -> UIImage? { UserDefaults.standard.string(forKey: "viagens.ultima").flatMap { try? Data(contentsOf: folder.appendingPathComponent($0)) }.flatMap { Pictures.shrink($0, 4096) } }
    /// The same number for the same words every time the app starts.
    private static func mark(_ s: String) -> Int { var h: UInt64 = 1469598103934665603; for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; return Int(truncatingIfNeeded: h) }

    private func keep() {
        guard let p = now_ else { return }
        if let i = saved.firstIndex(of: p) { saved.remove(at: i); host.toast("Tirada das suas viagens.", 2) } else { saved.append(p); host.toast("Guardada em Minhas viagens.", 2) }
        if let d = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(d, forKey: "viagens") }; host.dirty()
    }

    override func heard(_ t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has("proxim|outra|seguinte"), let at = list.firstIndex(where: { $0 == now_ }) { go(list[(at + 1) % list.count]); return "Próximo lugar." }
        for p in Travel.places where has(BodyModel.plain(p.0)) { picking = true; search(p.1, p.0); show(); return p.0 }
        if let r = t.range(of: "^.*?(viaj\\w*|ir|va|leve|lev\\w*|mostr\\w*|conhecer|visit\\w*)( me)?( (para|ao|a|o|pra))?( (a|o))? ", options: .regularExpression) { let w = String(t[r.upperBound...]); guard w.count > 2 else { return nil }; picking = true; search(w, w); show(); return "Procurando: \(w)" }
        return nil
    }

    private func listen() { host.hear("Diga o lugar.") { [weak self] t in let w = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?")); self?.search(w, w) } }

    private lazy var mapP = Panel(CGSize(width: 1300, height: 860), width: 1.5, radius: 66) { [unowned self] p in
        p.say(self.what.isEmpty ? "Para onde vamos?" : self.what, 56, 66, 46, bold: true, max: 560)
        p.pill("say", "Falar o lugar", CGRect(x: 640, y: 32, width: 270, height: 70), on: true, icon: "mic.fill", px: 28) { self.listen() }
        p.pill("mine", "Minhas viagens", CGRect(x: 924, y: 32, width: 230, height: 70), on: self.own, px: 27) { self.own = true; self.what = "Minhas viagens"; self.list = self.saved; self.page = 0; self.trouble = self.saved.isEmpty ? "Ainda não há nada aqui. Num lugar de que gostar, escolha Guardar." : "" }
        p.pill("x", "", CGRect(x: 1172, y: 32, width: 70, height: 70), icon: "xmark", px: 30) { if self.what.isEmpty || self.now_ != nil && self.list.isEmpty { self.picking = self.now_ == nil } else { self.what = ""; self.list = []; self.trouble = "" }; self.show() }
        if self.what.isEmpty {
            for (i, a) in Travel.places.enumerated() {
                let r = CGRect(x: 50 + CGFloat(i % 6) * 202, y: 130 + CGFloat(i / 6) * 164, width: 190, height: 152), hot = p.area("p\(i)", r) { self.search(a.1, a.0) }
                p.fill(r, hot ? Ink.hot : Ink.button, 32); p.icon(a.2, r.midX, r.minY + 58, 46, Ink.lilac); p.say(a.0, r.midX, r.minY + 118, 26, .centre, bold: true, max: 176)
            }
            p.say("Fotos em 360° do Wikimedia Commons, com o autor e a licença de cada uma. Precisa de internet.", 650, 820, 26, .centre, Ink.soft, max: 1200); return
        }
        if self.asking { p.say("Procurando…", 650, 420, 38, .centre, Ink.soft) } else if !self.trouble.isEmpty { p.text(self.trouble, CGRect(x: 200, y: 360, width: 900, height: 160), 34, Ink.soft) }
        let hold = 8, pages = max(1, (self.list.count + hold - 1) / hold); if self.page >= pages { self.page = 0 }
        for (k, q) in self.list.dropFirst(self.page * hold).prefix(hold).enumerated() {
            let r = CGRect(x: 50, y: 126 + CGFloat(k) * 78, width: 1200, height: 70), hot = p.area("l\(k)", r) { self.go(q) }
            p.fill(r, hot ? Ink.hot : Ink.button, 26); p.icon("pano.fill", 96, r.midY, 32, Ink.lilac); p.say(q.title, 140, r.minY + 25, 28, .left, bold: true, max: 1080); p.say("\(q.author) · \(q.licence)", 140, r.minY + 54, 20, Ink.soft, max: 1080)
        }
        if pages > 1 { p.pill("prev", "", CGRect(x: 440, y: 768, width: 120, height: 66), icon: "chevron.left", px: 30) { self.page = (self.page + pages - 1) % pages }; p.say("\(self.page + 1) de \(pages)", 650, 801, 28, .centre, Ink.soft); p.pill("next", "", CGRect(x: 740, y: 768, width: 120, height: 66), icon: "chevron.right", px: 30) { self.page = (self.page + 1) % pages } }
    }

    private lazy var barP = Panel(CGSize(width: 1100, height: 200), width: 1.1) { [unowned self] p in
        p.say(self.now_?.title ?? "", 40, 48, 32, bold: true, max: 1020); p.say(self.now_.map { "\($0.author) · \($0.licence) · Wikimedia Commons" } ?? "", 40, 86, 22, Ink.soft, max: 1020)
        p.pill("map", "Lugares", CGRect(x: 30, y: 112, width: 240, height: 72), on: true, icon: "map.fill", px: 27) { self.picking = true; self.show() }
        p.pill("next", "Próximo", CGRect(x: 282, y: 112, width: 240, height: 72), icon: "forward.fill", px: 27) { if let at = self.list.firstIndex(where: { $0 == self.now_ }) { self.go(self.list[(at + 1) % self.list.count]) } }
        p.pill("keep", self.now_.map { self.saved.contains($0) } ?? false ? "Guardada" : "Guardar", CGRect(x: 534, y: 112, width: 250, height: 72), on: self.now_.map { self.saved.contains($0) } ?? false, icon: "heart.fill", px: 27) { self.keep() }
        p.pill("tour", "Passeio", CGRect(x: 796, y: 112, width: 274, height: 72), on: self.tour, icon: "figure.walk", px: 27) { self.tour.toggle(); self.tourAt = self.now + 40; self.host.toast(self.tour ? "A cada 40 segundos, um lugar novo da lista." : "Passeio parado.", 4) }
    }
}
