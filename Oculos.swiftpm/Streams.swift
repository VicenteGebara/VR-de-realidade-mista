import Foundation
import simd
import UIKit
import WebKit

/// The film and series services that the cinema offers. Each one opens its own web page, and the person signs in there.
struct Stream {
    let id: String, name: String, address: String, colour: Int, keys: String

    static let all: [Stream] = [
        Stream(id: "netflix", name: "Netflix", address: "https://www.netflix.com/", colour: 0xa50c14, keys: "netflix"),
        Stream(id: "prime", name: "Prime Video", address: "https://www.primevideo.com/", colour: 0x0f6fa3, keys: "prime video|\\bprime\\b|amazon"),
        Stream(id: "disney", name: "Disney+", address: "https://www.disneyplus.com/", colour: 0x123a86, keys: "disney"),
        Stream(id: "hbo", name: "HBO Max", address: "https://www.hbomax.com/", colour: 0x4b2aa0, keys: "hbo"),
        Stream(id: "youtube", name: "YouTube", address: "https://www.youtube.com/", colour: 0xb02a2a, keys: ""),
        Stream(id: "globoplay", name: "Globoplay", address: "https://globoplay.globo.com/", colour: 0xb8432a, keys: "globoplay"),
        Stream(id: "apple", name: "Apple TV", address: "https://tv.apple.com/", colour: 0x3a3a42, keys: "apple tv"),
        Stream(id: "crunchyroll", name: "Crunchyroll", address: "https://www.crunchyroll.com/", colour: 0xb85a12, keys: "crunchy"),
        Stream(id: "twitch", name: "Twitch", address: "https://www.twitch.tv/", colour: 0x6a3fc0, keys: "twitch"),
        Stream(id: "paramount", name: "Paramount+", address: "https://www.paramountplus.com/", colour: 0x1a4fb4, keys: "paramount"),
        Stream(id: "movistar", name: "Movistar Plus+", address: "https://www.movistarplus.es/", colour: 0x0f6f8f, keys: "movistar"),
        Stream(id: "pluto", name: "Pluto TV", address: "https://pluto.tv/", colour: 0x5a5320, keys: "pluto"),
        Stream(id: "rtve", name: "RTVE Play", address: "https://www.rtve.es/play/", colour: 0x9a3f1c, keys: "rtve")
    ]
    /// Any other page. The last one is remembered.
    static var other: Stream { Stream(id: "site", name: "Outro site", address: Settings.shared.otherSite ?? "https://www.google.com/", colour: 0x2f6fd0, keys: "") }
    static func with(_ id: String?) -> Stream? { id == "site" ? other : all.first { $0.id == id } }
}

/// Counts answers that come one by one.
@MainActor
final class Tally {
    var left: Int, did: Bool?
    init(_ n: Int) { left = n }
}

/// Keeps people signed in. The iPad itself keeps most sign-ins, but it drops those that a site marks as "until the browser closes".
/// Those are kept here, in the keychain of this iPad, and only for the services that the app has buttons for.
@MainActor
enum Logins {
    struct Slip: Codable, Equatable { var name: String, value: String, domain: String, path: String, secure: Bool, hidden: Bool, at: TimeInterval }
    private static var back = false, soon = false
    nonisolated private static let slot = "entradas", month: TimeInterval = 30 * 86400

    /// The sites whose sign-ins are kept: netflix.com, and with it everything that ends in .netflix.com.
    nonisolated static func ours(_ domain: String, _ more: String? = nil) -> Bool {
        let d = (domain.hasPrefix(".") ? String(domain.dropFirst()) : domain).lowercased()
        var known = ["netflix.com", "primevideo.com", "amazon.com", "amazon.es", "amazon.com.br", "disneyplus.com", "hbomax.com", "max.com", "youtube.com", "google.com", "globo.com", "apple.com"]
        known += ["crunchyroll.com", "twitch.tv", "paramountplus.com", "movistarplus.es", "movistar.es", "pluto.tv", "rtve.es", "spotify.com", "whatsapp.com"]
        if let host = more.flatMap({ URL(string: $0)?.host }) { known.append(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) }
        return known.contains { d == $0 || d.hasSuffix("." + $0) }
    }

    nonisolated static func slip(_ c: HTTPCookie, _ now: TimeInterval) -> Slip { Slip(name: c.name, value: c.value, domain: c.domain, path: c.path, secure: c.isSecure, hidden: c.isHTTPOnly, at: now) }

