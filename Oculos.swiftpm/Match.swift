import Foundation
import simd

/// The rules and the players, on a pitch whose middle is zero: x to the right, y up, and the goal to attack at -z.
struct Match {
    enum State { case idle, ready, play, goal, end }
    /// Training alone, without a rival.
    enum Drill: Int, CaseIterable {
        case aim, keeper, cones, pass
        var name: String { ["Pontaria", "Goleiro", "Drible", "Passe"][rawValue] }
        var help: String {
            ["Dez chutes ao gol vazio. Acertar o alvo vale 3 pontos, e o resto do gol vale 1.", "Dez chutes contra o goleiro. Cada gol vale 1 ponto.",
             "Leve a bola pelos seis portões de cones, na ordem em que acendem, no menor tempo.", "Toque para o companheiro e receba de volta. Faça o maior número de passes em 60 segundos."][rawValue]
        }
        var shoots: Bool { self == .aim || self == .keeper }
    }
    struct Gate { let at: V3; let half: Float }
    enum Event { case target, miss, gate, pass, kick(Float), shot, bounce(Float), save, goal(Bool), whistle }
    enum Level: Int, CaseIterable { case easy, normal, hard; var name: String { ["Fácil", "Normal", "Difícil"][rawValue] } }
    enum Size: Int, CaseIterable {
        case small, medium, large
        var name: String { ["3 m", "5 m", "8 m"][rawValue] }
        var long: Float { [3, 5, 8][rawValue] }
        var wide: Float { [2, 3, 5][rawValue] }
        var goal: SIMD2<Float> { [SIMD2(1.1, 0.65), SIMD2(1.6, 1), SIMD2(2.5, 1.5)][rawValue] }
        var tall: Float { [1, 1.4, 1.75][rawValue] }
    }
    struct Player { var at: V3, speed = V3(), kick: Float = 0, dive: Float = 0 }

    static let radius: Float = 0.11, last = 5
    static let shots = 10, seconds: Float = 60
    let size: Size, level: Level, drill: Drill?
    private(set) var tries = 0, points = 0, time: Float = 0, target = V3(), gates: [Gate] = [], gate = 0
    var targetSize: Float { [0.2, 0.26, 0.36][size.rawValue] }
    private(set) var state = State.idle, mine = 0, theirs = 0
    private(set) var ball = V3(0, Match.radius, 0), motion = V3()
    private(set) var rival: Player, keepers: [Player]  // the rival's keeper first, then yours
    private(set) var events: [Event] = []
    private var clock: Float = 0, holds = false, held: Float = 0, rest: Float = 0, lunge: Float = 2, seen: [Float] = [0, 0], myKickoff = true, still: Float = 0

    private var pace: Float { [0.8, 1.1, 1.4][level.rawValue] * (0.75 + size.long * 0.09) }
    /// How fast each keeper moves. A stronger rival brings a better keeper, and yours gets a little worse.
    private func skill(_ i: Int) -> Float { (i == 0 ? [0.33, 0.45, 0.58] : [0.42, 0.38, 0.38])[level.rawValue] * (0.75 + size.goal.x * 0.3) }
    var halfLong: Float { size.long / 2 }
    var halfWide: Float { size.wide / 2 }

    init(_ size: Size, _ level: Level, _ drill: Drill? = nil) {
        self.size = size; self.level = level; self.drill = drill; rival = Player(at: V3(0, 0, -size.long * 0.25))
        keepers = [Player(at: V3(0, 0, -size.long / 2 + 0.12)), Player(at: V3(0, 0, size.long / 2 - 0.12))]
    }

    mutating func start() {
        mine = 0; theirs = 0; tries = 0; points = 0; time = 0; gate = 0; kickoff(true)
        guard let drill else { return }
        rival.at = V3(0, 0, -halfLong * 0.55); newTarget(); guess()
        if drill == .cones {
            let spots: [(Float, Float)] = [(-0.42, -0.2), (0.42, -0.45), (-0.42, -0.7), (0.3, -0.75), (0.42, -0.25), (0, 0.15)]
            gates = spots.map { Gate(at: V3($0.0 * halfWide, 0, $0.1 * halfLong), half: 0.24 + size.wide * 0.04) }
        }
    }
    mutating func take() -> [Event] { let e = events; events = []; return e }

