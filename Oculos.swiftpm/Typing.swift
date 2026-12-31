import SceneKit
import UIKit

/// A keyboard for the larger apps, with the signs that sums and programs need.
@MainActor
final class Typing {
    enum Stroke { case text(String), back, enter, left, right, up, down, done }
    var send: (Stroke) -> Void = { _ in }
    /// Writing a program, or a sum.
    let program: Bool
    private var shift = false, more = false
    init(program: Bool) { self.program = program; panel.away = true }

    private static let plain = ["1234567890", "qwertyuiop", "asdfghjklç", "zxcvbnm,.;"], signs = ["1234567890", "@#%&|!?~^€", "áéíóúâêôãõ", "àü'`´:_$\\°"]
    private static let code = ["(", ")", "{", "}", "[", "]", "=", "\"", "'", "+", "-", "*", "/", "<", ">", "&", "|", "!", ":", "_"], sums = ["x", "y", "t", "(", ")", "+", "-", "*", "/", "^", "sin(", "cos(", "sqrt(", "exp(", "pi"]

    private(set) lazy var panel = Panel(CGSize(width: 1240, height: program ? 620 : 560), width: 1.24, radius: 44, order: 110) { [unowned self] p in
        let g: CGFloat = 8, h: CGFloat = self.program ? 72 : 78, wide: CGFloat = 1200; var y: CGFloat = 18
        for part in self.program ? [Array(Typing.code[0..<10]), Array(Typing.code[10...])] : [Typing.sums] {
            let w = (wide - g * CGFloat(part.count - 1)) / CGFloat(part.count), tall: CGFloat = self.program ? 58 : 70
            for (i, k) in part.enumerated() { p.pill("k!\(k)", k.replacingOccurrences(of: "(", with: k.count > 1 ? "" : "("), CGRect(x: 20 + CGFloat(i) * (w + g), y: y, width: w, height: tall), px: 30) { self.send(.text(k)) } }
            y += tall + g
        }
        let w = (wide - g * 9) / 10
        for (j, row) in (self.more ? Typing.signs : Typing.plain).enumerated() {
            for (i, c) in row.enumerated() { let t = self.shift ? String(c).uppercased() : String(c); p.pill("k\(j)-\(i)", t, CGRect(x: 20 + CGFloat(i) * (w + g), y: y, width: w, height: h), px: 34) { self.send(.text(t)); self.shift = false; p.stale = true } }
            y += h + g
        }
        var x: CGFloat = 20; let tall: CGFloat = 620 - y - 18
        @MainActor func key(_ id: String, _ t: String, _ wide: CGFloat, icon: String? = nil, on: Bool = false, _ act: @escaping @MainActor () -> Void) { p.pill("k" + id, t, CGRect(x: x, y: y, width: wide, height: self.program ? tall : 74), on: on, icon: icon, px: 28, act); x += wide + g }
        key("sh", "", 90, icon: "shift.fill", on: self.shift) { self.shift.toggle(); p.stale = true }; key("mo", self.more ? "abc" : "áé#", 100, on: self.more) { self.more.toggle(); p.stale = true }
        key("sp", "espaço", 270) { self.send(.text(" ")) }
        for (i, a) in [("chevron.left", Stroke.left), ("chevron.right", .right), ("chevron.up", .up), ("chevron.down", .down)].enumerated() where self.program || i < 2 { key("a\(i)", "", 78, icon: a.0) { self.send(a.1) } }
        key("de", "", 100, icon: "delete.left.fill") { self.send(.back) }; key("en", self.program ? "Enter" : "Pronto", 150, on: true) { self.send(self.program ? .enter : .done) }
        if self.program { key("ok", "Fechar", 1220 - x, icon: "chevron.down") { self.send(.done) } }
    }
}
