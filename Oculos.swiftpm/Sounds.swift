import AVFoundation
import SceneKit

/// Notes what bumped into what, and how hard. SceneKit calls it while it works out the falls.
final class Bumps: NSObject, SCNPhysicsContactDelegate {
    struct Bump { let at: V3; let force: Float; let name: String }
    private var list: [Bump] = []

    func physicsWorld(_ world: SCNPhysicsWorld, didBegin contact: SCNPhysicsContact) {
        let f = Float(contact.collisionImpulse)
        guard f > 0.04, list.count < 4 else { return }
        let p = contact.contactPoint
        list.append(Bump(at: V3(p.x, p.y, p.z), force: f, name: contact.nodeA.name ?? contact.nodeB.name ?? ""))
    }

    func take() -> [Bump] { let l = list; list = []; return l }
}

/// Short knocks that come from where the thing is. Best with headphones. No sound files: all of it is computed.
@MainActor
final class Sounds {
    private let engine = AVAudioEngine(), room = AVAudioEnvironmentNode()
    private var players: [AVAudioPlayerNode] = [], next = 0, made: [Int: AVAudioPCMBuffer] = [:], ready = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)

    private func start() -> Bool {
        if !ready {
            guard let format else { return false }
            engine.attach(room); engine.connect(room, to: engine.mainMixerNode, format: nil)
            for _ in 0..<6 {
                let p = AVAudioPlayerNode(); engine.attach(p); engine.connect(p, to: room, format: format)
                p.renderingAlgorithm = .HRTFHQ; players.append(p)
            }
            ready = true
        }
        if !engine.isRunning {
            try? AVAudioSession.sharedInstance().setActive(true)
            do { try engine.start() } catch { return false }
        }
        return true
    }

    func listen(_ head: M4) {
        guard ready else { return }
        let p = head.origin, f = head.forward, u = head.columns.1
        room.listenerPosition = AVAudio3DPoint(x: p.x, y: p.y, z: p.z)
        room.listenerVectorOrientation = AVAudio3DVectorOrientation(forward: AVAudio3DVector(x: f.x, y: f.y, z: f.z), up: AVAudio3DVector(x: u.x, y: u.y, z: u.z))
    }

    func knock(_ pitch: Int, at: V3, volume: Float) {
        guard start(), let b = made[pitch] ?? make(pitch) else { return }
        made[pitch] = b
        let p = players[next]; next = (next + 1) % players.count
        p.stop(); p.position = AVAudio3DPoint(x: at.x, y: at.y, z: at.z); p.volume = max(0.05, min(1, volume))
        p.scheduleBuffer(b, completionHandler: nil); p.play()
    }

    private func make(_ pitch: Int) -> AVAudioPCMBuffer? {
        let n = 11025
        guard let format, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let out = b.floatChannelData?[0] else { return nil }
        b.frameLength = AVAudioFrameCount(n)
        let w = 2 * Float.pi * Float(pitch) / 44100, fade = 30 + Float(pitch) * 0.03
        for i in 0..<n {
            let t = Float(i), quiet: Float = exp(-t / 44100 * fade), high: Float = exp(-t / 44100 * fade * 3)
            let low: Float = sin(w * t) * quiet, ring: Float = sin(w * 2.76 * t) * high
            out[i] = (low + ring * 0.5) * 0.55 * min(1, t / 40)
        }
        return b
    }

    func stop() { guard ready else { return }; players.forEach { $0.stop() }; engine.stop() }
}
