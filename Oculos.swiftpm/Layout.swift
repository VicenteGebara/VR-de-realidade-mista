import Foundation

/// One monitor's place in the picture of the whole computer, in points.
struct Cut: Equatable, Sendable {
    var x: Int, y: Int, w: Int, h: Int
    static func even(_ n: Int, _ w: Int, _ h: Int) -> [Cut] { (0..<n).map { i in Cut(x: w * i / n, y: 0, w: w * (i + 1) / n - w * i / n, h: h) } }
}

/// Finds out where each monitor is. The computer sends one picture of all of them and does not say where one ends.
/// But where no monitor reaches the picture stays black, and monitors come in known sizes.
final class MonitorFinder: @unchecked Sendable {
    private var now: [Cut] = [], sure = false, looked: TimeInterval = -100, size = (0, 0)

    private let queue = DispatchQueue(label: "oculos.monitors", qos: .utility), lock = NSLock()
    private var waiting = false, last: TimeInterval = -100

    /// The picture changed. A look follows a moment later, also when nothing changes after that, and never more than one every two seconds.
    /// It only reads, so at worst it sees a picture that is half new, and then the next look puts it right.
    func changed(_ c: Canvas, _ found: @escaping @Sendable ([Cut]) -> Void) {
        let time = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard !waiting else { return }
        waiting = true
        queue.asyncAfter(deadline: .now() + max(0.15, last + 2.1 - time)) { [self] in
            lock.lock(); waiting = false; last = ProcessInfo.processInfo.systemUptime; let t = last; lock.unlock()
            if let r = look(c, t) { found(r) }
        }
    }

    /// Says how to cut when that is new. A first look is right away, and later ones come only now and then.
    func look(_ c: Canvas, _ time: TimeInterval) -> [Cut]? {
        if size != (c.width, c.height) { size = (c.width, c.height); now = []; sure = false; looked = -100 }
        guard time - looked > 2 else { return nil }
        looked = time
        // What was found holds until something shows up where there should be nothing.
        if sure, MonitorFinder.empty(c, outside: now) { return nil }
        let r = MonitorFinder.find(c); sure = r.sure
        if r.cuts == now { return nil }
        now = r.cuts; return now
    }

    /// The usual heights for each width, the likeliest first. When Windows enlarges one monitor more than the other,
    /// TightVNC sees it smaller or larger than it is, so those sizes are here too: 2560 × 1600 at 125% looks like 2048 × 1280.
    private static let sizes: [(Int, [Int])] = [
        (768, [1024, 1366]), (800, [1280]), (900, [1600, 1440]), (1024, [768, 1280]), (1050, [1680]), (1080, [1920, 2560]), (1152, [864, 2048]), (1200, [1920, 1600]),
        (1280, [720, 800, 1024, 960]), (1360, [768]), (1366, [768]), (1400, [1050]), (1440, [900, 960, 2560, 3440]), (1463, [914, 823]), (1536, [864, 1024, 960]), (1600, [900, 1200, 1000, 2560]),
        (1680, [1050]), (1707, [1067, 960]), (1800, [1200]), (1920, [1080, 1200, 1280]), (2048, [1280, 1152, 1536]), (2160, [1440, 1350, 3840]), (2240, [1400]), (2256, [1504]), (2304, [1440, 1536]), (2400, [1350, 1500, 1600]),
        (2496, [1664]), (2520, [1680]), (2560, [1440, 1600, 1080]), (2736, [1824]), (2880, [1800, 1920, 1620]), (3000, [2000]), (3072, [1920, 1728]), (3200, [1800, 2000]),
        (3440, [1440]), (3456, [2160]), (3840, [2160, 1080, 1600, 2400]), (5120, [1440, 2160, 2880]),
    ]
    static func known(_ w: Int, _ h: Int) -> Bool { sizes.contains { $0.0 == w && $0.1.contains(h) } }

    /// A mark in a compressed picture spreads this far around an edge.
    private static let blur = 16, slack = 8
    @inline(__always) private static func black(_ p: UInt32) -> Bool { p & 0x00f0_f0f0 == 0 }