    private mutating func kickoff(_ me: Bool) {
        ball = V3(0, Match.radius, 0); motion = V3(); holds = false; held = 0; rest = 0; lunge = 2; still = 0; myKickoff = me
        rival = Player(at: V3(0, 0, me ? -size.long * 0.27 : -0.35)); keepers[0] = Player(at: V3(0, 0, -halfLong + 0.12)); keepers[1] = Player(at: V3(0, 0, halfLong - 0.12))
        state = .ready; clock = 0
    }

    // MARK: the feet

    /// A foot that went from one place to another. Checked along the way, because a kick crosses the ball between two pictures.
    mutating func swing(from a: (toe: V3, heel: V3), to b: (toe: V3, heel: V3), speed: V3) {
        guard state == .play || state == .ready else { return }
        for i in 1...8 {
            let t = Float(i) / 8
            if touch(mix3(a.toe, b.toe, t), mix3(a.heel, b.heel, t), speed) { break }
        }
    }

    @discardableResult
    mutating func touch(_ toe: V3, _ heel: V3, _ speed: V3) -> Bool {
        guard state == .play || state == .ready, ball.y < 0.4 else { return false }
        let p = V3(ball.x, 0, ball.z), a = V3(toe.x, 0, toe.z), h = V3(heel.x, 0, heel.z), d = h - a
        let t = max(0, min(1, simd_dot(p - a, d) / max(0.0001, simd_dot(d, d)))), gap = p - (a + d * t), far = simd_length(gap), reach = Match.radius + 0.05
        guard far < reach else { return false }
        var push = V3(speed.x, 0, speed.z); let fast = simd_length(push)
        let out = far > 0.005 ? gap / far : fast > 0.1 ? push / fast : V3(0, 0, -1)
        let coming = simd_dot(push - V3(motion.x, 0, motion.z), out)
        guard coming > 0 || fast > 0.8 && simd_dot(push, out) > -fast * 0.5 else { return false }
        if state == .ready { state = .play; clock = 0; failed = false; if drill?.shoots != true { events.append(.whistle) } }
        holds = false; rest = drill == .pass ? 0.15 : 0.6; if fast > 0.5 { passed = true }
        if fast > 0.5 {
            if fast > 7 { push *= 7 / fast }
            // Mostly where the foot goes, a little where it hits the ball.
            let way = simd_normalize(push / max(0.001, simd_length(push)) + out * 0.45), power = min(size.long * 0.8 + 3, min(fast, 7) * 1.25)
            motion = way * power
            motion.y = max(0, min(2.6, (power - 3) * 0.45))
            events.append(.kick(power))
        } else { // a foot that waits stops the ball
            let into = simd_dot(motion, out); if into < 0 { motion -= out * into * 1.15 }
            motion *= 0.45
        }
        ball += out * (reach - far)
        return true
    }

    // MARK: every moment

    /// `me` is where the person stands, in the same measure as the pitch.
    mutating func step(_ time: Float, me: V3) {
        guard state != .idle, state != .end else { return }
        clock += time
        if let drill { practise(drill, time, V3(me.x, 0, me.z)); return }
        switch state {
        case .ready:
            if !myKickoff, clock > 2 { state = .play; events.append(.whistle); holds = true; held = 0 }
            faceKeepers(time); return
        case .goal:
            roll(time, inNet: true)
            if clock > 2.6 { if mine >= Match.last || theirs >= Match.last { state = .end } else { kickoff(lastByThem) } }
            return
        default: break
        }
        let n = max(1, Int((time / 0.008).rounded(.up)))
        for _ in 0..<n where state == .play { roll(time / Float(n), inNet: false) }
        guard state == .play else { return }
        faceKeepers(time); think(time, V3(me.x, 0, me.z))
    }
    private var lastByThem = false, failed = false, scored = false

    // MARK: training

    private mutating func newTarget() {
        let r = targetSize, x = max(0.05, size.goal.x / 2 - r)
        target = V3(.random(in: -x...x), Bool.random() ? r : min(size.goal.y - r, r * 1.9), -halfLong)
    }

