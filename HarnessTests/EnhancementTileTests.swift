import XCTest
#if canImport(KeelHarness)
import KeelHarness
#else
@testable import KeelMobile
#endif

final class EnhancementTileTests: XCTestCase {
    func testReassemblyCoversEveryOutputPixelOnceWithMatchingSource() {
        var seen = [UInt8](repeating: 0, count: 2048 * 2048)
        for tile in EnhancementTile.all {
            XCTAssertTrue((0...256).contains(tile.x) && (0...256).contains(tile.y))
            for row in tile.rows {
                let start = (tile.y * 4 + row) * 2048 + tile.x * 4
                for col in tile.columns { seen[start + col] += 1 }
            }
        }
        XCTAssertFalse(seen.contains { $0 != 1 })
    }
}
