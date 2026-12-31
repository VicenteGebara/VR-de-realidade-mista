import Foundation

/// The rules of chess and a player that thinks. Nothing here knows about pictures.
/// Squares go from 0 (a1) to 63 (h8). Pieces: 1 pawn, 2 knight, 3 bishop, 4 rook, 5 queen, 6 king; black ones are 8 more.
struct ChessMove: Equatable, Hashable, Sendable {
    var from: Int, to: Int, becomes = 0     // a pawn that arrives turns into 2...5
}

struct ChessBoard: Sendable {
    var cells = [UInt8](repeating: 0, count: 64)
    var white = true
    var castle = 0                          // 1 and 2 white short and long, 4 and 8 black
    var passing = -1                        // the square behind a pawn that has just gone two steps
    var quiet = 0, number = 1               // half moves without a capture or a pawn move; whole moves
    private(set) var kings = [4, 60]
    private(set) var key: UInt64 = 0

    static let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    private static let letters = Array("?PNBRQK??pnbrqk")

    static func kind(_ p: UInt8) -> Int { Int(p & 7) }
    static func isWhite(_ p: UInt8) -> Bool { p & 8 == 0 }

    // MARK: reading and writing positions

    init?(_ fen: String = ChessBoard.start) {
        let part = fen.split(separator: " ").map(String.init); guard part.count >= 4 else { return nil }
        let rows = part[0].split(separator: "/"); guard rows.count == 8 else { return nil }
        for (r, row) in rows.enumerated() {
            var f = 0
            for c in row {
                if let n = c.wholeNumberValue { f += n; continue }
                guard let p = ChessBoard.letters.firstIndex(of: c), p > 0, f < 8 else { return nil }
                cells[(7 - r) * 8 + f] = UInt8(p); if p & 7 == 6 { kings[p >> 3] = (7 - r) * 8 + f }
                f += 1
            }
            guard f == 8 else { return nil }
        }
        white = part[1] == "w"
        for (i, c) in "KQkq".enumerated() where part[2].contains(c) { castle |= 1 << i }
        passing = ChessBoard.square(part[3]) ?? -1
        if part.count > 5 { quiet = Int(part[4]) ?? 0; number = Int(part[5]) ?? 1 }
        key = hashed()
    }

    var fen: String {
        var s = ""
        for r in (0..<8).reversed() {
            var gap = 0
            for f in 0..<8 {
                let p = Int(cells[r * 8 + f])
                if p == 0 { gap += 1 } else { if gap > 0 { s += "\(gap)"; gap = 0 }; s.append(ChessBoard.letters[p]) }
            }
            if gap > 0 { s += "\(gap)" }
            if r > 0 { s += "/" }
        }
        var c = ""; for (i, l) in "KQkq".enumerated() where castle & (1 << i) != 0 { c.append(l) }
        return "\(s) \(white ? "w" : "b") \(c.isEmpty ? "-" : c) \(passing < 0 ? "-" : ChessBoard.name(passing)) \(quiet) \(number)"
    }

    static func name(_ s: Int) -> String { String(Array("abcdefgh")[s & 7]) + "\(s >> 3 + 1)" }
    static func square(_ t: String) -> Int? {
        let c = Array(t); guard c.count == 2, let f = Array("abcdefgh").firstIndex(of: c[0]), let r = c[1].wholeNumberValue, r > 0, r < 9 else { return nil }
        return (r - 1) * 8 + f
    }

    // MARK: a number for each position

