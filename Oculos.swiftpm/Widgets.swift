import Foundation
import PhotosUI
import SceneKit
import UIKit

/// A small board that stays in the room and shows one thing.
@MainActor
final class Widget {
    enum Kind: String, CaseIterable, Codable {
        case clock, weather, calendar, battery, note, photo
        private var index: Int { Kind.allCases.firstIndex(of: self) ?? 0 }
        var name: String { ["Relógio", "Tempo", "Calendário", "Bateria", "Notas", "Foto"][index] }
        var icon: String { ["clock.fill", "cloud.sun.fill", "calendar", "battery.75", "note.text", "photo.fill"][index] }
        var help: String { ["Um toque troca entre ponteiros e números", "Um toque para dizer a cidade", "Um toque mostra o mês seguinte", "A carga do iPad", "Um toque para ditar uma linha", "Um toque para escolher uma foto"][index] }
        /// In drawing units, 1000 to a metre at the middle size.
        var size: CGSize { [CGSize(width: 320, height: 320), CGSize(width: 480, height: 320), CGSize(width: 380, height: 400), CGSize(width: 320, height: 320), CGSize(width: 380, height: 400), CGSize(width: 480, height: 360)][index] }
    }
    /// What is kept of each one.
    struct Card: Codable {
        var id: String, kind: Kind, text: String?, dial: Bool?, city: String?, spot: [Double]?
        init(kind: Kind) { id = UUID().uuidString; self.kind = kind }
    }
    let kind: Kind
    private(set) var panel: Panel!
    fileprivate(set) var card: Card
    fileprivate var month = 0, monthAt: TimeInterval = 0, picture: UIImage?, weather: Weather?
    fileprivate var photoFile: URL? { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("foto-\(card.id).jpg") }
    fileprivate(set) var onWall = false, placed = false // put somewhere by the person
    init(_ c: Card, _ paint: @escaping @MainActor (Widget, Panel) -> Void) {
        card = c; kind = c.kind
        panel = Panel(kind.size, width: Float(kind.size.width) / 1000, back: nil, radius: 48, order: 10) { [unowned self] p in paint(self, p) }
    }
}

/// The widgets of the room: where they hang, what they show, and the hand that moves them.
@MainActor
final class Widgets {
    struct Piece: Codable { let id: String, place: [Float], placed: Bool }
    private struct Hold { let w: Widget, from: V3, yaw: Float, pitch: Float, far: Float, hand: Float?; var moving = false }

    let node = SCNNode()
    private(set) var list: [Widget] = []
    private var hold: Hold?, minute = -1, now: TimeInterval = 0, aimed: Widget?, aimedAt: TimeInterval = 0
    var hung: () -> Void = {}, toast: (String) -> Void = { _ in }, tapped: (Widget) -> Void = { _ in }
    /// Finds a real wall along a line: a point on it, and the way it faces.
    var wall: (V3, V3) -> (V3, V3)? = { _, _ in nil }

    private var cfg: Settings { get { Settings.shared } set { Settings.shared = newValue; Settings.shared.save() } }
    var panels: [Panel] { list.map(\.panel) }
    /// Those that nobody is carrying.
    var resting: [SCNNode] { list.filter { hold?.w !== $0 }.map(\.panel.node) }
    var holding: Bool { hold != nil }
    var moving: Bool { hold?.moving ?? false }
    func count(_ k: Widget.Kind) -> Int { list.filter { $0.kind == k }.count }

    // MARK: putting up and taking down

    /// Those that were up last time, around the person or where the kept room had them.
    func start(_ head: M4, _ kept: [Piece] = []) {
        clear()
        let cards = cfg.widgets ?? []
        for (i, c) in cards.enumerated() { let w = put(c); if let q = kept.first(where: { $0.id == c.id }), let m = M4(list: q.place) { w.panel.node.simdTransform = m; w.placed = q.placed; grow(w) } else { spread(w, i, cards.count, head) } }
    }

    private func clear() { hold = nil; aimed = nil; list.forEach { $0.panel.node.removeFromParentNode() }; list = [] }
    private func keep() { cfg.widgets = list.map(\.card) }

