import ARKit
import SceneKit

/// Holds things to real places. ARKit keeps learning about the room and then corrects where everything is.
/// A thing with an anchor is corrected along with the room, and one without it seems to wander.
@MainActor
final class Pins {
    nonisolated static let name = "oculos.pin"
    private struct Pin { weak var node: SCNNode?; var anchor: ARAnchor?; var place: V3, turn: simd_quatf, since: TimeInterval }
    private var pins: [ObjectIdentifier: Pin] = [:]

    /// `nodes` are the things that stand still now. Whatever moved since the last picture was moved by the person, and gets a new anchor once it rests.
    func step(_ nodes: [SCNNode], _ session: ARSession, _ frame: ARFrame, _ now: TimeInterval) {
        let ids = Set(nodes.map(ObjectIdentifier.init))
        for (id, p) in pins where !ids.contains(id) || p.node == nil { if let a = p.anchor { session.remove(anchor: a) }; pins[id] = nil }
        guard !nodes.isEmpty else { return }
        var sure = false
        if case .normal = frame.camera.trackingState { sure = true }
        var known: [UUID: M4] = [:]
        for a in frame.anchors where a.name == Pins.name { known[a.identifier] = a.transform }
        for n in nodes {
            let id = ObjectIdentifier(n)
            guard var p = pins[id], !Pins.apart(n.simdPosition, n.simdOrientation, p.place, p.turn) else {
                if let a = pins[id]?.anchor { session.remove(anchor: a) }
                pins[id] = Pin(node: n, anchor: nil, place: n.simdPosition, turn: n.simdOrientation, since: now); continue
            }
            if let a = p.anchor {
                if let m = known[a.identifier] {
                    p.since = now
                    let to = m.origin, turn = simd_quatf(m)
                    if sure, Pins.apart(p.place, p.turn, to, turn) {
                        // Small corrections glide, so that nobody sees them. A large one means the place was wrong, so it goes at once.
                        let k: Float = simd_distance(to, p.place) > 0.2 ? 1 : 0.12
                        n.simdPosition = mix3(p.place, to, k); n.simdOrientation = simd_slerp(p.turn, turn, k)
                        p.place = n.simdPosition; p.turn = n.simdOrientation
                    }
                } else if now - p.since > 2 { p.anchor = nil; p.since = now } // the room was started again
            } else if sure, now - p.since > 0.4 {
                var m = M4(p.turn); m.columns.3 = SIMD4(p.place, 1)
                let a = ARAnchor(name: Pins.name, transform: m); session.add(anchor: a); p.anchor = a; p.since = now
            }
            pins[id] = p
        }
    }

    nonisolated static func apart(_ a: V3, _ q: simd_quatf, _ b: V3, _ r: simd_quatf) -> Bool {
        let d = q.vector - r.vector, e = q.vector + r.vector
        return simd_distance(a, b) > 0.0005 || min((d * d).sum(), (e * e).sum()) > 0.0000006
    }
}