    private static let numbers: [UInt64] = {
        var s: UInt64 = 0x9E3779B97F4A7C15
        return (0..<(16 * 64 + 16 + 65 + 1)).map { _ in s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
    }()
    private static func at(_ p: UInt8, _ s: Int) -> UInt64 { numbers[Int(p) * 64 + s] }
    private var extra: UInt64 { ChessBoard.numbers[1024 + castle] ^ ChessBoard.numbers[1040 + passing + 1] ^ (white ? 0 : ChessBoard.numbers[1105]) }
    private func hashed() -> UInt64 {
        var k = extra; for s in 0..<64 where cells[s] != 0 { k ^= ChessBoard.at(cells[s], s) }; return k
    }

    // MARK: how the pieces go

    /// Squares that a knight, a king and each line reach from every square.
    private static let hops: [[Int]] = steps([(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)])
    private static let near: [[Int]] = steps([(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)])
    /// For each square eight lines: first the four straight ones, then the four slanted ones.
    private static let rays: [[[Int]]] = (0..<64).map { s in
        [(1, 0), (0, 1), (-1, 0), (0, -1), (1, 1), (-1, 1), (-1, -1), (1, -1)].map { d in
            var out: [Int] = [], f = s & 7 + d.0, r = s >> 3 + d.1
            while f >= 0, f < 8, r >= 0, r < 8 { out.append(r * 8 + f); f += d.0; r += d.1 }
            return out
        }
    }
    private static func steps(_ d: [(Int, Int)]) -> [[Int]] {
        (0..<64).map { s in d.compactMap { x in let f = s & 7 + x.0, r = s >> 3 + x.1; return f >= 0 && f < 8 && r >= 0 && r < 8 ? r * 8 + f : nil } }
    }

    func attacked(_ s: Int, byWhite: Bool) -> Bool {
        let c: UInt8 = byWhite ? 0 : 8
        for t in ChessBoard.hops[s] where cells[t] == 2 | c { return true }
        for t in ChessBoard.near[s] where cells[t] == 6 | c { return true }
        let r = s >> 3 + (byWhite ? -1 : 1), f = s & 7
        if r >= 0, r < 8 {
            if f > 0, cells[r * 8 + f - 1] == 1 | c { return true }
            if f < 7, cells[r * 8 + f + 1] == 1 | c { return true }
        }
        for (i, line) in ChessBoard.rays[s].enumerated() {
            for t in line {
                let p = cells[t]; if p == 0 { continue }
                if p == 5 | c || p == (i < 4 ? 4 : 3) | c { return true }
                break
            }
        }
        return false
    }
    var check: Bool { attacked(kings[white ? 0 : 1], byWhite: !white) }

    /// Moves that follow how the pieces go, without asking whether the king is left in check.
    func loose(captures: Bool = false) -> [ChessMove] {
        var out: [ChessMove] = []; out.reserveCapacity(48)
        let mine: UInt8 = white ? 0 : 8
        for s in 0..<64 {
            let p = cells[s]; guard p != 0, p & 8 == mine else { continue }
            func to(_ t: Int) { let q = cells[t]; if q == 0 ? !captures : q & 8 != mine { out.append(ChessMove(from: s, to: t)) } }
            switch p & 7 {
            case 1:
                let up = white ? 8 : -8, last = white ? 7 : 0, one = s + up
                func add(_ t: Int) {
                    if t >> 3 == last { for k in [5, 2, 4, 3] { out.append(ChessMove(from: s, to: t, becomes: k)) } } else { out.append(ChessMove(from: s, to: t)) }
                }
                if one < 0 || one > 63 { continue }
                if cells[one] == 0, !captures || one >> 3 == last {
                    add(one)
                    if s >> 3 == (white ? 1 : 6), cells[one + up] == 0 { out.append(ChessMove(from: s, to: one + up)) }
                }
                for d in [-1, 1] where s & 7 + d >= 0 && s & 7 + d < 8 {
                    let t = one + d, q = cells[t]
                    if q != 0 ? q & 8 != mine : t == passing { add(t) }
                }
            case 2: for t in ChessBoard.hops[s] { to(t) }
            case 6:
                for t in ChessBoard.near[s] { to(t) }
                let home = white ? 4 : 60, short = white ? 1 : 4, long = white ? 2 : 8
                if captures || s != home || castle & (short | long) == 0 { continue }
                if attacked(s, byWhite: !white) { continue }
                if castle & short != 0, cells[home + 1] == 0, cells[home + 2] == 0, !attacked(home + 1, byWhite: !white) { out.append(ChessMove(from: s, to: home + 2)) }
                if castle & long != 0, cells[home - 1] == 0, cells[home - 2] == 0, cells[home - 3] == 0, !attacked(home - 1, byWhite: !white) { out.append(ChessMove(from: s, to: home - 2)) }
            default:
                let k = p & 7, first = k == 3 ? 4 : 0, end = k == 4 ? 4 : 8
                for i in first..<end { for t in ChessBoard.rays[s][i] { to(t); if cells[t] != 0 { break } } }
            }
        }
        return out
    }

    /// Whether the side that has just moved left its king in check.
    var unlawful: Bool { attacked(kings[white ? 1 : 0], byWhite: white) }
    var moves: [ChessMove] { loose().filter { !after($0).unlawful } }
    func after(_ m: ChessMove) -> ChessBoard { var b = self; b.make(m); return b }

    /// What a move takes, also in passing.
    func taken(_ m: ChessMove) -> (piece: UInt8, square: Int)? {
        if cells[m.to] != 0 { return (cells[m.to], m.to) }
        if cells[m.from] & 7 == 1, m.to == passing { let s = m.to + (white ? -8 : 8); return (cells[s], s) }
        return nil
    }
    func isCastling(_ m: ChessMove) -> Bool { cells[m.from] & 7 == 6 && abs(m.to - m.from) == 2 }

    private mutating func set(_ s: Int, _ p: UInt8) {
        if cells[s] != 0 { key ^= ChessBoard.at(cells[s], s) }
        cells[s] = p; if p != 0 { key ^= ChessBoard.at(p, s) }
    }
    private static let rights: [Int] = { var r = [Int](repeating: 15, count: 64); r[0] = 13; r[4] = 12; r[7] = 14; r[56] = 7; r[60] = 3; r[63] = 11; return r }()

    mutating func make(_ m: ChessMove) {
        let p = cells[m.from], gone = taken(m); key ^= extra
        if let gone { set(gone.square, 0) }
        if isCastling(m) { let short = m.to > m.from, r = short ? m.to + 1 : m.to - 2; let rook = cells[r]; set(r, 0); set(short ? m.to - 1 : m.to + 1, rook) }
        set(m.from, 0); set(m.to, m.becomes > 0 ? UInt8(m.becomes) | (p & 8) : p)
        if p & 7 == 6 { kings[white ? 0 : 1] = m.to }
        castle &= ChessBoard.rights[m.from] & ChessBoard.rights[m.to]
        passing = -1
        if p & 7 == 1, abs(m.to - m.from) == 16 {
            // Only when a pawn stands there to use it, so that equal positions count as equal.
            let foe: UInt8 = 1 | (white ? 8 : 0), f = m.to & 7
            if f > 0 && cells[m.to - 1] == foe || f < 7 && cells[m.to + 1] == foe { passing = (m.from + m.to) / 2 }
        }
        quiet = p & 7 == 1 || gone != nil ? 0 : quiet + 1
        if !white { number += 1 }
        white.toggle(); key ^= extra
    }
    /// Lets the other side move. Only for thinking.
    mutating func skip() { key ^= extra; passing = -1; white.toggle(); key ^= extra }

    /// Neither side can ever give mate with what is left.
    var bare: Bool {
        var light: [Int] = [], shades: Set<Int> = []
        for s in 0..<64 where cells[s] != 0 && cells[s] & 7 != 6 {
            let k = ChessBoard.kind(cells[s]); if k != 2, k != 3 { return false }
            light.append(k); shades.insert(k == 3 ? (s & 7 + s >> 3) & 1 : 2)
        }
        return light.count <= 1 || (!light.contains(2) && shades.count == 1)
    }

    // MARK: names of moves

    private static let initials = ["", "", "C", "B", "T", "D", "R"]
    /// As it is written in Portuguese: Cf3, exd5, O-O, e8=D+.
    func said(_ m: ChessMove) -> String {
        let p = ChessBoard.kind(cells[m.from]), next = after(m)
        var s = ""
        if isCastling(m) { s = m.to > m.from ? "O-O" : "O-O-O" } else {
            let hit = taken(m) != nil
            if p == 1 { if hit { s += String(ChessBoard.name(m.from).prefix(1)) } } else {
                s += ChessBoard.initials[p]
                let same = moves.filter { $0.to == m.to && $0.from != m.from && cells[$0.from] == cells[m.from] }
                if !same.isEmpty {
                    if !same.contains(where: { $0.from & 7 == m.from & 7 }) { s += ChessBoard.name(m.from).prefix(1) }
                    else if !same.contains(where: { $0.from >> 3 == m.from >> 3 }) { s += ChessBoard.name(m.from).suffix(1) } else { s += ChessBoard.name(m.from) }
                }
            }
            if hit { s += "x" }; s += ChessBoard.name(m.to); if m.becomes > 0 { s += "=" + ChessBoard.initials[m.becomes] }
        }
        if next.check { s += next.moves.isEmpty ? "#" : "+" }
        return s
    }
}

/// A whole game: every move so far, and how it ended.
struct ChessGame: Sendable {
    enum End: Sendable, Equatable { case mate(white: Bool), stale, bare, thrice, fifty, given(white: Bool), agreed
        var text: String {
            switch self {
            case .mate(let w): return "Xeque-mate. As \(w ? "brancas" : "pretas") venceram."
            case .stale: return "Empate por afogamento."
            case .bare: return "Empate: faltam peças para dar mate."
            case .thrice: return "Empate: a posição se repetiu três vezes."
            case .fifty: return "Empate: 50 lances sem captura nem peão."
            case .given(let w): return "As \(w ? "brancas" : "pretas") venceram por desistência."
            case .agreed: return "Empate combinado."
            }
        }
    }
    private(set) var boards: [ChessBoard], moves: [ChessMove] = [], names: [String] = []
    var called: End?            // given up or agreed