    private func put(_ c: Widget.Card) -> Widget {
        let w = Widget(c) { [unowned self] w, p in paint(w, p) }; list.append(w); node.addChildNode(w.panel.node); w.panel.shown = true
        switch w.kind {
        case .photo: w.picture = w.photoFile.flatMap { UIImage(contentsOfFile: $0.path) }
        case .battery: UIDevice.current.isBatteryMonitoringEnabled = true
        case .weather: let s = Weather(c.city ?? cfg.city, c.spot ?? cfg.spot); s.changed = { [weak w] in w?.panel.stale = true }; w.weather = s
        default: break
        }
        return w
    }

    /// One more, as many as the person wants.
    func add(_ k: Widget.Kind, _ head: M4) { let w = put(Widget.Card(kind: k)); let loose = list.filter { !$0.placed }.count; spread(w, loose - 1, 0, head); aimed = nil; keep() }

    func remove(_ w: Widget) {
        hold = nil; aimed = nil; w.panel.node.removeFromParentNode(); list.removeAll { $0 === w }
        if let u = w.photoFile { try? FileManager.default.removeItem(at: u) }; keep()
    }
    func removeLast(_ k: Widget.Kind) { if let w = list.last(where: { $0.kind == k }) { remove(w) } }

    /// In a row a little above the eyes, over the windows.
    private func spread(_ w: Widget, _ i: Int, _ n: Int, _ head: M4) {
        // Seven in a row, from the middle outwards, and the next rows above and below. Later ones start again a little nearer.
        _ = n; let j = i % 7, side = Float((j + 1) / 2) * (j % 2 == 0 ? 0.36 : -0.36), row = [Float(0.44), 0.74, -0.42, -0.72][i / 7 % 4]
        let at = around(head.origin, yaw: yawOf(head.forward) + side, pitch: row, max(0.8, 1.5 - Float(i / 28) * 0.15))
        w.panel.node.simdPosition = at; w.panel.node.simdOrientation = facing(from: at, to: head.origin); w.onWall = false; grow(w)
    }
    func recentre(_ head: M4) { let loose = list.filter { !$0.placed }; for (i, w) in loose.enumerated() { spread(w, i, loose.count, head) } }

    var pieces: [Piece] { list.map { Piece(id: $0.card.id, place: $0.panel.node.simdTransform.list, placed: $0.placed) } }

    // MARK: how they look

    static let looks = ["Escuro", "Claro", "Vidro", "Lilás"], sizes = ["P", "M", "G"]
    var look: Int { get { min(3, max(0, cfg.look ?? 0)) } set { cfg.look = newValue; redraw() } }
    var size: Int { get { min(2, max(0, cfg.big ?? 1)) } set { cfg.big = newValue; list.forEach(grow) } }
    private func grow(_ w: Widget) { w.panel.node.simdScale = V3(repeating: [0.7, 1, 1.5][size]) }
    func redraw(_ k: Widget.Kind? = nil) { for w in list where k == nil || w.kind == k { w.panel.stale = true } }

    // MARK: the hand

    func find(from o: V3, _ d: V3) -> (Widget, Float)? {
        list.compactMap { w in w.panel.shown ? w.panel.hit(from: o, d).map { (w, $0.1) } : nil }.min { $0.1 < $1.1 }
    }

    /// The one the hand points at shows a way to take it down.
    func aim(_ w: Widget?) {
        if let w { aimedAt = now; if aimed !== w { aimed?.panel.stale = true; aimed = w; w.panel.stale = true } }
        else if now - aimedAt > 3, let a = aimed { aimed = nil; a.panel.stale = true }
    }

    func press(_ w: Widget, head: M4, line: V3, hand: Float?) {
        let p = w.panel.node.simdPosition - head.origin, l = max(0.01, simd_length(p))
        hold = Hold(w: w, from: line, yaw: wrap(yawOf(p) - yawOf(line)), pitch: asin(max(-1, min(1, p.y / l))) - asin(max(-1, min(1, line.y))), far: l, hand: hand)
    }

    /// Goes with the hand, and sticks to a wall when there is one behind it.
    func drag(head: M4, line: V3, hand: Float?) {
        guard var h = hold else { return }
        if !h.moving { guard angle(h.from, line) > 0.03 else { return }; h.moving = true; hold = h }
        let yaw = yawOf(line) + h.yaw, pitch = max(-1.2, min(1.2, asin(max(-1, min(1, line.y))) + h.pitch))
        let to = around(V3(), yaw: yaw, pitch: pitch, 1), n = h.w.panel.node
        if let (at, out) = wall(head.origin, to) {
            let flat = V3(out.x, 0, out.z), z = simd_length(flat) > 0.3 ? simd_normalize(flat) : simd_normalize(V3(-to.x, 0, -to.z))
            n.simdPosition = at + z * 0.015; n.simdOrientation = facing(from: at, to: at + z); h.w.onWall = true
        } else {
            let far = hand.flatMap { now in h.hand.map { h.far * pow(now / max(0.1, $0), 1.6) } } ?? h.far, at = head.origin + to * max(0.4, min(4, far))
            n.simdPosition = at; n.simdOrientation = facing(from: at, to: head.origin); h.w.onWall = false
        }
    }

