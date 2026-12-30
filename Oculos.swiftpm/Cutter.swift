import CoreImage
import UIKit
import Vision

/// Lifts a real object out of the camera picture. It all happens on the iPad.
enum Cutter {
    struct Piece { let image: UIImage; let size: CGSize } // size in pixels of the original picture

    /// `at` runs from 0 to 1 from the top left corner.
    static func cut(_ picture: CGImage, at: CGPoint) async -> Piece? {
        await Task.detached(priority: .userInitiated) { () -> Piece? in
            let ask = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: picture, orientation: .up)
            guard (try? handler.perform([ask])) != nil, let found = ask.results?.first,
                  let (which, box) = pick(found.instanceMask, at),
                  let cut = try? found.generateMaskedImage(ofInstances: IndexSet(integer: which), from: handler, croppedToInstancesExtent: true) else { return nil }
            let i = CIImage(cvPixelBuffer: cut)
            guard i.extent.width > 12, i.extent.height > 12, let out = CIContext().createCGImage(i, from: i.extent) else { return nil }
            return Piece(image: UIImage(cgImage: out), size: CGSize(width: box.width * CGFloat(picture.width), height: box.height * CGFloat(picture.height)))
        }.value
    }

    /// Which object lies at or very near a point, and how much of the picture it takes.
    private static func pick(_ mask: CVPixelBuffer, _ at: CGPoint) -> (Int, CGRect)? {
        CVPixelBufferLockBaseAddress(mask, .readOnly); defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        func label(_ x: Int, _ y: Int) -> Int { Int(base.load(fromByteOffset: y * row + x, as: UInt8.self)) }
        let cx = Int(at.x * CGFloat(w)), cy = Int(at.y * CGFloat(h)), near = max(w, h) / 12
        var best: (Int, Int)?
        for y in max(0, cy - near)..<max(0, min(h, cy + near + 1)) {
            for x in max(0, cx - near)..<max(0, min(w, cx + near + 1)) {
                let l = label(x, y), d = (x - cx) * (x - cx) + (y - cy) * (y - cy)
                if l > 0, best == nil || d < best!.1 { best = (l, d) }
            }
        }
        guard let which = best?.0 else { return nil }
        var x0 = w, x1 = 0, y0 = h, y1 = 0
        for y in 0..<h { for x in 0..<w where label(x, y) == which { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 > x0, y1 > y0 else { return nil }
        return (which, CGRect(x: CGFloat(x0) / CGFloat(w), y: CGFloat(y0) / CGFloat(h), width: CGFloat(x1 - x0 + 1) / CGFloat(w), height: CGFloat(y1 - y0 + 1) / CGFloat(h)))
    }
}
