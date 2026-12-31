import AVFoundation
import SceneKit
import UIKit

/// Finds out how a 3D film keeps its two pictures, and gives a flat film some depth.
enum Deep {
    enum Kept: Int { case one, beside, stacked }

    /// Many files say it in their name.
    static func kept(name: String) -> Kept? {
        let words = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !words.isDisjoint(with: ["sbs", "hsbs", "fsbs", "halfsbs"]) { return .beside }
        if !words.isDisjoint(with: ["tab", "htab", "ftab", "hou", "fou", "halfou"]) { return .stacked }
        return nil
    }

    /// How much two halves of a grey picture look alike, from -1 to 1. Nil when there is too little to see.
    static func alike(_ g: [Float], _ w: Int, _ h: Int, beside: Bool) -> Float? {
        let hw = beside ? w / 2 : w, hh = beside ? h : h / 2
        guard g.count == w * h, hw > 8, hh > 8 else { return nil }
        // Sky above and ground below make any two halves alike, so each line only counts by what changes along it.
        func half(_ second: Bool) -> [Float] {
            var out = [Float](repeating: 0, count: hw * hh)
            for y in 0..<hh { for x in 0..<hw { out[y * hw + x] = g[(y + (second && !beside ? hh : 0)) * w + x + (second && beside ? hw : 0)] } }
            if beside {
                for y in 0..<hh { var m: Float = 0; for x in 0..<hw { m += out[y * hw + x] }; m /= Float(hw); for x in 0..<hw { out[y * hw + x] -= m } }
            } else {
                for x in 0..<hw { var m: Float = 0; for y in 0..<hh { m += out[y * hw + x] }; m /= Float(hh); for y in 0..<hh { out[y * hw + x] -= m } }
            }
            return out
        }
        let a = half(false), b = half(true)
        var best: Float = -1, seen = false
        // The two eyes see things a little to the side of each other.
        for s in -2...2 {
            var ab: Float = 0, aa: Float = 0, bb: Float = 0, n: Float = 0
            for y in 0..<hh { for x in 2..<(hw - 2) {
                let p = a[y * hw + x], q = b[y * hw + x + s]
                ab += p * q; aa += p * p; bb += q * q; n += 1
            } }
            guard aa / n > 40, bb / n > 40 else { continue }
            seen = true; best = max(best, ab / (aa * bb).squareRoot())
        }
        return seen ? best : nil
    }

    /// What most of the pictures say.
    static func judge(_ all: [(beside: Float?, stacked: Float?)]) -> Kept {
        func yes(_ v: [Float]) -> Bool { v.count >= 2 && v.filter { $0 > 0.8 }.count * 4 >= v.count * 3 }
        let s = all.compactMap { $0.beside }, t = all.compactMap { $0.stacked }
        func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(max(1, v.count)) }
        if yes(s), !yes(t) || mean(s) >= mean(t) { return .beside }
        return yes(t) ? .stacked : .one
    }

    /// Looks at some pictures of the film.
    static func look(_ url: URL) async -> Kept {
        if let k = kept(name: url.lastPathComponent) { return k }
        let film = AVURLAsset(url: url)
        guard let long = try? await film.load(.duration), long.seconds.isFinite, long.seconds > 0 else { return .one }
        let g = AVAssetImageGenerator(asset: film); g.maximumSize = CGSize(width: 256, height: 256)
        var all: [(beside: Float?, stacked: Float?)] = []
        for i in 0..<8 {
            let part: Double = 0.1 + 0.1 * Double(i)
            let at = CMTime(seconds: long.seconds * part, preferredTimescale: 600)
            guard let shot = try? await g.image(at: at), let dots = Deep.grey(shot.image, 64, 36) else { continue }
            let side = alike(dots, 64, 36, beside: true), over = alike(dots, 64, 36, beside: false)
            all.append((beside: side, stacked: over))
        }
        return judge(all)
    }

    private static func grey(_ i: CGImage, _ w: Int, _ h: Int) -> [Float]? {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let done = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }
        guard done else { return nil }
        return (0..<(w * h)).map { n in
            let b = Float(bytes[n * 4]), g = Float(bytes[n * 4 + 1]), r = Float(bytes[n * 4 + 2])
            return b * 0.11 + g * 0.59 + r * 0.3
        }
    }

    /// How near a place of a flat picture probably is, in metres between what the two eyes see: the ground below is near, the sky above is far, the middle stands out.
    static func near(_ x: Float, _ y: Float) -> Float {
        let dx: Float = x - 0.5, dy: Float = y - 0.58
        let off: Float = dx * dx * 9 + dy * dy * 7
        let mid: Float = expf(-off)
        // Nothing at the sides, so that the edge of the screen stays whole.
        let edge: Float = Swift.min(x, 1 - x) * 8, side: Float = Swift.min(1, edge)
        let far: Float = 0.045 * y - 0.03, out: Float = 0.022 * mid
        return (far + out) * side
    }

    /// A flat picture for one eye, pushed a little to the side where it should come nearer or go further.
    static func relief(_ w: Float, _ h: Float, left: Bool, strong: Float) -> SCNGeometry {
        let nx = 32, ny = 18
        var v: [V3] = [], uv: [CGPoint] = [], index: [Int32] = []
        for j in 0...ny { for i in 0...nx {
            let x = Float(i) / Float(nx), y = Float(j) / Float(ny)
            // What is near shows further right to the left eye, and further left to the right one.
            let push: Float = near(x, y) * strong / (2 * w), at: Float = left ? x - push : x + push
            let u: Float = Swift.max(0, Swift.min(1, at)), px: Float = (x - 0.5) * w, py: Float = (0.5 - y) * h
            v.append(V3(px, py, 0)); uv.append(CGPoint(x: CGFloat(u), y: CGFloat(y)))
        } }
        for j in 0..<ny { for i in 0..<nx {
            let a = Int32(j * (nx + 1) + i), b = a + 1, c = a + Int32(nx + 1), d = c + 1
            index += [a, c, b, b, c, d]
        } }
        return Shapes.mesh(v, uv: uv, index)
    }
}
