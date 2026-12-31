/// Tile a 512px square for a 256px input model. Keep the centre of each
/// overlap so interior edges have 64 pixels of context on both sides.
public struct EnhancementTile: Sendable {
    public let x: Int
    public let y: Int
    public var columns: Range<Int> { Self.kept(x) }
    public var rows: Range<Int> { Self.kept(y) }

    private static func kept(_ offset: Int) -> Range<Int> {
        (offset == 0 ? 0 : 256)..<(offset == 256 ? 1024 : 768)
    }

    public static let all: [Self] = [0, 128, 256].flatMap { y in
        [0, 128, 256].map { x in Self(x: x, y: y) }
    }
}
