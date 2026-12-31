import SceneKit
import UIKit
import WebKit

/// All the windows, the keyboard, and the hand that moves, scrolls and writes in them.
@MainActor
final class Desk {
    private enum Hold { case pull(WebWindow), press(WebWindow, SIMD2<Float>, V3), scroll(WebWindow, SIMD2<Float>, V3), move(WebWindow, Grip) }
    private struct Grip { let yaw: Float, pitch: Float, far: Float, handYaw: Float, handPitch: Float, handFar: Float?, size: Float; var span: Float? }

    static let many = 5     // more pages than this can be too much for the iPad
    let node = SCNNode()
    private(set) var windows: [WebWindow] = []      // the last one is the one in use
    private var hold: Hold?, bar: V3?, pokes: [Int: Poke] = [:]
    private(set) var keys = false, near = false
    private(set) var pc: Computer?  // one connection, shared by its monitors
    private var clock: TimeInterval = 0, since: TimeInterval = 0
    private var rolls = false       // on the computer, a pinch that moves scrolls instead of dragging
    private var shift = false, accent: String?, signs = false, line = "", toAddress = false
    var hearing = false { didSet { if hearing != oldValue { keysP.stale = true } } }
    private let stereo: Bool
    var toast: (String) -> Void = { _ in }, listen: () -> Void = {}, click: () -> Void = {}

    init(stereo: Bool) { self.stereo = stereo }

    var isEmpty: Bool { windows.isEmpty }
    /// Windows that stand still in the room.
    var resting: [SCNNode] { windows.filter { w in if case .move(let x, _) = hold, x === w { return false }; return !w.full && !w.theatre }.map(\.node) }
    /// How far away the first real thing along a line is.
    var solid: (V3, V3) -> Float? = { _, _ in nil }
    var holding: Bool { hold != nil }
    var moving: Bool { if case .move = hold { return true }; return false }
    var bars: [Panel] { seen.map(\.bar) }
    /// A window that fills the view hides the others.
    private var seen: [WebWindow] { (onScreen ?? full).map { [$0] } ?? windows }
    /// The page on the screen of the cinema.
    var onScreen: WebWindow? { windows.last.flatMap { $0.theatre ? $0 : nil } }
    var stage: M4?
    var full: WebWindow? { windows.last.flatMap { $0.full ? $0 : nil } }
    private var before: [ObjectIdentifier: Float] = [:]

    // MARK: opening and closing

    func open(_ s: Site, _ address: URL? = nil, head: M4) {
        // Asking for the browser without an address opens one more. The others have one account, so one window.
        if let w = windows.last(where: { $0.site == s }), s != .browser || address != nil { if let address { w.web.load(URLRequest(url: address)) }; front(w); if w.computer == nil { bring(w, head, 0) } else { arrange(head) }; return }
        if s == .computer { openComputer(head); return }
        add(s, address, head: head)
    }

    private func add(_ s: Site, _ address: URL?, head: M4) {
        let w = WebWindow(s, address: address) { [unowned self] w, p in paint(w, p) }
        w.said = { [weak self] in self?.toast($0) }
        // The first free place: ahead, right, left, and further round.
        let yaw = yawOf(head.forward), sides: [Float] = [0, -0.8, 0.8, -1.6, 1.6, -2.4, 2.4], pitches: [Float] = [0.02, 0.56, -0.5]
        let places: [(Float, Float)] = pitches.flatMap { p in sides.map { ($0, p) } }
        let free: (Float, Float) = places.first { place in
            let (side, pitch) = place
            return !windows.contains { x in
                let v = x.node.simdPosition - head.origin, wide = x.face.map(Desk.span) ?? 0.72
                let up = asin(max(-1, min(1, v.y / max(0.01, simd_length(v)))))
                return abs(wrap(yawOf(v) - yaw - side)) < wide / 2 + 0.3 && abs(up - pitch) < 0.4
            }
        } ?? (Float.random(in: -1...1), 0.02)
        node.addChildNode(w.node); windows.append(w); bring(w, head, free.0, free.1); front(w)
        if windows.filter({ $0.computer == nil }).count > Desk.many { toast("São muitas páginas abertas. Se o iPad ficar lento, feche alguma.") }
    }