    init(_ b: ChessBoard = ChessBoard()!) { boards = [b] }
    var board: ChessBoard { boards[boards.count - 1] }

    var end: End? {
        if let called { return called }
        let b = board
        if b.moves.isEmpty { return b.check ? .mate(white: !b.white) : .stale }
        if b.bare { return .bare }
        if boards.filter({ $0.key == b.key }).count >= 3 { return .thrice }
        return b.quiet >= 100 ? .fifty : nil
    }

    @discardableResult
    mutating func play(_ m: ChessMove) -> Bool {
        guard end == nil, board.moves.contains(m) else { return false }
        names.append(board.said(m)); moves.append(m); boards.append(board.after(m)); return true
    }
    mutating func back() { guard !moves.isEmpty else { return }; moves.removeLast(); names.removeLast(); boards.removeLast(); called = nil }

    /// So that a game goes on another day.
    var text: String { boards[0].fen + "|" + moves.map { "\($0.from),\($0.to),\($0.becomes)" }.joined(separator: " ") }
    init?(text: String) {
        let p = text.split(separator: "|", omittingEmptySubsequences: false); guard p.count == 2, let b = ChessBoard(String(p[0])) else { return nil }
        self.init(b)
        for m in p[1].split(separator: " ") { let n = m.split(separator: ",").compactMap { Int($0) }; guard n.count == 3, play(ChessMove(from: n[0], to: n[1], becomes: n[2])) else { return nil } }
    }
}

/// Thinks about a position. It is used away from the main thread, by one at a time.
final class ChessMind: @unchecked Sendable {
    struct Thought: Sendable { var move: ChessMove?, score = 0, depth = 0, line: [ChessMove] = [] }
    private struct Note { var key: UInt64 = 0, move = ChessMove(from: 0, to: 0), score: Int32 = 0, depth: Int8 = -1, kind: Int8 = 0 }

