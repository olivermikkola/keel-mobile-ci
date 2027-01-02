import XCTest
@testable import KeelMobile

@MainActor
final class LiveVisualCardChatTests: XCTestCase {
    private func tempTranscript() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("chat.json")
    }

    func testAllFiveCardTypesSavePersistAndBackupWithoutRunningModel() throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: UnusedVisualCardModel())
        let model = LocalModel.catalog[0]

        let prompts = [
            "$184 dinner, 4 people, 20% tip",
            "What is 17 × 23?",
            "what time is it in tokyo",
            "how far is tokyo from paris",
            "plot sin(x) * cos(y)",
            "sunset orange, but darker",
        ]

        for prompt in prompts {
            XCTAssertTrue(chat.send(prompt, model: model, path: path, ready: false), prompt)
            XCTAssertFalse(chat.running, prompt)
            let reply = try XCTUnwrap(chat.messages.last, prompt)
            XCTAssertEqual(reply.role, "assistant", prompt)
            XCTAssertNotNil(reply.visualCard, "Missing visualCard for \(prompt)")
            XCTAssertFalse(reply.text.isEmpty, prompt)
        }

        // Reopen transcript from disk and confirm cards persist.
        let reopened = LocalChat(transcript: path, generator: UnusedVisualCardModel())
        let cards = reopened.messages.compactMap(\.visualCard)
        XCTAssertEqual(cards.count, prompts.count)
        XCTAssertEqual(cards[0].headline, "$55.20")
        XCTAssertEqual(cards[1].headline, "391")

        // Round-trip through ChatBackup.
        let task = SavedTask(title: "Visual cards", messages: reopened.messages)
        let backupFile = try ChatBackup.make(tasks: [task], projects: [], facts: [], instructions: "") { _ in nil }
        let restored = try ChatBackup(backupFile.data)
        XCTAssertEqual(restored.tasks.first?.messages.compactMap(\.visualCard).count, prompts.count)
    }

    func testCardsDoNotInterceptWithAttachmentsRepositoryOrApp() throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: UnusedVisualCardModel())
        let file = Attachment(filename: "notes.txt", mimeType: "text/plain", extractedText: "hello", byteSize: 5)
        XCTAssertNil(chat.liveVisualCard("$184 dinner, 4 people, 20% tip", attachments: [file]))

        XCTAssertTrue(chat.newChat(app: .sheets))
        XCTAssertNil(chat.liveVisualCard("What is 17 × 23?", attachments: []))
    }

    func testLegacyChatMessageWithoutVisualCardDecodes() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000001","role":"assistant","text":"Hello","note":"Saved"}"#
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        XCTAssertEqual(message.text, "Hello")
        XCTAssertNil(message.visualCard)
    }

    func testDateReplyInMultiTurnChatDoesNotTriggerVisualCard() throws {
        let model = LocalModel.catalog[0]
        for input in ["2027-01-01", "2027-01-01?", "2027-01", "555-1234", "2 of 5", "+358401234567"] {
            let path = tempTranscript()
            defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
            let seed = SavedTask(title: "Scheduling", messages: [
                ChatMessage(role: "user", text: "Schedule a check-in"),
                ChatMessage(role: "assistant", text: "What date works for you?"),
            ])
            try SavedTasks(task: seed).write(to: path)
            let chat = LocalChat(transcript: path, generator: UnusedVisualCardModel())
            XCTAssertTrue(chat.send(input, model: model, path: path, ready: false), input)
            let last = try XCTUnwrap(chat.messages.last, input)
            XCTAssertEqual(last.role, "user", "Input \(input) should not have been hijacked")
            XCTAssertEqual(last.waiting, true, input)
        }

        // Control: divide by zero still routes through QuickArithmetic.
        let controlPath = tempTranscript()
        defer { try? FileManager.default.removeItem(at: controlPath.deletingLastPathComponent()) }
        let control = LocalChat(transcript: controlPath, generator: UnusedVisualCardModel())
        XCTAssertTrue(control.send("2 ÷ 0", model: model, path: controlPath, ready: false))
        XCTAssertEqual(control.messages.last?.text, "Cannot divide by zero.")
    }

    func testProjectChatDoesNotHijackExpenseAmounts() throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: UnusedVisualCardModel())
        let project = try XCTUnwrap(chat.createProject(name: "Expenses"))
        XCTAssertEqual(chat.activeProject?.id, project.id)
        XCTAssertNil(chat.liveVisualCard("€100", attachments: []))
        XCTAssertTrue(chat.send("€100", model: LocalModel.catalog[0], path: path, ready: false))
        XCTAssertEqual(chat.messages.last?.role, "user")
        XCTAssertEqual(chat.messages.last?.waiting, true)
    }

    func testVisualCardReplyIsNotRetryable() throws {
        let path = tempTranscript()
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: path, generator: UnusedVisualCardModel())
        XCTAssertTrue(chat.send("plot sin(x)", model: LocalModel.catalog[0], path: path, ready: false))
        XCTAssertNotNil(chat.messages.last?.visualCard)
        XCTAssertNil(chat.retryableReplyID)
    }

    func testBackupRestoreDropsUnrenderableVisualCardWhileKeepingText() throws {
        let badPlot = LiveVisualCard.FunctionPlot(
            expression: "x", is3D: false, domainMin: -4, domainMax: 4, gridSize: 2,
            samples: [], minValue: -4, maxValue: 4
        )
        let badCard = LiveVisualCard(
            kind: .plot(badPlot), answerText: "Plotted y = x.", note: "Plotted on this device",
            headline: "x", subtitle: "2D"
        )
        let message = ChatMessage(role: "assistant", text: "Plotted y = x.", note: "Plotted on this device", visualCard: badCard)
        let task = SavedTask(title: "Plot backup", messages: [message])
        let backupFile = try ChatBackup.make(tasks: [task], projects: [], facts: [], instructions: "") { _ in nil }
        let restored = try ChatBackup(backupFile.data)
        let restoredMessage = try XCTUnwrap(restored.tasks.first?.messages.first)
        XCTAssertNil(restoredMessage.visualCard)
        XCTAssertEqual(restoredMessage.text, "Plotted y = x.")
    }

    func testCorruptCardMissingSamplesPreservesMessageInArchiveAndBackup() throws {
        let goodPlot = try XCTUnwrap(LiveVisualCard.parse("plot x"))
        let goodTask = SavedTask(title: "Good", messages: [
            ChatMessage(role: "assistant", text: "Plot x", note: "Plotted on this device", visualCard: goodPlot)
        ])
        let badTask = SavedTask(title: "MissingSamples", messages: [
            ChatMessage(role: "assistant", text: "Kept reply text", note: "Plotted on this device", visualCard: goodPlot)
        ])
        var archive = SavedTasks(task: goodTask)
        archive.tasks.append(badTask)

        // Mutate the second chat's visualCard JSON to omit the required `samples` field.
        let encoded = try JSONEncoder().encode(archive)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var tasksJSON = try XCTUnwrap(root["tasks"] as? [[String: Any]])
        var messagesJSON = try XCTUnwrap(tasksJSON[1]["messages"] as? [[String: Any]])
        var cardJSON = try XCTUnwrap(messagesJSON[0]["visualCard"] as? [String: Any])
        var kindJSON = try XCTUnwrap(cardJSON["kind"] as? [String: Any])
        var plotWrap = try XCTUnwrap(kindJSON["plot"] as? [String: Any])
        var plotBody = try XCTUnwrap(plotWrap["_0"] as? [String: Any])
        plotBody.removeValue(forKey: "samples")
        plotWrap["_0"] = plotBody
        kindJSON["plot"] = plotWrap
        cardJSON["kind"] = kindJSON
        messagesJSON[0]["visualCard"] = cardJSON
        tasksJSON[1]["messages"] = messagesJSON
        root["tasks"] = tasksJSON
        let mutated = try JSONSerialization.data(withJSONObject: root)

        let loaded = try SavedTasks.load(mutated)
        XCTAssertEqual(loaded.tasks.count, 2)
        XCTAssertEqual(loaded.tasks[1].messages[0].text, "Kept reply text")
        XCTAssertNil(loaded.tasks[1].messages[0].visualCard)

        // Also check ChatBackup restore keeps both chats with 0 unreadable.
        let backupJSON: [String: Any] = [
            "format": ChatBackup.formatName,
            "version": ChatBackup.version,
            "createdAt": 0,
            "tasks": tasksJSON,
            "projects": [],
            "facts": [],
            "instructions": "",
            "photos": [:] as [String: String],
        ]
        let backup = try ChatBackup(try JSONSerialization.data(withJSONObject: backupJSON))
        XCTAssertEqual(backup.tasks.count, 2)
        XCTAssertEqual(backup.unreadable, 0)
    }
}

private actor UnusedVisualCardModel: LocalGenerating {
    func generate(path: String, prompt: String, limit: Int, contextSize: UInt32, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        XCTFail("Visual cards must never wake the language model.")
        throw LocalModelError.decode
    }
}