    /// One window for all the services, so that two films never play at once.
    func show(_ t: Stream, _ address: URL? = nil, head: M4) {
        guard let to = address ?? URL(string: t.address) else { return }
        if let w = windows.last(where: { $0.site == .stream }) {
            if w.stream?.id != t.id || address != nil { w.stream = t; w.web.load(URLRequest(url: to)) }
            front(w); return
        }
        open(.stream, to, head: head); windows.last?.stream = t; windows.last?.bar.stale = true
    }

    // MARK: coming back

    /// The pages that are up, measured from `home`.
    func pages(_ home: M4) -> [Memory.Page] {
        let back = home.inverse
        return windows.compactMap { (w: WebWindow) -> Memory.Page? in
            guard w.computer == nil, !w.theatre, let u = w.web.url, u.scheme == "https" else { return nil }
            let size = w.full ? before[ObjectIdentifier(w)] ?? 1 : w.size
            // One that fills the view goes with the head, so its place says nothing.
            var place: [Float] = []
            if !w.full { let m: M4 = back * w.node.simdTransform; place = m.upright.list }
            return Memory.Page(site: w.site.rawValue, stream: w.stream?.id, address: u.absoluteString, place: place, size: size, far: w.far, full: w.full)
        }
    }

    func restore(_ pages: [Memory.Page], _ home: M4, head: M4) {
        for p in pages.prefix(Desk.many) {
            guard let s = Site(rawValue: p.site), s != .computer, let u = URL(string: p.address), u.scheme == "https" else { continue }
            if s == .stream { guard let t = Stream.with(p.stream) else { continue }; show(t, u, head: head) }
            else if s == .browser { add(s, u, head: head) } else { open(s, u, head: head) }
            guard let w = windows.last else { continue }
            if let m = M4(list: p.place), p.size > 0.05, p.size < 6 { w.size = p.size; w.far = max(0.4, min(4, p.far)); put(w, (home * m)) }
        }
        eyes = head; if let p = pages.last, p.full, let w = windows.last { setFull(w, true) }
    }
    private func put(_ w: WebWindow, _ m: M4) { w.node.simdPosition = m.origin; w.node.simdOrientation = simd_quatf(m) }

    func close(_ w: WebWindow) {
        letGo(); if windows.last === w { closeKeys() }; w.close(); windows.removeAll { $0 === w }; front(windows.last)
        if !windows.contains(where: { $0.computer != nil }) { pc?.stop(); pc = nil }
    }

    func closeAll() { letGo(); windows.forEach { $0.close() }; windows = []; pc?.stop(); pc = nil; closeKeys() }
    private func letGo() { if case .pull(let w) = hold { w.computer?.release() }; hold = nil }

    // MARK: the monitors of the computer

    private func openComputer(_ head: M4) {
        let c = Computer(WebWindow.page, top: WebWindow.height / 2); pc = c; eyes = head
        monitor(c, 0); arrange(head); c.changed = { [weak self] in self?.match() }; c.told = { [weak self] in self?.toast($0) }; c.start()
    }

    private func monitor(_ c: Computer, _ i: Int) {
        let w = WebWindow(.computer, address: nil, computer: c, part: i) { [unowned self] w, p in paint(w, p) }
        w.said = { [weak self] in self?.toast($0) }; node.addChildNode(w.node); windows.append(w)
    }

    /// As many windows as the computer has monitors.
    private func match() {
        guard let pc else { return }
        let mine = monitors; windows.forEach { $0.bar.stale = true }
        guard mine.count != pc.parts else { return }
        letGo(); if let f = full, f.computer != nil { setFull(f, false) }
        if mine.count > pc.parts { for w in mine where (w.face?.part ?? 0) >= pc.parts { w.close(); windows.removeAll { $0 === w } } }
        for i in 0..<pc.parts where !mine.contains(where: { $0.face?.part == i }) { monitor(pc, i) }
        front(monitors.first); arrange(eyes)
    }

    var monitors: [WebWindow] { windows.filter { $0.computer != nil }.sorted { ($0.face?.part ?? 0) < ($1.face?.part ?? 0) } }
    /// Cuts the picture into another number of monitors.
    func split(_ n: Int?) { pc?.split(n) }

