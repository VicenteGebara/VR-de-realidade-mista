import ARKit
import SceneKit
import Vision

struct Hand {
    var joints: [V3]    // 21 points in the room: wrist, then thumb to little finger, base to tip
    var pinch = false
    var gap: Float = 1  // thumb tip to index tip, in palms, as the picture shows it
    var vote: Float = 0 // above zero for a right hand; many pictures decide, because one can be wrong
    var sight = HandSight(), pose = matrix_identity_float4x4 // how the camera saw it, and from where

    var wrist: V3 { joints[0] }
    var tips: V3 { (joints[4] + joints[8]) / 2 }
    var palm: V3 { (joints[0] + joints[5] + joints[17]) / 3 }
    var span: Float { max(0.02, simd_distance(joints[0], joints[9])) }
    /// Open hand with the fingers up.
    var open: Bool {
        [8, 12, 16, 20].allSatisfy { simd_distance(joints[$0], wrist) > simd_distance(joints[$0 - 2], wrist) * 1.12 } && joints[12].y > wrist.y + 0.06
    }
}

/// Finds hands in the camera picture and places them in the room.
final class HandTracker {
    private(set) var hands: [Hand] = []
    private let work = DispatchQueue(label: "maos", qos: .userInteractive)
    private var busy = false, missed = 0, next: TimeInterval = 0, palm = PalmSize()
    private static let order: [VNHumanHandPoseObservation.JointName] = [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip, .littleMCP, .littlePIP, .littleDIP, .littleTip]

    static let canMeasure = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)

    func clear() { hands = []; missed = 0 }

    func look(_ frame: ARFrame, two: Bool) {
        guard !busy, frame.timestamp >= next else { return }
        busy = true; next = frame.timestamp + (hands.isEmpty ? 1.0 / 12 : 1.0 / 30) // looking for a hand can be slower than following one
        let image = frame.capturedImage, deep = frame.sceneDepth, scale = palm.scale, pose = frame.camera.transform, k = frame.camera.intrinsics, size = frame.camera.imageResolution
        work.async { [weak self] in
            let ask = VNDetectHumanHandPoseRequest(); ask.maximumHandCount = two ? 2 : 1
            try? VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([ask])
            let seen = (ask.results ?? []).compactMap { HandTracker.sight($0, k, size) }
            let found = HandTracker.measure(seen, deep, scale).map { Hand(sight: $0, pose: pose) }
            DispatchQueue.main.async { [weak self] in self?.busy = false; self?.merge(found) }
        }
    }

    private static func sight(_ o: VNHumanHandPoseObservation, _ k: simd_float3x3, _ size: CGSize) -> HandSight? {
        guard let all = try? o.recognizedPoints(.all) else { return nil }
        var rays: [V3] = [], spots: [SIMD2<Float>] = [], sure = 0
        for n in order {
            guard let p = all[n], p.confidence > 0.1 else { return nil }
            if p.confidence > 0.3 { sure += 1 }
            let x = Float(p.location.x * size.width), y = Float((1 - p.location.y) * size.height)
            spots.append(SIMD2(x / Float(size.width), y / Float(size.height)))
            rays.append(V3((x - k[2][0]) / k[0][0], -(y - k[2][1]) / k[1][1], -1))
        }
        guard sure > 13 else { return nil }
        var h = HandSight(rays: rays, spots: spots); h.right = o.chirality == .right ? true : o.chirality == .left ? false : nil; return h
    }

    /// Adds the distances from the LiDAR, on the iPads that have one.
    private static func measure(_ seen: [HandSight], _ deep: ARDepthData?, _ scale: Float) -> [HandSight] {
        guard let deep, !seen.isEmpty else { return seen.map { $0.placed(nil, scale) } }
        let map = deep.depthMap, trust = deep.confidenceMap
        CVPixelBufferLockBaseAddress(map, .readOnly); trust.map { _ = CVPixelBufferLockBaseAddress($0, .readOnly) }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly); trust.map { _ = CVPixelBufferUnlockBaseAddress($0, .readOnly) } }
        let view = DepthView(deep)
        return seen.map { $0.placed(view, scale) }
    }

    private func merge(_ found: [Hand]) {
        guard !found.isEmpty else { missed += 1; if missed > 4 { hands = [] }; return }
        missed = 0
        var left = found
        if left.count == 2, simd_distance(left[0].joints[9], left[1].joints[9]) < 0.04 { left.removeLast() } // one hand seen twice
        var out: [Hand] = []
        // Each hand keeps its place in the list, so that the one holding something stays the same.
        for old in hands {
            guard let i = left.indices.min(by: { simd_distance(left[$0].palm, old.palm) < simd_distance(left[$1].palm, old.palm) }), simd_distance(left[i].palm, old.palm) < 0.35 else { continue }
            var h = left.remove(at: i)
            h.settle(after: old)
            h.joints = zip(old.joints, h.joints).map { mix3($0, $1, 0.6) }
            h.vote = max(-6, min(6, old.vote + (h.sight.right.map { $0 ? 1 : -1 } ?? 0))); h.pinch = old.pinch; out.append(h)
        }
        out += left
        for i in out.indices { out[i].pinch = out[i].pinch ? out[i].gap < 0.42 : out[i].gap < 0.27 }
        for h in found { if let r = h.sight.ratio { palm.learn(r) } }
        hands = out
    }
}

