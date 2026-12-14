import Foundation

/// A measured local coordinate frame in metres, Y up. Only geometric
/// estimates and categories leave the capture view. No images or device IDs.
struct RoomMeasurements: Sendable {
    struct Point { let x, z: Double }
    struct Element: Sendable {
        let kind: String
        let width, height, depth: Double
        let x, y, z, angle: Double
        let confidence: String

        var footprint: [Point] {
            let a = angle * .pi / 180
            let dx = width / 2, dz = depth / 2
            return [(-dx, -dz), (dx, -dz), (dx, dz), (-dx, dz)].map { u, v in
                Point(x: x + u * cos(a) - v * sin(a), z: z + u * sin(a) + v * cos(a))
            }
        }

        fileprivate var valid: Bool {
            !kind.isEmpty && kind.count <= 48 && kind.allSatisfy(\.isLetter)
                && ["low", "medium", "high", "unknown"].contains(confidence)
                && width > 0 && height >= 0 && depth >= 0
                && [width, height, depth, x, y, z, angle].allSatisfy { $0.isFinite && abs($0) <= 1000 }
        }
    }

    enum Problem: LocalizedError {
        case invalid
        var errorDescription: String? { "No usable room measurements. Try scanning a single room again." }
    }

    let elements: [Element]

    init(elements: [Element]) throws {
        guard (1...256).contains(elements.count), elements.allSatisfy(\.valid) else { throw Problem.invalid }
        self.elements = elements
    }

    static let header = "kind,estimated_width_m,estimated_height_m,estimated_depth_m,center_x_m,center_y_m,center_z_m,x_to_z_degrees,classification_confidence"

    func attachment() -> Attachment {
        let lines = elements.map { e in
            let values = [e.width, e.height, e.depth, e.x, e.y, e.z, e.angle].map {
                String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0)
            }
            return ([e.kind] + values + [e.confidence]).joined(separator: ",")
        }
        let text = ([Self.header] + lines).joined(separator: "\n") + "\n"
        return Attachment(filename: "Room_\(UUID().uuidString.prefix(8)).csv",
                          mimeType: "text/csv", extractedText: text, byteSize: text.utf8.count)
    }
}
