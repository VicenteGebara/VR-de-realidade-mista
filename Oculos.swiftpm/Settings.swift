import Foundation

/// Choices that survive closing the app.
struct Settings: Codable {
    var lens: Float = 63        // mm between the lens centres
    var fov: Float = 84         // vertical field of view of each eye, degrees
    var warp: Float = 0.2       // lens correction
    var up: Float = 0           // mm, moves the stereo pair on the screen
    var tall: Float = 1.4       // iPad height above the floor, until the floor is found
    var dwell = true            // choose by looking for a moment
    var hands = true
    var room = true             // show the camera, or the dark room
    var best = 0                // Orb Rush record
    var field: Int?             // football: size of the pitch and strength of the rival
    var level: Int?
    var train: Bool?            // alone, and which exercise
    var drill: Int?
    var drills: [String: Float]? // the best of each
    var live: Bool?             // the page in use lies over the screen as it is
    var seat: Int?              // cinema: where one sits, how the film is stored, and the lights
    var reel: Int?
    var lamps: Bool?
    var around: Int?            // what is around the screen, its size and how far it is
    var screenK: Float?
    var screenFar: Float?
    var grow: Int?              // boards and letters: normal, large, larger
    var strong: Bool?           // high contrast
    var tell: Bool?             // says the name of what is pointed at
    var patience: Int?          // how long to wait before choosing: short, normal, long
    var steady: Bool?           // boards do not follow the head
    var talk: Bool?             // the assistant listens again after answering
    var paper: Bool?            // 3D without the viewer, for red and blue paper glasses
    var kept: Int?              // how the film keeps its two pictures, see Deep.Kept
    var keptOf: String?         // and which film that was found out about
    var widgets: [Widget.Card]?      // those that are up, how they look, and what they show
    var look: Int?
    var big: Int?
    var city: String?
    var spot: [Double]?
    var pc: String?             // address of the computer
    var wide: Bool?             // with the viewer, use the whole screen
    var format: Int?            // how the film is stored, see Film.Format
    var stream: String?         // the service that was on the screen of the cinema last
    var otherSite: String?
    var shortcuts: [String]?    // names of the person's own shortcuts
    var model = "claude-opus-5-6"

    static var shared: Settings = {
        guard let d = UserDefaults.standard.data(forKey: "ajustes"), let s = try? JSONDecoder().decode(Settings.self, from: d) else { return Settings() }
        return s
    }()

    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "ajustes") } }

    private static var folder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("video")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static var videoURL: URL? {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first { !$0.lastPathComponent.hasPrefix(".") }
    }

    /// Copies the chosen video into the app, away from the main thread because it can be large.
    static func importVideo(_ url: URL, done: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let open = url.startAccessingSecurityScopedResource()
            let fresh = folder.appendingPathComponent(".novo-" + url.lastPathComponent)
            try? FileManager.default.removeItem(at: fresh)
            if (try? FileManager.default.copyItem(at: url, to: fresh)) != nil {
                if let old = videoURL { try? FileManager.default.removeItem(at: old) }
                try? FileManager.default.moveItem(at: fresh, to: folder.appendingPathComponent(url.lastPathComponent))
            }
            if open { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async(execute: done)
        }
    }
}
