import Foundation
import simd

/// Where the bodies of the sky are, worked out from their orbits. Days are counted from noon of the first of January 2000.
enum Sky {
    struct Planet: Sendable {
        let id: String, name: String, picture: String
        let a: Double, e: Double, i: Double, l: Double, w: Double, n: Double         // au, degrees: size, stretch, tilt, longitude, perihelion, node
        let ad: Double, ed: Double, id_: Double, ld: Double, wd: Double, nd: Double   // their change in a century
        let radius: Double, turn: Double, lean: Double, facts: String                 // km; hours for a turn, negative when backwards; degrees
    }
    struct Moon: Sendable { let name: String, of: String, far: Double, radius: Double, days: Double, colour: Int }   // km

    // Orbits: E. M. Standish, JPL, "Keplerian elements for approximate positions of the major planets", 1800 to 2050.
    static let planets: [Planet] = [
        Planet(id: "mercury", name: "Mercúrio", picture: "astro_mercury", a: 0.38709927, e: 0.20563593, i: 7.00497902, l: 252.25032350, w: 77.45779628, n: 48.33076593, ad: 0.00000037, ed: 0.00001906, id_: -0.00594749, ld: 149472.67411175, wd: 0.16047689, nd: -0.12534081, radius: 2439.7, turn: 1407.6, lean: 0.03, facts: "O menor planeta e o mais rápido: um ano dura 88 dias. De dia passa de 400 °C e de noite cai a 180 negativos."),
        Planet(id: "venus", name: "Vênus", picture: "astro_venus", a: 0.72333566, e: 0.00677672, i: 3.39467605, l: 181.97909950, w: 131.60246718, n: 76.67984255, ad: 0.00000390, ed: -0.00004107, id_: -0.00078890, ld: 58517.81538729, wd: 0.00268329, nd: -0.27769418, radius: 6051.8, turn: -5832.5, lean: 2.6, facts: "O planeta mais quente, com 465 °C, por causa do ar espesso de gás carbônico. Gira ao contrário, e o seu giro dura mais que o seu ano."),
        Planet(id: "earth", name: "Terra", picture: "astro_earth", a: 1.00000261, e: 0.01671123, i: -0.00001531, l: 100.46457166, w: 102.93768193, n: 0, ad: 0.00000562, ed: -0.00004392, id_: -0.01294668, ld: 35999.37244981, wd: 0.32327364, nd: 0, radius: 6371, turn: 23.934, lean: 23.44, facts: "O único lugar onde se conhece vida. A água cobre 71% da superfície."),
        Planet(id: "mars", name: "Marte", picture: "astro_mars", a: 1.52371034, e: 0.09339410, i: 1.84969142, l: -4.55343205, w: -23.94362959, n: 49.55953891, ad: 0.00001847, ed: 0.00007882, id_: -0.00813131, ld: 19140.30268499, wd: 0.44441088, nd: -0.29257343, radius: 3389.5, turn: 24.623, lean: 25.19, facts: "Tem o maior vulcão do Sistema Solar, o Monte Olimpo, com cerca de 22 km de altura. A cor vem da ferrugem."),
        Planet(id: "jupiter", name: "Júpiter", picture: "astro_jupiter", a: 5.20288700, e: 0.04838624, i: 1.30439695, l: 34.39644051, w: 14.72847983, n: 100.47390909, ad: -0.00011607, ed: -0.00013253, id_: -0.00183714, ld: 3034.74612775, wd: 0.21252668, nd: 0.20469106, radius: 69911, turn: 9.925, lean: 3.13, facts: "O maior planeta: caberiam nele mais de 1.300 Terras. A Grande Mancha Vermelha é uma tempestade maior que a Terra."),
        Planet(id: "saturn", name: "Saturno", picture: "astro_saturn", a: 9.53667594, e: 0.05386179, i: 2.48599187, l: 49.95424423, w: 92.59887831, n: 113.66242448, ad: -0.00125060, ed: -0.00050991, id_: 0.00193609, ld: 1222.49362201, wd: -0.41897216, nd: -0.28867794, radius: 58232, turn: 10.656, lean: 26.73, facts: "Os anéis são gelo e rocha, muito largos e finos: em geral, têm só dezenas de metros de espessura."),
        Planet(id: "uranus", name: "Urano", picture: "astro_uranus", a: 19.18916464, e: 0.04725744, i: 0.77263783, l: 313.23810451, w: 170.95427630, n: 74.01692503, ad: -0.00196176, ed: -0.00004397, id_: -0.00242939, ld: 428.48202785, wd: 0.40805281, nd: 0.04240589, radius: 25362, turn: -17.24, lean: 82.23, facts: "Gira deitado, com o eixo quase no plano da órbita. O metano do ar lhe dá a cor azul-esverdeada."),
        Planet(id: "neptune", name: "Netuno", picture: "astro_neptune", a: 30.06992276, e: 0.00859048, i: 1.77004347, l: -55.12002969, w: 44.96476227, n: 131.78422574, ad: 0.00026291, ed: 0.00005105, id_: 0.00035372, ld: 218.45945325, wd: -0.32241464, nd: -0.00508664, radius: 24622, turn: 16.11, lean: 28.32, facts: "Tem os ventos mais rápidos do Sistema Solar, perto de 2.000 km/h. Foi achado com contas antes de ser visto."),
        Planet(id: "pluto", name: "Plutão", picture: "astro_pluto", a: 39.48211675, e: 0.24882730, i: 17.14001206, l: 238.92903833, w: 224.06891629, n: 110.30393684, ad: -0.00031596, ed: 0.00005170, id_: 0.00004818, ld: 145.20780515, wd: -0.04062942, nd: -0.01183482, radius: 1188.3, turn: -153.29, lean: 57.5, facts: "Planeta anão desde 2006. A sua lua Caronte tem metade do seu tamanho.")]
    static let moons: [Moon] = [
        Moon(name: "Lua", of: "earth", far: 384400, radius: 1737.4, days: 27.3217, colour: 0xbdb8b0), Moon(name: "Fobos", of: "mars", far: 9376, radius: 11.3, days: 0.3189, colour: 0x8d8072), Moon(name: "Deimos", of: "mars", far: 23463, radius: 6.2, days: 1.2624, colour: 0xa39682),
        Moon(name: "Io", of: "jupiter", far: 421700, radius: 1821.6, days: 1.7691, colour: 0xe3cf62), Moon(name: "Europa", of: "jupiter", far: 671034, radius: 1560.8, days: 3.5512, colour: 0xd9cbb2), Moon(name: "Ganimedes", of: "jupiter", far: 1070412, radius: 2634.1, days: 7.1546, colour: 0x9c8f80), Moon(name: "Calisto", of: "jupiter", far: 1882709, radius: 2410.3, days: 16.689, colour: 0x6e6257),
        Moon(name: "Encélado", of: "saturn", far: 237948, radius: 252.1, days: 1.3702, colour: 0xf0f4f7), Moon(name: "Reia", of: "saturn", far: 527108, radius: 763.8, days: 4.5182, colour: 0xc8c4bd), Moon(name: "Titã", of: "saturn", far: 1221870, radius: 2574.7, days: 15.945, colour: 0xd9a24a),
        Moon(name: "Titânia", of: "uranus", far: 435910, radius: 788.4, days: 8.7062, colour: 0xb3aaa2), Moon(name: "Oberon", of: "uranus", far: 583520, radius: 761.4, days: 13.463, colour: 0x9d9088), Moon(name: "Tritão", of: "neptune", far: 354759, radius: 1353.4, days: -5.8769, colour: 0xd6c4bd), Moon(name: "Caronte", of: "pluto", far: 19591, radius: 606, days: 6.3872, colour: 0xa59c93)]

