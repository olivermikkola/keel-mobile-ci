#if canImport(Euclid)
import Euclid
import Foundation

/// Orthographic preview of the same triangles that go to the printer. Runs
/// without a Metal context. A depth buffer preserves cavities and through cuts.
struct SolidRaster: Sendable {
    struct Frame: Sendable {
        let side: Int
        let rgba: Data
    }

    private let vertices: [SIMD3<Double>]
    init(_ mesh: Mesh, isCancelled: @Sendable () -> Bool) {
        let center = mesh.bounds.center, size = mesh.bounds.size
        let scale = 1 / max(0.001, size.length)
        vertices = mesh.triangulate(isCancelled: isCancelled).polygons.flatMap { polygon in
            polygon.vertices.map {
                let v = ($0.position - center) * scale
                return SIMD3(v.x, v.y, v.z)
            }
        }
    }

    func draw(side: Int, yaw: Double, pitch: Double, zoom: Double) -> Frame? {
        guard (32...1024).contains(side), yaw.isFinite, pitch.isFinite, (0.25...5).contains(zoom) else { return nil }
        let half = Double(side) / 2, scale = 1.8 * half * zoom
        let cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch)
        func project(_ v: SIMD3<Double>) -> SIMD3<Double> {
            let x = cy * v.x - sy * v.z, z = sy * v.x + cy * v.z
            return SIMD3(half + scale * x, half + scale * (sp * z - cp * v.y), scale * (sp * v.y + cp * z))
        }
        var depth = [Double](repeating: -.infinity, count: side * side)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var visits = 0
        for i in stride(from: 0, to: vertices.count - 2, by: 3) {
            if Task.isCancelled { return nil }
            let a = project(vertices[i]), b = project(vertices[i+1]), c = project(vertices[i+2])
            let u = b - a, v = c - a
            let area = u.x * v.y - u.y * v.x
            guard area.isFinite, abs(area) > 1e-8 else { continue }
            let x0 = max(0, Int(min(a.x, b.x, c.x))), x1 = min(side - 1, Int(max(a.x, b.x, c.x)))
            let y0 = max(0, Int(min(a.y, b.y, c.y))), y1 = min(side - 1, Int(max(a.y, b.y, c.y)))
            guard x0 <= x1, y0 <= y1 else { continue }
            visits += (x1 - x0 + 1) * (y1 - y0 + 1)
            // Bound pathological overdraw, including high zoom on many cuts.
            guard visits <= 24_000_000 else { return nil }
            let nx = (u.y * v.z - u.z * v.y) / area, ny = (u.z * v.x - u.x * v.z) / area
            let light = max(0, min(1, (0.55 - 0.4 * nx - 0.73 * ny) / sqrt(1 + nx*nx + ny*ny)))
            let red = UInt8(9 + 49 * light), green = UInt8(65 + 135 * light), blue = UInt8(70 + 114 * light)
            for y in y0...y1 {
                let dy = Double(y) + 0.5 - a.y
                for x in x0...x1 {
                    let dx = Double(x) + 0.5 - a.x
                    let l = (dx * v.y - dy * v.x) / area
                    let r = (dy * u.x - dx * u.y) / area
                    if l < -1e-9 || r < -1e-9 || l + r > 1.000000001 { continue }
                    let index = y * side + x, z = a.z + l * u.z + r * v.z
                    if z <= depth[index] { continue }
                    depth[index] = z
                    let p = index * 4
                    pixels[p] = red; pixels[p+1] = green; pixels[p+2] = blue; pixels[p+3] = 255
                }
            }
        }
        return Frame(side: side, rgba: Data(pixels))
    }
}
#endif
