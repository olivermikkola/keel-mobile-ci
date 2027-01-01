import UIKit
import XCTest
#if canImport(KeelHarness)
import KeelHarness
#endif
@testable import KeelMobile

final class ChatBackupTests: XCTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 7, count: 500)

    private func photo(_ id: UUID) -> Attachment {
        Attachment(filename: "Photo.jpg", mimeType: "image/jpeg", extractedText: "Photo", byteSize: 504, source: .photo, imageID: id)
    }
    private func task(_ title: String, age: TimeInterval = 0, _ messages: [ChatMessage]? = nil) -> SavedTask {
        var task = SavedTask(title: title, messages: messages ?? [ChatMessage(role: "user", text: title), ChatMessage(role: "assistant", text: "Reply to " + title)])
        task.updatedAt = Date(timeIntervalSince1970: 1_800_000_000 - age)
        return task
    }
    private func backup(_ tasks: [SavedTask], projects: [ChatProject] = [], facts: [String] = [], instructions: String = "",
                        photos: [UUID: Data] = [:]) throws -> ChatBackup {
        try ChatBackup(try ChatBackup.make(tasks: tasks, projects: projects, facts: facts.map { UserMemory.Fact(text: $0) },
                                           instructions: instructions) { photos[$0] }.data)
    }

    func testEverythingComesBackOnAnEmptyPhone() throws {
        let id = UUID()
        let project = try ChatProject(name: "Mökki", instructions: "Vastaa suomeksi.", files: [
            Attachment(filename: "lista.csv", mimeType: "text/csv", extractedText: "asia,määrä\nöljy,2\n", byteSize: 20)])
        var first = task("Pakkauslista Lappiin")
        first.projectID = project.id
        first.messages[0].attachments = [photo(id)]
        let second = task("Allergiat", age: 60)

        let read = try backup([second, first, SavedTask()], projects: [project], facts: ["Allergic to nuts"], instructions: "Be brief.", photos: [id: jpeg])
        let plan = read.plan(tasks: [SavedTask()], projects: [], memory: UserMemory(), instructions: "")

        XCTAssertEqual(plan.tasks.map(\.id), [first.id, second.id], "Newest first, without the empty chat")
        XCTAssertEqual(plan.tasks[0].messages.map(\.text), first.messages.map(\.text))
        XCTAssertEqual(plan.tasks[0].messages[0].attachments, first.messages[0].attachments)
        XCTAssertEqual(plan.tasks[0].projectID, project.id)
        XCTAssertEqual(plan.tasks[0].updatedAt, first.updatedAt)
        XCTAssertEqual(plan.projects, [project])
        XCTAssertEqual(plan.photos, [id: jpeg])
        XCTAssertEqual(plan.memory.facts.map(\.text), ["Allergic to nuts"])
        XCTAssertEqual(plan.instructions, "Be brief.")
        XCTAssertEqual(plan.restored.summary, "Added 2 chats, 1 project, 1 remembered fact, your standing instructions.")
    }

    func testHealthChatsStayOutOfTheFile() throws {
        var health = SavedTask(title: "Slept 7.5 h", messages: [ChatMessage(role: "user", text: "How did I sleep?")], app: .health)
        let id = UUID()
        health.messages[0].attachments = [photo(id)]
        let file = try ChatBackup.make(tasks: [health, task("Trip")], projects: [], facts: [], instructions: "") { _ in jpeg }
        XCTAssertEqual(file.chats, 1)
        XCTAssertEqual(file.healthChatsLeftOut, 1)
        XCTAssertEqual(file.photosLeftOut, 0)
        let text = String(decoding: file.data, as: UTF8.self)
        XCTAssertFalse(text.contains("Slept 7.5 h") || text.contains("How did I sleep?") || text.contains(id.uuidString))
        XCTAssertEqual(try ChatBackup(file.data).tasks.map(\.title), ["Trip"])
        XCTAssertThrowsError(try ChatBackup.make(tasks: [health], projects: [], facts: [], instructions: "") { _ in nil }) {
            XCTAssertEqual($0 as? ChatBackup.Problem, .onlyHealth)
        }
    }

    func testWhatIsAlreadyHereWins() throws {
        var here = task("Trip")
        let read = try backup([here], facts: ["Lives in Turku"], instructions: "Old instructions")
        here.title = "Trip, renamed since"
        let memory = UserMemory(facts: [.init(text: "lives in turku")])
        let plan = read.plan(tasks: [here], projects: [], memory: memory, instructions: "New instructions")
        XCTAssertTrue(plan.tasks.isEmpty)
        XCTAssertEqual(plan.memory, memory)
        XCTAssertNil(plan.instructions)
        XCTAssertEqual(plan.restored.summary, "Nothing new to add. 1 chat was already here and not changed.")
    }

    func testTheChatLimitKeepsTheNewestAndSaysSo() throws {
        let read = try backup([task("Old", age: 500), task("New")])
        let plan = read.plan(tasks: (0..<199).map { task("Here \($0)") }, projects: [], memory: UserMemory(), instructions: "")
        XCTAssertEqual(plan.tasks.map(\.title), ["New"])
        XCTAssertEqual(plan.restored.noRoom, 1)
    }

    func testAPhotoThatIsNotInTheFileDoesNotBreakItsChat() throws {
        let id = UUID()
        var chat = task("What is this?")
        chat.messages[0].attachments = [photo(id)]
        chat.messages[1].image = "../../secret.png"
        let file = try ChatBackup.make(tasks: [chat], projects: [], facts: [], instructions: "") { _ in nil }
        XCTAssertEqual(file.photosLeftOut, 1)
        let restored = try XCTUnwrap(ChatBackup(file.data).tasks.first)
        XCTAssertNil(restored.messages[0].attachments, "Sending in a chat with a missing photo fails")
        XCTAssertTrue(restored.messages[0].text.hasSuffix("(A photo in this message was not in the backup.)"))
        XCTAssertNil(restored.messages[1].image, "A file name from outside is never followed")
    }

    func testABackupBringsNoPermissionsAndNoRunningSteps() throws {
        var chat = task("Connected")
        chat.enabledConnectorIDs = ["mail"]
        chat.messages.append(ChatMessage(role: "tool", text: "partial", note: "Executing…"))
        // Put the connector back into the file, as an edited file could.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: ChatBackup.make(tasks: [chat], projects: [], facts: [], instructions: "") { _ in nil }.data) as? [String: Any])
        var tasks = try XCTUnwrap(object["tasks"] as? [[String: Any]])
        XCTAssertNil(tasks[0]["enabledConnectorIDs"], "Not written either")
        tasks[0]["enabledConnectorIDs"] = ["mail"]
        object["tasks"] = tasks
        let restored = try XCTUnwrap(ChatBackup(JSONSerialization.data(withJSONObject: object)).tasks.first)
        XCTAssertNil(restored.enabledConnectorIDs)
        XCTAssertEqual(restored.messages.last?.note, "Interrupted")
    }

    func testOneDamagedChatDoesNotCostTheOthers() throws {
        let file = try ChatBackup.make(tasks: [task("Good"), task("Bad", age: 5), task("Worse", age: 9)], projects: [], facts: [], instructions: "") { _ in nil }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: file.data) as? [String: Any])
        var tasks = try XCTUnwrap(object["tasks"] as? [[String: Any]])
        tasks[1]["messages"] = "not a list"
        tasks[2]["title"] = String(repeating: "x", count: 81)
        object["tasks"] = tasks
        let read = try ChatBackup(JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(read.tasks.map(\.title), ["Good"])
        XCTAssertEqual(read.unreadable, 2)
    }

    func testOtherFilesAreRefusedInPlainWords() throws {
        func problem(_ text: String) -> ChatBackup.Problem? {
            do { _ = try ChatBackup(Data(text.utf8)); return nil } catch { return error as? ChatBackup.Problem }
        }
        XCTAssertEqual(problem("hello"), .notABackup)
        XCTAssertEqual(problem(#"{"version":2,"tasks":[]}"#), .notABackup)
        XCTAssertEqual(problem(#"{"format":"keel-mobile-backup","version":1}"#), .notABackup)
        XCTAssertEqual(problem(#"{"format":"keel-mobile-backup","version":2}"#), .newer)
        XCTAssertThrowsError(try ChatBackup.make(tasks: [SavedTask()], projects: [], facts: [], instructions: "") { _ in nil }) {
            XCTAssertEqual($0 as? ChatBackup.Problem, .empty)
        }
    }
}

/// The same through the app's own store: files on disk, a second phone, a relaunch.
@MainActor
final class ChatBackupStoreTests: XCTestCase {
    private actor Reply: LocalGenerating {
        func generate(_ request: LocalGenerationRequest, cancellation: InferenceCancellation,
                      onPrefill: @Sendable (Int, Int) -> Void, onText: @Sendable (String) -> Void) async throws -> Int {
            onText("Hei!"); return 2
        }
    }

    func testABackupFromOnePhoneOpensOnAnother() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = LocalChat(transcript: root.appendingPathComponent("old/chat.json"), generator: Reply())
        XCTAssertNotNil(old.createProject(name: "Koti"))
        old.send("Moi", model: LocalModel.catalog[0], path: root)
        for _ in 0..<300 where old.running { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(old.running)
        XCTAssertNil(old.rememberFact("Allergic to nuts"))
        XCTAssertTrue(old.saveCustomInstructions("Vastaa suomeksi."))

        let file = root.appendingPathComponent("backup.json")
        try await old.makeBackup(photoDirectory: root).data.write(to: file)

        let place = root.appendingPathComponent("new/chat.json")
        let new = LocalChat(transcript: place, generator: Reply())
        let open = new.activeTaskID
        let restored = try new.restore(ChatBackup.read(contentsOf: file), photoDirectory: root)
        XCTAssertEqual(restored, ChatBackup.Restored(chats: 1, projects: 1, facts: 1, instructions: true))
        XCTAssertEqual(new.activeTaskID, open, "The open chat stays open")

        let relaunched = LocalChat(transcript: place, generator: Reply())
        XCTAssertFalse(relaunched.storageUnreadable)
        XCTAssertTrue(relaunched.selectTask(old.activeTaskID))
        XCTAssertEqual(relaunched.messages.map(\.text), old.messages.map(\.text))
        XCTAssertEqual(relaunched.activeProject?.name, "Koti")
        XCTAssertEqual(relaunched.memory.facts.map(\.text), ["Allergic to nuts"])
        XCTAssertEqual(relaunched.customInstructions, "Vastaa suomeksi.")

        let again = try relaunched.restore(ChatBackup.read(contentsOf: file), photoDirectory: root)
        XCTAssertEqual(again, ChatBackup.Restored(alreadyHere: 1), "Restoring twice adds nothing twice")
    }

    func testAPhotoIsWrittenBackAndLoads() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (from, to) = (root.appendingPathComponent("a"), root.appendingPathComponent("b"))
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let photo = try PhotoAttachment.make(try XCTUnwrap(picture.jpegData(compressionQuality: 0.9)), directory: from)
        let task = SavedTask(title: "Photo", messages: [ChatMessage(role: "user", text: "What colour?", attachments: [photo])])
        let place = root.appendingPathComponent("old/chat.json")
        try SavedTasks(task: task).write(to: place)
        let data = try await LocalChat(transcript: place, generator: Reply()).makeBackup(photoDirectory: from).data

        let new = LocalChat(transcript: root.appendingPathComponent("new/chat.json"), generator: Reply())
        XCTAssertEqual(try new.restore(ChatBackup(data), photoDirectory: to).chats, 1)
        XCTAssertEqual(try PhotoAttachment.load(photo, directory: to), try PhotoAttachment.load(photo, directory: from))
    }
}