    private var notes = [Note](repeating: Note(), count: 1 << 18)
    private var killers = [[ChessMove]](repeating: [], count: 96), habit = [Int](repeating: 0, count: 64 * 64)
    private var stopAt = Date(), stopped = false, seen = 0, path: [UInt64] = []
    private let lock = NSLock()
    private var off = false
    static let mate = 30000

    func cancel() { lock.lock(); off = true; lock.unlock() }
    func ready() { lock.lock(); off = false; lock.unlock() }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return off }

    // MARK: how good a position is

    private static let worth = [0, 100, 320, 330, 500, 900, 0]
    /// Where each piece likes to stand, seen by white from a8 to h1. After the public "simplified evaluation" of Tomasz Michniewski.
    private static let places: [[Int]] = [[],
        [0, 0, 0, 0, 0, 0, 0, 0, 50, 50, 50, 50, 50, 50, 50, 50, 10, 10, 20, 30, 30, 20, 10, 10, 5, 5, 10, 25, 25, 10, 5, 5, 0, 0, 0, 20, 20, 0, 0, 0, 5, -5, -10, 0, 0, -10, -5, 5, 5, 10, 10, -20, -20, 10, 10, 5, 0, 0, 0, 0, 0, 0, 0, 0],
        [-50, -40, -30, -30, -30, -30, -40, -50, -40, -20, 0, 0, 0, 0, -20, -40, -30, 0, 10, 15, 15, 10, 0, -30, -30, 5, 15, 20, 20, 15, 5, -30, -30, 0, 15, 20, 20, 15, 0, -30, -30, 5, 10, 15, 15, 10, 5, -30, -40, -20, 0, 5, 5, 0, -20, -40, -50, -40, -30, -30, -30, -30, -40, -50],
        [-20, -10, -10, -10, -10, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 10, 10, 5, 0, -10, -10, 5, 5, 10, 10, 5, 5, -10, -10, 0, 10, 10, 10, 10, 0, -10, -10, 10, 10, 10, 10, 10, 10, -10, -10, 5, 0, 0, 0, 0, 5, -10, -20, -10, -10, -10, -10, -10, -10, -20],
        [0, 0, 0, 0, 0, 0, 0, 0, 5, 10, 10, 10, 10, 10, 10, 5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, 0, 0, 0, 5, 5, 0, 0, 0],
        [-20, -10, -10, -5, -5, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 5, 5, 5, 0, -10, -5, 0, 5, 5, 5, 5, 0, -5, 0, 0, 5, 5, 5, 5, 0, -5, -10, 5, 5, 5, 5, 5, 0, -10, -10, 0, 5, 0, 0, 0, 0, -10, -20, -10, -10, -5, -5, -10, -10, -20],
        [-30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -20, -30, -30, -40, -40, -30, -30, -20, -10, -20, -20, -20, -20, -20, -20, -10, 20, 20, 0, 0, 0, 0, 20, 20, 20, 30, 10, 0, 0, 10, 30, 20]]
    private static let late = [-50, -40, -30, -20, -20, -30, -40, -50, -30, -20, -10, 0, 0, -10, -20, -30, -30, -10, 20, 30, 30, 20, -10, -30, -30, -10, 30, 40, 40, 30, -10, -30, -30, -10, 30, 40, 40, 30, -10, -30, -30, -10, 20, 30, 30, 20, -10, -30, -30, -30, 0, 0, 0, 0, -30, -30, -50, -30, -30, -30, -30, -30, -30, -50]