    private mutating func practise(_ d: Drill, _ dt: Float, _ me: V3) {
        if d == .keeper { faceKeepers(dt) }
        switch state {
        case .ready: return
        case .goal: // the shot is over; the ball comes back
            roll(dt, inNet: scored)
            if clock > 1.5 {
                if tries >= Match.shots { state = .end } else { if d == .aim, scored { newTarget() }; spot() }
            }
            return
        default: break
        }
        if !d.shoots { time += dt }
        let n = max(1, Int((dt / 0.008).rounded(.up)))
        for _ in 0..<n where state == .play {
            let was = ball; roll(dt / Float(n), inNet: false)
            if d == .cones, state == .play { through(was) }
        }
        guard state == .play else { return }
        let v = simd_length(motion)
        switch d {
        case .aim, .keeper:
            let stopped = v < 0.15 && clock > 0.6
            // A light touch by accident does not count as a shot.
            if stopped, !failed, simd_length(V3(ball.x, 0, ball.z)) < 0.45 { spot() }
            else if failed || stopped || clock > 6 { tries += 1; scored = false; state = .goal; clock = 0; events.append(.miss) }
        case .cones: rescue(dt)
        case .pass: exchange(dt, me); if time >= Match.seconds, state == .play { state = .end }
        }
    }

    private mutating func spot() { ball = V3(0, Match.radius, 0); motion = V3(); state = .ready; clock = 0; failed = false; keepers[0].at.x = 0; guess() }
    /// In training the keeper sometimes misreads the shot.
    private mutating func guess() { fooled = drill == .keeper && Float.random(in: 0...1) < [0.45, 0.3, 0.12][level.rawValue] }

    private mutating func rescue(_ dt: Float) {
        still = simd_length(motion) < 0.05 ? still + dt : 0
        if still > 9 { ball = V3(0, 0.6, 0); still = 0 }
    }

    private mutating func through(_ was: V3) {
        guard gate < gates.count else { return }
        let g = gates[gate], line = g.at.z
        for s: Float in [-1, 1] { // the cones are solid
            let c = V3(g.at.x + s * g.half, 0, line), d = V3(ball.x - c.x, 0, ball.z - c.z), l = simd_length(d), reach = Match.radius + 0.05
            if l < reach, l > 0.001, ball.y < 0.3 { let out = d / l, into = simd_dot(motion, out); ball += out * (reach - l); if into < 0 { motion -= out * into * 1.5; hit(-into) } }
        }
        guard (was.z > line) != (ball.z > line), abs(ball.x - g.at.x) < g.half else { return }
        gate += 1; points += 1; events.append(.gate); if gate == gates.count { state = .end }
    }

    /// The friend waits for the ball, goes and gets it when it is short, and plays it back to your feet.
    private mutating func exchange(_ dt: Float, _ me: V3) {
        rest = max(0, rest - dt); rival.kick = max(0, rival.kick - dt * 3)
        let flat = V3(ball.x, 0, ball.z), gap = simd_distance(flat, rival.at), mineNow = simd_distance(flat, me) < gap
        if holds {
            held += dt; motion = (rival.at + V3(0, Match.radius, 0.2) - ball) * 8; motion.y = 0; rival.speed *= 0.8
            if held > 0.7 {
                let way = me + V3(0, 0, -0.35) - flat, far = simd_length(way)
                // Just hard enough to arrive.
                motion = way / max(0.01, far) * min(4, 0.9 + far * 0.75); holds = false; rest = 0.8; rival.kick = 1; events.append(.shot)
            }
            return
        }
        let v = simd_length(motion), toward = motion.z < -0.3
        var goal = V3(sin(time * 0.5) * halfWide * 0.5, 0, -halfLong * 0.55)
        if toward { let t = max(0, (rival.at.z - ball.z) / motion.z); goal = V3(ball.x + motion.x * t, 0, rival.at.z) }
        if !mineNow, v < 0.7 { goal = flat + V3(0, 0, -0.15) }
        goal.x = max(-halfWide + 0.15, min(halfWide - 0.15, goal.x)); goal.z = max(-halfLong + 0.2, min(0.3, goal.z))
        let way = goal - rival.at, far = simd_length(way), want = far > 0.03 ? way / far * min(1.3, far * 4) : V3()
        rival.speed = mix3(rival.speed, want, min(1, dt * 7)); rival.at += rival.speed * dt
        if gap < 0.36, ball.y < 0.6, rest <= 0 { holds = true; held = 0; if passed { points += 1; events.append(.pass) }; passed = false }
    }
    private var passed = false, fooled = false

