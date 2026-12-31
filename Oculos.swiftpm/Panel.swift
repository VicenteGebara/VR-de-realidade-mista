import SceneKit
import UIKit

enum Ink {
    /// High contrast, for those who need it.
    nonisolated(unsafe) static var strong = false
    static var panel: UIColor { strong ? UIColor(white: 0, alpha: 1) : UIColor(red: 0.11, green: 0.10, blue: 0.13, alpha: 0.97) }
    static var text: UIColor { strong ? .white : UIColor(red: 0.93, green: 0.91, blue: 0.95, alpha: 1) }
    static var soft: UIColor { strong ? UIColor(red: 1, green: 0.93, blue: 0.55, alpha: 1) : UIColor(red: 0.74, green: 0.71, blue: 0.79, alpha: 1) }
    static let lilac = UIColor(red: 0.77, green: 0.65, blue: 1, alpha: 1)
    static let dark = UIColor(red: 0.17, green: 0.12, blue: 0.27, alpha: 1)
    static var button: UIColor { strong ? UIColor(white: 0.16, alpha: 1) : UIColor(red: 0.17, green: 0.16, blue: 0.20, alpha: 1) }
    static var hot: UIColor { strong ? UIColor(red: 0, green: 0.36, blue: 0.75, alpha: 1) : UIColor(red: 0.29, green: 0.27, blue: 0.34, alpha: 1) }
    static func hex(_ v: Int, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
    }
}

/// A flat board in the room with things to choose on it. The drawing code also says where each button is.
@MainActor
final class Panel {
    struct Button { let id: String; let frame: CGRect; let act: @MainActor () -> Void }

    let node = SCNNode(), size: CGSize
    private(set) var buttons: [Button] = []
    /// What each button says, to be read aloud.
    private(set) var names: [String: String] = [:]
    var hot: String? { didSet { if hot != oldValue { stale = true } } }
    var stale = true
    /// Put away by its own app.
    var away = false
    private(set) var picture: UIImage?
    private let width: Float, back: UIColor?, look: UIColor, radius: CGFloat, paint: @MainActor (Panel) -> Void
    private let material = SCNMaterial()

    /// `width` is in metres; `size` is in drawing units.
    init(_ size: CGSize, width: Float, back: UIColor? = Ink.panel, radius: CGFloat = 56, order: Int = 100, _ paint: @escaping @MainActor (Panel) -> Void) {
        self.size = size; self.width = width; self.back = back; look = Ink.panel; self.radius = radius; self.paint = paint
        let g = SCNPlane(width: CGFloat(width), height: CGFloat(width) * size.height / size.width)
        material.lightingModel = .constant; material.isDoubleSided = true
        material.readsFromDepthBuffer = false; material.writesToDepthBuffer = false
        material.diffuse.mipFilter = .linear; material.diffuse.maxAnisotropy = 4
        g.firstMaterial = material
        node.geometry = g; node.renderingOrder = order; node.isHidden = true; node.castsShadow = false
    }

    var wide: Float { width }
    var shown: Bool { get { !node.isHidden } set { if newValue == node.isHidden { node.isHidden = !newValue; stale = true; hot = nil } } }