    /// How much of the view a monitor takes from side to side, in radians, 1.6 metres away.
    static func span(_ f: Face) -> Float { f.shell.radius == nil ? 2 * atan(f.shell.width / 3.2) : 2 * atan2(f.shell.at(1, 0).x, 1.6 - f.shell.at(1, 0).z) }

    /// The monitors stand around the person like on a desk, edge to edge, and the pages go beside them.
    func arrange(_ head: M4) {
        var rows: [[WebWindow]] = [[]], full: Float = 0
        for w in monitors where !w.full {
            w.size = 1; w.far = 1.6; let a = w.face.map(Desk.span) ?? 0.72
            // What does not fit in front goes in another row above.
            if full + a > 3.3, !rows[rows.count - 1].isEmpty { rows.append([]); full = 0 }
            rows[rows.count - 1].append(w); full += a + 0.05
        }
        var low: Float = 0
        for (j, row) in rows.enumerated() {
            let spans = row.map { $0.face.map(Desk.span) ?? 0.72 }, all = spans.reduce(0, +) + 0.05 * Float(max(0, row.count - 1)); var x = all / 2
            if j == 0 { low = all }
            let up = 0.02 + Float(j) * 0.52, far = reach(head, stride(from: -all / 2, through: all / 2, by: max(0.2, all / 8)).map { $0 }, up)
            for (w, a) in zip(row, spans) { bring(w, head, x - a / 2, up, far); x -= a + 0.05 }
        }
        let pages = windows.filter { !$0.theatre && !$0.full && $0.computer == nil }.reversed()
        for (i, w) in pages.enumerated() {
            if low > 0 { bring(w, head, (i % 2 == 0 ? -1 : 1) * min(low / 2 + 0.42 + Float(i / 2) * 0.8, 2.9)) }
            else { let sides: [Float] = [0, -0.8, 0.8, -1.6, 1.6, -2.4, 2.4]; bring(w, head, sides[i % 7], i < 7 ? 0.02 : 0.56) }
        }
    }
    private func front(_ w: WebWindow?) {
        guard let w else { return }
        if windows.last !== w { if let f = full { setFull(f, false) }; closeKeys(); windows.removeAll { $0 === w }; windows.append(w) }
        for (i, x) in windows.enumerated() { x.order(98 - 2 * (windows.count - i)); x.bar.stale = true }
    }

    /// Puts a page on the screen of the cinema, or takes it back.
    func setTheatre(_ s: Site?, _ t: Stream? = nil, head: M4) {
        for w in windows where w.theatre { w.theatre = false; w.size = 1; w.far = 1.6; bring(w, head, 0); w.bar.stale = true }
        guard let s else { return }
        if let t, s == .stream { show(t, head: head) } else { open(s, head: head) }
        if let w = windows.last, w.site == s { setFull(w, false); w.theatre = true; w.bar.stale = true; w.soon() }
    }

    func setFull(_ w: WebWindow, _ on: Bool) {
        guard w.full != on else { return }
        let id = ObjectIdentifier(w)
        if on { before[id] = w.size; front(w); w.full = true } else { w.full = false; w.size = before[id] ?? 1; before[id] = nil; bring(w, eyes, 0) }
        w.bar.stale = true
    }

    private func bring(_ w: WebWindow, _ head: M4, _ side: Float, _ pitch: Float = 0.02, _ at: Float? = nil) {
        let half = (w.face.map(Desk.span) ?? 0.72) / 2, far = at ?? reach(head, [side - half, side, side + half], pitch)
        w.size *= far / w.far; w.far = far
        put(w, around(head.origin, yaw: yawOf(head.forward) + side, pitch: pitch, far), head.origin)
    }
    /// How far away windows go: 1.6 metres, or just in front of the wall when that is nearer.
    /// A window behind the wall would slide over it with every step, as if it came along.
    private func reach(_ head: M4, _ sides: [Float], _ pitch: Float) -> Float {
        let yaw = yawOf(head.forward), o = head.origin
        let seen = sides.compactMap { solid(o, simd_normalize(around(o, yaw: yaw + $0, pitch: pitch, 1) - o)) }.filter { $0 > 0.35 }.sorted()
        // One small thing in the way does not bring everything near.
        guard seen.count > 0 else { return 1.6 }
        return max(0.6, min(1.6, seen[seen.count / 4] - 0.04))
    }
    private func put(_ w: WebWindow, _ at: V3, _ eye: V3) { w.node.simdPosition = at; w.node.simdOrientation = facing(from: at, to: eye) }

