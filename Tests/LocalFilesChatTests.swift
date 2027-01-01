import XCTest
@testable import KeelMobile

/// A chat with no repository works on its own files with the same tools and
/// review flow. Scripted model, real storage, workspace and tools.
@MainActor
final class LocalFilesChatTests: XCTestCase {
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json") }
    private func create(_ path: String, _ text: String) -> String {
        "<tool_call>\n<function=create_file>\n<parameter=path>\n\(path)\n</parameter>\n<parameter=new_text>\n\(text)\n</parameter>\n</function>\n</tool_call>"
    }
    private let readPage = "<tool_call>\n<function=read_file>\n<parameter=path>\nsite/index.html\n</parameter>\n</function>\n</tool_call>"

    func testScanAndDragFollowUpUseMeasurementsEvenAfterReopening() throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let scan = try RoomMeasurements(elements: [
            .init(kind: "wall", width: 3.8, height: 2.83, depth: 0, x: 0, y: 1.415, z: 0, angle: 30, confidence: "high"),
            .init(kind: "sofa", width: 2.8, height: 0.8, depth: 0.92, x: 0.3, y: 0.4, z: 1.4, angle: 30, confidence: "medium")
        ]).attachment()
        let old = Attachment(filename: "Room-ABC12345.csv", mimeType: scan.mimeType, extractedText: scan.extractedText, byteSize: scan.byteSize)
        let first = LocalChat(transcript: path, generator: LocalFilesModel([]))
        let model = LocalModel.catalog[0]
        XCTAssertTrue(first.send("Do you have anything based on the measurements", attachments: [old], model: model, path: path))
        XCTAssertFalse(first.running)
        let answer = try XCTUnwrap(first.messages.last)
        XCTAssertEqual(answer.roomPlanID, old.id)
        XCTAssertTrue(answer.text.contains("2.83 m"))
        XCTAssertFalse(answer.text.contains("4 m"))
        let chat = LocalChat(transcript: path, generator: LocalFilesModel([]))
        XCTAssertEqual(chat.messages.last?.roomPlanID, old.id)
        chat.send("Somehow like drag it or I don't know", model: model, path: path)
        XCTAssertFalse(chat.running)
        XCTAssertEqual(chat.messages.last?.roomPlanID, old.id)
        XCTAssertTrue(chat.fileEdits.isEmpty)
        XCTAssertNil(chat.roomRequest("can a sofa fit here?", attachments: []))
        XCTAssertNil(chat.roomRequest("show floor plan", attachments: [old, scan]))
        chat.send("Create an interactive HTML floor plan of my room using the actual measurements.", model: model, path: path)
        let draft = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(draft.decision, .pending)
        let page = chat.previewDocument(for: draft.proposal)
        XCTAssertTrue(page.contains("Content-Security-Policy"))
        XCTAssertTrue(page.contains("2.8,0.8,0.92,0.3,1.4,30.0"))
        XCTAssertTrue(page.contains("onpointermove"))
    }

    func testLiteralChartStartsAsAPendingLocalPreview() throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: LocalFilesModel([]))
        chat.send("Make a chart: Mon 45, Tue 75", model: LocalModel.catalog[0], path: path)
        XCTAssertFalse(chat.running)
        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(record.decision, .pending)
        let page = chat.previewDocument(for: record.proposal)
        XCTAssertEqual(InteractivePage.libraries(in: page), [.plot])
        XCTAssertTrue(page.contains("45,75"))
        XCTAssertEqual(LocalChat(transcript: path).fileEdits.first?.decision, .pending)
    }

    func testWithoutARepositoryTheChatProposesAppliesAndReadsItsOwnFiles() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([create("site/index.html", "<h1>Hello from Keel</h1>"), "I made site/index.html.",
                                     readPage, "The page says Hello from Keel."])
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertNil(chat.repository)
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        let prompts = await model.prompts
        XCTAssertEqual(prompts.count, 2)
        XCTAssertTrue(prompts[0].contains("This chat has its own private files"))
        XCTAssertTrue(prompts[0].contains("\"name\":\"create_file\""))
        XCTAssertFalse(prompts[0].contains("Repository"))
        XCTAssertTrue(prompts[1].contains("edit_proposal"))
        // The second turn starts with exactly the first prompt, so its prefill is reused.
        XCTAssertTrue(prompts[1].hasPrefix(prompts[0]))

        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(chat.fileEdits.count, 1)
        XCTAssertEqual(record.decision, .pending)
        XCTAssertTrue(record.proposal.snapshot.isLocalFiles)
        XCTAssertEqual(record.proposal.after, "<h1>Hello from Keel</h1>\n")
        XCTAssertTrue(chat.previewDocument(for: record.proposal).contains("Hello from Keel"))
        XCTAssertEqual(LocalChat(transcript: path).fileEdits.first?.decision, .pending, "Saved tasks accept a chat's own proposals")

        chat.applyEdit(record.id)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.first?.decision, .applied)
        XCTAssertNil(chat.repository)

        chat.send("What does the page say?", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let result = try XCTUnwrap(chat.messages.last(where: { $0.role == "tool" })).text
        XCTAssertTrue(result.contains("Hello from Keel"), result)
        XCTAssertEqual(chat.messages.last?.text, "The page says Hello from Keel.")
        XCTAssertEqual(LocalChat(transcript: path).fileEdits.first?.decision, .applied)
        print("Local files proof: no repository; create_file proposed in a new folder, persisted pending, applied after a freshness check, read back by read_file in the next turn, relaunch keeps the decision. Scripted model.")
    }

    func testPlainAnswerNeedsNoTool() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: LocalFilesModel(["Hi! How can I help?"]))
        chat.send("hi", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.messages.map(\.role), ["user", "assistant"])
        XCTAssertEqual(chat.messages.last?.text, "Hi! How can I help?")
    }

    func testReplacementRequiresTheFirstProposalToBeApplied() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([create("a.txt", "one"), create("a.txt", "two"), "Two versions proposed."])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Write a.txt", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.count, 2)
        let edits = chat.fileEdits
        guard edits.count == 2 else { return }
        XCTAssertEqual(edits[1].proposal.before, edits[0].proposal.after)
        chat.applyEdit(edits[1].id)
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(chat.error)
        XCTAssertEqual(chat.fileEdits.map(\.decision), [.pending, .pending])
        chat.applyEdit(edits[0].id)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.map(\.decision), [.applied, .pending])
        chat.applyEdit(edits[1].id)
        try await finish(chat)
        XCTAssertEqual(LocalChat(transcript: path).fileEdits.map(\.decision), [.applied, .applied])
    }

    func testProposedDocumentsTablesAndDecksOpenInTheirViewers() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([create("notes.md", "# Plan\n\n- [x] Pack"), create("sales.csv", "product,amount\nTea,12"),
                                     create("cards.md", "Q: One?\nA: 1\n\nQ: Two?\nA: 2"), "Made three files."])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make a plan, a table and flashcards", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let pages = chat.fileEdits.map { chat.previewDocument(for: $0.proposal) }
        XCTAssertEqual(pages.count, 3)
        XCTAssertTrue(pages[0].contains("<h1>Plan</h1>") && pages[0].contains("disabled checked"), pages[0])
        XCTAssertTrue(pages[1].contains("<td class=\"num\">12</td>"), pages[1])
        XCTAssertTrue(pages[2].contains("id=\"deck\"") && pages[2].contains("\"q\":\"Two?\""), pages[2])
        XCTAssertTrue(pages.allSatisfy { $0.contains("Content-Security-Policy") })
    }

    func testToolChatsConstrainCallsToTheToolsInTheirPrompt() async throws {
        for model in LocalModel.catalog where [.bonsai, .lfm3, .miniCPM5, .gemma4].contains(model.family) {
            let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
            let generator = RequestRecorder()
            let chat = LocalChat(transcript: path, generator: generator)
            chat.send("hi", model: model, path: path)
            try await finish(chat)
            let requests = await generator.requests
            let request = try XCTUnwrap(requests.first)
            let grammar = try XCTUnwrap(request.grammar, model.id)
            // The grammar of exactly the tools in the prompt that was sent (LFM3's
            // template lists parameters in another order, so compare with the prompt).
            XCTAssertEqual(grammar, ToolCallGrammar.make(prompt: request.prompt, family: model.family, options: LocalChat.grammarOptions), model.id)
            // Work chats list files with shell's ls; list_files is not offered.
            XCTAssertFalse(grammar.text.contains("list_files"), model.id)
            for tool in ["shell", "read_file", "create_file", "propose_edit", "run_sql", "run_js"] {
                XCTAssertTrue(grammar.text.contains(model.family == .miniCPM5 ? "name=\\\"\(tool)\\\"" : "function=\(tool)>"), "\(model.id) \(tool)")
            }
            XCTAssertEqual(grammar.triggerPatterns, model.family == .miniCPM5 ? ["(<function)"] : ["(<tool_call>)", "(<function)"])
        }
    }

    func testEveryAppSendsOnlyItsOwnGrammarAcrossModelFamilies() async throws {
        for family in [ModelFamily.bonsai, .lfm3, .miniCPM5, .gemma4] {
            let model = try XCTUnwrap(LocalModel.catalog.first { $0.family == family })
            for app in AppPreset.allCases {
                let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
                let generator = RequestRecorder()
                let chat = LocalChat(transcript: path, generator: generator, searchKey: { "fixture-key" })
                XCTAssertTrue(chat.newChat(app: app))
                chat.send("hi", model: model, path: path)
                try await finish(chat)
                let requests = await generator.requests
                let request = try XCTUnwrap(requests.first)
                let grammar = try XCTUnwrap(request.grammar)
                XCTAssertTrue(request.prompt.contains(app.instructions))
                for tool in ["list_files", "read_file", "create_file", "propose_edit", "run_sql", "run_js", "read_url", "web_search"] {
                    let spelling = family == .miniCPM5 ? "name=\\\"\(tool)\\\"" : "function=\(tool)>"
                    XCTAssertEqual(grammar.text.contains(spelling), app.tools.contains(tool), "\(app.title) \(family.rawValue) \(tool)")
                }
            }
        }
    }

    func testAnAppChatSendsItsPresetAndKeepsIt() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([create("planets.md", "# Planets\n\nQ: Largest?\nA: Jupiter\n\nQ: Hottest?\nA: Venus"), "Made two cards."])
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.newChat(app: .study))
        XCTAssertEqual(chat.activeApp, .study)
        chat.send("Flashcards about planets", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let prompts = await model.prompts
        let prompt = try XCTUnwrap(prompts.first)
        XCTAssertTrue(prompt.contains("This chat is the Study app"))
        XCTAssertFalse(prompt.contains("\"name\":\"run_sql\""))
        XCTAssertEqual(chat.fileEdits.first?.proposal.afterPath, "planets.md")
        XCTAssertTrue(chat.previewDocument(for: try XCTUnwrap(chat.fileEdits.first).proposal).contains("id=\"deck\""))

        let reopened = LocalChat(transcript: path)
        XCTAssertEqual(reopened.activeApp, .study)
        XCTAssertTrue(reopened.newChat())
        XCTAssertNil(reopened.activeApp, "A plain new chat has no app")
    }

    func testAnAppRejectsAnUnofferedToolAndCanContinueWithAnAllowedOne() async throws {
        let forbidden = [
            "<tool_call><function=run_sql><parameter=sql>SELECT 'unoffered invocation';</parameter></function></tool_call>",
            "<tool_call><function=run_js><parameter=code>console.log('unoffered invocation')</parameter></function></tool_call>",
            "<tool_call><function=read_url><parameter=url>https://example.test/</parameter></function></tool_call>",
            "<tool_call><function=web_search><parameter=query>unoffered query</parameter></function></tool_call>"
        ]
        for call in forbidden {
            let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
            let model = LocalFilesModel([call, create("allowed.md", "# Study note"), "Made a note."])
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubProtocol.self]
            StubProtocol.handler = { _ in XCTFail("A preset's forbidden tool reached the network"); return (200, Data()) }
            defer { StubProtocol.handler = nil }
            let chat = LocalChat(transcript: path, generator: model, webConfiguration: configuration,
                                 searchKey: { "fixture-key" })
            XCTAssertTrue(chat.newChat(app: .study))
            chat.send("Make a study note", model: LocalModel.catalog[0], path: path)
            try await finish(chat)
            let rejection = try XCTUnwrap(chat.messages.first { $0.role == "tool" })
            XCTAssertEqual(rejection.note, "Error")
            XCTAssertTrue(rejection.text.contains("does not offer"), rejection.text)
            XCTAssertEqual(chat.fileEdits.count, 1)
            XCTAssertEqual(chat.fileEdits.first?.proposal.afterPath, "allowed.md")
            XCTAssertEqual(chat.messages.last?.text, "Made a note.")
            XCTAssertNil(chat.pendingWebSearch)
        }
    }

    func testSavingPageIncludesOnlyItsLinkedDraftsAndSurvivesRelaunch() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([
            create("site/index.html", "<link rel='stylesheet' href='a.css'><script src='b.js'></script>"),
            create("site/a.css", "body {color: red}"), create("site/b.js", "document.title='ready'"),
            create("other.md", "# Separate"), "Done."
        ])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make a page with styles and a script and a separate note", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let record = try XCTUnwrap(chat.fileEdits.first)
        let page = try XCTUnwrap(LocalResult(record, messages: chat.messages))
        XCTAssertEqual(page.paths, ["site/a.css", "site/b.js", "site/index.html"])
        XCTAssertTrue(page.document.contains("color: red"))
        XCTAssertTrue(page.document.contains("document.title="))
        chat.saveResult(page)
        try await finish(chat)
        let reopened = LocalChat(transcript: path)
        XCTAssertEqual(reopened.fileEdits.last?.decision, .pending)
        let item = try XCTUnwrap(reopened.libraryItems.first { $0.path == "site/index.html" })
        XCTAssertEqual(Library.document(for: item, in: reopened.libraryItems), page.document)
    }

    func testFollowUpCanRewriteALargeDraftWithoutApprovingEitherEdit() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let largeV1 = "<html>\n" + String(repeating: "<p>Cafe</p>\n", count: 500) + "</html>" // > 4 KB, < 16 KB
        let largeV2 = "<html>\n" + String(repeating: "<p>MoE</p>\n", count: 600) + "</html>"
        let model = LocalFilesModel([
            create("index.html", largeV1), "Created index.html.",
            "<tool_call>\n<function=read_file>\n<parameter=path>\nindex.html\n</parameter>\n</tool_call>",
            create("index.html", largeV2), "Updated index.html."
        ])
        let chat = LocalChat(transcript: path, generator: model)

        // Turn 1: create >4 KB index.html (stays pending if user does not tap Apply).
        chat.send("Make a cafe page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.count, 1)
        XCTAssertEqual(chat.fileEdits[0].decision, .pending)
        XCTAssertGreaterThan(chat.fileEdits[0].proposal.after.utf8.count, 4096)

        // The agent can read the draft and propose a replacement in the same file.
        chat.send("Make it professional", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        XCTAssertEqual(chat.fileEdits.count, 2)
        XCTAssertEqual(chat.fileEdits.map(\.decision), [.pending, .pending])
        XCTAssertEqual(LocalChat(transcript: path).fileEdits.map(\.decision), [.pending, .pending])
        XCTAssertTrue(chat.libraryItems.isEmpty)
        XCTAssertEqual(chat.fileEdits[1].proposal.kind, .replace)
        XCTAssertTrue(chat.fileEdits[1].proposal.after.contains("<p>MoE</p>"))

        let current = try XCTUnwrap(LocalResult(chat.fileEdits[1], messages: chat.messages))
        XCTAssertEqual(current.edits.count, 2)
        chat.saveResult(current)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.map(\.decision), [.applied, .applied])
        XCTAssertEqual(chat.libraryItems.first?.text, chat.fileEdits[1].proposal.after)
    }

    func testFollowUpTurnDoesNotAutoApplyPendingLocalDelete() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let deleteCall = "<tool_call>\n<function=delete_file>\n<parameter=path>\nnotes.md\n</parameter>\n</function>\n</tool_call>"
        let readCall = "<tool_call>\n<function=read_file>\n<parameter=path>\nnotes.md\n</parameter>\n</function>\n</tool_call>"
        let model = LocalFilesModel([
            create("notes.md", "Keep this note."), "Created notes.md.",
            deleteCall, "Proposed deleting notes.md.",
            readCall, "notes.md is still here."
        ])
        let chat = LocalChat(transcript: path, generator: model)

        chat.send("Create notes.md", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.count, 1)

        chat.applyAllLocalEdits()
        try await finish(chat)
        chat.send("Clean up", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits.count, 2)
        guard chat.fileEdits.count == 2 else { return }
        XCTAssertEqual(chat.fileEdits[0].decision, .applied)
        XCTAssertEqual(chat.fileEdits[1].proposal.kind, .delete)
        XCTAssertEqual(chat.fileEdits[1].decision, .pending)

        // Turn 3: follow-up message must NOT silently apply the pending deletion.
        chat.send("Wait, do not delete notes.md", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits[1].decision, .pending, "Pending local deletions must require explicit user approval")
        XCTAssertTrue(chat.messages.contains { $0.role == "tool" && $0.text.contains("Keep this note.") })

        // Explicit Apply all does apply the pending deletion.
        chat.applyAllLocalEdits()
        try await finish(chat)
        XCTAssertEqual(chat.fileEdits[1].decision, .applied)
    }

    func testMultiToolTurnAndJSONAndLFMFormatsExecuteCleanly() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        // 1. Two Qwen XML create_file calls in a single turn -> two proposals in one round-trip.
        let multiXML = create("index.html", "<h1>Hi</h1>") + "\n" + create("style.css", "body { color: #222; }")
        // 2. JSON `<tool_call>` format
        let jsonCall = #"<tool_call>{"name":"list_files","arguments":{"path":"."}}</tool_call>"#
        // 3. LFM native pythonic format
        let lfmCall = #"<|tool_call_start|>[create_file(path="notes.txt", new_text="from lfm")]<|tool_call_end|>"#
        let model = LocalFilesModel([multiXML, jsonCall, lfmCall, "All done."])
        let chat = LocalChat(transcript: path, generator: model)

        chat.send("Make a tiny site and notes", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        XCTAssertEqual(chat.fileEdits.count, 3)
        XCTAssertEqual(chat.fileEdits.map(\.proposal.path), ["index.html", "style.css", "notes.txt"])
        XCTAssertEqual(chat.messages.last?.text, "All done.")
        let prompts = await model.prompts
        XCTAssertEqual(prompts.count, 4, "Multi-tool turn should execute both creates before the next model step")
    }

    func testSchemaAwareErrorRecoverySuggestsRealToolAndSignature() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let badAlias = "<tool_call><function=edit_file><parameter=path>a.txt</parameter></function></tool_call>"
        let model = LocalFilesModel([badAlias, "Let me check files first."])
        let chat = LocalChat(transcript: path, generator: model)

        chat.send("Edit a.txt", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        let correction = try XCTUnwrap(chat.messages.first(where: { $0.role == "tool" && $0.note == "Not executed" }))
        XCTAssertTrue(correction.text.contains("propose_edit("), correction.text)
        XCTAssertTrue(correction.text.contains("old_text: string [required]"), correction.text)
    }

    func testProgressiveDisclosureLoadsDeferredToolsWithoutBreakingPrefixCache() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let loadCall = "<tool_call><function=load_tools><parameter=group>calendar</parameter></function></tool_call>"
        let recorder = ScriptedRequestRecorder([loadCall, "Calendar tools are ready."])
        let chat = LocalChat(transcript: path, generator: recorder, searchKey: { "fixture-key" })
        chat.calendarToolsEnabled = true

        // 8 local tools + 1 web_search + 4 calendar = 13 tools > 12-tool active budget -> triggers progressive disclosure.
        // For this query the router defers create_reminder and create_calendar_event (calendar_events stays active),
        // while keeping plenty of context headroom so KV prefix cache is 100% preserved across steps.
        let model = try XCTUnwrap(LocalModel.catalog.first { $0.contextSize >= 16_384 } ?? LocalModel.catalog.first)
        chat.send("Make me a study plan", model: model, path: path)
        try await finish(chat)

        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests[0].prompt.contains(#""name":"load_tools""#))
        XCTAssertTrue(requests[0].prompt.contains("More tools are available on demand"))
        // Prompt prefix stays byte-identical on step 2 so KV-cache prefix reuse stays intact!
        XCTAssertTrue(requests[1].prompt.hasPrefix(requests[0].prompt))
        XCTAssertFalse(requests[0].prompt.contains(#""name":"create_reminder""#), "deferred on step 1")
        XCTAssertTrue(requests[1].extraToolSchemas.contains { AgentPrompt.toolName($0) == "create_reminder" })
        XCTAssertTrue(requests[1].grammar?.text.contains("create_reminder") == true)

        // Apple 4K model (5-tool cap) also keeps its system prompt byte-identical across load_tools.
        let applePath = file(); defer { try? FileManager.default.removeItem(at: applePath.deletingLastPathComponent()) }
        let appleRecorder = ScriptedRequestRecorder([loadCall, "Ready."])
        let appleChat = LocalChat(transcript: applePath, generator: appleRecorder)
        appleChat.calendarToolsEnabled = true
        appleChat.send("Make me a study plan", model: LocalModel.apple, path: applePath)
        try await finish(appleChat)

        let appleRequests = await appleRecorder.requests
        XCTAssertEqual(appleRequests.count, 2)
        let systemEnd = try XCTUnwrap(appleRequests[0].prompt.range(of: "<|im_end|>\n")).upperBound
        let systemPrefix = String(appleRequests[0].prompt[..<systemEnd])
        XCTAssertTrue(appleRequests[1].prompt.hasPrefix(systemPrefix))
        XCTAssertTrue(appleRequests[1].extraToolSchemas.contains { AgentPrompt.toolName($0) == "calendar_events" })
    }

    func testRepeatedDiscoveryKeepsToolsEnabledWhileItMakesProgress() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let load = "<tool_call><function=load_tools><parameter=group>connectors</parameter></function></tool_call>"
        let recorder = ScriptedRequestRecorder([load, load, load, "Tools are ready."])
        let chat = LocalChat(transcript: path, generator: recorder)
        for index in 1...6 {
            let id = "fixture\(index)"
            let tools = (1...5).map { number in
                MCPConnector.Tool(remoteName: "read_\(number)", callName: "mcp_\(id)_read_\(number)",
                                  description: "Read a sample.", parameters: [], readOnly: true)
            }
            try chat.saveConnector(.init(id: id, name: id, endpoint: "https://mcp.example.com/rpc", tools: tools))
            XCTAssertTrue(chat.setConnectorEnabled(id, enabled: true))
        }

        chat.send("Find available tools", model: LocalModel.apple, path: path)
        try await finish(chat)

        let requests = await recorder.requests
        XCTAssertEqual(requests.map { $0.extraToolSchemas.count }, [0, 8, 16, 24])
        XCTAssertFalse(requests.contains { $0.prompt.contains("[tool-loop-stopped]") })
        XCTAssertEqual(chat.messages.last?.text, "Tools are ready.")
    }

    func testHardCircuitBreakerStopsRunawayPhotoEditLoopAndForcesPlainTextReply() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let badPhotoEdit = "<tool_call><function=propose_edit><parameter=path>attachments/Photo.jpg</parameter><parameter=old_text>a dog and a cat</parameter><parameter=new_text>two cats</parameter></function></tool_call>"
        let listCall = "<tool_call><function=list_files><parameter=path>.</parameter></function></tool_call>"
        // Reproduces the exact LFM3 VL 2B failure loop: edit photo -> list files -> edit photo again.
        // Even if the model tries to emit another tool call on step 4, tools are locked out and
        // the user receives a clean plain-text reply instead of looping 9+ times.
        let recorder = ScriptedRequestRecorder([badPhotoEdit, listCall, badPhotoEdit, "Good eye — that dog really does look like a cat!"])
        let chat = LocalChat(transcript: path, generator: recorder)
        let lfmModel = try XCTUnwrap(LocalModel.catalog.first { $0.family == .lfm3 } ?? LocalModel.catalog.first)

        chat.send("the dog just looked a lot like a cat", model: lfmModel, path: path)
        try await finish(chat)

        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 4, "Loop must hard-stop after the 2nd identical failed edit and force a single plain-text reply")
        XCTAssertNotNil(requests[0].grammar)
        XCTAssertNil(requests[3].grammar, "Forced final reply step must disable tool-call grammar")
        XCTAssertTrue(requests[3].extraToolSchemas.isEmpty)
        XCTAssertTrue(requests[3].prompt.contains("[tool-loop-stopped]"))
        let toolErrors = chat.messages.filter { $0.role == "tool" && $0.note == "Error" }
        XCTAssertEqual(toolErrors.count, 2)
        XCTAssertTrue(toolErrors[0].text.contains("image or binary file"), toolErrors[0].text)
        XCTAssertEqual(chat.messages.last?.text, "Good eye — that dog really does look like a cat!")

        // Even if a stubborn model emits ONLY a tool call on the forced plain-text step,
        // Keel never executes it and shows a clean fallback reply.
        let path2 = file(); defer { try? FileManager.default.removeItem(at: path2.deletingLastPathComponent()) }
        let stubborn = ScriptedRequestRecorder([badPhotoEdit, badPhotoEdit, badPhotoEdit, badPhotoEdit])
        let chat2 = LocalChat(transcript: path2, generator: stubborn)
        chat2.send("fix the photo", model: lfmModel, path: path2)
        try await finish(chat2)
        let stubbornRequests = await stubborn.requests
        XCTAssertEqual(stubbornRequests.count, 3, "Must stop immediately after 2 identical failures + 1 forced plain-text reply")
        XCTAssertNil(stubbornRequests[2].grammar)
        XCTAssertTrue(chat2.messages.last?.text.contains("stopped retrying propose_edit") == true, chat2.messages.last?.text ?? "")
    }

    func testSmallModelFinishesAFileItsStepCapCutInTheMiddle() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let start = "<tool_call>\n<function=create_file>\n<parameter=path>\nsite/index.html\n</parameter>\n<parameter=new_text>\n<h1>Hello"
        let model = CapHittingModel([(start, true),
                                     (" from Keel</h1>\n</parameter>\n</function>\n</tool_call>", false),
                                     ("I made site/index.html.", false)])
        let chat = LocalChat(transcript: path, generator: model)
        // Bonsai 2 4B is under 1.8 GB, so its steps are capped at 1,024 tokens.
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[0].limit, 1_024)
        // The cut call goes on from where it stopped, with the rest of the normal limit.
        XCTAssertEqual(requests[1].prompt, requests[0].prompt + start)
        XCTAssertEqual(requests[1].limit, AgentPrompt.writingReplyTokens - 1_024)
        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(record.proposal.after, "<h1>Hello from Keel</h1>\n")
    }

    /// Websites end to end: the tool is offered, the grammar asks for the prices, the page
    /// is a proposal, a made-up address stays out, and a hand edit is pointed back once.
    func testWebsitesBuildsAndChangesASite() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        func call(_ name: String, _ fields: [(String, String)]) -> String {
            "<tool_call>\n<function=\(name)>\n" + fields.map { "<parameter=\($0.0)>\n\($0.1)\n</parameter>\n" }.joined() + "</function>\n</tool_call>"
        }
        let model = ScriptedRequestRecorder([
            call("build_site", [("brand", "Birch Bakery"), ("hero", "Fresh rye"), ("menu", "Rye bread | 5 €\nBun | 3 €"), ("contact", "Turku, info@birch.example")]),
            "Your page is ready.",
            call("propose_edit", [("path", "index.html"), ("old_text", "<p>3 €</p>"), ("new_text", "<p>4 €</p>")]),
            call("build_site", [("menu", "Buns: 4 €")]),
            "The bun is 4 € now."
        ])
        let chat = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(chat.newChat(app: .websites))
        chat.send("A site for my bakery in Turku. Rye bread 5 €, bun 3 €.", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let first = try XCTUnwrap(chat.fileEdits.first).proposal
        XCTAssertEqual(first.path, "index.html")
        XCTAssertTrue(first.after.contains("<h3>Rye bread</h3><p>5 €</p>"))
        XCTAssertTrue(first.after.contains("<p>Turku</p>"))
        XCTAssertFalse(first.after.contains("birch.example"))

        chat.send("The bun is 4 € now", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        XCTAssertEqual(chat.messages.filter { $0.text.contains(SiteKit.builtFromFields) }.count, 1)
        let last = try XCTUnwrap(chat.fileEdits.last).proposal
        XCTAssertTrue(last.after.contains("<h3>Bun</h3><p>4 €</p>") && last.after.contains("<h3>Rye bread</h3><p>5 €</p>"))

        let requests = await model.requests
        XCTAssertEqual(requests.count, 5)
        XCTAssertTrue(requests[0].prompt.contains("\"name\":\"build_site\""))
        XCTAssertNotEqual(requests[0].grammar, requests[2].grammar, "only a new page must have a brand, a headline and the prices")
    }

    /// Oliver's iPhone, 2026-12-25: a whole site stopped at 3.5K of 16K tokens.
    func testAWholePageMayUseTheRoomLeftInTheContext() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let start = "<tool_call>\n<function=create_file>\n<parameter=path>\n/index.html\n</parameter>\n<parameter=new_text>\n<h1>Hello"
        let model = CapHittingModel([(start, true),
                                     (" from Keel</h1>\n</parameter>\n</function>\n</tool_call>", false),
                                     ("I made index.html.", false)], promptTokens: 1_700)
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make me a site", model: LocalModel.catalog[0], path: path)
        try await finish(chat)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 3)
        let room = Int(requests[0].contextSize) - 1_700 - StepBudget.contextMargin
        XCTAssertEqual(requests[1].limit, min(StepBudget.fileStepTokens, room) - 1_024)
        XCTAssertGreaterThan(requests[1].limit, AgentPrompt.writingReplyTokens - 1_024)
        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(record.proposal.path, "index.html")
        XCTAssertEqual(record.proposal.after, "<h1>Hello from Keel</h1>\n")
    }

    func testCallStillOpenAtTheFullLimitSaysItRanOutOfRoom() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let start = "<tool_call>\n<function=create_file>\n<parameter=path>\nsite/index.html\n</parameter>\n<parameter=new_text>\n<p>"
        let model = CapHittingModel([(start, true), ("more and more", true), ("unused", false)])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        for _ in 0..<3000 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(chat.running)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 2, "No third pass past the normal limit")
        XCTAssertTrue(chat.fileEdits.isEmpty)
        let shown = (chat.error ?? "") + (chat.messages.last?.text ?? "")
        XCTAssertTrue(shown.contains("ran out of room"), shown)
        XCTAssertFalse(shown.contains("invalid or unsupported tool"), shown)
    }

    private func settle(_ chat: LocalChat) async throws {
        for _ in 0..<3000 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(chat.running)
    }

    /// Oliver's iPhone, 2026-12-26: the half-written page was lost and Continue began it again.
    func testACutFileIsKeptAsADraftAndContinueFinishesIt() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        // Different lines: identical ones would trip the repetition guard first.
        let lines = (1...20).map { "<p>Coffee number \($0) costs \($0 * 3 + 7) euros</p>\n" }.joined()
        let start = "<tool_call>\n<function=create_file>\n<parameter=path>\nindex.html\n</parameter>\n<parameter=new_text>\n<html>\n" + lines
        let model = CapHittingModel([(start, true), ("<p>Open d", true),
                                     ("aily</p>\n</html>\n</parameter>\n</function>\n</tool_call>", false),
                                     ("I made index.html.", false)])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await settle(chat)

        let draft = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(draft.unfinished, true)
        XCTAssertEqual(draft.decision, .pending, "A cut file is never applied by itself")
        XCTAssertEqual(draft.proposal.after, "<html>\n" + lines)
        XCTAssertTrue(chat.error?.contains("kept as a draft") == true, chat.error ?? "")
        XCTAssertTrue(chat.libraryItems.isEmpty)

        // It survives a relaunch.
        let reopened = LocalChat(transcript: path, generator: model)
        XCTAssertTrue(reopened.canContinueReply)
        reopened.continueReply(model: LocalModel.catalog[0], path: path)
        try await finish(reopened)

        let requests = await model.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests[2].prompt, requests[0].prompt + start + "<p>Open d")
        XCTAssertNil(requests[2].grammar)
        XCTAssertEqual(reopened.fileEdits.count, 1, "The finished file replaces the unfinished draft")
        let done = try XCTUnwrap(reopened.fileEdits.first)
        XCTAssertNil(done.unfinished)
        XCTAssertEqual(done.proposal.after, "<html>\n" + lines + "<p>Open daily</p>\n</html>\n")
        XCTAssertEqual(reopened.messages.filter { $0.role == "user" }.count, 1)
        XCTAssertFalse(reopened.canContinueReply)
    }

    private let strayBracketPage = "<html><body>\n<script>\nfunction buildFAQ() {\n  return 1;\n}\nbuildFAQ();\n}\nconst done = true;\n</script>\n</body></html>"
    private func createCall(_ page: String) -> String {
        "<tool_call>\n<function=create_file>\n<parameter=path>\nindex.html\n</parameter>\n<parameter=new_text>\n\(page)\n</parameter>\n</function>\n</tool_call>"
    }

    /// The bug in the page LFM3 wrote on Oliver's iPhone, 2026-12-26: one stray bracket stopped the whole script.
    func testAStrayBracketInANewPageIsRemovedAndSaid() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel([createCall(strayBracketPage), "I made index.html."])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertTrue(record.proposal.after.contains("buildFAQ();\nconst done"), record.proposal.after)
        XCTAssertEqual(record.decision, .pending, "The user still reviews the page")
        let answer = chat.messages.last?.text ?? ""
        XCTAssertTrue(answer.contains("removed an extra `}` from line 7"), answer)
        XCTAssertFalse(answer.contains("still has an error"), answer)
    }

    func testABrokenPageSendsTheModelTheLineAndWarnsTheUserIfItStaysBroken() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let page = "<html><body>\n<script>\nconst a = 1;\nconst b = = 2;\n</script>\n</body></html>"
        let model = LocalFilesModel([createCall(page), "I made index.html."])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let prompts = await model.prompts
        XCTAssertEqual(prompts.count, 2)
        XCTAssertTrue(prompts[1].contains("The error is on line 4"), prompts[1])
        let answer = chat.messages.last?.text ?? ""
        XCTAssertTrue(answer.contains("index.html still has an error on line 4"), answer)
    }

    /// Oliver asked in Work, not Websites: the page came as chat text with nothing to open.
    func testAPageWrittenAsChatTextBecomesADraft() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let page = "<!DOCTYPE html>\n<html><body><h1>Northline</h1></body></html>"
        let chat = LocalChat(transcript: path, generator: LocalFilesModel(["Here it is:\n```html\n\(page)\n```"]))
        chat.send("Make me a page", model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let record = try XCTUnwrap(chat.fileEdits.first)
        XCTAssertEqual(record.proposal.path, "index.html")
        XCTAssertEqual(record.proposal.after, page)
        XCTAssertEqual(record.decision, .pending)
    }

    func testAPastedBrokenPageGetsKeelsOwnFinding() async throws {
        let path = file(); defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let model = LocalFilesModel(["The menu looks wrong."])
        let chat = LocalChat(transcript: path, generator: model)
        chat.send("It doesn't run, can you find the problems\n" + strayBracketPage, model: LocalModel.catalog[0], path: path)
        try await finish(chat)
        let answer = chat.messages.last?.text ?? ""
        XCTAssertTrue(answer.hasPrefix("**Keel checked the page:** there is an extra `}` on line 7"), answer)
        XCTAssertTrue(answer.hasSuffix("The menu looks wrong."), answer)
        let prompts = await model.prompts
        XCTAssertTrue(try XCTUnwrap(prompts.first).contains("extra `}` on line 7"))
        XCTAssertFalse(chat.messages[0].text.contains("Keel checked"), "The user's own message is not changed")
    }

    private func finish(_ chat: LocalChat) async throws {
        for _ in 0..<3000 {
            if !chat.running { XCTAssertNil(chat.error); return }
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.stop(); XCTFail("Chat did not stop")
    }
}