    func drop(cancel: Bool = false) {
        guard let h = hold else { return }
        hold = nil; if cancel, !h.moving { return }
        if h.moving { h.w.placed = true; toast(h.w.onWall ? "\(h.w.kind.name) na parede. Ele volta para aí quando você entrar de novo." : "Leve até uma parede para prender, ou deixe no ar."); if h.w.onWall { hung() }; return }
        switch h.w.kind {
        case .clock: h.w.card.dial = !(h.w.card.dial ?? true); keep()
        case .calendar: h.w.month = h.w.month >= 11 ? 0 : h.w.month + 1; h.w.monthAt = now
        default: tapped(h.w)
        }
        h.w.panel.stale = true
    }

    // MARK: every picture

    func step(_ now: TimeInterval, shown: Bool) {
        self.now = now
        node.isHidden = !shown; list.forEach { $0.panel.shown = shown }
        guard shown, !list.isEmpty else { return }
        let m = Int(Date().timeIntervalSince1970 / 60); if m != minute { minute = m; redraw(.clock); redraw(.calendar); redraw(.battery) }
        // Later months go back to this one by themselves.
        for w in list { w.weather?.step(now); if w.month != 0, now - w.monthAt > 30 { w.month = 0; w.panel.stale = true } }
    }

    // MARK: notes and photo

    func write(_ t: String, _ w: Widget) { w.card.text = [w.card.text ?? "", t].filter { !$0.isEmpty }.joined(separator: "\n"); w.panel.stale = true; keep() }

    /// Another city for one of the weather widgets. Gives its name when it was found.
    func move(_ w: Widget, to name: String) async -> String? {
        guard let p = await Weather.find(name) else { return nil }
        w.card.city = p.name; w.card.spot = [p.lat, p.lon]; w.weather?.go(p.name, [p.lat, p.lon]); w.panel.stale = true; keep(); return p.name
    }