    /// In hundredths of a pawn, for the side to move.
    static func value(_ b: ChessBoard) -> Int {
        var sum = 0, force = 0, bishops = [0, 0], pawns = [[Int]](repeating: [Int](repeating: 0, count: 8), count: 2), kings: [Int] = []
        for s in 0..<64 {
            let p = b.cells[s]; if p == 0 { continue }
            let k = Int(p & 7), side = Int(p >> 3), sign = side == 0 ? 1 : -1, at = side == 0 ? s ^ 56 : s
            if k == 6 { kings.append(s); continue }
            sum += sign * (worth[k] + places[k][at]); if k > 1 { force += worth[k] }
            if k == 3 { bishops[side] += 1 }; if k == 1 { pawns[side][s & 7] += 1 }
        }
        for i in 0..<2 {
            let sign = i == 0 ? 1 : -1; if bishops[i] > 1 { sum += sign * 30 }
            for f in 0..<8 where pawns[i][f] > 0 {
                if pawns[i][f] > 1 { sum -= sign * 12 }
                if (f == 0 || pawns[i][f - 1] == 0) && (f == 7 || pawns[i][f + 1] == 0) { sum -= sign * 12 }
                if pawns[1 - i][f] == 0, f == 0 || pawns[1 - i][f - 1] == 0, f == 7 || pawns[1 - i][f + 1] == 0 { sum += sign * 22 }
            }
        }
        // The king hides while there are many pieces, and walks to the middle when there are few.
        let part = min(1, Double(force) / 5000)
        for s in kings {
            let w = b.cells[s] & 8 == 0, at = w ? s ^ 56 : s
            sum += (w ? 1 : -1) * Int(Double(places[6][at]) * part + Double(late[at]) * (1 - part))
        }
        // With a won ending, drive the other king to the edge.
        if part < 0.35, abs(sum) > 350, kings.count == 2 {
            let lost = sum > 0 ? b.kings[1] : b.kings[0], f = lost & 7, r = lost >> 3
            let edge = max(3 - f, f - 4) + max(3 - r, r - 4)
            let gap = abs(b.kings[0] & 7 - b.kings[1] & 7) + abs(b.kings[0] >> 3 - b.kings[1] >> 3)
            sum += (sum > 0 ? 1 : -1) * (edge * 8 + (14 - gap) * 4)
        }
        return b.white ? sum : -sum
    }

