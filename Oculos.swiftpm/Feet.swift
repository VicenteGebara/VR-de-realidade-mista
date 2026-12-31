import ARKit
import SceneKit

/// One foot on the floor: from the toe back towards the heel.
struct Foot {
    var toe: V3, heel: V3
    var speed = V3()
    var time: TimeInterval = 0
}

/// The colours of the shoes, learnt by seeing the same piece of floor without and with them.
struct ShoeColours {
    private(set) var isShoe: [Bool]

    static let bins = 2048
    static func bin(_ y: UInt8, _ b: UInt8, _ r: UInt8) -> Int { Int(y >> 5) << 8 | Int(b >> 4) << 4 | Int(r >> 4) }

    /// Nil when the shoes look too much like the floor.
    init?(shoe: [Float], floor: [Float]) {
        let a = max(1, shoe.reduce(0, +)), b = max(1, floor.reduce(0, +))
        var yes = [Bool](repeating: false, count: ShoeColours.bins), kept: Float = 0, wrong: Float = 0
        for i in 0..<ShoeColours.bins {
            let s = shoe[i] / a, f = floor[i] / b
            if s > 0.004, s > f * 4 { yes[i] = true; kept += s; wrong += f }
        }
        guard kept > 0.4, wrong < 0.12 else { return nil }
        isShoe = yes
    }

    /// The colours of both shoes together. Those that the floor also has most of are left out, so that the floor is not taken for a foot.
    init?(joining all: [ShoeColours], floor: [Float]) {
        guard !all.isEmpty else { return nil }
        let b = max(1, floor.reduce(0, +))
        var yes = (0..<ShoeColours.bins).map { i in all.contains { $0.isShoe[i] } }
        let shared = yes.indices.filter { yes[$0] && floor[$0] > 0 }.sorted { floor[$0] > floor[$1] }
        var wrong = shared.reduce(Float(0)) { $0 + floor[$1] / b }
        for i in shared where wrong > 0.12 { yes[i] = false; wrong -= floor[i] / b }
        isShoe = yes
    }

    /// 0 when two pieces of picture have the same colours, 1 when they share none.
    static func difference(_ a: [Float], _ b: [Float]) -> Float {
        let x = max(1, a.reduce(0, +)), y = max(1, b.reduce(0, +)); var same: Float = 0
        for i in a.indices { same += min(a[i] / x, b[i] / y) }
        return 1 - same
    }
}

/// One camera picture and what is known about it. The pointers live only while the picture is locked.
struct FloorView {
    struct Plane {
        let data: UnsafeRawPointer, width: Int, height: Int, stride: Int
    }
    var person: Plane?      // a byte for each point, above 127 where the iPad sees a person
    var depth: Plane?       // metres, as 32 bit numbers
    var luma: Plane?, chroma: Plane?
    var solid: DepthView?   // what the LiDAR measured
    var pose: M4            // the camera in the room, x to the right of the picture and y up
    var optics: SIMD4<Float> // focal lengths and centre, as parts of the picture's width and height
    var ahead: V3           // level, the way the person faces
    var floor: Float

    static let across = 128, down = 96

    struct Look { var inside: [Float], around: [Float], seen: Float }

    /// Colours of the points that fall inside one mark on the floor, and around it.
    func colours(inside m: V3, ahead way: V3) -> Look {
        var a = [Float](repeating: 0, count: ShoeColours.bins), b = a, n = 0
        guard let luma, let chroma else { return Look(inside: a, around: b, seen: 0) }
        let side = V3(-way.z, 0, way.x)
        for i in -5...5 {
            for j in -9...9 {
                let s = Float(i) * 0.016, f = Float(j) * 0.022, near = (s / 0.045) * (s / 0.045) + (f / 0.13) * (f / 0.13)
                guard let c = colour(at: m + side * s + way * f, luma, chroma) else { continue }
                if near < 1 { a[c] += 1; n += 1 } else if near > 2.6 { b[c] += 1 }
            }
        }
        return Look(inside: a, around: b, seen: Float(n) / 63) // 63 points of the mark count as inside
    }

    private func colour(at p: V3, _ luma: Plane, _ chroma: Plane) -> Int? {
        let d = p - pose.origin, z = -simd_dot(d, pose.columns.2.xyz)
        guard z > 0.1 else { return nil }
        let u = simd_dot(d, pose.columns.0.xyz) / z * optics.x + optics.z, v = -simd_dot(d, pose.columns.1.xyz) / z * optics.y + optics.w
        guard u > 0.01, u < 0.99, v > 0.01, v < 0.99 else { return nil }
        return FloorView.colour(u, v, luma, chroma)
    }

