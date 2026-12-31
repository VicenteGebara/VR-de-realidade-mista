import AVFoundation
import PhotosUI
import SceneKit
import UIKit

/// Boxes and cloth gathered into one shape, so that a hall full of seats is drawn at once.
struct Builder {
    private(set) var points: [V3] = [], normals: [V3] = [], index: [Int32] = []

    mutating func face(_ p: [V3]) { // corners counter-clockwise from the side that is seen
        let k = Int32(points.count), n = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
        points += p; normals += p.map { _ in n }; index += [k, k + 1, k + 2, k, k + 2, k + 3]
    }

    mutating func box(_ c: V3, _ s: V3) {
        let h = s / 2
        for a in 0..<3 {
            for side: Float in [-1, 1] {
                var n = V3(), u = V3(), v = V3(); n[a] = side; u[(a + 1) % 3] = 1; v[(a + 2) % 3] = side
                let m: V3 = c + n * h, across: V3 = u * h, up: V3 = v * h, low: V3 = m - up, high: V3 = m + up
                let ring: [V3] = [low - across, low + across, high + across, high - across]; face(ring)
            }
        }
    }

    @MainActor func node(_ c: Int) -> SCNNode {
        let g = Shapes.mesh(points, normals: normals, index); g.firstMaterial = Shapes.paint(Ink.hex(c), lit: true)
        let n = SCNNode(geometry: g); n.castsShadow = false; return n
    }
}

/// A dark hall with a giant screen. The eyes of the person are at the origin and the screen is towards -Z.
@MainActor
final class Cinema {
    /// What is around the screen.
    enum Place: Int, CaseIterable {
        case hall, space, lake, trip
        var name: String { ["Sala de cinema", "Espaço", "Lago", "Minha viagem"][rawValue] }
    }

    enum Seat: Int, CaseIterable {
        case near, middle, far
        var name: String { ["Na frente", "No meio", "No fundo"][rawValue] }
        var metres: Float { [6.5, 10, 14][rawValue] }
    }

    static let width: Float = 10, tallest: Float = 5.63, high: Float = 0.9, row: Float = 1.1, drop: Float = 0.22, deep: Float = -1.25
    let node = SCNNode()
    private let view = SCNNode(), sky = SCNMaterial(); private(set) var place = Place.hall, zoom: Float = 1, reach: Float = 1
    private let hall = SCNNode(), glow = SCNNode(), lamps = SCNNode(), left = SCNNode(), right = SCNNode()
    private let bulb = Shapes.paint(Ink.hex(0xffc98a))
    private var built: Seat?, open: Float = 0
    /// How bright the hall is, from 0 to 1.
    private(set) var light: Float = 1

    init() {
        node.isHidden = true; [hall, glow, left, right, view].forEach(node.addChildNode)
        sky.lightingModel = .constant; sky.isDoubleSided = true; sky.writesToDepthBuffer = false; sky.diffuse.mipFilter = .linear
        let g = Shapes.dome(degrees: 360, u: 0...1, v: 0...1, radius: 60); g.firstMaterial = sky; view.geometry = g; view.renderingOrder = -50; view.isHidden = true; view.castsShadow = false
        glow.light = SCNLight(); glow.light?.type = .omni; glow.light?.intensity = 0; glow.light?.attenuationStartDistance = 2; glow.light?.attenuationEndDistance = 22
    }

    /// The middle of the screen in the hall.
    static func screen(_ s: Seat) -> V3 { V3(0, high, -s.metres) }
    /// How large a picture of this shape is on the screen.
    static func size(_ aspect: Float) -> SIMD2<Float> { let h = min(tallest, width / max(0.3, aspect)); return SIMD2(h * max(0.3, aspect), h) }
    static func rows(_ s: Seat) -> Int { Int((s.metres - 2.6) / row) }
    /// The top of the backs of a row. The person sits in row 0.
    static func top(row i: Int) -> Float { deep - drop * Float(i) + 0.98 }