    // MARK: looking ahead

    /// `before` holds the positions of the game so far, so that repeating one counts as a draw.
    func think(_ b: ChessBoard, before: [UInt64] = [], depth: Int, seconds: Double, without: Set<ChessMove> = []) -> Thought {
        stopAt = Date().addingTimeInterval(seconds); stopped = false; seen = 0; path = before
        killers = [[ChessMove]](repeating: [], count: 96); for i in habit.indices { habit[i] /= 8 }
        var best = Thought(), all = b.moves.filter { !without.contains($0) }
        guard !all.isEmpty else { return best }
        best.move = all[0]
        for d in 1...max(1, depth) {
            var low = -ChessMind.mate * 2, top: ChessMove?
            if let m = best.move, let i = all.firstIndex(of: m) { all.remove(at: i); all.insert(m, at: 0) } 
            path.append(b.key)
            for m in all {
                let next = b.after(m)
                var v = 0
                if top == nil { v = -search(next, d - 1, -ChessMind.mate * 2, -low, 1) } else {
                    v = -search(next, d - 1, -low - 1, -low, 1)
                    if v > low, !stopped { v = -search(next, d - 1, -ChessMind.mate * 2, -low, 1) }
                }
                if stopped { break }
                if v > low { low = v; top = m }
            }
            path.removeLast()
            // What was found in an unfinished round still counts when it is better.
            if let top { if !stopped { best = Thought(move: top, score: low, depth: d) } else if top != best.move, low > best.score { best.move = top; best.score = low } }
            if stopped || abs(low) > ChessMind.mate - 200 || all.count == 1 && d > 4 { break }
        }
        best.line = follow(b, best.move); return best
    }

    /// The moves that are expected next.
    private func follow(_ b: ChessBoard, _ first: ChessMove?) -> [ChessMove] {
        var out: [ChessMove] = [], b = b, m = first
        while let x = m, out.count < 6, b.moves.contains(x) { out.append(x); b.make(x); let n = notes[Int(b.key & UInt64(notes.count - 1))]; m = n.key == b.key && n.depth >= 0 ? n.move : nil }
        return out
    }

