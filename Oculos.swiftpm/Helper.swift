import Foundation

/// The words between the app and the small helper on the computer, "Oculos Monitores". They go over the clipboard that VNC shares,
/// so the helper opens no door of its own: only who has the password of the computer can reach it.
enum Helper {
    struct Answer: Equatable, Sendable { var id: Int, cuts: [Cut], trouble: String? }

    static func ask(_ by: Int, _ id: Int) -> String { "oculos:monitores \(by > 0 ? "+" : "")\(by) \(id)" }

    /// "oculos:ok 1234 0,0,2560,1600;2560,0,1920,1080" or "oculos:erro 1234 words".
    static func read(_ t: String) -> Answer? {
        let p = t.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2).map(String.init)
        guard p.count == 3, let id = Int(p[1]) else { return nil }
        if p[0] == "oculos:erro" { return Answer(id: id, cuts: [], trouble: words[p[2]] ?? "O Windows não conseguiu mudar os monitores.") }
        guard p[0] == "oculos:ok" else { return nil }
        var cuts: [Cut] = []
        for part in p[2].split(separator: ";") {
            let n = part.split(separator: ",").compactMap { Int($0) }
            guard n.count == 4, n[0] >= 0, n[1] >= 0, n[2] > 0, n[3] > 0, n.allSatisfy({ $0 <= 16384 }) else { return nil }
            cuts.append(Cut(x: n[0], y: n[1], w: n[2], h: n[3]))
        }
        guard !cuts.isEmpty, cuts.count <= 16 else { return nil }
        return Answer(id: id, cuts: cuts.sorted { ($0.x, $0.y) < ($1.x, $1.y) }, trouble: nil)
    }

    /// Accents do not survive the way, so the helper sends a short name.
    private static let words = [
        "driver": "O driver de monitor virtual não respondeu. Abra o Virtual Driver Control no Windows e veja se aparece “Driver online”.",
        "maximo": "O computador já tem o máximo de monitores que cabe na imagem.",
        "minimo": "Não há mais monitores virtuais para tirar.",
        "tempo": "O Windows demorou para mudar os monitores. Espere um pouco e tente de novo.",
    ]

    static func size(_ c: [Cut]) -> CGSize { CGSize(width: c.map { $0.x + $0.w }.max() ?? 0, height: c.map { $0.y + $0.h }.max() ?? 0) }
}