    static func days(_ d: Date) -> Double { d.timeIntervalSince1970 / 86400 - 10957.5 }
    static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: (t + 10957.5) * 86400) }
    private static let rad = Double.pi / 180
    static func around(_ a: Double) -> Double { let b = a.truncatingRemainder(dividingBy: 360); return b < 0 ? b + 360 : b }

    /// Kepler's equation.
    static func bend(_ m: Double, _ e: Double) -> Double {
        var x = e < 0.8 ? m : Double.pi
        for _ in 0..<12 { let d = (x - e * sin(x) - m) / (1 - e * cos(x)); x -= d; if abs(d) < 1e-10 { break } }
        return x
    }

    /// From the Sun, in au: x to the spring point, y a quarter turn on, z north of the Earth's orbit.
    static func place(_ p: Planet, _ t: Double) -> SIMD3<Double> {
        let c = t / 36525, a = p.a + p.ad * c, e = p.e + p.ed * c, i = (p.i + p.id_ * c) * rad, l = p.l + p.ld * c, w = p.w + p.wd * c, n = (p.n + p.nd * c) * rad
        var m = around(l - w); if m > 180 { m -= 360 }
        return ring(p: a, e, i, w * rad - n, n, bend(m * rad, e))
    }
    private static func ring(p a: Double, _ e: Double, _ i: Double, _ w: Double, _ n: Double, _ x: Double) -> SIMD3<Double> {
        let u = a * (cos(x) - e), v = a * (1 - e * e).squareRoot() * sin(x)
        let cw = cos(w), sw = sin(w), cn = cos(n), sn = sin(n), ci = cos(i), si = sin(i)
        let ux = cw * cn - sw * sn * ci, vx = -sw * cn - cw * sn * ci, uy = cw * sn + sw * cn * ci, vy = -sw * sn + cw * cn * ci
        return SIMD3(ux * u + vx * v, uy * u + vy * v, sw * si * u + cw * si * v)
    }
    static func path(_ p: Planet, _ n: Int = 180) -> [SIMD3<Double>] { (0..<n).map { ring(p: p.a, p.e, p.i * rad, (p.w - p.n) * rad, p.n * rad, Double($0) / Double(n) * 2 * .pi) } }

    /// The Moon as seen from the Earth: longitude and latitude in degrees, distance in km. The largest terms of Meeus, chapter 47.
    static func moon(_ t: Double) -> (lon: Double, lat: Double, far: Double) {
        let c = t / 36525
        let l = 218.3164477 + 481267.88123421 * c, d = (297.8501921 + 445267.1114034 * c) * rad, m = (357.5291092 + 35999.0502909 * c) * rad, a = (134.9633964 + 477198.8675055 * c) * rad, f = (93.2720950 + 483202.0175233 * c) * rad
        var x: Double = 6.288774 * sin(a) + 1.274027 * sin(2 * d - a)
        x += 0.658314 * sin(2 * d) + 0.213618 * sin(2 * a)
        x -= 0.185116 * sin(m) + 0.114332 * sin(2 * f)
        x += 0.058793 * sin(2 * d - 2 * a) + 0.057066 * sin(2 * d - m - a)
        x += 0.053322 * sin(2 * d + a) + 0.045758 * sin(2 * d - m)
        x -= 0.040923 * sin(m - a) + 0.034720 * sin(d) + 0.030383 * sin(m + a)
        x += 0.015327 * sin(2 * d - 2 * f) - 0.012528 * sin(a + 2 * f) + 0.010980 * sin(a - 2 * f)
        x += 0.010675 * sin(4 * d - a) + 0.010034 * sin(3 * a) + 0.008548 * sin(4 * d - 2 * a)
        var y: Double = 5.128122 * sin(f) + 0.280602 * sin(a + f)
        y += 0.277693 * sin(a - f) + 0.173237 * sin(2 * d - f)
        y += 0.055413 * sin(2 * d - a + f) + 0.046271 * sin(2 * d - a - f)
        y += 0.032573 * sin(2 * d + f) + 0.017198 * sin(2 * a + f)
        var r: Double = 385000.56 - 20905.355 * cos(a) - 3699.111 * cos(2 * d - a)
        r -= 2955.968 * cos(2 * d) + 569.925 * cos(2 * a)
        r += 48.888 * cos(m) + 246.158 * cos(2 * d - 2 * a) - 152.138 * cos(2 * d - m - a) - 170.733 * cos(2 * d + a)
        return (around(l + x), y, r)
    }

    /// The Sun as seen from the Earth, degrees along the ecliptic.
    static func sun(_ t: Double) -> Double {
        let c = t / 36525, m = (357.52911 + 35999.05029 * c) * rad
        let k: Double = (1.914602 - 0.004817 * c) * sin(m) + 0.019993 * sin(2 * m) + 0.000289 * sin(3 * m)
        return around(280.46646 + 36000.76983 * c + k - 0.00569)
    }
    /// 0 new, 90 first quarter, 180 full, 270 last quarter.
    static func phase(_ t: Double) -> Double { around(moon(t).lon - sun(t)) }
    /// Universal time is a little behind the even time of the orbits.
    static let late = 69.0 / 86400

    struct Event: Sendable { let at: Date, name: String, icon: String, note: String }

    /// When something next goes through zero, from below.
    private static func cross(_ from: Double, step: Double, until: Double, _ f: (Double) -> Double) -> Double? {
        var a = from, x = f(a)
        while a < until {
            let b = a + step, y = f(b)
            if x < 0, y >= 0, y - x < 90 { var p = a, q = b; for _ in 0..<40 { let m = (p + q) / 2; if f(m) < 0 { p = m } else { q = m } }; return (p + q) / 2 }
            a = b; x = y
        }
        return nil
    }
    private static func signed(_ a: Double) -> Double { let b = around(a); return b > 180 ? b - 360 : b }

    static func nextMoon(_ target: Double, after t: Double) -> Double? { cross(t, step: 1, until: t + 40) { signed(phase($0) - target) } }

    /// The next things to see: moons, eclipses, seasons, and planets at their nearest.
    static func events(after d: Date) -> [Event] {
        let t0 = days(d) + late; var out: [Event] = []
        for (k, n, i) in [(0.0, "Lua nova", "moon.fill"), (90, "Quarto crescente", "moon.haze.fill"), (180, "Lua cheia", "circle.fill"), (270, "Quarto minguante", "moon.fill")] { if let t = nextMoon(k, after: t0) { out.append(Event(at: date(t - late), name: n, icon: i, note: "")) } }
        // The Moon crosses the line between Earth and Sun, or the shadow of the Earth.
        var t = t0, sun = 0, moon = 0
        while t < t0 + 900, sun < 2 || moon < 2 {
            if sun < 2, let n = nextMoon(0, after: t), let e = solar(n) { sun += 1; out.append(e) }
            if moon < 2, let f = nextMoon(180, after: t), let e = lunar(f) { moon += 1; out.append(e) }
            t += 29.53
        }
        for (k, n) in [(0.0, "Equinócio de março"), (90, "Solstício de junho"), (180, "Equinócio de setembro"), (270, "Solstício de dezembro")] { if let t = cross(t0, step: 5, until: t0 + 370, { signed(Sky.sun($0) - k) }) { out.append(Event(at: date(t - late), name: n, icon: "sun.max.fill", note: "")) } }
        for p in planets where p.a > 1.2 && p.id != "pluto" {
            if let t = cross(t0, step: 4, until: t0 + 800, { x in let e = place(planets[2], x), q = place(p, x) - e; return signed(atan2(q.y, q.x) / rad - Sky.sun(x) - 180) * -1 }) { out.append(Event(at: date(t - late), name: "\(p.name) em oposição", icon: "scope", note: "Melhor época para ver")) }
        }
        var seen = Set<String>()
        return out.sorted { $0.at < $1.at }.filter { seen.insert("\($0.name) \(Int($0.at.timeIntervalSince1970 / 86400 / 2))").inserted }
    }

    /// How far the shadow passes from the middle of the Earth, in Earth radii.
    private static func gap(_ t: Double) -> Double { abs(tan(moon(t).lat * rad)) * moon(t).far * cos(5.6 * rad) / 6378.14 }
    static func solar(_ t: Double) -> Event? {
        let g = gap(t), far = moon(t).far; guard g < 1.55 else { return nil }
        let au = simd_length(place(planets[2], t)), sunSize = 959.63 / au, moonSize = 206265 * 1737.4 / (far - 6378 * max(0, 1 - g * g).squareRoot())
        let kind = g > 0.997 ? "parcial" : moonSize > sunSize ? "total" : "anular"
        return Event(at: date(t - late), name: "Eclipse solar \(kind)", icon: "sun.min.fill", note: "Só se vê em parte da Terra")
    }
    static func lunar(_ t: Double) -> Event? {
        let m = moon(t), g = abs(tan(m.lat * rad)) * m.far * cos(5.6 * rad), dist = simd_length(place(planets[2], t)) * 149597870.7
        let core = (6378.14 - m.far * (696000 - 6378.14) / dist) * 1.02, half = (6378.14 + m.far * (696000 + 6378.14) / dist) * 1.02, r = 1737.4
        guard g < half + r else { return nil }
        let kind = g < core - r ? "total" : g < core + r ? "parcial" : "penumbral"
        return Event(at: date(t - late), name: "Eclipse lunar \(kind)", icon: "circle.lefthalf.filled", note: kind == "penumbral" ? "Quase não se percebe" : "Visto de toda a metade da Terra que está de noite")
    }

    /// Sidereal time in degrees at a longitude (east positive).
    static func turned(_ d: Date, lon: Double) -> Double { around(280.46061837 + 360.98564736629 * days(d) + lon) }

    /// From right ascension and declination to a direction in the room: y up, north towards -z, east towards +x.
    static func room(ra: Double, dec: Double, turned s: Double, lat: Double) -> SIMD3<Float> {
        let h = s * rad - ra, f = lat * rad
        let up = sin(f) * sin(dec) + cos(f) * cos(dec) * cos(h), north = cos(f) * sin(dec) - sin(f) * cos(dec) * cos(h), east = -cos(dec) * sin(h)
        return SIMD3(Float(east), Float(up), Float(-north))
    }
    /// Ecliptic longitude and latitude in degrees to right ascension and declination.
    static func equator(_ lon: Double, _ lat: Double) -> (ra: Double, dec: Double) {
        let l = lon * rad, b = lat * rad, e = 23.4393 * rad
        return (atan2(sin(l) * cos(e) - tan(b) * sin(e), cos(l)), asin(sin(b) * cos(e) + cos(b) * sin(e) * sin(l)))
    }
    /// A planet seen from the Earth.
    static func seen(_ p: Planet, _ t: Double) -> (ra: Double, dec: Double, far: Double) {
        let q = place(p, t) - place(planets[2], t), far = simd_length(q), r = equator(atan2(q.y, q.x) / rad, asin(q.z / far) / rad); return (r.ra, r.dec, far)
    }
}