    @inline(__always)
    static func colour(_ u: Float, _ v: Float, _ luma: Plane, _ chroma: Plane) -> Int {
        let y = luma.data.load(fromByteOffset: Int(v * Float(luma.height)) * luma.stride + Int(u * Float(luma.width)), as: UInt8.self)
        let k = Int(v * Float(chroma.height)) * chroma.stride + Int(u * Float(chroma.width)) * 2
        return ShoeColours.bin(y, chroma.data.load(fromByteOffset: k, as: UInt8.self), chroma.data.load(fromByteOffset: k + 1, as: UInt8.self))
    }

    // The floor in front of the person, in squares of 3 cm.
    private static let cell: Float = 0.03, wide = 64, long = 72, back: Float = -0.4

    /// Feet by what stands up from the floor when there is a LiDAR, whatever their colour; the rest by the outline of the legs and the colour of the shoes.
    func feet(_ shoes: ShoeColours?, last: [V3]) -> [Foot] {
        var all = raised(last: last)
        guard all.count < 2 else { return all }
        for f in flatFeet(shoes, last: last) where all.count < 2 {
            let m = (f.toe + f.heel) / 2
            if all.allSatisfy({ simd_distance($0.toe, f.toe) > 0.15 && simd_distance(($0.toe + $0.heel) / 2, m) > 0.12 }) { all.append(f) }
        }
        return all
    }

    /// Feet that the LiDAR sees as things between 3 and 22 cm above the floor, with a leg on top.
    func raised(last: [V3]) -> [Foot] {
        guard let solid, pose.origin.y - floor > 0.4 else { return [] }
        let wide = FloorView.wide, long = FloorView.long, cell = FloorView.cell, side = V3(-ahead.z, 0, ahead.x)
        let o = pose.origin, c0 = pose.columns.0.xyz, c1 = pose.columns.1.xyz, c2 = pose.columns.2.xyz
        var pts: [(Int, Float, Bool)] = [], level: [Float] = []
        for y in stride(from: 1, to: solid.height, by: 2) {
            let v = (Float(y) + 0.5) / Float(solid.height), row = c1 * (-(v - optics.w) / optics.y) - c2
            for x in stride(from: 1, to: solid.width, by: 2) {
                guard let d = solid.at(x, y), d < 3 else { continue }
                let u = (Float(x) + 0.5) / Float(solid.width), p = (row + c0 * ((u - optics.z) / optics.x)) * d, h = o.y + p.y - floor
                guard h < 0.75 else { continue }
                if abs(h) < 0.06 { level.append(h) }
                let f = p.x * ahead.x + p.z * ahead.z, s = p.x * side.x + p.z * side.z
                guard f > FloorView.back, s > -0.95 else { continue }
                let a = Int((f - FloorView.back) / cell), b = Int(s / cell + Float(wide) / 2)
                guard a < long, b >= 0, b < wide else { continue }
                let edge = x < 6 || y < 6 || x > solid.width - 7 || y > solid.height - 7
                pts.append((a * wide + b, h, edge))
            }
        }
        // The floor as measured here and now, because the level found earlier can be a centimetre or two off.
        let base = level.count > 100 ? level.sorted()[level.count / 2] : 0
        var low = [UInt8](repeating: 0, count: wide * long), leg = low
        for (i, h, edge) in pts {
            if h - base > 0.22 { leg[i] = 1 } else if h - base > 0.03 { low[i] = max(low[i], edge ? 2 : 1) }
        }
        let body = SIMD2(Float(wide) / 2, (-0.25 - FloorView.back) / cell), eye = flat(o)
        var out: [Foot] = []
        for start in low.indices where low[start] > 0 {
            var cells: [SIMD2<Float>] = [], edge = low[start] == 2, legs = 0, todo = [start]; low[start] = 0
            while let k = todo.popLast() {
                let x = k % wide, y = k / wide; cells.append(SIMD2(Float(x) + 0.5, Float(y) + 0.5))
                for dy in -1...1 { for dx in -1...1 {
                    let a = x + dx, b = y + dy
                    guard a >= 0, a < wide, b >= 0, b < long else { continue }
                    if leg[b * wide + a] > 0 { leg[b * wide + a] = 0; legs += 1 }
                    if low[b * wide + a] > 0 { edge = edge || low[b * wide + a] == 2; low[b * wide + a] = 0; todo.append(b * wide + a) }
                } }
            }
            // Boxes and furniture are too large. A small thing without a leg on it is a foot only where the picture cuts the leg off, or where a foot just was.
            guard cells.count >= 8, cells.count < 150 else { continue }
            let known = last.contains { l in cells.contains { simd_distance(place($0), flat(l)) < 0.15 } }
            guard legs >= 3 || edge || known else { continue }
            for part in halves(cells) {
                guard let end = part.max(by: { simd_distance($0, body) < simd_distance($1, body) }) else { continue }
                let close = part.filter { simd_distance($0, end) < 0.05 / cell }, toe = close.reduce(SIMD2<Float>(), +) / Float(close.count)
                guard simd_distance(place(toe), eye) < 1.5 else { continue }
                let foot = part.filter { simd_distance($0, toe) < 0.24 / cell }
                var way = foot.reduce(SIMD2<Float>(), +) / Float(foot.count) - toe
                let l = (way.x * way.x + way.y * way.y).squareRoot(); way = l > 0.5 ? way / l : (body - toe) / max(0.001, simd_distance(body, toe))
                out.append(Foot(toe: place(toe), heel: place(toe + way * (0.22 / cell))))
            }
        }
        return Array(out.sorted { simd_distance($0.toe, eye) < simd_distance($1.toe, eye) }.prefix(2))
    }