    func hang(_ i: UIImage, _ w: Widget) {
        // A small copy is enough, and kept.
        let k = min(1, 1200 / max(i.size.width, i.size.height)), s = CGSize(width: i.size.width * k, height: i.size.height * k), f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let small = UIGraphicsImageRenderer(size: s, format: f).image { _ in i.draw(in: CGRect(origin: .zero, size: s)) }
        w.picture = small; if let u = w.photoFile, let d = small.jpegData(compressionQuality: 0.85) { try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: u, options: .atomic) }
        w.panel.stale = true
    }

    // MARK: drawing

    private var ink: UIColor { look == 1 || look == 3 ? Ink.dark : Ink.text }
    private var soft: UIColor { look == 1 || look == 3 ? Ink.hex(0x574a70) : Ink.soft }
    private var strong: UIColor { look == 1 || look == 3 ? Ink.hex(0x6b3fd0) : Ink.lilac }

    private func paint(_ w: Widget, _ p: Panel) {
        let all = CGRect(origin: .zero, size: p.size)
        // The frame, and the sheet inside it.
        p.fill(all.insetBy(dx: 2, dy: 2), [Ink.hex(0x3a3548), Ink.hex(0xffffff), Ink.hex(0xffffff, 0.35), Ink.hex(0xe0d0ff)][look], 48)
        p.fill(all.insetBy(dx: 9, dy: 9), [Ink.panel, Ink.hex(0xf3f0f7), Ink.hex(0x2a2733, 0.55), Ink.hex(0xc4a6ff)][look], 42)
        switch w.kind {
        case .clock: clock(w, p)
        case .weather: sky(w, p)
        case .calendar: calendar(w, p)
        case .battery: battery(p)
        case .note: note(w, p)
        case .photo: photo(w, p)
        }
        if aimed === w { p.pill("away", "", CGRect(x: p.size.width - 66, y: 12, width: 54, height: 54), on: true, icon: "xmark", px: 24) { [weak w] in if let w { self.remove(w) } } }
    }

    private static let here = Locale(identifier: "pt_BR")
    private static func words(_ d: Date, _ f: String) -> String { let o = DateFormatter(); o.locale = here; o.dateFormat = f; return o.string(from: d) }

    private func line(_ p: UIBezierPath, _ w: CGFloat, _ c: UIColor) { p.lineWidth = w; p.lineCapStyle = .round; c.setStroke(); p.stroke() }

    private func clock(_ me: Widget, _ p: Panel) {
        let d = Date(), t = Calendar.current.dateComponents([.hour, .minute], from: d), h = t.hour ?? 0, m = t.minute ?? 0, c = CGPoint(x: 160, y: 160)
        guard me.card.dial ?? true else {
            p.say(Widgets.words(d, "HH:mm"), 160, 142, 104, .centre, bold: true, ink); p.say(Widgets.words(d, "EEEE, d 'de' MMM"), 160, 226, 28, .centre, soft, max: 270); return
        }
        func at(_ turn: CGFloat, _ r: CGFloat) -> CGPoint {
            let a: CGFloat = turn * 2 * CGFloat.pi, x: CGFloat = sin(a) * r, y: CGFloat = cos(a) * r
            return CGPoint(x: c.x + x, y: c.y - y)
        }
        func hand(_ turn: CGFloat, _ from: CGFloat, _ to: CGFloat, _ wide: CGFloat, _ colour: UIColor) {
            let b = UIBezierPath(); b.move(to: at(turn, from)); b.addLine(to: at(turn, to)); line(b, wide, colour)
        }
        for i in 0..<60 {
            let f: CGFloat = CGFloat(i) / 60
            if i % 5 == 0 { hand(f, 116, 131, 6, ink) } else { hand(f, 126, 131, 2, soft) }
        }
        let minutes: CGFloat = CGFloat(m) / 60, hours: CGFloat = (CGFloat(h % 12) + minutes) / 12
        hand(hours, 0, 68, 12, ink); hand(minutes, 0, 104, 8, strong)
        p.fill(CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20), ink, 10)
    }

    private func sky(_ me: Widget, _ p: Panel) {
        guard let weather = me.weather, let place = weather.city else { p.icon("location.magnifyingglass", 240, 118, 56, strong); p.text("Junte os dedos aqui e diga o nome da sua cidade.", CGRect(x: 50, y: 178, width: 380, height: 110), 30, ink); return }
        p.say(place, 34, 48, 32, bold: true, ink, max: 370)
        guard let w = weather.now else { p.text(weather.trouble ?? "Buscando o tempo…", CGRect(x: 34, y: 110, width: 410, height: 130), 30, soft); return }
        p.say("\(w.degrees)°", 34, 122, 92, bold: true, ink); p.icon(w.sign.icon, 384, 112, 66, strong)
        p.say(w.sign.name, 34, 186, 28, .left, soft, max: 410)
        for (i, d) in w.days.prefix(4).enumerated() {
            let x = 82 + CGFloat(i) * 105
            p.say(i == 0 ? "hoje" : Widgets.words(d.day, "EEE").replacingOccurrences(of: ".", with: ""), x, 224, 23, .centre, soft); p.say("\(d.high)° \(d.low)°", x, 256, 25, .centre, bold: true, ink)
        }
        p.say("Dados: Open-Meteo.com", 240, 291, 17, .centre, soft)
    }

    /// The weeks of a month as rows of days, nil where another month begins or ends.
    nonisolated static func weeks(_ d: Date, _ c: Calendar) -> [[Int?]] {
        guard let first = c.date(from: c.dateComponents([.year, .month], from: d)), let n = c.range(of: .day, in: .month, for: d)?.count else { return [] }
        let skip: Int = (c.component(.weekday, from: first) - c.firstWeekday + 7) % 7
        var rows: [[Int?]] = [], row: [Int?] = []
        for _ in 0..<skip { row.append(nil) }
        for day in 1...n { row.append(day); if row.count == 7 { rows.append(row); row = [] } }
        if !row.isEmpty { while row.count < 7 { row.append(nil) }; rows.append(row) }
        return rows
    }

    private func calendar(_ me: Widget, _ p: Panel) {
        let c = Calendar.current, today = Date(), d = c.date(byAdding: .month, value: me.month, to: today) ?? today
        p.say(Widgets.words(d, "MMMM 'de' yyyy").capitalized(with: Widgets.here).replacingOccurrences(of: " De ", with: " de "), 32, 50, 32, bold: true, strong, max: 316)
        let names = ["D", "S", "T", "Q", "Q", "S", "S"]
        for i in 0..<7 { p.say(names[(i + c.firstWeekday - 1) % 7], 47 + CGFloat(i) * 47.6, 100, 22, .centre, bold: true, soft) }
        for (j, w) in Widgets.weeks(d, c).enumerated() { for (i, n) in w.enumerated() {
            guard let n else { continue }
            let x = 47 + CGFloat(i) * 47.6, y = 142 + CGFloat(j) * 46, now = me.month == 0 && n == c.component(.day, from: today)
            if now { p.fill(CGRect(x: x - 22, y: y - 22, width: 44, height: 44), strong, 22) }
            p.say("\(n)", x, y, 25, .centre, bold: now, now ? (look == 1 || look == 3 ? .white : Ink.dark) : ink)
        } }
    }

    private func battery(_ p: Panel) {
        let v = UIDevice.current.batteryLevel, s = UIDevice.current.batteryState, c = CGPoint(x: 160, y: 160), charging = s == .charging || s == .full
        let round = UIBezierPath(arcCenter: c, radius: 108, startAngle: 0, endAngle: 2 * .pi, clockwise: true); line(round, 20, [Ink.button, Ink.hex(0xd9d3e4), Ink.hex(0xffffff, 0.2), Ink.hex(0xa988ea)][look])
        guard v >= 0 else { p.say("Sem leitura", 160, 160, 30, .centre, soft); return }
        let k = CGFloat(v), a = -CGFloat.pi / 2
        if k > 0.01 { line(UIBezierPath(arcCenter: c, radius: 108, startAngle: a, endAngle: a + 2 * .pi * k, clockwise: true), 20, v < 0.2 && !charging ? Ink.hex(0xe0483e) : Ink.hex(0x35b36a)) }
        p.icon(charging ? "bolt.fill" : "ipad.landscape", 160, 122, 40, ink); p.say("\(Int((v * 100).rounded()))%", 160, 186, 54, .centre, bold: true, ink)
    }

    private func note(_ me: Widget, _ p: Panel) {
        let t = me.card.text ?? ""
        p.say("Notas", 32, 50, 32, bold: true, strong)
        if !t.isEmpty { p.pill("wipe", "", CGRect(x: 240, y: 22, width: 56, height: 56), icon: "trash", px: 24) { [weak me] in me?.card.text = nil; me?.panel.stale = true; self.keep() } }
        // The newest lines matter most.
        p.text(t.isEmpty ? "Junte os dedos aqui e fale. Cada fala vira uma linha." : t.split(separator: "\n").suffix(7).map { "• " + $0 }.joined(separator: "\n"), CGRect(x: 32, y: 92, width: 316, height: 284), 28, t.isEmpty ? soft : ink)
    }

    private func photo(_ me: Widget, _ p: Panel) {
        guard let i = me.picture, i.size.width > 0, i.size.height > 0 else { p.icon("photo.badge.plus", 240, 150, 64, strong); p.say("Junte os dedos para escolher", 240, 244, 28, .centre, soft, max: 420); return }
        // Fills the frame, and what is too much is cut off.
        let r = CGRect(origin: .zero, size: p.size).insetBy(dx: 16, dy: 16), k = max(r.width / i.size.width, r.height / i.size.height), s = CGSize(width: i.size.width * k, height: i.size.height * k)
        UIBezierPath(roundedRect: r, cornerRadius: 36).addClip(); i.draw(in: CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
    }
}

