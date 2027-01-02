import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class SiteKitTests: XCTestCase {
    func testProposalAndSectionEdit() throws {
        let files = try TaskWorkspace(path: ":memory:")
        let call = try XCTUnwrap(DirectorCall.parse("""
        <tool_call>
        <function=build_site>
        <parameter=brand>Bean &amp; Co</parameter>
        <parameter=hero>Slow mornings</parameter>
        <parameter=menu>Latte | €4
        Tea | €3</parameter>
        <parameter=contact>Weekdays 8–16</parameter>
        </function>
        </tool_call>
        """))
        XCTAssertThrowsError(try EditPlanner.plan(call, workspace: files))
        let page = try EditPlanner.plan(call, workspace: files, newFolders: true)
        XCTAssertEqual(page.path, "index.html")
        XCTAssertEqual(page.kind, .create)
        XCTAssertThrowsError(try files.read(page.path))
        XCTAssertTrue(page.after.contains("Bean &amp; Co"))
        XCTAssertTrue(page.after.contains("href=\"#menu\""))
        try files.applyOverlay(.write(path: page.path, text: page.after))
        let patch = DirectorCall(name: "build_site", arguments: ["theme":"night", "menu":"-", "hero":"After dark"])
        let edit = try EditPlanner.plan(patch, workspace: files, newFolders: true)
        XCTAssertEqual(edit.kind, .replace)
        XCTAssertEqual(edit.before, page.after)
        XCTAssertTrue(edit.after.contains("Weekdays 8–16"))
        XCTAssertTrue(edit.after.contains("After dark"))
        XCTAssertFalse(edit.after.contains("Latte"))
        XCTAssertFalse(edit.after.contains("href=\"#menu\""))
        for manual in ["<p>Handmade</p>", page.after + "Extra"] {
            try files.applyOverlay(.write(path: page.path, text: manual))
            XCTAssertThrowsError(try EditPlanner.plan(patch, workspace: files, newFolders: true))
        }
    }

    func testPreviewAndLimits() throws {
        for theme in ["night", "paper", "studio"] {
            let html = try SiteKit.render([
                "theme": theme, "brand": "Birch", "hero": "Fresh bread", "accent": "gold",
                "about": "Open every day", "services": "Pickup\nDelivery | In town",
                "menu": "Rye | €4", "pricing": "Monthly | €25", "quote": "Great bread",
                "faq": "Gluten free? | No", "contact": "Main Street"
            ], existing: nil)
            XCTAssertTrue(try XCTUnwrap(SyntaxCheck.inspect(path: SiteKit.path, text: html)).isValid)
            let preview = WebPreview.document(html: html, path: SiteKit.path) { _ in
                XCTFail("No external file should be read")
                return nil
            }
            XCTAssertTrue(preview.contains("<summary>Gluten free?</summary>"))
            XCTAssertTrue(preview.contains("<h3>Pickup</h3>"))
            XCTAssertTrue(preview.contains(WebPreview.contentSecurityPolicy))
            XCTAssertThrowsError(try SiteKit.render(["menu": String(repeating: "Rye | €4\n", count: 13)], existing: html))
        }
    }

    func testBakeryReplyWithBlankOptionalFieldAndNaturalQuestion() throws {
        let html = try SiteKit.render([
            "brand": "Birch Bakery", "hero": "Rye & Buns", "menu": "Rye Bread | €5\nBuns | €3",
            "faq": "Do you deliver? No, pickup only.", "contact": "\n"
        ], existing: nil)
        XCTAssertTrue(html.contains("<summary>Do you deliver?</summary><p>No, pickup only.</p>"))
        XCTAssertFalse(html.contains("href=\"#contact\""))
        let edited = try SiteKit.render(["faq": " ", "theme": "night"], existing: html)
        XCTAssertTrue(edited.contains("No, pickup only."))
        XCTAssertThrowsError(try SiteKit.render(["faq": "Do you deliver?"], existing: html))
    }

    func testBoundsAndEscaping() throws {
        let base = ["brand":"Test", "hero":"</script><img src=x onerror=alert(1)>"]
        let html = try SiteKit.render(base, existing: nil)
        XCTAssertFalse(html.contains("<img"))
        XCTAssertTrue(html.contains("&lt;/script&gt;"))
        XCTAssertThrowsError(try SiteKit.render(["theme":"ink"], existing: nil))
        // A look that does not exist keeps the page's own, and its text never reaches the page.
        XCTAssertEqual(try SiteKit.render(["theme":"unknown", "accent":"url(x)"], existing: html), html)
        for bad in [["path":"other"], ["faq":"missing answer"],
                    ["about":String(repeating:"x", count:9000)], ["hero":"-", "brand":"-"]] {
            XCTAssertThrowsError(try SiteKit.render(bad, existing: html))
        }
    }

    private let bakery = ["brand": "Birch Bakery", "hero": "Fresh rye", "menu": "Rye bread | 5 €\nCinnamon bun | 3 €"]

    /// The calls LFM3 made in the first run with the tool connected: each was refused, up to 50 times in a row.
    func testAcceptsWhatSmallModelsWrite() throws {
        let page = try SiteKit.render(["hero": "Summer Party!", "brand": "", "theme": "clean", "accent": "#FF6F61", "menu": "\n"], existing: nil)
        XCTAssertTrue(page.contains("<title>Summer Party!</title>"))
        XCTAssertTrue(page.contains("<body class=\"studio mint\""))
        XCTAssertFalse(page.contains("FF6F61"))
        XCTAssertTrue(try SiteKit.render(["theme": "dark"], existing: page).contains("<body class=\"night mint\""))
        XCTAssertThrowsError(try SiteKit.render(["intro": "Welcome"], existing: nil))

        XCTAssertEqual(SiteKit.rows("- Rye bread: 5 €\nBun – 3 €\nTea | small | 2 €\nOpen 7:00-15:00", in: "menu"),
                       [.init(title: "Rye bread", detail: "5 €"), .init(title: "Bun", detail: "3 €"),
                        .init(title: "Tea", detail: "small · 2 €"), .init(title: "Open 7:00-15:00", detail: "")])
        XCTAssertEqual(SiteKit.rows("Q: Is it free?\nA: Yes.\nDogs? Welcome.", in: "faq"),
                       [.init(title: "Is it free?", detail: "Yes."), .init(title: "Dogs?", detail: "Welcome.")])
    }

    func testOneChangedPriceKeepsTheOtherRows() throws {
        let page = try SiteKit.render(bakery, existing: nil)
        // LFM3 sent the price under `pricing`, in the plural, with a colon.
        for change in [["pricing": "Cinnamon Buns: 4 €"], ["menu": "cinnamon bun | 4 €"]] {
            let edited = try SiteKit.render(change, existing: page)
            XCTAssertTrue(edited.contains("<h3>Rye bread</h3><p>5 €</p>"))
            XCTAssertTrue(edited.contains("<h3>Cinnamon bun</h3><p>4 €</p>"))
            XCTAssertFalse(edited.contains("3 €"))
            XCTAssertFalse(edited.contains("id=\"pricing\""))
        }
        // A list with a row left out is the new list, and a new product makes one too.
        XCTAssertFalse(try SiteKit.render(["menu": "Rye bread | 5 €"], existing: page).contains("Cinnamon"))
        XCTAssertTrue(try SiteKit.render(["menu": "Rye bread | 5 €\nCinnamon bun | 3 €\nTea | 2 €"], existing: page).contains("Tea"))
        // A service and its price share a name; the price must not replace what the service is.
        let photo = try SiteKit.render(["brand": "Aino", "hero": "Weddings", "services": "Wedding day | Ten hours",
                                        "pricing": "Wedding day | 900 €"], existing: nil)
        XCTAssertTrue(photo.contains("Ten hours") && photo.contains("900 €"))
        XCTAssertTrue(try SiteKit.render(["theme": "night"], existing: photo).contains("Ten hours"))
    }

    func testLeavesWorkingPagesToCreateFile() throws {
        let files = try TaskWorkspace(path: ":memory:")
        for request in ["Make a web page with a tip calculator", "An online store with a shopping cart", "Tee sivu jossa on laskuri",
                        "A site with a newsletter signup form", "Make a snake game"] {
            XCTAssertThrowsError(try SiteKit.prepare(bakery, request: request, said: request, mayAskAgain: true, workspace: files), request) {
                XCTAssertTrue(($0 as? DirectorToolError)?.localizedDescription.contains("create_file") == true)
            }
        }
        for request in ["A website for my bakery in Turku", "A page for our café's game night", "Information about our performance platform"] {
            XCTAssertNoThrow(try SiteKit.prepare(bakery, request: request, said: request, mayAskAgain: true, workspace: files), request)
        }
        try files.applyOverlay(.write(path: SiteKit.path, text: "<p>Handmade calculator</p>"))
        XCTAssertNoThrow(try SiteKit.prepare(bakery, request: "Rename the calculator", said: "", mayAskAgain: true, workspace: files))
    }

    func testWebsitesOffersTheTool() throws {
        XCTAssertTrue(AppPreset.websites.tools.contains(SiteKit.name))
        XCTAssertFalse(AppPreset.docs.tools.contains(SiteKit.name))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(SiteKit.tool.utf8)) as? [String: Any])
        XCTAssertTrue(AgentPrompt.local(app: .websites).contains("build_site"))
        XCTAssertFalse(AgentPrompt.local(app: .docs).contains("build_site"))
        let page = try SiteKit.render(bakery, existing: nil)
        XCTAssertTrue(SiteKit.receipt(for: page).contains("Its sections: menu."))
        XCTAssertEqual(SiteKit.receipt(for: "<p>Other</p>"), "")
    }

    /// Seen on LFM3's pages: a made-up address, the field's own description as its text, and a light page when asked for a dark one.
    func testTakesOutWhatTheModelMadeUp() throws {
        let files = try TaskWorkspace(path: ":memory:")
        func contact(_ text: String, said: String) throws -> String? {
            try SiteKit.prepare(["contact": text, "hero": "Hi"], request: "", said: said, mayAskAgain: true, workspace: files)["contact"]
        }
        XCTAssertEqual(try contact("Mon–Fri 7–15, Turku. Email: info@birchbakery.fi", said: "Open Mon-Fri 7 to 15")?.trimmingCharacters(in: .whitespaces), "Mon–Fri 7–15, Turku.")
        XCTAssertEqual(try contact("Email: aino@example.com, Phone: +358 40 555 0123", said: "aino@example.com"), "Email: aino@example.com")
        XCTAssertEqual(try contact("Phone: 040 123 4567", said: "call 0401234567"), "Phone: 040 123 4567")
        XCTAssertEqual(try contact("Open 10:00 - 15:00, 14.8.2026", said: ""), "Open 10:00 - 15:00, 14.8.2026")
        XCTAssertNil(try contact("Hours, place, email, phone", said: ""))
        XCTAssertThrowsError(try SiteKit.prepare(["contact": "Hours, place, email, phone"], request: "", said: "", mayAskAgain: true, workspace: files))
        // An address already on the page stays when the field is sent again.
        try files.applyOverlay(.write(path: SiteKit.path, text: SiteKit.render(["brand": "B", "hero": "H", "contact": "a@b.fi"], existing: nil)))
        XCTAssertEqual(try contact("a@b.fi, open daily", said: ""), "a@b.fi, open daily")

        XCTAssertEqual(try SiteKit.prepare(["accent": "blue"], request: "Make the look dark", said: "", mayAskAgain: true, workspace: files)["theme"], "night")
        XCTAssertNil(try SiteKit.prepare(["accent": "blue"], request: "We sell dark chocolate and dark roast", said: "", mayAskAgain: true, workspace: files)["theme"])
    }

    func testAsksOnceForWhatTheUserGave() throws {
        let files = try TaskWorkspace(path: ":memory:")
        let request = "A site for my bakery. Rye bread 5 €, buns €3,50. Add the programme and common questions."
        let thin = ["brand": "Birch", "hero": "Fresh", "menu": "Rye bread | 5 €"]
        XCTAssertThrowsError(try SiteKit.prepare(thin, request: request, said: request, mayAskAgain: true, workspace: files)) {
            let answer = $0.localizedDescription
            XCTAssertTrue(answer.contains(SiteKit.unfinished) && answer.contains("€3,50") && answer.contains("schedule") && answer.contains("faq"), answer)
            XCTAssertFalse(answer.contains("5 €"), answer)
        }
        XCTAssertEqual(try SiteKit.prepare(thin, request: request, said: request, mayAskAgain: false, workspace: files), thin)
        let full = ["brand": "Birch", "hero": "Fresh", "menu": "Rye bread | 5 €\nBun | 3.50 €", "schedule": "15:00 Music\n16–18: Food", "faq": "Free? | Yes",
                    "pricing": "Rye breads | 5 €"]
        XCTAssertEqual(try SiteKit.prepare(full, request: request, said: request, mayAskAgain: true, workspace: files), full)
        let page = try SiteKit.render(full, existing: nil)
        XCTAssertTrue(page.contains("<h3>15:00</h3><p>Music</p>") && page.contains("<h3>16–18</h3><p>Food</p>"))
        XCTAssertFalse(page.contains("id=\"pricing\""), "the same prices are not listed twice")
        // Only a new page is held back; a change to one is what the user asked for.
        try files.applyOverlay(.write(path: SiteKit.path, text: page))
        XCTAssertNoThrow(try SiteKit.prepare(["accent": "gold"], request: "Add a tea for 2 €", said: "", mayAskAgain: true, workspace: files))
    }

    /// A site made by an older Keel, with another design, is still a Keel site.
    func testOlderDesignStaysEditable() throws {
        let page = try SiteKit.render(bakery, existing: nil)
        let seal = try XCTUnwrap(page.range(of: "<!-- keel-site ", options: .backwards))
        let older = String(page[..<seal.lowerBound]).replacingOccurrences(of: "max-width:1220px", with: "max-width:900px")
        let sealed = older + "<!-- keel-site \(GitBlob.sha(older)) -->\n"
        XCTAssertNotEqual(sealed, page)
        XCTAssertTrue(try SiteKit.render(["theme": "night"], existing: sealed).contains("Rye bread"))
        // The same page changed by hand is not.
        XCTAssertThrowsError(try SiteKit.render(["theme": "night"], existing: page.replacingOccurrences(of: "Fresh rye", with: "Old rye")))
    }

    /// The grammar makes LFM3 write the lists the user asked for, and keeps it off this tool for a calculator.
    func testGrammarAsksForWhatTheUserNamed() throws {
        let files = try TaskWorkspace(path: ":memory:")
        func matches(_ call: String, _ request: String) throws -> Bool {
            let options = SiteKit.shape(.multiTurnFlexible, request: request, workspace: files)
            let grammar = try XCTUnwrap(ToolCallGrammar.make(tools: AgentPrompt.toolLines(for: .local) + [SiteKit.tool], family: .lfm3, options: options))
            return GrammarMatcher(grammar).matches(call)
        }
        let thin = "<function=build_site><parameter=brand>Birch</parameter><parameter=hero>Fresh</parameter></function>"
        let full = thin.replacingOccurrences(of: "</function>", with: "<parameter=menu>Rye | 5 €</parameter></function>")
        XCTAssertTrue(try matches(thin, "A site for my bakery"))
        XCTAssertFalse(try matches(thin, "A site for my bakery, rye 5 €"))
        XCTAssertTrue(try matches(full, "A site for my bakery, rye 5 €"))
        XCTAssertFalse(try matches(full, "A page with a tip calculator"))
        let edit = "<function=build_site><parameter=theme>night</parameter></function>"
        XCTAssertFalse(try matches(edit, "Make it dark"))
        try files.applyOverlay(.write(path: SiteKit.path, text: SiteKit.render(bakery, existing: nil)))
        XCTAssertTrue(try matches(edit, "Make it dark"))
        try files.applyOverlay(.write(path: SiteKit.path, text: "<p>Handmade</p>"))
        XCTAssertFalse(try matches(edit, "Make it dark"))
    }

    func testDropsUnansweredQuestionsAndBlanks() throws {
        let page = try SiteKit.render(["hero": "Party", "faq": "What time? | Answer: 2 PM\nSchedule:\n- 2:00 PM - Doors open"], existing: nil)
        XCTAssertTrue(page.contains("<summary>What time?</summary><p>2 PM</p>"))
        XCTAssertFalse(page.contains("Schedule"))
        let files = try TaskWorkspace(path: ":memory:")
        XCTAssertEqual(try SiteKit.prepare(["contact": "Mill Park, [neighbourhood name]"], request: "", said: "", mayAskAgain: true, workspace: files), ["contact": "Mill Park"])
    }

    func testKeepsOutPricesTheUserDidNotGive() throws {
        let files = try TaskWorkspace(path: ":memory:")
        let call = ["services": "Wedding day | Ten hours, $3,000", "pricing": "Wedding day | $3,000\nAlbum | 200 €", "menu": "Tea | 2 €"]
        func prepared(_ request: String) throws -> [String: String] {
            try SiteKit.prepare(call, request: request, said: request, mayAskAgain: false, workspace: files)
        }
        XCTAssertEqual(try prepared("A site for a photographer. An album is 200 €"), ["services": "Wedding day", "pricing": "Album | 200 €", "menu": "Tea"])
        XCTAssertEqual(try prepared("A site for a fictional photographer"), call)
        XCTAssertNil(try prepared("A site for Aino, aino@example.com")["pricing"], "an address is no request for an example")
        let quote = ["hero": "Hi", "quote": "“Best buns in town!”"]
        XCTAssertNil(try SiteKit.prepare(quote, request: "A bakery site", said: "A bakery site", mayAskAgain: true, workspace: files)["quote"])
        XCTAssertEqual(try SiteKit.prepare(quote, request: "", said: "A customer said best buns in town", mayAskAgain: true, workspace: files), quote)
        XCTAssertEqual(try SiteKit.prepare(["contact": "Turku. Email: a@b.fi. Phone: +358 XX XX XX."], request: "", said: "", mayAskAgain: true, workspace: files), ["contact": "Turku."])
        XCTAssertEqual(SiteKit.rows("14 August 10:00 AM - Doors open\n2 PM Games\n10:00 AM - Food\n15-16 Music\n3 bands play", in: "schedule"),
                       [.init(title: "14 August 10:00 AM", detail: "Doors open"), .init(title: "2 PM", detail: "Games"),
                        .init(title: "10:00 AM", detail: "Food"), .init(title: "15-16", detail: "Music"), .init(title: "3 bands play", detail: "")])
    }

    func testPointsHandEditsAtTheToolOnce() throws {
        let files = try TaskWorkspace(path: ":memory:")
        let call = DirectorCall(name: "propose_edit", arguments: ["path": "index.html", "old_text": "3 €", "new_text": "4 €"])
        XCTAssertNoThrow(try SiteKit.checkHandEdit(call, told: false, workspace: files))
        try files.applyOverlay(.write(path: SiteKit.path, text: SiteKit.render(bakery, existing: nil)))
        XCTAssertThrowsError(try SiteKit.checkHandEdit(call, told: false, workspace: files)) { XCTAssertTrue($0.localizedDescription.contains(SiteKit.builtFromFields)) }
        XCTAssertNoThrow(try SiteKit.checkHandEdit(call, told: true, workspace: files))
        try files.applyOverlay(.write(path: SiteKit.path, text: "<p>3 €</p>"))
        XCTAssertNoThrow(try SiteKit.checkHandEdit(call, told: false, workspace: files))
    }
}