    static func find(_ c: Canvas) -> (cuts: [Cut], sure: Bool) {
        let w = c.width, h = c.height, base = c.base, n = Computer.guess(CGSize(width: w, height: h)), even = Cut.even(n, w, h)
        // How much is black above and below in every fourth column.
        let many = (w + 3) / 4
        var above = [Int](repeating: h, count: many), below = above
        above.withUnsafeMutableBufferPointer { a in below.withUnsafeMutableBufferPointer { b in
            var i = 0
            while i < many {
                var p = base + i * 4, y = 0
                while y < h, black(p.pointee) { p += w; y += 1 }
                a[i] = y
                if y < h { p = base + (h - 1) * w + i * 4; y = 0; while black(p.pointee) { p -= w; y += 1 }; b[i] = y }
                i += 1
            }
        } }

        /// How much of the height changes colour from one side of a line to the other.
        var seams: [Int: Float] = [:]
        func seam(_ x: Int) -> Float {
            if let s = seams[x] { return s }
            var k = 0, all = 0, y = 0
            while y < h {
                let p = base[y * w + x - 3], q = base[y * w + x + 2]; var d = 0
                for s: UInt32 in [0, 8, 16] { d = max(d, abs(Int(p >> s & 255) - Int(q >> s & 255))) }
                if d > 40 { k += 1 }
                all += 1; y += 2
            }
            let s = Float(k) / Float(max(1, all)); seams[x] = s; return s
        }
        /// The monitors of a width that could be at `x`, given what is black there.
        func fits(_ x: Int, _ width: Int, _ heights: [Int]) -> [Cut] {
            var a = h, b = h, i = (x + blur + 3) / 4
            while i * 4 < x + width - blur { a = min(a, above[i]); b = min(b, below[i]); i += 1 }
            // Nothing at all to see there: the likeliest one, at the top.
            if a >= h { return heights.first { $0 <= h }.map { [Cut(x: x, y: 0, w: width, h: $0)] } ?? [] }
            var out: [Cut] = []
            for tall in heights where tall <= h && h - a - b <= tall + slack {
                // The bar of Windows is at the bottom, so what is seen last is the lower edge, unless that would leave something out above.
                let low = max(0, h - b - tall), y = min(low, h - tall)
                out.append(Cut(x: x, y: y <= slack ? 0 : h - tall - y <= slack ? h - tall : y, w: width, h: tall))
            }
            return out
        }

        var best: [Cut] = [], top: Float = 0
        func go(_ x: Int, _ found: [Cut], _ seen: Float) {
            for (width, heights) in sizes where x + width <= w {
                let end = x + width
                if end < w, found.count >= 3 || w - end < 768 { continue }
                let s = end < w ? seam(end) : 0
                if end < w, s < 0.01 { continue }
                for f in fits(x, width, heights) {
                    let all = found + [f]
                    if end < w { go(end, all, seen + s); continue }
                    // Together they go from the top of the picture to the bottom.
                    guard all.count > 1, all.contains(where: { $0.y == 0 }), all.contains(where: { $0.y + $0.h == h }) else { continue }
                    let filled = all.reduce(0) { $0 + $1.w * $1.h }, bare = 1 - Float(filled) / Float(w * h)
                    // An earlier height is the likelier one, so a later one has to be clearly better.
                    let score = bare + (seen + s) / Float(all.count - 1) / 2 - 0.03 * Float(all.count)
                    if score > top + 0.0001 { top = score; best = all }
                }
            }
        }
        if w > 1500 { go(0, [], 0) }
        guard !best.isEmpty else { return (even, false) }
        var plain: Float = known(w / n, h) ? 0.3 : 0
        if n > 1 { var s: Float = 0; for i in 1..<n { s += seam(w * i / n) }; plain += s / Float(n - 1) / 2 }
        plain -= 0.03 * Float(n)
        return top > plain + 0.05 ? (best, true) : (even, false)
    }

    /// Whether there is still nothing where no monitor is.
    static func empty(_ c: Canvas, outside cuts: [Cut]) -> Bool {
        for f in cuts {
            for (from, to) in [(0, f.y - blur), (f.y + f.h + blur, c.height)] where to > from {
                var y = from, lit = 0
                while y < to {
                    var x = f.x + blur; let row = c.base + y * c.width
                    while x < f.x + f.w - blur { if !black(row[x]) { lit += 1 }; x += 4 }
                    y += 4
                }
                if lit > 8 { return false }
            }
        }
        return true
    }
}
