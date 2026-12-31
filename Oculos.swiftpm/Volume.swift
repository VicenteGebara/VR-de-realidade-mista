import AVFoundation
import MediaPlayer
import SceneKit
import UIKit

/// Turning a closed pinch like the knob of a radio.
struct Twist {
    private(set) var on = false
    private var from: Float?, last: Float = 0, soft: Float = 0, spent = false

    mutating func reset() { self = Twist() }
    /// This pinch has done something else already.
    mutating func spend() { reset(); spent = true }

    /// `turn` is how far the wrist is turned, in radians, clockwise up; `moved` how far the hand has gone since the pinch began.
    /// Gives how much was turned, once it is clear that the hand turns and does not carry something.
    mutating func feed(_ turn: Float, moved: Float) -> Float? {
        guard !spent, turn.isFinite else { return nil }
        guard let a = from else { from = turn; soft = turn; return nil }
        soft += (turn - soft) * 0.35
        if !on {
            if moved > 0.16 { spent = true; return nil }
            guard abs(soft - a) > 0.4 else { return nil }
            on = true; last = soft; return 0
        }
        let d = soft - last; last = soft; return d
    }
}

/// The volume of the iPad, and the dial that shows it.
@MainActor
final class Volume {
    private let system = MPVolumeView(frame: CGRect(x: -400, y: -400, width: 200, height: 40))
    private(set) var level: Float = 0.5
    private var seen: Float = 0.5, until: TimeInterval = 0, sent: Float = -1, sentAt: TimeInterval = 0, grown: Float = 0, drawn: Float = -1
    private var slider: UISlider? { system.subviews.compactMap { $0 as? UISlider }.first }

    /// While this view is in the window, the iPad does not show its own volume sign.
    func attach(to v: UIView) { system.alpha = 0.01; system.isUserInteractionEnabled = false; v.addSubview(system) }

    func begin() { level = AVAudioSession.sharedInstance().outputVolume; if grown < 0.05 { seen = level }; sent = level }
    /// Half a turn of the wrist is worth 70 percent.
    func turn(_ radians: Float, _ now: TimeInterval) { set(level + radians / .pi * 0.7, now) }

    /// False when the iPad gives no way to change it.
    @discardableResult
    func set(_ v: Float, _ now: TimeInterval) -> Bool {
        level = max(0, min(1, v)); until = now + 1.1
        guard let slider else { return false }
        let end = level == 0 || level == 1
        if abs(level - sent) > 0.004, now - sentAt > 0.05 || end { slider.setValue(level, animated: false); slider.sendActions(for: .valueChanged); sent = level; sentAt = now }
        return true
    }

    /// Moves the picture on. Gives how large and how visible the dial is, from 0 to 1.
    func step(_ now: TimeInterval, _ dt: Float) -> Float {
        // The last bit of a turn must arrive too.
        if now < until, abs(level - sent) > 0.004, now - sentAt > 0.05 { let u = until; set(level, now); until = u }
        let open = now < until, want: Float = open ? 1 : 0, pace: Float = open ? 16 : 9, soft: Float = 1 - exp(-dt * 14), quick: Float = 1 - exp(-dt * pace)
        seen += (level - seen) * soft; grown += (want - grown) * quick
        if grown < 0.02, now >= until { grown = 0 }
        if abs(seen - drawn) > 0.002 { drawn = seen; dial.stale = true }
        return grown
    }

    private(set) lazy var dial = Panel(CGSize(width: 320, height: 320), width: 0.17, back: nil, order: 135) { [unowned self] p in
        let c = CGPoint(x: 160, y: 160), low = CGFloat.pi * 0.75, all = CGFloat.pi * 1.5, k = CGFloat(seen)
        p.fill(CGRect(x: 6, y: 6, width: 308, height: 308), Ink.panel, 154)
        func arc(_ r: CGFloat, _ from: CGFloat, _ to: CGFloat, _ wide: CGFloat, _ colour: UIColor) {
            let b = UIBezierPath(arcCenter: c, radius: r, startAngle: from, endAngle: to, clockwise: true); b.lineWidth = wide; b.lineCapStyle = .round; colour.setStroke(); b.stroke()
        }
        // Small marks light up as the volume passes them.
        for i in 0...20 {
            let f = CGFloat(i) / 20, a = low + all * f, on = f <= k + 0.001 && k > 0.004
            arc(138, a - 0.012, a + 0.012, 8, on ? Ink.hex(0x5fe3f2) : Ink.hot)
        }
        arc(112, low, low + all, 20, Ink.button)
        if k > 0.004 { arc(112, low, low + all * k, 34, Ink.hex(0xc4a6ff, 0.25)); arc(112, low, low + all * k, 20, Ink.lilac) }
        let a = low + all * k, dot = CGPoint(x: c.x + cos(a) * 112, y: c.y + sin(a) * 112)
        p.fill(CGRect(x: dot.x - 15, y: dot.y - 15, width: 30, height: 30), .white, 15)
        p.icon(k < 0.005 ? "speaker.slash.fill" : k < 0.34 ? "speaker.wave.1.fill" : k < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill", 160, 132, 50, Ink.text)
        p.say("\(Int((k * 100).rounded()))%", 160, 204, 48, .centre, bold: true)
    }
}