    private func search(_ b: ChessBoard, _ depth: Int, _ from: Int, _ to: Int, _ ply: Int) -> Int {
        seen += 1; if seen & 1023 == 0, Date() > stopAt || cancelled { stopped = true }
        if stopped { return 0 }
        if b.quiet >= 100 || b.bare || path.contains(b.key) { return 0 }
        let check = b.check
        var depth = depth; if check { depth += 1 }
        if depth <= 0 || ply > 60 { return calm(b, from, to, ply) }
        let slot = Int(b.key & UInt64(notes.count - 1)), old = notes[slot]
        var hint: ChessMove?
        if old.key == b.key, old.depth >= 0 {
            hint = old.move
            if Int(old.depth) >= depth {
                let v = Int(old.score)
                if abs(v) < ChessMind.mate - 200, old.kind == 0 || old.kind == 1 && v >= to || old.kind == 2 && v <= from { return v }
            }
        }
        // If doing nothing is already too good, the position is.
        if depth >= 3, !check, to - from == 1, b.cells.contains(where: { $0 != 0 && ($0 & 8 == 0) == b.white && $0 & 7 > 1 && $0 & 7 < 6 }) {
            var n = b; n.skip(); path.append(b.key); let v = -search(n, depth - 3, -to, -to + 1, ply + 1); path.removeLast()
            if stopped { return 0 }
            if v >= to, abs(v) < ChessMind.mate - 200 { return to }
        }
        let list = sorted(b, b.loose(), hint, ply)
        var low = from, best = -ChessMind.mate * 2, top = ChessMove(from: 0, to: 0), n = 0
        path.append(b.key); defer { path.removeLast() }
        for m in list {
            let next = b.after(m); if next.unlawful { continue }
            n += 1
            let still = b.cells[m.to] == 0 && m.becomes == 0
            var v = 0
            if n == 1 { v = -search(next, depth - 1, -to, -low, ply + 1) } else {
                // Late, quiet moves are looked at less deeply first.
                let less = depth >= 3 && n > 4 && still && !check ? (n > 14 ? 2 : 1) : 0
                v = -search(next, depth - 1 - less, -low - 1, -low, ply + 1)
                if v > low, less > 0 { v = -search(next, depth - 1, -low - 1, -low, ply + 1) }
                if v > low, v < to { v = -search(next, depth - 1, -to, -low, ply + 1) }
            }
            if stopped { return 0 }
            if v > best { best = v; top = m }
            low = max(low, v)
            if low >= to {
                if still { if !killers[ply].contains(m) { killers[ply].insert(m, at: 0); if killers[ply].count > 2 { killers[ply].removeLast() } }; habit[m.from * 64 + m.to] += depth * depth }
                break
            }
        }
        if n == 0 { return check ? -ChessMind.mate + ply : 0 }
        notes[slot] = Note(key: b.key, move: top, score: Int32(best), depth: Int8(min(100, depth)), kind: best >= to ? 1 : best <= from ? 2 : 0)
        return best
    }

    /// Goes on with captures only, so that a trade is never judged half way.
    private func calm(_ b: ChessBoard, _ from: Int, _ to: Int, _ ply: Int) -> Int {
        seen += 1; if seen & 1023 == 0, Date() > stopAt || cancelled { stopped = true }
        if stopped { return 0 }
        let now = ChessMind.value(b); if now >= to || ply > 90 { return now }
        var low = max(from, now)
        for m in sorted(b, b.loose(captures: true), nil, ply) {
            if now + ChessMind.worth[Int(b.cells[m.to] & 7)] + 200 + (m.becomes > 0 ? 800 : 0) < low { continue }
            let next = b.after(m); if next.unlawful { continue }
            let v = -calm(next, -to, -low, ply + 1)
            if stopped { return 0 }
            if v >= to { return v }; low = max(low, v)
        }
        return low
    }

    private func sorted(_ b: ChessBoard, _ l: [ChessMove], _ hint: ChessMove?, _ ply: Int) -> [ChessMove] {
        let k = ply < 96 ? killers[ply] : []
        let marked = l.map { m -> (Int, ChessMove) in
            if m == hint { return (1 << 30, m) }
            let hit = Int(b.cells[m.to] & 7)
            if hit > 0 || m.becomes > 0 { return ((1 << 24) + ChessMind.worth[hit] * 16 + m.becomes * 4000 - ChessMind.worth[Int(b.cells[m.from] & 7)], m) }
            return (k.contains(m) ? 1 << 22 : min(1 << 21, habit[m.from * 64 + m.to]), m)
        }
        return marked.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    // MARK: levels

    static let levels = ["Iniciante", "Fácil", "Médio", "Difícil", "Mestre"]
    /// The lower levels look less far, and sometimes take another good move than the best.
    func choose(_ g: ChessGame, level: Int, luck: Double = .random(in: 0..<1)) -> ChessMove? {
        let b = g.board, before = g.boards.dropLast().map(\.key), plan: (Int, Double, Int, Double) = [(1, 0.3, 160, 0.55), (2, 0.5, 70, 0.35), (4, 1, 25, 0.2), (7, 2.5, 0, 0), (30, 6, 0, 0)][max(0, min(4, level))]
        let first = think(b, before: before, depth: plan.0, seconds: plan.1)
        guard let m = first.move, plan.3 > luck, !stopped || level < 3 else { return first.move }
        let other = think(b, before: before, depth: plan.0, seconds: plan.1, without: [m])
        return other.move != nil && first.score - other.score <= plan.2 ? other.move : m
    }
}