/// Bodies that pull each other, for the gravity table. Units: the pull of a body of mass 1 at distance 1 is 1.
struct Pull: Sendable {
    struct Body: Sendable { var at: SIMD3<Double>, go: SIMD3<Double>, mass: Double, size: Double, id: Int, colour: Int }
    var bodies: [Body] = [], joined: [(Int, Int)] = []
    private static let soft = 0.0004

    private func pulls() -> [SIMD3<Double>] {
        var a = [SIMD3<Double>](repeating: .zero, count: bodies.count)
        for i in bodies.indices { for j in (i + 1)..<max(i + 1, bodies.count) {
            let d = bodies[j].at - bodies[i].at, r = simd_length_squared(d) + Pull.soft, k = 1 / (r * r.squareRoot())
            a[i] += d * (bodies[j].mass * k); a[j] -= d * (bodies[i].mass * k)
        } }
        return a
    }
    /// Leapfrog, which keeps the energy, in small steps.
    mutating func step(_ dt: Double) {
        joined = []; let n = max(1, Int((dt / 0.002).rounded(.up))), h = dt / Double(n); var a = pulls()
        for _ in 0..<n {
            for i in bodies.indices { bodies[i].go += a[i] * (h / 2); bodies[i].at += bodies[i].go * h }
            a = pulls(); for i in bodies.indices { bodies[i].go += a[i] * (h / 2) }
            if touch() { a = pulls() }
        }
    }
    private mutating func touch() -> Bool {
        var hit = false, i = 0
        while i < bodies.count {
            var j = i + 1
            while j < bodies.count {
                if simd_distance(bodies[i].at, bodies[j].at) < (bodies[i].size + bodies[j].size) * 0.8 {
                    var a = bodies[i], b = bodies[j]; if b.mass > a.mass { swap(&a, &b) }
                    let m = a.mass + b.mass; joined.append((a.id, b.id)); a.at = (a.at * a.mass + b.at * b.mass) / m; a.go = (a.go * a.mass + b.go * b.mass) / m; a.size = pow(pow(a.size, 3) + pow(b.size, 3), 1.0 / 3); a.mass = m
                    bodies[i] = a; bodies.remove(at: j); hit = true
                } else { j += 1 }
            }
            i += 1
        }
        return hit
    }
    var energy: Double {
        var e = 0.0
        for i in bodies.indices { e += bodies[i].mass * simd_length_squared(bodies[i].go) / 2; for j in (i + 1)..<max(i + 1, bodies.count) { e -= bodies[i].mass * bodies[j].mass / (simd_length_squared(bodies[i].at - bodies[j].at) + Pull.soft).squareRoot() } }
        return e
    }
    /// How fast something must go sideways to stay in a round orbit.
    static func round(_ mass: Double, _ r: Double) -> Double { r > 0 ? (mass * r * r / pow(r * r + soft, 1.5)).squareRoot() : 0 }
}