    func recentre(_ head: M4) { for w in windows where w.full { setFull(w, false) }; arrange(head) }

    // MARK: pointing

    func find(from o: V3, _ d: V3) -> (WebWindow, SIMD2<Float>, Float)? {
        // The one in use wins where two overlap, because it is drawn on top.
        for w in seen.reversed() { if let h = w.hit(from: o, d) { return (w, h.0, h.1) } }
        return nil
    }

    func tap(_ w: WebWindow, _ at: SIMD2<Float>) {
        front(w); click()
        w.tap(at) { [weak self, weak w] writes in
            guard w?.computer == nil, let self, let w, self.windows.last === w else { return }
            if writes { self.openKeys(address: false) } else if self.keys, !self.toAddress { self.closeKeys() }
        }
    }

    /// Starts on a page. It becomes a click, or scrolling when the hand moves.
    func press(from o: V3, _ d: V3, line: V3) -> Bool {
        guard let (w, at, _) = find(from: o, d) else { return false }
        front(w); hold = .press(w, at, line); since = clock; return true
    }

    /// Takes a whole window, by its bar or with a closed hand.
    func grab(_ w: WebWindow, head: M4, line: V3, hand: Float?) {
        guard !w.theatre else { return }
        setFull(w, false); let p = w.node.simdPosition - head.origin; front(w)
        hold = .move(w, Grip(yaw: yawOf(p), pitch: asin(max(-1, min(1, p.y / max(0.01, simd_length(p))))), far: simd_length(p), handYaw: yawOf(line), handPitch: asin(max(-1, min(1, line.y))), handFar: hand, size: w.size))
    }

    func grab(bar: Panel, head: M4, line: V3, hand: Float?) -> Bool {
        guard let w = windows.first(where: { $0.bar === bar }) else { return false }
        grab(w, head: head, line: line, hand: hand); return true
    }

    /// While something is held. `span` is the distance between two holding hands.
    func drag(head: M4, line: V3, hand: Float?, span: Float?) {
        switch hold {
        case .press(let w, let at, let from):
            if angle(from, line) > 0.03 {
                if let c = w.computer, !rolls { hold = .pull(w); c.press(at, w.face?.part ?? 0) } else { hold = .scroll(w, at, line) }
            } else if let c = w.computer, clock - since > 0.8 { hold = nil; c.click(at, w.face?.part ?? 0, right: true); click() } // held still: the other button
        case .pull(let w):
            // It may leave one monitor for the next.
            for x in [w] + monitors where !x.node.isHidden { if let h = x.hit(from: head.origin, line) { x.computer?.move(h.0, x.face?.part ?? 0); break } }
        case .scroll(let w, let at, let from): if roll(w, at, from, line, 1.6) { hold = .scroll(w, at, line) }
        case .move(let w, var g):
            let far = hand.flatMap { h in g.handFar.map { g.far * pow(h / max(0.1, $0), 1.6) } } ?? g.far
            let pitch = max(-1.1, min(1.1, g.pitch + asin(max(-1, min(1, line.y))) - g.handPitch))
            put(w, around(head.origin, yaw: g.yaw + wrap(yawOf(line) - g.handYaw), pitch: pitch, max(0.4, min(4, far))), head.origin)
            if let span { if let s = g.span { w.size = max(0.4, min(2.5, g.size * span / max(0.05, s))) } else { g.span = span; hold = .move(w, g) } }
        case nil: break
        }
    }

    /// The page goes with the hand. False while the move is still too small to send.
    @discardableResult
    private func roll(_ w: WebWindow, _ at: SIMD2<Float>, _ a: V3, _ b: V3, _ gain: Float) -> Bool {
        let dx = wrap(yawOf(b) - yawOf(a)), dy = asin(max(-1, min(1, b.y))) - asin(max(-1, min(1, a.y)))
        guard abs(dx) + abs(dy) > 0.004 else { return false }
        let far = simd_length(w.node.simdPosition - eye) / w.size
        w.scroll(at, SIMD2(dx * far / WebWindow.width, dy * far / WebWindow.height) * gain); return true
    }
    private var eye = V3(), eyes = M4.moved(.zero)