    /// Two feet side by side make one group, which is too much for one foot.
    private func halves(_ all: [SIMD2<Float>]) -> [[SIMD2<Float>]] {
        guard all.count > 50, var a = all.min(by: { $0.x < $1.x }), var b = all.max(by: { $0.x < $1.x }), (b.x - a.x) * FloorView.cell > 0.15 else { return [all] }
        var one: [SIMD2<Float>] = [], two = one
        a.y = 0; b.y = 0 // feet lie next to each other, so only the side counts
        for _ in 0..<6 {
            one = all.filter { abs($0.x - a.x) <= abs($0.x - b.x) }; two = all.filter { abs($0.x - a.x) > abs($0.x - b.x) }
            guard !one.isEmpty, !two.isEmpty else { return [all] }
            a.x = one.map(\.x).reduce(0, +) / Float(one.count); b.x = two.map(\.x).reduce(0, +) / Float(two.count)
        }
        return one.count >= 8 && two.count >= 8 ? [one, two] : [all]
    }

    /// Feet are where a leg ends furthest from the body, once everything is laid flat on the floor.
    private func flatFeet(_ shoes: ShoeColours?, last: [V3]) -> [Foot] {
        let wide = FloorView.wide, long = FloorView.long, cell = FloorView.cell
        var grid = [UInt8](repeating: 0, count: wide * long)
        let o = pose.origin, c0 = pose.columns.0.xyz, c1 = pose.columns.1.xyz, c2 = pose.columns.2.xyz
        let level = floor + 0.05 - o.y, side = V3(-ahead.z, 0, ahead.x)
        guard level < -0.4 else { return [] }
        let known = shoes?.isShoe ?? []
        for j in 0..<FloorView.down {
            let v = (Float(j) + 0.5) / Float(FloorView.down), row = c1 * (-(v - optics.w) / optics.y) - c2
            for i in 0..<FloorView.across {
                let u = (Float(i) + 0.5) / Float(FloorView.across)
                var kind: UInt8 = 0
                if let m = person, m.data.load(fromByteOffset: Int(v * Float(m.height)) * m.stride + Int(u * Float(m.width)), as: UInt8.self) > 127 { kind = 2 }
                else if !known.isEmpty, let luma, let chroma, known[FloorView.colour(u, v, luma, chroma)] { kind = 1 }
                if kind == 0 { continue }
                let d = row + c0 * ((u - optics.z) / optics.x)
                guard d.y < -0.25 else { continue }
                let t = level / d.y
                // A hand or a knee is far above the floor, which its distance gives away.
                if kind == 2, let m = depth {
                    let far = m.data.load(fromByteOffset: Int(v * Float(m.height)) * m.stride + Int(u * Float(m.width)) * 4, as: Float.self)
                    if far > 0.05, far < t * 0.74 { continue }
                }
                let x = d.x * t, z = d.z * t
                let f = x * ahead.x + z * ahead.z, s = x * side.x + z * side.z
                let a = Int((f - FloorView.back) / cell), b = Int(s / cell + Float(wide) / 2)
                guard f > FloorView.back, a < long, s > -0.95, b < wide else { continue }
                if grid[a * wide + b] < kind { grid[a * wide + b] = kind }
            }
        }
        var out: [Foot] = []
        for blob in blobs(&grid, last: last) { out += tips(blob) }
        return Array(out.sorted { simd_length($0.toe - flat(o)) < simd_length($1.toe - flat(o)) }.prefix(2))
    }