    func enter(_ head: M4, _ s: Seat) { place(head); build(s); open = 0; light = 1; node.isHidden = false }
    func place(_ head: M4) { node.simdPosition = head.origin; node.simdOrientation = simd_quatf(angle: yawOf(head.forward), axis: V3(0, 1, 0)) }
    func leave() { node.isHidden = true }

    /// Where the screen is in the room.
    func pose(_ s: Seat) -> M4 {
        let p = place == .hall ? Cinema.screen(s) : V3(0, place == .space ? 0 : 1.5 * zoom, -s.metres * reach); var m = node.simdTransform * M4.moved(p)
        for i in 0..<3 { m[i] *= zoom }; return m
    }

    /// Another place around the same screen. In the hall the screen can only be made smaller.
    func dress(_ p: Place, zoom z: Float, reach r: Float) {
        place = p; zoom = p == .hall ? min(1, z) : z; reach = r; let inside = p == .hall
        [hall, left, right].forEach { $0.isHidden = !inside }; view.isHidden = inside; glow.isHidden = !inside
        switch p {
        case .hall: sky.diffuse.contents = nil
        case .space: sky.diffuse.contents = Kept.picture("astro_way") ?? Shapes.sky(0x03040a, 0x070a16, 0x020308, stars: 900)
        case .lake: sky.diffuse.contents = Kept.picture("lago") ?? Shapes.sky(0x24365e, 0xc98a6a, 0x16303a, stars: 0)
        case .trip: sky.diffuse.contents = Travel.last() ?? Kept.picture("lago")
        }
    }

    func build(_ s: Seat) {
        guard built != s else { return }
        built = s; hall.childNodes.forEach { $0.removeFromParentNode() }; lamps.childNodes.forEach { $0.removeFromParentNode() }
        let ahead = Cinema.rows(s), end = -s.metres - 0.9, back = Float(3) * Cinema.row + 1.2, wall: Float = 8.4, low = Cinema.deep - Cinema.drop * Float(ahead + 1), roof: Float = 5.4
        var floor = Builder(), seats = Builder(), cloth = Builder(), dark = Builder(), lamp = Builder()
        for i in -2...ahead {
            let y = Cinema.deep - Cinema.drop * Float(i), z = -Float(i) * Cinema.row
            floor.box(V3(0, y - 0.3, z), V3(wall * 2, 0.6, Cinema.row))
            for k in -8...8 where abs(k) != 5 && !(i == 0 && k == 0) { // two aisles, and room for the person
                let x = Float(k) * 0.72
                seats.box(V3(x, y + 0.42, z - 0.12), V3(0.54, 0.16, 0.5))
                seats.box(V3(x, y + 0.66, z + 0.18), V3(0.56, 0.64, 0.12))
                seats.box(V3(x + 0.33, y + 0.55, z - 0.08), V3(0.07, 0.07, 0.46))
            }
        }
        // The flat part before the screen.
        let front = -(Float(ahead) + 0.5) * Cinema.row
        floor.box(V3(0, low - 0.3, (front + end) / 2), V3(wall * 2, 0.6, front - end))
        let tall = roof - low + 1, mid = (roof + low - 1) / 2, long = back - end, centre = (back + end) / 2
        dark.box(V3(0, mid, end - 0.1), V3(wall * 2, tall, 0.2)); dark.box(V3(0, mid, back + 0.1), V3(wall * 2, tall + 3, 0.2)); dark.box(V3(0, roof + 0.1, centre), V3(wall * 2, 0.2, long))
        for side: Float in [-1, 1] {
            dark.box(V3(side * (wall + 0.1), mid + 1, centre), V3(0.2, tall + 3, long))
            var z = back - 1.4
            while z > end + 1.2 {
                cloth.box(V3(side * (wall - 0.05), 1.3, z), V3(0.1, 4.2, 1.5)); lamp.box(V3(side * (wall - 0.16), 0.5, z - 1.05), V3(0.06, 0.7, 0.1)); z -= 2.1
            }
        }
        // A black edge around the largest picture.
        var edge = Builder(); edge.box(Cinema.screen(s) - V3(0, 0, 0.12), V3(Cinema.width + 0.5, Cinema.width * 9 / 16 + 0.3, 0.1))
        for (b, c) in [(floor, 0x2a2430), (seats, 0x7a1626), (cloth, 0x3a1f2c), (dark, 0x1d1a24), (edge, 0x050506)] { hall.addChildNode(b.node(c)) }
        let l = lamp.node(0xffc98a); l.geometry?.firstMaterial = bulb; hall.addChildNode(l)
        for (n, side) in [(left, Float(-1)), (right, Float(1))] {
            n.childNodes.forEach { $0.removeFromParentNode() }
            n.addChildNode(Cinema.curtain(roof - low - 0.6).node(0x8f1428)); n.simdPosition = V3(side * 5.9, (roof + low) / 2 - 0.1, end + 1.35)
        }
        glow.simdPosition = Cinema.screen(s) + V3(0, 0, 1.6)
    }