/// The coloured skeleton, and an unseen copy of the hand that hides things behind it.
final class HandView {
    let node = SCNNode()
    private let bones: [(SCNNode, SCNNode)], dots: [SCNNode], forearm: SCNNode
    private static let links = [(0, 1, 0), (1, 2, 0), (2, 3, 0), (3, 4, 0), (0, 5, 1), (5, 6, 1), (6, 7, 1), (7, 8, 1), (5, 9, 5), (9, 13, 5), (13, 17, 5),
        (9, 10, 2), (10, 11, 2), (11, 12, 2), (13, 14, 3), (14, 15, 3), (15, 16, 3), (0, 17, 4), (17, 18, 4), (18, 19, 4), (19, 20, 4), (0, 9, 6), (0, 13, 6)]
    private static let colours = [0xf20d0d, 0xff6a13, 0xffe312, 0x18f01e, 0x2f55ff, 0xffffff]

    init() {
        let unseen = SCNMaterial(); unseen.lightingModel = .constant; unseen.colorBufferWriteMask = []; unseen.isDoubleSided = true
        func tube(_ r: CGFloat, _ m: SCNMaterial, _ order: Int) -> SCNNode {
            let g = SCNCylinder(radius: r, height: 1); g.radialSegmentCount = 10; g.firstMaterial = m
            let n = SCNNode(geometry: g); n.renderingOrder = order; return n
        }
        let paints: [SCNMaterial] = HandView.colours.map {
            let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = Ink.hex($0); m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false; m.blendMode = .alpha; m.transparency = 0.999; return m
        }
        bones = HandView.links.map { l in
            let thick: CGFloat = l.2 >= 5 || l.0 == 0 ? 0.019 : 0.0105
            let seen = l.2 == 6 ? SCNNode() : tube(0.0032, paints[l.2], 120)
            return (seen, tube(thick, unseen, -20))
        }
        dots = (0..<21).map { i in
            let g = SCNSphere(radius: 0.0055); g.segmentCount = 12; g.firstMaterial = paints[i == 0 ? 5 : (i - 1) / 4]
            let n = SCNNode(geometry: g); n.renderingOrder = 121; return n
        }
        forearm = tube(0.03, unseen, -20)
        bones.forEach { node.addChildNode($0.0); node.addChildNode($0.1) }
        dots.forEach(node.addChildNode); node.addChildNode(forearm); node.isHidden = true
    }

    static func lay(_ n: SCNNode, _ a: V3, _ b: V3) {
        let d = b - a, l = max(0.0005, simd_length(d)), u = d / l
        n.simdPosition = (a + b) / 2; n.simdScale = V3(1, l, 1)
        n.simdOrientation = u.y < -0.9999 ? simd_quatf(angle: .pi, axis: V3(1, 0, 0)) : simd_quatf(from: V3(0, 1, 0), to: u)
    }

    func show(_ h: Hand?, skeleton: Bool) {
        node.isHidden = h == nil
        guard let j = h?.joints else { return }
        for (i, l) in HandView.links.enumerated() { HandView.lay(bones[i].0, j[l.0], j[l.1]); HandView.lay(bones[i].1, j[l.0], j[l.1]); bones[i].0.isHidden = !skeleton }
        for (i, d) in dots.enumerated() { d.simdPosition = j[i]; d.isHidden = !skeleton }
        HandView.lay(forearm, j[0], j[0] + (j[0] - j[9]) * 2.4)
    }
}