private actor LocalFilesModel: LocalGenerating {
    private var outputs: [String]
    private(set) var prompts = [String]()
    init(_ outputs: [String]) { self.outputs = outputs }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        try Task.checkCancellation()
        prompts.append(prompt)
        guard !outputs.isEmpty else { throw LocalModelError.decode }
        onText(outputs.removeFirst()); return 30
    }
}

/// Keeps every request, so a test sees what the runtime would be given.
private actor RequestRecorder: LocalGenerating {
    private(set) var requests = [LocalGenerationRequest]()
    func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        requests.append(request)
        onText("Hello."); return 2
    }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        throw LocalModelError.decode
    }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        throw LocalModelError.decode
    }
}

/// Records every `LocalGenerationRequest` while returning scripted replies in order.
private actor ScriptedRequestRecorder: LocalGenerating {
    private var outputs: [String]
    private(set) var requests = [LocalGenerationRequest]()
    init(_ outputs: [String]) { self.outputs = outputs }
    func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        requests.append(request)
        guard !outputs.isEmpty else { throw LocalModelError.decode }
        onText(outputs.removeFirst()); return 24
    }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        throw LocalModelError.decode
    }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        throw LocalModelError.decode
    }
}

/// Scripted replies; a reply marked `true` uses the whole token limit it was given,
/// as a real model does when the cap cuts it off.
private actor CapHittingModel: LocalGenerating {
    private var outputs: [(String, Bool)]
    private(set) var requests = [LocalGenerationRequest]()
    /// Reported as read before each pass, as llama.cpp does; 0 reports nothing.
    private let promptTokens: Int
    init(_ outputs: [(String, Bool)], promptTokens: Int = 0) { self.outputs = outputs; self.promptTokens = promptTokens }
    func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                  onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
        requests.append(request)
        guard !outputs.isEmpty else { throw LocalModelError.decode }
        let (text, full) = outputs.removeFirst()
        if promptTokens > 0 { onPrefill(promptTokens, promptTokens) }
        onText(text); return full ? request.limit : 30
    }
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        throw LocalModelError.decode
    }
}