/// The weather of one city, from open-meteo.com, which asks for no account.
@MainActor
final class Weather {
    struct Day { let day: Date, high: Int, low: Int }
    struct Now { let degrees: Int, sign: (name: String, icon: String), days: [Day] }
    private struct Places: Decodable { struct P: Decodable { let name: String, latitude: Double, longitude: Double }; let results: [P]? }
    private struct Answer: Decodable {
        struct C: Decodable { let temperature_2m: Double, weather_code: Int, is_day: Int }
        struct D: Decodable { let time: [String], temperature_2m_max: [Double?], temperature_2m_min: [Double?] }
        let current: C, daily: D
    }
    private(set) var now: Now?, trouble: String?
    var changed: () -> Void = {}
    private var next: TimeInterval = 0, busy = false
    private(set) var city: String?, spot: [Double]?
    init(_ city: String?, _ spot: [Double]?) { self.city = city; self.spot = spot }
    func go(_ to: String, _ at: [Double]) { city = to; spot = at; now = nil; trouble = nil; next = 0; busy = false }

    /// Looks a city up by its name.
    static func find(_ name: String) async -> (name: String, lat: Double, lon: Double)? {
        guard let u = link("geocoding-api", "search", ["name": name, "count": "1", "language": "pt", "format": "json"]), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return place(d)
    }