    /// Half of the curtain, 5.9 metres wide around its middle, in folds.
    private static func curtain(_ h: Float) -> Builder {
        var b = Builder(); let n = 48, w: Float = 5.9
        func at(_ i: Int) -> V3 { let f = Float(i) / Float(n); return V3((f - 0.5) * w, 0, sin(f * 12 * 2 * .pi) * 0.09) }
        for i in 0..<n { let p = at(i), q = at(i + 1), d = V3(0, h / 2, 0); b.face([p - d, q - d, q + d, p + d]) }
        return b
    }

    /// `picture` is the colour of the film now, `want` how bright the hall should be.
    func step(_ dt: Float, picture: V3, want: Float) {
        light += (want - light) * (1 - exp(-dt * 1.4)); open += (1 - open) * (1 - exp(-dt * 1.1))
        // Gathered at the sides the curtains are a quarter as wide.
        for (n, side) in [(left, Float(-1)), (right, Float(1))] { let k = 1 - 0.76 * open; n.simdScale = V3(k, 1, 1); n.simdPosition.x = side * (2.95 + (7.65 - 2.95) * open) }
        let bright = max(picture.x, picture.y, picture.z)
        glow.light?.color = bright > 0.01 ? UIColor(red: CGFloat(picture.x / bright), green: CGFloat(picture.y / bright), blue: CGFloat(picture.z / bright), alpha: 1) : UIColor.black
        glow.light?.intensity = CGFloat(min(1, bright) * 900 * open)
        if place != .hall { let k = CGFloat(0.28 + 0.72 * light); sky.multiply.contents = UIColor(white: k, alpha: 1) }
        bulb.diffuse.contents = UIColor(red: CGFloat(0.12 + 0.88 * light), green: CGFloat(0.09 + 0.69 * light), blue: CGFloat(0.06 + 0.48 * light), alpha: 1)
    }
}

/// Lets the person take a film from their photos.
@MainActor
final class FilmPicker: NSObject, PHPickerViewControllerDelegate {
    private var done: (Bool) -> Void = { _ in }

    func show(on c: UIViewController, _ done: @escaping (Bool) -> Void) {
        self.done = done
        var o = PHPickerConfiguration(); o.filter = .videos; o.selectionLimit = 1; o.preferredAssetRepresentationMode = .current
        let p = PHPickerViewController(configuration: o); p.delegate = self; c.present(p, animated: true)
    }

    func picker(_ p: PHPickerViewController, didFinishPicking r: [PHPickerResult]) {
        p.dismiss(animated: true)
        guard let item = r.first?.itemProvider else { return }
        let done = self.done
        item.loadFileRepresentation(forTypeIdentifier: "public.movie") { url, _ in
            // The file is only lent until this returns.
            let mine = url.map { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + $0.lastPathComponent) }
            var ok = false
            if let url, let mine { ok = (try? FileManager.default.moveItem(at: url, to: mine)) != nil || (try? FileManager.default.copyItem(at: url, to: mine)) != nil }
            let good = ok
            DispatchQueue.main.async {
                guard good, let mine else { done(false); return }
                Settings.importVideo(mine) { try? FileManager.default.removeItem(at: mine); done(Settings.videoURL?.lastPathComponent == mine.lastPathComponent) }
            }
        }
    }
}