    func drop(cancel: Bool = false) {
        if case .press(let w, let at, _) = hold, !cancel { tap(w, at) }
        if case .pull(let w) = hold { w.computer?.release() }
        hold = nil
    }

    /// A raised finger takes the computer's mouse with it.
    func hover(_ w: WebWindow, _ at: SIMD2<Float>) { if hold == nil { w.computer?.hover(at, w.face?.part ?? 0, clock) } }

    /// Two raised fingers scroll whatever they are over.
    func twoFingers(from o: V3, _ d: V3?) {
        guard let d, let (w, at, _) = find(from: o, d) else { bar = nil; return }
        if let b = bar { if roll(w, at, b, d, 2.4) { bar = d } } else { bar = d }
    }

    /// Fingertips that touch the keyboard or a page that is within reach. Gives the button that was pushed.
    func touch(_ tips: [V3]) -> Panel.Button? {
        near = false
        var out: Panel.Button?
        for (i, t) in tips.enumerated() {
            if keysP.shown {
                let q = keysP.node.simdWorldTransform.inverse.point(t), w = Desk.keysWidth, h = w * Float(Desk.keysSize.height / Desk.keysSize.width), k = simd_length(keysP.node.simdWorldTransform.right)
                let on = abs(q.x) < w / 2 && abs(q.y) < h / 2, z = q.z * k
                if on, abs(z) < 0.07 { near = true }
                if pokes[i, default: Poke()].touch(on ? z : nil) {
                    let at = CGPoint(x: CGFloat(q.x / w + 0.5) * Desk.keysSize.width, y: CGFloat(0.5 - q.y / h) * Desk.keysSize.height)
                    out = keysP.buttons.last { $0.frame.contains(at) }
                }
                if on { continue }
            }
            var found: (WebWindow, SIMD2<Float>, Float)?
            for w in seen.reversed() where found == nil { if let o = w.over(t), abs(o.1) < 0.12 { found = (w, o.0, o.1) } }
            if let f = found, f.2 < 0.07 { near = true }
            if pokes[10 + i, default: Poke()].touch(found?.2), let f = found { tap(f.0, f.1) }
        }
        return out
    }

    // MARK: every picture

    /// Hangs the pages: in the room as pictures, or the one in use laid over the screen as it is.
    func step(_ now: TimeInterval, head: M4, projection: M4, over view: UIView, shown: Bool, alone: Bool, half: SIMD2<Float>, low: Float) {
        node.isHidden = !shown; eye = head.origin; eyes = head; clock = now
        pc?.step(now, seen: shown && onScreen == nil && (full == nil || full?.computer != nil))
        if let w = onScreen, let stage {
            // The bar takes a little of the height.
            let k = Cinema.tallest / WebWindow.height * simd_length(V3(stage.columns.0.x, stage.columns.0.y, stage.columns.0.z)); w.size = k; w.node.simdTransform = stage * M4.moved(V3(0, -0.3, 0.02)); w.node.simdScale = V3(repeating: k)
        } else { full?.fill(head, half, low: keys ? low : 0) }
        for w in windows {
            w.node.isHidden = onScreen != nil ? !w.theatre : full != nil && !w.full; w.named()
            if w.computer != nil { continue }
            let live = shown && alone && !stereo && !keys && w === windows.last && (Settings.shared.live ?? true) && w.lay(projection: projection, head: head, on: view.bounds.size)
            if live {
                if w.web.superview !== view { view.insertSubview(w.web, at: 0) }
            } else if w.web.superview === view || w.web.superview == nil, let back = view.window {
                w.soon()
                // Behind everything: out of sight, but still a page that is on and can be pictured.
                w.web.layer.transform = CATransform3DIdentity; back.insertSubview(w.web, at: 0)
            }
            // The page that lies on the screen needs no picture.
            if shown, !live, !w.node.isHidden { w.picture(now, front: w === windows.last) }
        }
    }

    /// The page that lies over the screen now, if any.
    func live(on view: UIView) -> WebWindow? { windows.last.flatMap { $0.computer == nil && $0.web.superview === view ? $0 : nil } }

    // MARK: the bar

