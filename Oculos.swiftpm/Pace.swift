import Foundation

/// How sharp the picture may be so that it stays smooth. It drops quickly when the iPad is behind and rises slowly.
struct Pace {
    static let steps: [Float] = [0.45, 0.55, 0.65, 0.75, 0.85, 1]
    private(set) var level = 3
    private var sum = 0.0, count = 0, late = 0, calm = 0, need = 4
    var scale: Float { Pace.steps[level] }

    /// `gpu` is how long one picture took to draw, in seconds. True when the sharpness has changed.
    mutating func drew(_ gpu: Double) -> Bool {
        guard gpu.isFinite, gpu > 0, gpu < 1 else { return false }
        sum += gpu; count += 1; return count >= 30 && judge()
    }

    /// A picture that had to be left out because the last ones were not finished.
    mutating func skipped() -> Bool { late += 1; return late >= 6 && judge() }

    private mutating func judge() -> Bool {
        let mean = count > 0 ? sum / Double(count) : 1, slow = mean > 0.0115 || late >= 6
        sum = 0; count = 0; late = 0
        if slow {
            calm = 0
            guard level > 0 else { return false }
            // Every fall makes the next rise wait longer, so that it does not go up and down for ever.
            level -= 1; need = min(60, need * 2); return true
        }
        calm = mean < 0.006 ? calm + 1 : 0
        guard calm >= need, level < Pace.steps.count - 1 else { return false }
        calm = 0; level += 1; return true
    }
}