    /// Draws again when something has changed. True when it did, because drawing takes time.
    @discardableResult
    func refresh() -> Bool {
        guard shown, stale else { return false }
        stale = false; buttons = []; names = [:]
        let f = UIGraphicsImageRendererFormat(); f.scale = 1.25; f.opaque = false
        picture = UIGraphicsImageRenderer(size: size, format: f).image { _ in
            if let back { (back == look ? Ink.panel : back).setFill(); UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), cornerRadius: min(radius, size.height / 2)).fill() }
            paint(self)
        }
        material.diffuse.contents = picture
        return true
    }

    /// Where a ray meets the board, in drawing units, and how far away.
    func hit(from o: V3, _ d: V3) -> (CGPoint, Float)? {
        let m = node.simdWorldTransform.inverse, a = m.point(o), b = m.direction(d)
        guard abs(b.z) > 0.0001 else { return nil }
        let t = -a.z / b.z
        guard t > 0 else { return nil }
        let p = a + b * t, h = width * Float(size.height / size.width)
        guard abs(p.x) <= width / 2, abs(p.y) <= h / 2 else { return nil }
        return (CGPoint(x: CGFloat(p.x / width + 0.5) * size.width, y: CGFloat(0.5 - p.y / h) * size.height), t)
    }

    private static let signs = ["xmark": "Fechar", "chevron.left": "Anterior", "chevron.right": "Próximo", "chevron.up": "Para cima", "chevron.down": "Para baixo", "trash.fill": "Apagar", "plus": "Mais", "minus": "Menos", "keyboard": "Teclado", "shift.fill": "Maiúscula", "delete.left.fill": "Apagar letra", "play.fill": "Tocar", "pause.fill": "Pausar", "arrow.uturn.backward": "Desfazer", "arrow.uturn.forward": "Refazer", "gobackward.10": "Voltar dez segundos", "goforward.10": "Avançar dez segundos", "minus.magnifyingglass": "Diminuir", "plus.magnifyingglass": "Aumentar", "ellipsis": "Mais opções"]

    // MARK: drawing helpers, only valid while painting

    @discardableResult
    func area(_ id: String, _ r: CGRect, _ act: @escaping @MainActor () -> Void) -> Bool { buttons.append(Button(id: id, frame: r, act: act)); return hot == id }

    func fill(_ r: CGRect, _ c: UIColor, _ radius: CGFloat) { c.setFill(); UIBezierPath(roundedRect: r, cornerRadius: min(radius, r.height / 2, r.width / 2)).fill() }

    enum Side { case left, centre }
    /// One line, `y` is its middle. Shrinks to fit when `max` is given.
    func say(_ t: String, _ x: CGFloat, _ y: CGFloat, _ px: CGFloat, _ side: Side = .left, bold: Bool = false, _ c: UIColor = Ink.text, max: CGFloat? = nil) {
        var font = UIFont.systemFont(ofSize: px, weight: bold ? .medium : .regular)
        var s = (t as NSString).size(withAttributes: [.font: font])
        if let max, s.width > max { font = font.withSize(px * max / s.width); s = (t as NSString).size(withAttributes: [.font: font]) }
        (t as NSString).draw(at: CGPoint(x: side == .left ? x : x - s.width / 2, y: y - s.height / 2), withAttributes: [.font: font, .foregroundColor: c])
    }

    func say(_ t: String, _ x: CGFloat, _ y: CGFloat, _ px: CGFloat, _ c: UIColor, max: CGFloat? = nil) { say(t, x, y, px, .left, bold: false, c, max: max) }

    func text(_ t: String, _ r: CGRect, _ px: CGFloat, _ c: UIColor = Ink.text) {
        var size = px
        let st = NSMutableParagraphStyle(); st.lineSpacing = 6
        func style(_ s: CGFloat) -> [NSAttributedString.Key: Any] { [.font: UIFont.systemFont(ofSize: s), .foregroundColor: c, .paragraphStyle: st] }
        while size > px * 0.6, (t as NSString).boundingRect(with: CGSize(width: r.width, height: 9999), options: .usesLineFragmentOrigin, attributes: style(size), context: nil).height > r.height { size -= 1 }
        (t as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: style(size), context: nil)
    }

    func icon(_ name: String, _ x: CGFloat, _ y: CGFloat, _ px: CGFloat, _ c: UIColor = Ink.text) {
        guard let i = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: px, weight: .medium))?.withTintColor(c, renderingMode: .alwaysOriginal) else { return }
        i.draw(at: CGPoint(x: x - i.size.width / 2, y: y - i.size.height / 2))
    }

    func pill(_ id: String, _ label: String, _ r: CGRect, on: Bool = false, icon name: String? = nil, px: CGFloat = 32, _ act: @escaping @MainActor () -> Void) {
        names[id] = label.isEmpty ? Panel.signs[name ?? ""] ?? "" : label + (on ? ", ligado" : "")
        let h = area(id, r, act), c = on ? Ink.dark : Ink.text
        fill(r, on ? (h ? Ink.hex(0xd9c6ff) : Ink.lilac) : h ? Ink.hot : Ink.button, r.height / 2)
        let f = UIFont.systemFont(ofSize: px, weight: .medium), iw = name == nil ? 0 : px * 1.35, gap = name != nil && !label.isEmpty ? px * 0.4 : 0
        let w = min((label as NSString).size(withAttributes: [.font: f]).width, r.width - 30 - iw - gap), x0 = r.midX - (w + iw + gap) / 2
        if let name { icon(name, x0 + iw / 2, r.midY, px, c) }
        if !label.isEmpty { say(label, x0 + iw + gap, r.midY, px, bold: true, c, max: r.width - 30 - iw - gap) }
    }
}

/// A round button on its own.
@MainActor
func roundButton(_ id: String, _ icon: String, _ width: Float, lilac: Bool = false, order: Int = 100, _ act: @escaping @MainActor () -> Void) -> Panel {
    Panel(CGSize(width: 120, height: 120), width: width, back: nil, order: order) { p in
        let r = CGRect(x: 4, y: 4, width: 112, height: 112), h = p.area(id, r, act)
        p.fill(r, lilac ? (h ? Ink.hex(0xdccbff) : Ink.lilac) : h ? Ink.hot : Ink.button, 56)
        p.icon(icon, 60, 60, 46, lilac ? Ink.dark : Ink.text)
    }
}