    private func paint(_ w: WebWindow, _ p: Panel) {
        let h = p.size.height, r = h - 20; var x = p.size.width - 12
        @MainActor func button(_ id: String, _ icon: String, on: Bool = false, _ act: @escaping @MainActor () -> Void) {
            x -= r + 6; p.pill(id, "", CGRect(x: x, y: 10, width: r + 2, height: r), on: on, icon: icon, px: 26, act)
        }
        button("x", "xmark") { self.close(w) }
        if !w.theatre { button("full", w.full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", on: w.full) { self.front(w); self.setFull(w, !w.full) } }
        if !w.full, !w.theatre { button("more", "plus.magnifyingglass") { w.size = min(2.5, w.size * 1.2); self.front(w) }
        button("less", "minus.magnifyingglass") { w.size = max(0.4, w.size / 1.2); self.front(w) } }
        if !stereo, w.computer == nil { button("live", "play.tv", on: Settings.shared.live ?? true) { Settings.shared.live = !(Settings.shared.live ?? true); Settings.shared.save(); self.front(w) } }
        button("keys", "keyboard", on: keys && !toAddress && windows.last === w) { self.front(w); if self.keys, !self.toAddress { self.closeKeys() } else { self.openKeys(address: false) } }
        if w.computer != nil { button("rolls", "arrow.up.and.down", on: rolls) { self.rolls.toggle(); self.front(w); self.toast(self.rolls ? "Pinça e arrastar: rola a página." : "Pinça e arrastar: arrasta com o mouse.") } }
        if let c = w.computer { button("one", "rectangle.badge.plus") { c.ask(1) }; if c.parts > 1 { button("less one", "rectangle.badge.minus") { c.ask(-1) } } }
        if let c = w.computer { button("parts", "rectangle.split.3x1", on: c.parts > 1) { c.turn(); self.toast(c.said) } }
        if let c = w.computer, let f = w.face { button("form", "pano", on: f.form != .normal) { let to = Face.Form(rawValue: (f.form.rawValue + 1) % 3) ?? .normal; c.shape(f, to); self.front(w); if !w.full { self.arrange(self.eyes) }; self.toast("Tela " + to.name.lowercased() + ".") } }
        else { button("find", "magnifyingglass", on: keys && toAddress && windows.last === w) { self.front(w); self.openKeys(address: true) } }
        let end = x; x = 12 + r + 6 + r + 6 + r + 6
        let forPages: [(String, String)] = [("back", "chevron.left"), ("home", "house.fill"), ("again", "arrow.clockwise")]
        let forComputer: [(String, String)] = [("win", "square.grid.2x2.fill"), ("esc", "escape"), ("again", "arrow.clockwise")]
        let left: [(String, String)] = w.computer == nil ? forPages : forComputer
        for (i, b) in left.enumerated() {
            p.pill(b.0, "", CGRect(x: 12 + CGFloat(i) * (r + 6), y: 10, width: r + 2, height: r), icon: b.1, px: 26) {
                self.front(w)
                if let c = w.computer { if i == 0 { c.key(0xffeb) } else if i == 1 { c.key(0xff1b) } else { c.start() }; return }
                if i == 0 { w.web.goBack() } else if i == 1 { w.go(w.home) } else { w.web.reload() }
            }
        }
        let name = w.computer.map { $0.parts > 1 ? "\((w.face?.part ?? 0) + 1)" : "PC" } ?? w.name
        p.say(name, x + 14, h / 2, 28, bold: true, windows.last === w ? Ink.text : Ink.soft, max: max(40, end - x - 28))
    }

    // MARK: writing

    static let keysSize = CGSize(width: 1240, height: 560), keysWidth: Float = 1.24
    private static let letters = ["qwertyuiop", "asdfghjklç", "zxcvbnm,.?"].map { $0.map(String.init) }
    private static let others = ["@#%&*()/-+", "\"':;!=_$€", "|<>[]{}\\~^"].map { $0.map(String.init) }

    func openKeys(address: Bool) { keys = true; if address != toAddress { line = "" }; toAddress = address; shift = address ? false : line.isEmpty; accent = nil; signs = false; dirty() }
    func closeKeys() { keys = false; toAddress = false; line = ""; accent = nil; dirty() }
    private func dirty() { keysP.stale = true; windows.forEach { $0.bar.stale = true } }

    /// Text from a key or from the voice.
    func write(_ t: String) {
        guard !t.isEmpty else { return }
        var t = t
        if let a = accent {
            accent = nil; let joined = (t + a).precomposedStringWithCanonicalMapping
            if joined.count == 1, joined.unicodeScalars.count == 1 { t = joined }
        }
        line += t; if line.count > 200 { line = String(line.suffix(200)) }
        shift = false; dirty()
        guard !toAddress else { return }
        guard let w = windows.last else { return }
        w.write(t) { [weak self] ok in if !ok { self?.toast(w.computer != nil ? "O computador ainda não está conectado." : "Escolha primeiro onde escrever na página.") } }
    }

    /// What was said goes in as it is; sending is a separate choice.
    func dictate(_ t: String) { accent = nil; write(line.isEmpty || line.hasSuffix(" ") ? t : " " + t) }

    private func enter() {
        if toAddress {
            let t = line; closeKeys(); windows.last?.go(t)
            if windows.last?.stream?.id == "site", let u = WebWindow.address(t), u.host != "www.google.com" { Settings.shared.otherSite = u.absoluteString; Settings.shared.save() }
        } else { windows.last?.enter(); line = ""; shift = true; dirty() }
    }

    private(set) lazy var keysP: Panel = Panel(Desk.keysSize, width: Desk.keysWidth, radius: 44, order: 110) { [unowned self] p in
        let s = Desk.keysSize, g: CGFloat = 8, w = (s.width - 40 - g * 9) / 10, h: CGFloat = 80
        p.fill(CGRect(x: 20, y: 16, width: s.width - 250, height: 62), Ink.hex(0x0f0e13), 20)
        let shown = line.count > 46 ? "…" + line.suffix(46) : line
        p.say(hearing ? "Estou ouvindo…" : shown.isEmpty ? (toAddress ? "Pesquise ou escreva um endereço" : "Escreva ou fale") : shown + (accent ?? ""), 42, 47, 30, .left, shown.isEmpty || hearing ? Ink.soft : Ink.text, max: s.width - 300)
        p.pill("hide", "Fechar", CGRect(x: s.width - 218, y: 16, width: 198, height: 62), icon: "chevron.down", px: 27) { self.closeKeys() }
        let rows = ["1234567890".map(String.init)] + (signs ? Desk.others : Desk.letters)
        for (j, row) in rows.enumerated() {
            for (i, k) in row.enumerated() {
                let t = shift ? k.uppercased() : k
                p.pill("k\(j)-\(i)", t, CGRect(x: 20 + CGFloat(i) * (w + g), y: 90 + CGFloat(j) * (h + g), width: w, height: h), px: 36) { self.write(t) }
            }
        }
        let y = 90 + 4 * (h + g) + 4; var x: CGFloat = 20
        @MainActor func key(_ id: String, _ label: String, _ wide: CGFloat, icon: String? = nil, on: Bool = false, _ act: @escaping @MainActor () -> Void) {
            p.pill(id, label, CGRect(x: x, y: y, width: wide, height: h + 14), on: on, icon: icon, px: 30, act); x += wide + g
        }
        key("shift", "", 88, icon: "shift.fill", on: shift) { self.shift.toggle(); self.dirty() }
        key("signs", signs ? "abc" : "#+=", 104, on: signs) { self.signs.toggle(); self.dirty() }
        for (i, a) in [("´", "\u{301}"), ("~", "\u{303}"), ("^", "\u{302}"), ("`", "\u{300}")].enumerated() { key("a\(i)", a.0, 64, on: accent == a.1) { self.accent = self.accent == a.1 ? nil : a.1; self.dirty() } }
        key("space", "espaço", 250) { self.write(" ") }
        key("del", "", 100, icon: "delete.left.fill") {
            self.accent = nil; if !self.line.isEmpty { self.line.removeLast() }
            if !self.toAddress { self.windows.last?.erase() }; self.dirty()
        }
        key("mic", hearing ? "Parar" : "Falar", 172, icon: "mic.fill", on: hearing) { self.listen() }
        key("enter", toAddress ? "Ir" : "Enter", s.width - 20 - x, on: true) { self.enter() }
    }
}
