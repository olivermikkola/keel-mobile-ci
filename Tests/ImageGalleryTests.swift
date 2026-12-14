import XCTest
@testable import KeelMobile

@MainActor
final class ImageGalleryTests: XCTestCase {
    func testOlderGallerySurvivesVariationAndIndependentDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = #"[{"id":"01234567-0000-0000-0000-000000000000","file":"old.png","prompt":"fox","style":"photo","createdAt":0}]"#
        try Data(old.utf8).write(to: root.appendingPathComponent("gallery.json"))
        try Data([1]).write(to: root.appendingPathComponent("old.png"))
        let gallery = ImageGallery(directory: root)
        let legacy = try XCTUnwrap(gallery.items.first)
        XCTAssertNil(legacy.recipe)
        let recipe = PhotoRecipe(packID: "test", name: "Test", seed: UInt32.max, steps: 8, strength: nil)
        let data = Data(repeating: 3, count: 65536)
        let original = try gallery.add(png: Data([2]), prompt: "fox", style: .photo, recipe: recipe, latent: data)
        let child = try gallery.add(png: Data([3]), prompt: "snow fox", style: .photo, recipe: recipe,
                                    latent: data, parentID: original.id)
        let reopened = ImageGallery(directory: root)
        XCTAssertEqual(reopened.items.map(\.id), [child.id, original.id, legacy.id])
        XCTAssertEqual(reopened.items.first?.parentID, original.id)
        XCTAssertEqual(reopened.items.first?.recipe, recipe)
        reopened.delete(original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.latentURL(original).path))
        XCTAssertEqual(try Data(contentsOf: reopened.latentURL(child)), data)
        XCTAssertEqual(ImageGallery(directory: root).items.map(\.id), [child.id, legacy.id])
    }
}