    private func flat(_ p: V3) -> V3 { V3(p.x, floor, p.z) }

    private func place(_ c: SIMD2<Float>) -> V3 {
        flat(pose.origin) + ahead * (c.y * FloorView.cell + FloorView.back) + V3(-ahead.z, 0, ahead.x) * ((c.x - Float(FloorView.wide) / 2) * FloorView.cell)
    }

    /// Groups of squares that touch. A group known only by its colour must belong to the body, or be where a foot just was.
    private func blobs(_ grid: inout [UInt8], last: [V3]) -> [[SIMD2<Float>]] {
        let wide = FloorView.wide, long = FloorView.long
        var out: [[SIMD2<Float>]] = [], todo: [Int] = []
        for start in grid.indices where grid[start] > 0 {
            var cells: [SIMD2<Float>] = [], person = 0
            todo.append(start); var kind = grid[start]; grid[start] = 0; if kind == 2 { person += 1 }
            while let k = todo.popLast() {
                let x = k % wide, y = k / wide; cells.append(SIMD2(Float(x) + 0.5, Float(y) + 0.5))
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                    let a = x + dx, b = y + dy
                    guard a >= 0, a < wide, b >= 0, b < long else { continue }
                    kind = grid[b * wide + a]; if kind == 0 { continue }
                    if kind == 2 { person += 1 }
                    grid[b * wide + a] = 0; todo.append(b * wide + a)
                }
            }
            guard cells.count >= 8 else { continue }
            if person < 4 {
                let near = cells.contains { c in simd_distance(place(c), flat(pose.origin)) < 0.3 || last.contains { simd_distance(place(c), flat($0)) < 0.3 } }
                guard near, cells.count < 160 else { continue }
            }
            out.append(cells)
        }
        return out
    }

    private func tips(_ blob: [SIMD2<Float>]) -> [Foot] {
        // The body stands a little behind the iPad.
        let cell = FloorView.cell, half: Float = Float(FloorView.wide) / 2, behind: Float = (-0.25 - FloorView.back) / cell, body = SIMD2<Float>(half, behind)
        var left = blob, out: [Foot] = [], first: (Float, Float)? // which side the first leg is on, and how far its foot reaches
        while out.count < 2, left.count >= 8 {
            guard let end = left.max(by: { simd_distance($0, body) < simd_distance($1, body) }) else { break }
            let far = simd_distance(end, body), close = left.filter { simd_distance($0, end) < 0.07 / cell }
            guard far > 1, close.count >= 4 else { left.removeAll { simd_distance($0, end) < 0.07 / cell }; continue }
            var sum = SIMD2<Float>(); for c in close { sum += c }
            let toe: SIMD2<Float> = sum / Float(close.count), away: Float = max(0.001, simd_distance(body, toe)), way: SIMD2<Float> = (body - toe) / away
            func off(_ c: SIMD2<Float>) -> (Float, Float) { let d = c - toe; let along: Float = d.x * way.x + d.y * way.y, across: Float = d.x * way.y - d.y * way.x; return (along, across) }
            // The thigh of the same leg sticks out on the outer side and looks like another foot, but much nearer to the body.
            if let one = first, (toe.x - body.x) * one.0 > 0, far < one.1 * 0.85 { left.removeAll { simd_distance($0, end) < 0.07 / cell }; continue }
            // Too wide for a foot: a hand near the camera, or someone sitting.
            let across = left.map(off).filter { $0.0 > 0.02 / cell && $0.0 < 0.1 / cell && abs($0.1) < 0.2 / cell }.map(\.1)
            let width = ((across.max() ?? 0) - (across.min() ?? 0)) * cell
            let foot = left.filter { simd_distance($0, toe) < 0.24 / cell }
            if width < 0.32, foot.count >= 8, simd_distance(place(toe), flat(pose.origin)) < 1.5 {
                var mid = foot.reduce(SIMD2<Float>(), +) / Float(foot.count) - toe
                let l = (mid.x * mid.x + mid.y * mid.y).squareRoot(); mid = l > 0.5 ? mid / l : way
                out.append(Foot(toe: place(toe), heel: place(toe + mid * (0.22 / cell))))
                let hip = left.filter { let q = off($0); return q.0 > far * 0.5 && abs(q.1) < 0.12 / cell + q.0 * 0.22 }
                first = ((hip.isEmpty ? toe.x : hip.map(\.x).reduce(0, +) / Float(hip.count)) - body.x, far)
            }
            // Knees are nearer to the camera than feet, so the rest of the same leg looks wider.
            left.removeAll { let q = off($0); return q.0 > -0.1 / cell && abs(q.1) < 0.12 / cell + max(0, q.0) * 0.22 }
        }
        return out
    }
}