    private mutating func roll(_ dt: Float, inNet: Bool) {
        let r = Match.radius
        motion.y -= 9.8 * dt; ball += motion * dt
        if ball.y < r {
            ball.y = r
            if motion.y < -0.7 { events.append(.bounce(min(1, -motion.y / 4))); motion.y *= -0.55 } else { motion.y = 0 }
        }
        let flat = V3(motion.x, 0, motion.z), v = simd_length(flat)
        if v > 0 { let slow = ball.y < r + 0.01 ? 0.35 + v * 0.45 : v * 0.05, k = max(0, v - slow * dt) / v; motion.x *= k; motion.z *= k }
        if inNet {
            let end = halfLong + 0.3
            if abs(ball.z) > end { ball.z = ball.z < 0 ? -end : end; motion.z *= -0.1; motion.x *= 0.5 }
            if abs(ball.x) > size.goal.x / 2 - r { ball.x = max(-size.goal.x / 2 + r, min(size.goal.x / 2 - r, ball.x)); motion.x *= -0.2 }
            return
        }
        // The sides bounce, so that nobody has to fetch the ball from under the sofa.
        if abs(ball.x) > halfWide - r { ball.x = ball.x < 0 ? -halfWide + r : halfWide - r; hit(abs(motion.x)); motion.x *= -0.65 }
        guard abs(ball.z) > halfLong - r else { return }
        let theirsEnd = ball.z < 0
        let opening = drill.map { $0.shoots && theirsEnd && state == .play && !failed } ?? true
        if opening, abs(ball.x) < size.goal.x / 2 - r * 0.6, ball.y < size.goal.y - r * 0.6 {
            if abs(ball.z) > halfLong + r * 0.5 {
                if drill != nil {
                    let near = simd_length(V3(ball.x - target.x, ball.y - target.y, 0)) < targetSize + r * 0.5, hitIt = drill == .aim && near
                    points += hitIt ? 3 : 1; tries += 1; scored = true; state = .goal; clock = 0; events.append(hitIt ? .target : .goal(true)); return
                }
                if theirsEnd { mine += 1 } else { theirs += 1 }
                lastByThem = !theirsEnd; holds = false; state = .goal; clock = 0; events.append(.goal(theirsEnd))
            }
        } else { ball.z = theirsEnd ? -halfLong + r : halfLong - r; hit(abs(motion.z)); motion.z *= -0.65; if theirsEnd { failed = true } }
    }
    private mutating func hit(_ v: Float) { if v > 0.4 { events.append(.bounce(min(1, v / 4))) } }

    private mutating func faceKeepers(_ dt: Float) {
        for i in 0..<(drill == nil ? 2 : 1) {
            var k = keepers[i]; let end: Float = i == 0 ? -1 : 1, line = k.at.z, toward = motion.z * end
            var goal = max(-size.goal.x / 2 + 0.1, min(size.goal.x / 2 - 0.1, ball.x * 0.7)), pace = skill(i) * 0.7
            if toward > 0.8, state == .play {
                seen[i] += dt; if fooled { goal = motion.x > 0 ? -size.goal.x * 0.3 : size.goal.x * 0.3 }
                if seen[i] > [0.4, 0.28, 0.17][level.rawValue] + (drill == nil ? 0 : 0.06), !fooled { // it takes a moment to see where the shot goes
                    let t = max(0, (line - ball.z) / motion.z); goal = max(-size.goal.x / 2, min(size.goal.x / 2, ball.x + motion.x * t)); pace = skill(i) * (drill == nil ? 1.7 : 1.25)
                }
            } else { seen[i] = 0 }
            let d = goal - k.at.x, move = max(-pace * dt, min(pace * dt, d)); k.at.x += move; k.speed = V3(move / max(dt, 0.001), 0, 0)
            let lean: Float = abs(k.speed.x) > skill(i) * 1.1 ? (d < 0 ? -1 : 1) : 0; k.dive += (lean - k.dive) * min(1, dt * 7); k.kick = max(0, k.kick - dt * 3)
            let reach = (0.08 + size.tall * 0.1 + abs(k.dive) * 0.08) * (drill == nil ? 1 : 0.75)
            if state == .play, abs(ball.z - line) < 0.16, abs(ball.x - k.at.x) < reach, ball.y < size.tall * 1.05, toward > -0.2 {
                let mate = i == 0 ? V3(rival.at.x, 0, min(rival.at.z, 0)) : V3(0, 0, halfLong * 0.2), hard = simd_length(motion); var way = mate - V3(ball.x, 0, ball.z); way.y = 0
                way = simd_length(way) > 0.1 ? simd_normalize(way) : V3(0, 0, -end); way.x += .random(in: -0.35...0.35)
                motion = way * min(3, 1.3 + hard * 0.15 + size.long * 0.15); motion.y = 0.6; ball.z = line - end * 0.17
                holds = false; rest = max(rest, 0.5); k.kick = 1; seen[i] = 0; failed = true; events.append(hard > 1 ? .save : .kick(1))
            }
            keepers[i] = k
        }
    }

