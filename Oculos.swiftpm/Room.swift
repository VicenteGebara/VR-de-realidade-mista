import ARKit
import Foundation

/// A room that was kept: what the iPad learnt about it, and what was left there.
struct Room: Codable {
    struct Object: Codable { let kind: String?, form: [Float], side: Float, ink: Int, finish: Int, fixed: Bool, place: [Float], picture: Data? }
    struct Line: Codable { let points: [Float], ink: Int, style: Int, size: Int }
    var objects: [Object], lines: [Line], widgets: [Widgets.Piece]?

    private static var folder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("sala")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var mapFile: URL { folder.appendingPathComponent("mapa") }
    private static var listFile: URL { folder.appendingPathComponent("objetos") }

    static var kept: Bool { FileManager.default.fileExists(atPath: mapFile.path) && FileManager.default.fileExists(atPath: listFile.path) }

    func save(with map: ARWorldMap) -> Bool {
        guard let m = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true), let l = try? JSONEncoder().encode(self) else { return false }
        do { try m.write(to: Room.mapFile, options: .atomic); try l.write(to: Room.listFile, options: .atomic); return true } catch { Room.forget(); return false }
    }

    static func load() -> (ARWorldMap, Room)? {
        guard let m = try? Data(contentsOf: mapFile), let l = try? Data(contentsOf: listFile),
              let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: m), let room = try? JSONDecoder().decode(Room.self, from: l) else { return nil }
        return (map, room)
    }

    static func forget() { try? FileManager.default.removeItem(at: mapFile); try? FileManager.default.removeItem(at: listFile) }
}

extension M4 {
    /// The same place and turn, without the size.
    var upright: M4 {
        func one(_ c: SIMD4<Float>) -> SIMD4<Float> { let l = (c * c).sum().squareRoot(); return l > 0.0001 ? c / l : c }
        return M4(columns: (one(columns.0), one(columns.1), one(columns.2), columns.3))
    }
    var list: [Float] { [columns.0, columns.1, columns.2, columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
    init?(list l: [Float]) {
        guard l.count == 16, l.allSatisfy(\.isFinite) else { return nil }
        func c(_ i: Int) -> SIMD4<Float> { SIMD4(l[i], l[i + 1], l[i + 2], l[i + 3]) }
        self.init(columns: (c(0), c(4), c(8), c(12)))
    }
}