/// Follows both feet from the camera, with or without shoes.
final class FeetTracker {
    struct Swing { let from: Foot, to: Foot }
    /// `left` and `right` mean that only that shoe could be told from the floor.
    enum Lesson { case none, look, done, left, right, alike, lost }

    private(set) var feet: [Foot] = [], swings: [Swing] = [], lesson = Lesson.none, marks: [V3] = []
    var canStart: Bool { shoes != nil || sees }
    private var shoes: ShoeColours?, sees = false
    private let work = DispatchQueue(label: "pes", qos: .userInteractive)
    private var busy = false, next: TimeInterval = 0, before: [Float]?, bare: [[Float]] = [], steady = [0, 0], waited = 0, stood = 0, until: TimeInterval = 0, way = V3(0, 0, -1), round = 0

    func clear() { feet = []; swings = []; marks = []; lesson = .none; round += 1 }
    func take() -> [Swing] { let s = swings; swings = []; return s }

    /// Two marks on the floor. The colours are learnt when something new stands on them.
    func learn(head: M4, floor: Float, now: TimeInterval) {
        way = FeetTracker.ahead(head); let p = V3(head.origin.x, floor, head.origin.z) + way * 0.5, side = V3(-way.z, 0, way.x)
        marks = [p - side * 0.11, p + side * 0.11]; before = nil; steady = [0, 0]; waited = 0; stood = 0; until = now + 25; lesson = .look; round += 1
    }
    func skip() { if lesson == .look { lesson = .lost; marks = [] } }

    /// The way the person faces, also when the iPad looks straight down.
    static func ahead(_ head: M4) -> V3 {
        let a = head.forward + head.columns.1.xyz * max(0, -head.forward.y), l = V3(a.x, 0, a.z)
        return simd_length(l) > 0.05 ? simd_normalize(l) : V3(0, 0, -1)
    }

    func look(_ f: ARFrame, head: M4, floor: Float) {
        if lesson == .look, f.timestamp > until { lesson = .lost; marks = [] }
        guard !busy, f.timestamp >= next else { return }
        busy = true; next = f.timestamp + 1.0 / 45
        let image = f.capturedImage, person = f.segmentationBuffer, depth = f.estimatedDepthData, deep = f.sceneDepth, time = f.timestamp, k = f.camera.intrinsics
        let size = f.camera.imageResolution, w = Float(size.width), h = Float(size.height)
        let optics = SIMD4<Float>(k[0][0] / w, k[1][1] / h, k[2][0] / w, k[2][1] / h), pose = f.camera.transform
        let known = shoes, last = feet.map(\.toe), marks = lesson == .look ? self.marks : [], way = self.way, turn = round
        work.async { [weak self] in
            let all = [image, person, depth, deep?.depthMap, deep?.confidenceMap].compactMap { $0 }
            all.forEach { CVPixelBufferLockBaseAddress($0, .readOnly) }
            var v = FloorView(pose: pose, optics: optics, ahead: FeetTracker.ahead(head), floor: floor)
            v.person = person.flatMap(FeetTracker.plane); v.depth = depth.flatMap(FeetTracker.plane); v.solid = deep.flatMap(DepthView.init)
            v.luma = FeetTracker.plane(image, 0); v.chroma = FeetTracker.plane(image, 1)
            let found = marks.isEmpty ? v.feet(known, last: last) : v.raised(last: []), seen = marks.map { v.colours(inside: $0, ahead: way) }
            all.forEach { CVPixelBufferUnlockBaseAddress($0, .readOnly) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard turn == self.round else { return }
                self.sees = person != nil || deep != nil
                if !seen.isEmpty { self.study(seen, standing: found) } else { self.merge(found, time) }
            }
        }
    }