    private mutating func think(_ dt: Float, _ me: V3) {
        rest = max(0, rest - dt); lunge -= dt; rival.kick = max(0, rival.kick - dt * 3)
        let flat = V3(ball.x, 0, ball.z), toMe = simd_distance(flat, me), gap = simd_distance(flat, rival.at)
        var goal: V3, quick = pace
        if holds {
            held += dt
            // Runs at your goal, swaying round you, and shoots when it is close enough or has waited long enough.
            let sway = sin(held * 2.4) * halfWide * 0.45
            var side: Float = sway
            if abs(me.x - rival.at.x) < 0.6, me.z > rival.at.z { side = me.x > 0 ? -halfWide * 0.6 : halfWide * 0.6 }
            goal = V3(side, 0, halfLong * 0.45); quick = pace * 0.8
            if held > 0.8, rival.at.z > halfLong * 0.15 || held > 3.2 { shoot(); return }
        } else if toMe < 0.75, toMe < gap + 0.3 {
            // You have it: stays between the ball and the goal, and goes for it now and then.
            let own = V3(0, 0, -halfLong), back = simd_normalize(own - flat + V3(0, 0, -0.01))
            if lunge < 0 { goal = flat; quick = pace * 1.25; if lunge < -0.7 { lunge = [3.2, 2.3, 1.5][level.rawValue] * .random(in: 0.8...1.3) } } else { goal = flat + back * 0.65 }
        } else { goal = flat + V3(motion.x, 0, motion.z) * min(0.5, gap / max(0.5, pace)) + V3(0, 0, -0.12) }
        goal.x = max(-halfWide + 0.15, min(halfWide - 0.15, goal.x)); goal.z = max(-halfLong + 0.3, min(halfLong - 0.45, goal.z))
        // Keeps out of the way of the real person.
        let near = rival.at - me, space = simd_length(near); let room: Float = lunge < 0 || size == .small ? 0.36 : 0.5; if space < room, space > 0.01 { goal = rival.at + near / space * 0.5 }
        let way = goal - rival.at, far = simd_length(way), want = far > 0.03 ? way / far * min(quick, far * 4) : V3()
        rival.speed = mix3(rival.speed, want, min(1, dt * 6)); rival.at += rival.speed * dt
        if holds {
            let v = simd_length(rival.speed), ahead = v > 0.1 ? rival.speed / v : V3(0, 0, 1), spot = rival.at + ahead * (0.22 + 0.05 * sin(held * 9))
            motion = (V3(spot.x, Match.radius, spot.z) - ball) * 8; motion.y = 0
            if simd_distance(flat, rival.at) > 0.6 { holds = false }
        } else if gap < 0.33, ball.y < 0.4, rest <= 0, simd_length(motion) < 3.5 { holds = true; held = 0; rival.kick = 0.6; events.append(.kick(1)) }
        // A ball that nobody can reach comes back to the middle.
        still = simd_length(motion) < 0.05 ? still + dt : 0
        if still > 9 { ball = V3(0, 0.6, 0); still = 0 }
    }

    private mutating func shoot() {
        let aim = V3(.random(in: -0.44...0.44) * size.goal.x, 0, halfLong), way = simd_normalize(aim - V3(ball.x, 0, ball.z))
        let power = [2.2, 2.9, 3.6][level.rawValue] * (0.75 + size.long * 0.07)
        motion = way * Float(power); motion.y = level == .easy ? 0 : .random(in: 0...1.2)
        holds = false; rest = 1.2; rival.kick = 1; events.append(.shot)
    }
}