    func step(_ t: TimeInterval) {
        guard !busy, t >= next, let s = spot, s.count == 2 else { return }
        busy = true; next = t + 1800
        Task { @MainActor in
            // Two decimals are about a kilometre, which is enough for the weather.
            let u = Weather.link("api", "forecast", ["latitude": String(format: "%.2f", s[0]), "longitude": String(format: "%.2f", s[1]), "current": "temperature_2m,weather_code,is_day", "daily": "temperature_2m_max,temperature_2m_min", "timezone": "auto", "forecast_days": "4"])
            var got: Now?
            if let u, let (d, _) = try? await URLSession.shared.data(from: u) { got = Weather.read(d) }
            guard spot == s else { return }; busy = false
            if let got { now = got; trouble = nil } else { trouble = "Não consegui ver a previsão agora. Tento de novo daqui a pouco."; next = t + 120 }
            changed()
        }
    }

    nonisolated static func link(_ host: String, _ what: String, _ q: [String: String]) -> URL? {
        var c = URLComponents(string: "https://\(host).open-meteo.com/v1/\(what)"); c?.queryItems = q.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }; return c?.url
    }
    nonisolated static func place(_ d: Data) -> (name: String, lat: Double, lon: Double)? { (try? JSONDecoder().decode(Places.self, from: d))?.results?.first.map { ($0.name, $0.latitude, $0.longitude) } }

    nonisolated static func read(_ d: Data) -> Now? {
        guard let a = try? JSONDecoder().decode(Answer.self, from: d) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let days = a.daily.time.indices.compactMap { i -> Day? in
            guard let t = f.date(from: a.daily.time[i]), i < a.daily.temperature_2m_max.count, i < a.daily.temperature_2m_min.count, let h = a.daily.temperature_2m_max[i], let l = a.daily.temperature_2m_min[i] else { return nil }
            return Day(day: t, high: Int(h.rounded()), low: Int(l.rounded()))
        }
        return Now(degrees: Int(a.current.temperature_2m.rounded()), sign: sign(a.current.weather_code, day: a.current.is_day == 1), days: days)
    }

    nonisolated static func sign(_ code: Int, day: Bool) -> (name: String, icon: String) {
        switch code {
        case 0, 1: return ("Céu limpo", day ? "sun.max.fill" : "moon.stars.fill")
        case 2: return ("Parcialmente nublado", day ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: return ("Nublado", "cloud.fill")
        case 45, 48: return ("Neblina", "cloud.fog.fill")
        case 51...57: return ("Garoa", "cloud.drizzle.fill")
        case 61...67, 80...82: return ("Chuva", "cloud.rain.fill")
        case 71...77, 85, 86: return ("Neve", "cloud.snow.fill")
        case 95...99: return ("Tempestade", "cloud.bolt.rain.fill")
        default: return ("", "cloud.fill")
        }
    }
}

/// Lets the person take one picture from their photos.
@MainActor
final class PhotoPicker: NSObject, PHPickerViewControllerDelegate {
    private var done: (UIImage?) -> Void = { _ in }

    func show(on c: UIViewController, _ done: @escaping (UIImage?) -> Void) {
        self.done = done
        var o = PHPickerConfiguration(); o.filter = .images; o.selectionLimit = 1
        let p = PHPickerViewController(configuration: o); p.delegate = self; c.present(p, animated: true)
    }

    func picker(_ p: PHPickerViewController, didFinishPicking r: [PHPickerResult]) {
        p.dismiss(animated: true)
        guard let item = r.first?.itemProvider else { return }
        let done = self.done
        _ = item.loadDataRepresentation(forTypeIdentifier: "public.image") { d, _ in DispatchQueue.main.async { done(d.flatMap(UIImage.init(data:))) } }
    }
}