    private static func plane(_ b: CVPixelBuffer) -> FloorView.Plane? {
        guard let p = CVPixelBufferGetBaseAddress(b) else { return nil }
        return FloorView.Plane(data: UnsafeRawPointer(p), width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b), stride: CVPixelBufferGetBytesPerRow(b))
    }
    private static func plane(_ b: CVPixelBuffer, _ i: Int) -> FloorView.Plane? {
        guard CVPixelBufferGetPlaneCount(b) > i, let p = CVPixelBufferGetBaseAddressOfPlane(b, i) else { return nil }
        return FloorView.Plane(data: UnsafeRawPointer(p), width: CVPixelBufferGetWidthOfPlane(b, i), height: CVPixelBufferGetHeightOfPlane(b, i), stride: CVPixelBufferGetBytesPerRowOfPlane(b, i))
    }

    /// Each shoe is learnt by itself, so that one that looks like the floor does not spoil the other.
    /// `standing` are feet that the LiDAR sees, which need no colours.
    func study(_ now: [FloorView.Look], standing: [Foot]) {
        guard lesson == .look, now.count == 2, marks.count == 2 else { return }
        let there = marks.allSatisfy { m in standing.contains { simd_distance(($0.toe + $0.heel) / 2, m) < 0.14 } }
        stood = there ? stood + 1 : 0
        if now.allSatisfy({ $0.seen > 0.7 }) {
            if before == nil {
                guard !there else { return finish(nil) } // already standing there, so the bare floor cannot be seen
                before = now.reduce([Float](repeating: 0, count: ShoeColours.bins)) { sum, l in sum.indices.map { sum[$0] + l.inside[$0] + l.around[$0] } }
                bare = now.map(\.inside); return
            }
            for i in 0..<2 { steady[i] = ShoeColours.difference(now[i].inside, bare[i]) > 0.45 ? steady[i] + 1 : 0 }
            // When one foot is there, the other gets a few seconds.
            waited = max(steady[0], steady[1]) > 14 ? waited + 1 : 0
        }
        guard min(steady[0], steady[1]) > 14 || waited > 150 || stood > 40 else { return }
        finish(now)
    }

    private func finish(_ now: [FloorView.Look]?) {
        var each: [ShoeColours?] = [nil, nil]
        if let now, let floor = before {
            each = (0..<2).map { steady[$0] > 14 ? ShoeColours(shoe: now[$0].inside, floor: floor) : nil }
            shoes = ShoeColours(joining: each.compactMap { $0 }, floor: floor)
        }
        if stood > 5 || now == nil || each.allSatisfy({ $0 != nil }) { lesson = .done } else { lesson = each[0] != nil ? .left : each[1] != nil ? .right : .alike }
        marks = []
    }

    func merge(_ found: [Foot], _ time: TimeInterval) {
        var left = found, out: [Foot] = []
        for old in feet {
            let gap = Float(time - old.time), guess = old.toe + old.speed * min(gap, 0.1)
            guard let i = left.indices.min(by: { simd_distance(left[$0].toe, guess) < simd_distance(left[$1].toe, guess) }),
                  simd_distance(left[i].toe, guess) < 0.12 + gap * 7 else { if gap < 0.25 { out.append(old) }; continue }
            var new = left.remove(at: i); new.time = time
            let raw = (new.toe - old.toe) / max(gap, 0.01)
            // Calm feet are smoothed; a kick is taken as it comes.
            let calm = simd_length(raw) < 0.8
            if calm { new.toe = mix3(old.toe, new.toe, 0.4); new.heel = mix3(old.heel, new.heel, 0.4) }
            new.speed = calm ? V3() : mix3(old.speed, raw, 0.7)
            if gap < 0.2 { swings.append(Swing(from: old, to: new)) }
            out.append(new)
        }
        for var f in left where out.count < 2 { f.time = time; out.append(f) }
        feet = out; if swings.count > 8 { swings.removeFirst(swings.count - 8) }
    }
}
