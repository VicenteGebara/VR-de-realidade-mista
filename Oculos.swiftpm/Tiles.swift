import SceneKit
import UIKit
import simd

/// The apps of the menu as solid pieces that stand out from the board and come nearer when pointed at.
@MainActor
final class Tiles {
    struct Item: Equatable { let id: String, icon: String, colour: Int, at: SIMD2<Float> }
    let node = SCNNode()
    private var items: [Item] = [], nodes: [String: SCNNode] = [:], lift: [String: Float] = [:]
    private static var pictures: [String: UIImage] = [:]

    private static let shape: SCNGeometry = {
        // Drawn large and made small, because curves are cut by the size of the drawing.
        let p = UIBezierPath(roundedRect: CGRect(x: -7.6, y: -7.6, width: 15.2, height: 15.2), cornerRadius: 4.1); p.flatness = 0.03
        let s = SCNShape(path: p, extrusionDepth: 2.2); s.chamferRadius = 0.45; s.chamferMode = .both; return s
    }()

    private static func picture(_ name: String) -> UIImage {
        if let i = pictures[name] { return i }
        let size = CGSize(width: 160, height: 160), i = UIGraphicsImageRenderer(size: size).image { _ in
            guard let s = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 84, weight: .semibold))?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            let k = min(1, 132 / max(s.size.width, s.size.height)), w = s.size.width * k, h = s.size.height * k; s.draw(in: CGRect(x: 80 - w / 2, y: 80 - h / 2, width: w, height: h))
        }
        pictures[name] = i; return i
    }

    /// `at` is the place on the board, in metres from its middle.
    func show(_ list: [Item]) {
        guard list != items else { return }
        items = list; nodes.values.forEach { $0.removeFromParentNode() }; nodes = [:]; lift = [:]
        for i in list {
            let n = SCNNode(), body = SCNNode(geometry: Tiles.shape.copy() as? SCNGeometry), m = Shapes.real(Ink.hex(i.colour), metal: 0.15, rough: 0.28, clear: 1)
            m.emission.contents = Ink.hex(i.colour); m.emission.intensity = 0.32; body.geometry?.materials = [m]; body.simdScale = V3(repeating: 0.01); body.renderingOrder = 104; body.castsShadow = false; n.addChildNode(body)
            let g = SCNPlane(width: 0.115, height: 0.115), s = SCNMaterial(); s.lightingModel = .constant; s.diffuse.contents = Tiles.picture(i.icon); s.diffuse.mipFilter = .linear; s.writesToDepthBuffer = false; g.firstMaterial = s
            let f = SCNNode(geometry: g); f.simdPosition.z = 0.019; f.renderingOrder = 106; f.castsShadow = false; n.addChildNode(f)
            n.simdPosition = V3(i.at.x, i.at.y, 0.012); node.addChildNode(n); nodes[i.id] = n
        }
    }

    func step(_ dt: Float, hot: String?) {
        for i in items { guard let n = nodes[i.id] else { continue }; let to: Float = hot == i.id ? 1 : 0, v = (lift[i.id] ?? 0) + (to - (lift[i.id] ?? 0)) * (1 - exp(-dt * 13)); lift[i.id] = v; n.simdPosition.z = 0.012 + 0.05 * v; n.simdScale = V3(repeating: 1 + 0.09 * v) }
    }
}
