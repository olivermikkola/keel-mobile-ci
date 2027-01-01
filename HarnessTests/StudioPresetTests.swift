import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class StudioPresetTests: XCTestCase {
    func testTheBriefLeavesOutOptionalPartsThatAreEmpty() throws {
        let pet = try XCTUnwrap(StudioPreset.with(id: "video.pet"))
        XCTAssertEqual(pet.brief(["name": " Ruben ", "animal": "dog", "what": "steals socks."]),
                       "A funny video about Ruben, my dog: steals socks.")
        XCTAssertEqual(pet.brief(["name": "Ruben"]), "A funny video about Ruben.")
        XCTAssertNil(pet.brief(["animal": "dog"]), "The name is required")
        let product = try XCTUnwrap(StudioPreset.with(id: "video.product"))
        XCTAssertEqual(product.brief(["product": "wool socks", "benefit": "warm when wet", "cta": "our Turku shop"]),
                       "A short promo for wool socks. The main reason to get it: warm when wet. Call to action: our Turku shop.")
    }

    func testImagePromptsStayInsideTheImageLimit() throws {
        let food = try XCTUnwrap(StudioPreset.with(id: "image.food"))
        XCTAssertEqual(food.brief(["subject": "a bowl of salmon soup"]),
                       "a bowl of salmon soup, food photography, top-down view, natural light, appetizing")
        let long = String(repeating: "soup ", count: 200)
        for preset in StudioPreset.options(.image) {
            let prompt = try XCTUnwrap(preset.brief(["subject": long]))
            XCTAssertLessThanOrEqual(prompt.count, ImageRequest.maxPromptCharacters, preset.id)
            XCTAssertNoThrow(try ImageRequest.arguments(["prompt": prompt, "path": "image.png"], seed: 1), preset.id)
        }
    }

    func testEveryPresetIsComplete() {
        XCTAssertEqual(Set(StudioPreset.all.map(\.id)).count, StudioPreset.all.count, "Ids are unique")
        for kind in StudioPreset.Kind.allCases { XCTAssertGreaterThanOrEqual(StudioPreset.options(kind).count, 4, kind.rawValue) }
        for preset in StudioPreset.all {
            let filled = Dictionary(uniqueKeysWithValues: preset.fields.map { ($0.id, $0.placeholder) })
            let brief = preset.brief(filled)
            XCTAssertNotNil(brief, preset.id)
            XCTAssertFalse(brief?.contains("{") ?? true, preset.id)
            XCTAssertFalse(brief?.contains("[") ?? true, preset.id)
            if preset.kind != .image {
                XCTAssertFalse(preset.tone.isEmpty || preset.opening.isEmpty || preset.middle.isEmpty || preset.closing.isEmpty, preset.id)
            }
        }
    }

    func testTheGuideGivesEveryLineAJob() throws {
        let howto = try XCTUnwrap(StudioPreset.with(id: "video.howto"))
        XCTAssertEqual(howto.guide(lineCount: 5), """
        This is a how-to video. Tone: clear and encouraging, like a good teacher.
        Line 1: Say what we will do and why it is worth it.
        Lines 2 to 4, one line for each photo: One step, starting with a verb. The steps follow the photo order.
        Line 5: Show the result and give one last tip or a word of encouragement.
        Write exactly 5 numbered lines, even if the topic has more or fewer steps.
        """)
        XCTAssertEqual(howto.guide(lineCount: 3).components(separatedBy: "\n")[2], "Line 2: One step, starting with a verb. The steps follow the photo order.")
        XCTAssertFalse(howto.guide(lineCount: 1).contains("Line 2"))
        XCTAssertEqual(try XCTUnwrap(StudioPreset.with(id: "image.food")).guide(lineCount: 3), "")
    }

    func testScriptsCarryTheGuideOnlyWhenAPresetIsPicked() throws {
        let pet = try XCTUnwrap(StudioPreset.with(id: "video.pet"))
        let plain = try VideoScript.prompt(description: "Ruben", photoCount: 3)
        let guided = try VideoScript.prompt(description: "Ruben", photoCount: 3, preset: pet)
        XCTAssertEqual(guided.user, plain.user)
        // The preset sits before the format, which stays the last thing the model reads.
        let format = "End every line with | and an on-screen caption"
        XCTAssertEqual(guided.system.replacingOccurrences(of: pet.guide(lineCount: 3) + "\n", with: ""), plain.system)
        XCTAssertLessThan(try XCTUnwrap(guided.system.range(of: "Line 3:")).lowerBound, try XCTUnwrap(guided.system.range(of: format)).lowerBound)
        XCTAssertTrue(guided.system.hasSuffix("1. <one spoken sentence> | <CAPTION>"))

        let tips = try XCTUnwrap(StudioPreset.with(id: "carousel.tips"))
        let carousel = try CarouselScript.prompt(description: "sleep", photoCount: 2, preset: tips)
        XCTAssertTrue(carousel.system.contains("Line 4: The headline sums it up; the sentence asks people to save the post.\nWrite exactly 4 numbered lines"))
        XCTAssertTrue(carousel.system.hasSuffix("1. <headline> | <one sentence>"))
        XCTAssertTrue(carousel.system.contains("Lines 2 to 3, one line for each photo: The headline is one tip"))
    }

    func testALongHeadlineIsCutWithoutADanglingWord() {
        XCTAssertEqual(CarouselScript.shortened("A pot sits on a stove for twenty minutes"), "A pot sits on a stove")
        XCTAssertEqual(CarouselScript.shortened("Fresh salmon and flaky fish on the table"), "Fresh salmon and flaky fish")
        XCTAssertEqual(CarouselScript.shortened("Put the phone away"), "Put the phone away")
    }

    func testASentenceOnTheLineUnderItsHeadlineIsKept() throws {
        // Bonsai 2B, carousel preset run on the Beelink.
        let reply = "1. Cook salmon soup tonight\n| Ready in 30 minutes.\n2. Chop the potatoes\n| Small cubes cook fast.\n3. Save this recipe\n| You will want it again."
        let slides = try CarouselScript.parse(reply, photoCount: 1)
        XCTAssertEqual(slides.map(\.headline), ["Cook salmon soup tonight", "Chop the potatoes", "Save this recipe"])
        XCTAssertEqual(slides.map(\.body), ["Ready in 30 minutes.", "Small cubes cook fast.", "You will want it again."])
    }

    func testOneMissingOrSkippedSlideStillMakesACarousel() throws {
        // LFM3 1.7B with the recipe preset: 5 lines for 4 photos (6 wanted).
        let short = "1. Salmon Soup Recipe | Ready in half an hour.\n2. Add the salmon | Cook it until flaky.\n3. Toss in potatoes | Let them soften.\n4. Simmer it all | Serve hot.\n5. Save the recipe | For tasty nights."
        let slides = try CarouselScript.parse(short, photoCount: 4)
        XCTAssertEqual(slides.map(\.kind), [.cover, .photo, .photo, .photo, .closing])
        XCTAssertEqual(slides.last?.headline, "Save the recipe")
        // Bonsai 2B skipped a number.
        let skipped = try CarouselScript.parse("1. A | a\n2. B | b\n3. C | c\n5. E | e", photoCount: 2)
        XCTAssertEqual(skipped.map(\.headline), ["A", "B", "C", "E"])
        XCTAssertEqual(skipped.map(\.kind), [.cover, .photo, .photo, .closing])
        XCTAssertThrowsError(try CarouselScript.parse("1. A | a\n2. B | b\n6. F | f", photoCount: 4))
        XCTAssertThrowsError(try CarouselScript.parse("1. A | a\n3. C | c", photoCount: 1), "one photo needs all three slides")
    }
}
