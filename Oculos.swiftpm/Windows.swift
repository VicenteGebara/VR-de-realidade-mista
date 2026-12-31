import SceneKit
import UIKit
import WebKit

/// The pages that have a button of their own in the menu.
enum Site: String, CaseIterable {
    case browser, spotify, whatsapp, youtube, computer, stream
    /// Those in the menu. The services have their own place, in the cinema.
    static var menu: [Site] { allCases.filter { $0 != .stream } }
    var name: String { ["Navegador", "Spotify", "WhatsApp", "YouTube", "Computador", "Streaming"][index] }
    var icon: String { ["globe", "music.note", "message.fill", "play.rectangle.fill", "desktopcomputer", "popcorn.fill"][index] }
    var colour: Int { [0x2f6fd0, 0x1f8a4c, 0x1c7f6b, 0xb02a2a, 0x35506e, 0x8f1d2c][index] }
    var help: String { ["Pesquise e abra qualquer site", "O player do Spotify na internet", "O WhatsApp Web, ligado à sua conta", "Vídeos do YouTube", "A tela do seu Windows, para ver e controlar", "Filmes e séries"][index] }
    var address: String { ["https://www.google.com/", "https://open.spotify.com/", "https://web.whatsapp.com/", "https://www.youtube.com/", "", ""][index] }
    private var index: Int { Site.allCases.firstIndex(of: self) ?? 0 }
}

/// Keeps a page from holding on to its window after it is closed.
@MainActor
private final class FrameEar: NSObject, WKScriptMessageHandler {
    weak var window: WebWindow?
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { window?.met(m.frameInfo) }
}