    nonisolated static func cookie(_ s: Slip) -> HTTPCookie? {
        var p: [HTTPCookiePropertyKey: Any] = [.name: s.name, .value: s.value, .domain: s.domain, .path: s.path, .discard: "TRUE"]
        if s.secure { p[.secure] = "TRUE" }
        if s.hidden { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        return HTTPCookie(properties: p)
    }

    /// Puts back what was kept, once each time the app starts, and then goes on.
    static func start(_ done: @escaping @MainActor () -> Void) {
        guard !back else { return done() }
        back = true
        let old = Date().timeIntervalSince1970 - month
        let all = (try? JSONDecoder().decode([Slip].self, from: Data(Assistant.secret(slot).utf8))) ?? []
        let cookies = all.filter { $0.at > old }.compactMap(cookie)
        guard !cookies.isEmpty else { return done() }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let wait = Tally(cookies.count)
        for c in cookies { store.setCookie(c) { wait.left -= 1; if wait.left == 0 { done() } } }
    }

    /// Soon after a page has opened, not at every one of them.
    static func note() {
        guard !soon else { return }
        soon = true
        Task { @MainActor in try? await Task.sleep(nanoseconds: 4_000_000_000); soon = false; save() }
    }

    static func save() {
        guard back else { return }
        let more = Settings.shared.otherSite, now = Date().timeIntervalSince1970
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { all in
            let mine = all.filter { $0.isSessionOnly && ours($0.domain, more) }.map { slip($0, now) }
            guard let d = try? JSONEncoder().encode(mine), let s = String(data: d, encoding: .utf8) else { return }
            Assistant.keep(mine.isEmpty ? "" : s, slot)
        }
    }

    /// Signs out of everything.
    static func forget(_ done: @escaping @MainActor () -> Void) {
        Assistant.keep("", slot)
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { Assistant.keep("", slot); done() }
    }
}

/// Which windows and widgets were up, and where, so that they come back by themselves.
/// Places are measured from `home`: where the person stood when entering, or the kept room.
struct Memory: Codable {
    struct Spot: Codable { var place: [Float], placed: Bool }
    struct Page: Codable { var site: String, stream: String?, address: String, place: [Float], size: Float, far: Float, full: Bool }
    var widgets: [String: Spot] = [:], pages: [Page] = []

    private static func slot(_ room: Bool) -> String { room ? "memoria-sala" : "memoria" }
    static func has(room: Bool) -> Bool { UserDefaults.standard.data(forKey: slot(room)) != nil }
    static func load(room: Bool) -> Memory? {
        for r in [room, !room] { if let d = UserDefaults.standard.data(forKey: slot(r)), let m = try? JSONDecoder().decode(Memory.self, from: d) { return m } }
        return nil
    }
    func save(room: Bool) { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Memory.slot(room)) } }
    static func forget(room: Bool) { UserDefaults.standard.removeObject(forKey: slot(room)) }

    /// Standing at a place and looking level.
    static func level(_ head: M4) -> M4 {
        var m = M4(simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0))); m.columns.3 = SIMD4(head.origin, 1); return m
    }

    /// The room is corrected a little all the time. That is no change.
    func same(_ o: Memory) -> Bool {
        func near(_ a: [Float], _ b: [Float]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 } }
        guard widgets.count == o.widgets.count, pages.count == o.pages.count else { return false }
        for (k, w) in widgets { guard let x = o.widgets[k], x.placed == w.placed, near(x.place, w.place) else { return false } }
        for (a, b) in zip(pages, o.pages) {
            guard a.site == b.site, a.stream == b.stream, a.address == b.address, a.full == b.full, near([a.size], [b.size]), near(a.place, b.place) else { return false }
        }
        return true
    }
}

/// What the app may do to the iPad outside of itself. iPadOS lets no app touch another one, so this opens apps and runs the person's own shortcuts.
enum Outside {
    static let apps: [(name: String, icon: String, colour: Int, link: String)] = [
        ("Ajustes", "gearshape.fill", 0x5a5a64, "ajustes"), ("Fotos", "photo.fill", 0x9a6a1e, "photos-redirect://"), ("Música", "music.note", 0xa82a48, "music://"),
        ("Mapas", "map.fill", 0x2c7a45, "maps://"), ("Mail", "envelope.fill", 0x2f6fd0, "message://"), ("Mensagens", "message.fill", 0x2a8a3e, "sms:"),
        ("Calendário", "calendar", 0x9a3a32, "calshow://"), ("App Store", "bag.fill", 0x2a62c0, "itms-apps://apps.apple.com"), ("Spotify", "headphones", 0x1f8a4c, "spotify://"),
        ("WhatsApp", "phone.fill", 0x1c7f6b, "whatsapp://"), ("YouTube", "play.rectangle.fill", 0xb02a2a, "youtube://"), ("Netflix", "film", 0xa50c14, "nflx://")]

    /// The link that runs one of the person's shortcuts.
    static func shortcut(_ name: String) -> URL? {
        var c = URLComponents(); c.scheme = "shortcuts"; c.host = "run-shortcut"; c.queryItems = [URLQueryItem(name: "name", value: name)]
        // A plus sign would be read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    /// Names from one line of text.
    static func names(_ line: String) -> [String] { line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// The shortcut that was meant, however it was said.
    static func match(_ said: String, _ all: [String]) -> String? {
        func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt-BR")).filter { $0.isLetter || $0.isNumber } }
        let s = plain(said); guard !s.isEmpty else { return nil }
        return all.first { plain($0) == s } ?? all.first { let n = plain($0); return !n.isEmpty && (n.contains(s) || s.contains(n)) }
    }

    @MainActor static func open(_ link: String, _ done: @escaping @MainActor (Bool) -> Void) {
        guard let u = URL(string: link == "ajustes" ? UIApplication.openSettingsURLString : link) else { return done(false) }
        go(u, done)
    }
    @MainActor static func go(_ u: URL, app: Bool = false, _ done: @escaping @MainActor (Bool) -> Void) {
        // With `app`, a web address only opens in the app that belongs to it.
        let how: [UIApplication.OpenExternalURLOptionsKey: Any] = app ? [.universalLinksOnly: true] : [:]
        UIApplication.shared.open(u, options: how) { ok in Task { @MainActor in done(ok) } }
    }
}
