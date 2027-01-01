import Foundation
#if canImport(Euclid)
import Euclid
#endif

/// A declarative model in millimetres. Y is up. Parts are combined in order.
/// Only numeric input reaches Euclid. No executable expressions or imports.
struct SolidDesign: Codable, Equatable, Sendable {
    enum Shape: String, Codable, Sendable {
        case box, cylinder, sphere
        var title: String {
            switch self {
            case .box: return "Box"
            case .cylinder: return "Cylinder"
            case .sphere: return "Sphere"
            }
        }
    }
    struct Part: Codable, Equatable, Sendable {
        let shape: Shape
        var size: [Double]
        var center: [Double]?
        var rotation: [Double]?
        let cut: Bool?

        var labels: [String] {
            switch shape {
            case .box: return ["Width", "Height", "Depth"]
            case .cylinder: return ["Radius", "Height"]
            case .sphere: return ["Radius"]
            }
        }
    }
    var parts: [Part]
    static let example = #"{"parts":[{"shape":"box","size":[100,12,60]},{"shape":"cylinder","size":[10,16],"cut":true}]}"#
    static func guidance(for query: String) -> String {
        let lower = query.lowercased()
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if words.isDisjoint(with: ["cad", "stl", "parametric", "print", "mm"]) &&
            (!words.isDisjoint(with: ["rotating", "animated", "webgl", "threejs", "html"]) || lower.contains("three.js")) { return "" }
        guard !words.isDisjoint(with: ["make", "draw", "create", "build", "design", "generate", "model", "print", "export", "editable"]),
              !words.isDisjoint(with: ["cad", "stl"]) || (words.contains("parametric") && !words.contains("equations")) ||
            ["3d print", "3d model", "phone stand", "3d design"].contains(where: lower.contains) else { return "" }
        return " Set path to design.cad.json and new_text to JSON in mm. Example for a 100 wide, 12 tall, 60 deep box with a vertical through hole of radius 10: " + example +
            ". For a vertical through hole, use the requested RADIUS directly, never halve it. The cut cylinder height MUST exceed the box height, use 1000 mm for the cutter. Up to 16 parts in order. size is [width,height,depth] for box, [radius,height] for vertical cylinder, [radius] for sphere. Optional center:[x,y,z] and rotation:[x,y,z] in degrees. Y up. Add parts or use cut:true to subtract. No code."
    }

    /// RoomPlan returns a bounding box in metres. Build a local proxy at
    /// the origin so a new AR session can place it in a different space.
    static func measuredBox(width: Double, height: Double, depth: Double) -> Self? {
        let sizes = [width, height, depth].map { $0 * 1000 }
        let design = Self(parts: [Part(shape: .box, size: sizes, cut: false)])
        do { try design.validate(); return design } catch { return nil }
    }

    enum Problem: LocalizedError {
        case invalid, complexity, open
        var errorDescription: String? {
            switch self {
            case .invalid: return "Check the shapes and dimensions. Use 1–16 parts with sizes from 0.1 to 5,000 mm."
            case .complexity: return "This model is too complex. Try fewer parts."
            case .open: return "The result is empty or has open edges. Adjust the cuts or overlap the parts."
            }
        }
    }

    static func parse(_ text: String) throws -> Self {
        guard text.utf8.count <= 16_384 else { throw Problem.invalid }
        let bytes = Data(text.utf8)
        // Do not silently drop unsupported dimensions, units or operations.
        let fields: Set<String> = ["shape", "size", "center", "rotation", "cut"]
        guard let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              object.count == 1, let raw = object["parts"] as? [[String: Any]],
              raw.allSatisfy({ fields.isSuperset(of: $0.keys) }),
              let model = try? JSONDecoder().decode(Self.self, from: bytes) else {
            throw Problem.invalid
        }
        try model.validate()
        return model
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    private func validate() throws {
        guard (1...16).contains(parts.count), parts.first?.cut != true else { throw Problem.invalid }
        for part in parts {
            guard part.size.count == part.labels.count, part.size.allSatisfy({ (0.1...5000).contains($0) }),
                  [part.center, part.rotation].compactMap({ $0 }).allSatisfy({ values in
                      values.count == 3 && values.allSatisfy { abs($0) <= 10_000 }
                  }) else { throw Problem.invalid }
        }
    }

    // Standalone parser tools compile the Foundation harness directly. SwiftPM
    // and the iOS app link the pinned geometry package for actual meshing.
    #if canImport(Euclid)
    struct Output: Sendable {
        let mesh: Mesh
        let raster: SolidRaster
        let stl: Data
    }

    func build() throws -> Output {
        try validate()
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        let stop: @Sendable () -> Bool = { Task.isCancelled || ContinuousClock.now >= deadline }
        var result: Mesh?
        for part in parts {
            guard !stop() else { throw Problem.complexity }
            let s = part.size
            var piece: Mesh
            switch part.shape {
            case .box: piece = .cube(size: Vector(s[0], s[1], s[2]))
            case .cylinder: piece = .cylinder(radius: s[0], height: s[1], slices: 48, isCancelled: stop)
            case .sphere: piece = .sphere(radius: s[0], slices: 32, isCancelled: stop)
            }
            if let a = part.rotation {
                piece = piece.rotated(by: .pitch(.degrees(a[0]))).rotated(by: .yaw(.degrees(a[1]))).rotated(by: .roll(.degrees(a[2])))
            }
            if let p = part.center { piece = piece.translated(by: Vector(p[0], p[1], p[2])) }
            if let previous = result {
                result = part.cut == true ? previous.subtracting(piece, isCancelled: stop) : previous.union(piece, isCancelled: stop)
            } else {
                result = piece
            }
            guard !stop(), (result?.polygons.count ?? 0) <= 20_000 else { throw Problem.complexity }
        }
        guard let mesh = result?.makeWatertight(isCancelled: stop), !stop(), mesh.isWatertight,
              mesh.signedVolume > 0 else { throw Problem.open }
        // STL uses Z up. Preserve real millimetres and move the base onto the print bed.
        let rotated = mesh.rotated(by: .pitch(.degrees(-90)))
        let bed = rotated.translated(by: Vector(0, 0, -rotated.bounds.min.z))
        let stl = try bed.stlData(isCancelled: stop)
        guard !stop(), stl.count <= 4_000_000 else { throw Problem.complexity }
        let raster = SolidRaster(mesh, isCancelled: stop)
        guard !stop() else { throw Problem.complexity }
        return Output(mesh: mesh, raster: raster, stl: stl)
    }
    #endif
}