/// A real web page on a board in the room, with a bar of buttons above it.
@MainActor
final class WebWindow: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let page = CGSize(width: 1024, height: 660), world = WKContentWorld.world(name: "oculos")
    let site: Site, node = SCNNode(), computer: Computer?, face: Face?
    private(set) lazy var web = makeWeb() // a monitor of the computer has none
    private(set) var bar: Panel!
    private let board = SCNNode(), paper = SCNMaterial(), ear = FrameEar()
    private var frames: [WKFrameInfo] = [], typing: WKFrameInfo?
    private var busy = false, next: TimeInterval = 0, asked: TimeInterval = 0, used: TimeInterval = 0, title = ""
    var stream: Stream?         // the service it shows, when it is one
    var theatre = false         // on the screen of the cinema
    var full = false            // fills the view and goes with the head
    var said: (String) -> Void = { _ in }
    static let width: Float = 1.2, height = width * Float(page.height / page.width), barHeight: Float = 0.1
    var size: Float = 1 { didSet { node.simdScale = V3(repeating: size) } }
    var name: String { if let computer { return computer.title + (computer.parts > 1 ? " · \((face?.part ?? 0) + 1)" : "") }; if let stream, stream.id != "site" { return stream.name }
        return site == .browser || site == .stream ? (web.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Navegador") : site.name }

    init(_ site: Site, address: URL?, computer: Computer? = nil, part: Int = 0, paint: @escaping @MainActor (WebWindow, Panel) -> Void) {
        self.site = site; self.computer = computer; face = computer?.face(part)
        super.init()
        paper.lightingModel = .constant; paper.isDoubleSided = true; paper.readsFromDepthBuffer = false; paper.writesToDepthBuffer = false
        paper.diffuse.contents = Ink.hex(0x24222b); paper.diffuse.maxAnisotropy = 2
        let g = SCNPlane(width: CGFloat(WebWindow.width), height: CGFloat(WebWindow.height)); g.firstMaterial = paper
        board.geometry = g; board.castsShadow = false; node.addChildNode(board)
        if let face { board.geometry = nil; board.addChildNode(face.node) }
        bar = Panel(CGSize(width: 1024, height: CGFloat(WebWindow.barHeight / WebWindow.width) * 1024), width: WebWindow.width, radius: 30) { [unowned self] p in paint(self, p) }
        bar.node.simdPosition = V3(0, WebWindow.height / 2 + WebWindow.barHeight / 2 + 0.012, 0.002); node.addChildNode(bar.node); bar.shown = true
        if computer == nil, let u = address ?? URL(string: site.address) { web.load(URLRequest(url: u)) }
    }

    private func makeWeb() -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default() // sign-ins stay on this iPad
        c.allowsInlineMediaPlayback = true; c.mediaTypesRequiringUserActionForPlayback = []
        c.defaultWebpagePreferences.preferredContentMode = .desktop
        c.applicationNameForUserAgent = "Version/\(UIDevice.current.systemVersion) Safari/605.1.15"
        c.userContentController.addUserScript(WKUserScript(source: PageScript.code, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: WebWindow.world))
        let web = WKWebView(frame: CGRect(origin: .zero, size: WebWindow.page), configuration: c)
        ear.window = self; c.userContentController.add(ear, contentWorld: WebWindow.world, name: "frame")
        web.navigationDelegate = self; web.uiDelegate = self; web.allowsBackForwardNavigationGestures = false
        web.scrollView.contentInsetAdjustmentBehavior = .never; web.layer.anchorPoint = .zero; web.layer.position = .zero
        return web
    }

    /// How far away it was hung. Hung nearer it is made smaller, so that it looks the same.
    var far: Float = 1.6
    func order(_ n: Int) { board.renderingOrder = n; face?.node.renderingOrder = n + 1; bar.node.renderingOrder = n + 1 }

    func close() {
        if let computer { if let face { computer.drop(face) }; node.removeFromParentNode(); return }
        web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.load(URLRequest(url: URL(string: "about:blank")!)); web.removeFromSuperview(); node.removeFromParentNode()
    }

    // MARK: the picture

    /// Takes a new picture of the page when it is time for one. Never more than one at once.
    func picture(_ now: TimeInterval, front: Bool) {
        guard computer == nil else { return }
        // Often while the page is in use, and seldom when nobody touches it.
        if next == 0 { used = now }
        let pause = !front ? 2 : now - used < 3 ? 0.12 : 0.6
        // An answer that never comes must not stop the window for good.
        if busy, now - asked > 4 { busy = false }
        guard !busy, now >= next, web.window != nil else { return }
        busy = true; asked = now
        let c = WKSnapshotConfiguration(); c.afterScreenUpdates = false; c.rect = CGRect(origin: .zero, size: WebWindow.page); c.snapshotWidth = front ? 680 : 480
        let mine = now
        web.takeSnapshot(with: c) { [weak self] image, _ in
            guard let self, self.asked == mine else { return }
            self.busy = false
            // At most a fifth of the time goes to pictures, so that the room stays smooth.
            let took = CACurrentMediaTime() - mine; self.next = mine + max(pause, took * 5)
            if let i = image?.cgImage { self.paper.diffuse.contents = i }
        }
    }

    /// The name can change without a new picture.
    func named() { if web.title != title { title = web.title ?? ""; bar.stale = true } }
    /// Asks for a new picture as soon as possible.
    func soon() { next = 0 }

    /// Fills the view, bar included. `half` is half the width and height of the view one metre away, and `low` how much of it the keyboard takes.
    func fill(_ head: M4, _ half: SIMD2<Float>, low: Float) {
        let gap: Float = 0.012, tall = (face?.shell.height ?? WebWindow.height) + WebWindow.barHeight + gap, room = 2 * half.y - low
        // The ends of a bent screen are nearer, so they look larger.
        let end = face?.shell.at(1, 0) ?? V3(WebWindow.width / 2, 0, 0), side = max(WebWindow.width / 2, end.x)
        let k = min(room * 0.98 / tall, half.x * 0.99 / (side + end.z * half.x))
        if abs(size - k) > 0.0001 { size = k }
        node.simdPosition = head.point(V3(0, low / 2 - (WebWindow.height / 2 + WebWindow.barHeight + gap - tall / 2) * k, -1))
        node.simdOrientation = simd_quatf(simd_float3x3(columns: (head.right, head.columns.1.xyz, -head.forward)))
    }

    /// Where a line meets the page, from 0 to 1 from the top left, and how far away.
    func hit(from o: V3, _ d: V3) -> (SIMD2<Float>, Float)? {
        let m = node.simdWorldTransform.inverse, a = m.point(o), b = m.direction(d)
        if let face { return face.shell.hit(a, b) }
        guard abs(b.z) > 0.0001 else { return nil }
        let t = -a.z / b.z, p = a + b * t, at = SIMD2(p.x / WebWindow.width + 0.5, 0.5 - p.y / WebWindow.height)
        guard t > 0, at.x >= 0, at.x <= 1, at.y >= 0, at.y <= 1 else { return nil }
        return (at, t)
    }

    /// The same for a fingertip: where it is over the page and how far in front of it, in metres.
    func over(_ p: V3) -> (SIMD2<Float>, Float)? {
        let q = node.simdWorldTransform.inverse.point(p)
        if let face { let (at, z) = face.shell.over(q); return at.x >= 0 && at.x <= 1 && at.y >= 0 && at.y <= 1 ? (at, z * size) : nil }
        let at = SIMD2(q.x / WebWindow.width + 0.5, 0.5 - q.y / WebWindow.height)
        guard at.x >= 0, at.x <= 1, at.y >= 0, at.y <= 1 else { return nil }
        return (at, q.z * size)
    }

    /// Lays the page itself over the picture of the room, exactly where its board is. False when that cannot be done.
    func lay(projection: M4, head: M4, on size: CGSize) -> Bool {
        let w = WebWindow.width, h = WebWindow.height, page = WebWindow.page
        let sheet = M4(columns: (SIMD4(w / Float(page.width), 0, 0, 0), SIMD4(0, -h / Float(page.height), 0, 0), SIMD4(0, 0, 1, 0), SIMD4(-w / 2, h / 2, 0, 1)))
        let sw = Float(size.width) / 2, sh = Float(size.height) / 2
        let glass = M4(columns: (SIMD4(sw, 0, 0, 0), SIMD4(0, -sh, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(sw, sh, 0, 1)))
        let m = glass * projection * head.inverse * node.simdWorldTransform * sheet
        // Every corner must be in front of the eyes.
        for c in [SIMD2<Float>(0, 0), SIMD2(Float(page.width), 0), SIMD2(0, Float(page.height)), SIMD2(Float(page.width), Float(page.height))] {
            if (m * SIMD4(c.x, c.y, 0, 1)).w < 0.1 { return false }
        }
        let k = m[3][3]; var t = CATransform3DIdentity
        func n(_ c: Int, _ r: Int) -> CGFloat { CGFloat(m[c][r] / k) }
        t.m11 = n(0, 0); t.m12 = n(0, 1); t.m14 = n(0, 3); t.m21 = n(1, 0); t.m22 = n(1, 1); t.m24 = n(1, 3); t.m41 = n(3, 0); t.m42 = n(3, 1)
        CATransaction.begin(); CATransaction.setDisableActions(true); web.layer.transform = t; CATransaction.commit()
        return true
    }

    // MARK: the hand in the page

    private func run(_ js: String, in f: WKFrameInfo? = nil, _ done: @escaping @MainActor (Any?) -> Void = { _ in }) {
        // The Swift version of this lives in a library that only iPadOS 26 has; this one is in every version.
        web.__evaluateJavaScript(js, inFrame: f, in: WebWindow.world) { r, _ in done(r) }
    }

    func met(_ f: WKFrameInfo) { frames.append(f); if frames.count > 40 { frames.removeFirst(20) } }

    /// Clicks, and says whether there is now a place to write.
    func tap(_ at: SIMD2<Float>, _ done: @escaping @MainActor (Bool) -> Void) {
        if let computer { computer.click(at, face?.part ?? 0); return done(false) }
        typing = nil
        run("oculos.tap(\(at.x),\(at.y))") { [weak self] r in
            guard let self, let d = r as? [String: Any] else { return done(false) }
            // Part of the page comes from another site, which only answers when asked directly.
            if let src = d["frame"] as? String, let x = d["x"] as? Double, let y = d["y"] as? Double {
                let host = URL(string: src)?.host
                guard let f = self.frames.last(where: { $0.request.url?.absoluteString == src }) ?? self.frames.last(where: { $0.request.url?.host == host && host != nil }) else { return done(false) }
                self.typing = f
                self.run("oculos.press(\(x),\(y))", in: f) { done(($0 as? [String: Any])?["edit"] as? Bool ?? false) }
            } else { done(d["edit"] as? Bool ?? false) }
        }
        next = 0
    }

    func scroll(_ at: SIMD2<Float>, _ by: SIMD2<Float>) { if let computer { computer.wheel(at, face?.part ?? 0, by.y); return }; run("oculos.scroll(\(at.x),\(at.y),\(by.x),\(by.y))"); next = 0 }

    func write(_ t: String, _ done: @escaping @MainActor (Bool) -> Void) {
        if let computer { return done(computer.write(t)) }
        guard let d = try? JSONEncoder().encode(t), let s = String(data: d, encoding: .utf8) else { return done(false) }
        run("oculos.type(\(s))", in: typing) { done($0 as? Bool ?? false) }; next = 0
    }
    func erase() { if let computer { computer.key(0xff08); return }; run("oculos.erase()", in: typing); next = 0 }
    func enter() { if let computer { computer.key(0xff0d); return }; run("oculos.enter()", in: typing); next = 0 }

    /// The page of the button with the house.
    var home: String { stream?.address ?? site.address }

    /// Plays or pauses the film of the page. Without `on`, the other of the two. Says what it did, or nil when there is no film.
    func film(_ on: Bool? = nil, _ done: @escaping @MainActor (Bool?) -> Void = { _ in }) {
        let js = "oculos.video(\(on.map { "\($0)" } ?? ""))"
        func read(_ r: Any?) -> Bool? { let n = (r as? NSNumber)?.intValue ?? 0; return n == 0 ? nil : n == 1 }
        run(js) { [weak self] r in
            if let did = read(r) { return done(did) }
            // Some services keep the film in a part of the page that is a page of its own.
            guard let self, !self.frames.isEmpty else { return done(nil) }
            let wait = Tally(self.frames.count)
            for f in self.frames { self.run(js, in: f) { x in wait.left -= 1; wait.did = wait.did ?? read(x); if wait.left == 0 { done(wait.did) } } }
        }
    }

    /// An address, or words to look for.
    func go(_ t: String) { if let u = WebWindow.address(t) { web.load(URLRequest(url: u)) } }

    nonisolated static func address(_ t: String) -> URL? {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines); guard !s.isEmpty else { return nil }
        if s.lowercased().hasPrefix("https://") || s.lowercased().hasPrefix("http://"), let u = URL(string: s) { return u }
        if !s.contains(" "), s.contains("."), !s.hasSuffix("."), !s.hasPrefix("."), let u = URL(string: "https://" + s), u.host != nil { return u }
        return search(s, "https://www.google.com/search", "q")
    }

    nonisolated static func search(_ words: String, _ site: String, _ key: String) -> URL? {
        var c = URLComponents(string: site); c?.queryItems = [URLQueryItem(name: key, value: words)]; return c?.url
    }

    // MARK: what the page asks for

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        if a.targetFrame?.isMainFrame ?? false { frames = []; typing = nil }
        // Links that would leave for another app stay here.
        return ["http", "https", "about", "blob", "data"].contains(a.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    /// New tabs open in the same window.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if a.request.url != nil { w.load(a.request) }; return nil
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { Logins.note() }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        if (e as NSError).code != NSURLErrorCancelled { said("A página não abriu: \(e.localizedDescription)") }
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { said("A página parou e está abrindo de novo."); w.reload() }
}
