import XCTest
import SwiftUI
@testable import KeelMobile

@MainActor
final class ForegroundLifecycleTests: XCTestCase {
    override func tearDown() {
        StubProtocol.handler = nil; StubProtocol.responseHeaders = nil
        super.tearDown()
    }

    private func offlineRepository(_ id: RepositoryID) throws -> GitHubRepository {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return try GitHubRepository(repository: id, token: "fixture-token", configuration: configuration)
    }

    func testInactiveOverlayKeepsReplyAndBackgroundStopsBothModes() async throws {
        // This tests lifecycle cancellation, not GitHub availability. Fail repository
        // preparation immediately so both modes reach the scripted streaming model.
        StubProtocol.handler = { _ in (404, Data()) }
        for director in [false, true] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let chat = LocalChat(transcript: file, generator: SuspendedLifecycleModel(), repositoryClient: offlineRepository)
            let snapshot = RepositorySnapshot(repository: try RepositoryID("owner/repo"), branch: "main",
                                              commit: String(repeating: "a", count: 40), tree: String(repeating: "b", count: 40))
            XCTAssertTrue(chat.attach(snapshot))
            XCTAssertTrue(chat.setDirectorMode(director))
            chat.send("Keep my reply", model: LocalModel.catalog[0], path: file)
            XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
            for _ in 0..<500 {
                if chat.messages.last?.text == "Saved partial" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(chat.messages.last?.text, "Saved partial")
            chat.sceneDidChange(.inactive)
            XCTAssertTrue(chat.running, "Control Center must not cancel either mode")
            XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
            chat.sceneDidChange(.active)
            XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
            chat.sceneDidChange(.background)
            XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
            for _ in 0..<500 {
                if !chat.running { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(chat.running, "Director must stop too; there is no background scheduler")
            XCTAssertTrue(chat.error?.contains("stops when you leave") == true)
            let restored = LocalChat(transcript: file)
            XCTAssertFalse(restored.running)
            XCTAssertEqual(restored.messages.last?.text, "Saved partial")
            XCTAssertTrue(restored.messages.last?.note?.contains("partial reply") == true)
        }
        print("Foreground lifecycle proof: real LocalChat cancellation, inactive/active transitions, idle timer restoration, saved partial reply and relaunch in both modes. Scripted model; no device suspension claim.")
    }

    /// iOS 26: the tap that sends a message also asks iOS to let the reply
    /// finish. If iOS agreed, leaving the app moves the model to the CPU
    /// instead of stopping it; if iOS later ends the work, the reply stops.
    func testAReplyIOSAgreedToKeepCarriesOnInTheBackgroundUntilIOSEndsIt() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let session = FakeContinuedWork(); session.isRunning = true
        var kinds: [ContinuedWork.Kind] = []
        var expire: (@MainActor () -> Void)?
        let chat = LocalChat(transcript: file, generator: BackgroundCapableModel(), continuedWork: { kind, _, _, onExpire in
            kinds.append(kind); expire = onExpire
            return session
        })
        chat.send("Keep going", model: LocalModel.catalog[0], path: file)
        for _ in 0..<500 {
            if chat.messages.last?.text == "Saved partial" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(kinds, [.reply])
        chat.sceneDidChange(.background)
        XCTAssertTrue(chat.running, "iOS agreed to keep this reply going")
        XCTAssertTrue(chat.continuingInBackground)
        XCTAssertTrue(chat.inference.placement.wantsCPU, "No graphics processor in the background")
        XCTAssertEqual(session.updates.last?.subtitle.hasPrefix("Background · "), true)
        chat.sceneDidChange(.active)
        XCTAssertTrue(chat.running)
        XCTAssertFalse(chat.inference.placement.wantsCPU)
        XCTAssertFalse(chat.continuingInBackground)
        chat.sceneDidChange(.background)
        expire?()
        for _ in 0..<500 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(chat.running)
        XCTAssertTrue(chat.error?.contains("stops when you leave") == true)
        XCTAssertFalse(chat.inference.placement.wantsCPU)
        XCTAssertEqual(session.finished.last, false)
        XCTAssertEqual(chat.messages.last?.text, "Saved partial")
    }

    /// A runtime that needs the graphics processor still stops, even with iOS's permission.
    func testARuntimeThatCannotLeaveTheGraphicsProcessorStillStops() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let session = FakeContinuedWork(); session.isRunning = true
        let chat = LocalChat(transcript: file, generator: SuspendedLifecycleModel(), continuedWork: { _, _, _, _ in session })
        chat.send("Stop me", model: LocalModel.catalog[0], path: file)
        for _ in 0..<500 {
            if chat.messages.last?.text == "Saved partial" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.sceneDidChange(.background)
        for _ in 0..<500 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(chat.running)
        XCTAssertFalse(chat.inference.placement.wantsCPU)
        XCTAssertEqual(session.finished.last, false)
    }

    /// A stop in the background names which part said no, so a stop on the
    /// iPhone can be told apart: no permission, permission not started yet,
    /// or a runtime that needs the graphics processor.
    func testABackgroundStopSaysWhy() async throws {
        let notStarted = FakeContinuedWork(); notStarted.isRunning = false
        let started = FakeContinuedWork(); started.isRunning = true
        let cases: [(ContinuedWorkSession?, any LocalGenerating, String)] = [
            (nil, BackgroundCapableModel(), "did not accept background time"),
            (notStarted, BackgroundCapableModel(), "had not started background time"),
            (started, SuspendedLifecycleModel(), "only llama.cpp models can carry on"),
        ]
        for (session, model, expected) in cases {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let chat = LocalChat(transcript: file, generator: model, continuedWork: { _, _, _, _ in session })
            chat.send("Why did you stop?", model: LocalModel.catalog[0], path: file)
            for _ in 0..<500 {
                if chat.messages.last?.text == "Saved partial" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            chat.sceneDidChange(.background)
            for _ in 0..<500 {
                if !chat.running { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(chat.running)
            XCTAssertTrue(chat.error?.contains("stops when you leave") == true)
            XCTAssertTrue(chat.error?.contains(expected) == true, chat.error ?? "no error")
        }
    }

    func testCompletionAndExplicitStopRestoreIdleTimer() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let chat = LocalChat(transcript: file, generator: SuspendedLifecycleModel(finish: true))
        chat.send("Reply", model: LocalModel.catalog[0], path: file)
        for _ in 0..<500 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(chat.running)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        let stopped = LocalChat(transcript: file, generator: SuspendedLifecycleModel())
        stopped.send("Stop", model: LocalModel.catalog[0], path: file)
        stopped.stop()
        for _ in 0..<500 {
            if !stopped.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(stopped.running)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    func testRelaunchMarksRequestedAndExecutingAsInterruptedWithoutReplay() throws {
        let snapshot = RepositorySnapshot(repository: try RepositoryID("owner/repo"), branch: "main",
                                          commit: String(repeating: "a", count: 40), tree: String(repeating: "b", count: 40))
        let archive = SavedTasks(task: SavedTask(messages: [
            ChatMessage(role: "assistant", text: "<tool_call>", note: "Requested", isToolCall: true),
            ChatMessage(role: "tool", text: "", note: "Executing…")
        ], repository: snapshot))
        let restored = try SavedTasks.load(JSONEncoder().encode(archive))
        XCTAssertEqual(restored.tasks[0].messages.map(\.note), ["Interrupted", "Interrupted"])
        XCTAssertEqual(restored.tasks[0].messages.last?.text, "Request interrupted; no result was obtained.")
        XCTAssertEqual(restored.tasks[0].status, "Stopped")
    }

    /// iOS 26: once the system has taken a download over, leaving the app
    /// neither starts the 30-second countdown nor cancels it. Ending it from
    /// the system side (the user's Cancel on the Lock Screen) stops it.
    func testDownloadTakenOverByTheSystemKeepsRunningInBackgroundUntilItIsEnded() async throws {
        var graceRequests = 0
        let allowance = BackgroundAllowance(
            begin: { _, _ in graceRequests += 1; return BackgroundAllowance.Token(rawValue: graceRequests) },
            end: { _ in })
        let session = FakeContinuedWork()
        var started: [(kind: ContinuedWork.Kind, title: String)] = []
        var expire: (@MainActor () -> Void)?

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let models = ModelLibrary(directory: directory, defaults: UserDefaults(suiteName: "bg-continued-\(UUID().uuidString)")!,
                                  transferConfiguration: { cfg }, backgroundAllowance: allowance,
                                  continuedWork: { kind, title, _, onExpire in
                                      started.append((kind, title)); expire = onExpire
                                      return session
                                  })

        let requested = expectation(description: "download started")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        StubProtocol.handler = { _ in
            requested.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return (404, Data())
        }
        models.install(LocalModel.catalog[0])
        // Asked for from the tap itself, while the app is in front.
        XCTAssertEqual(started.map(\.kind), [.transfer])
        XCTAssertEqual(started.first?.title, "Downloading \(LocalModel.catalog[0].name)")
        XCTAssertFalse(session.updates.isEmpty)
        await fulfillment(of: [requested], timeout: 2.0)

        // Not yet accepted by iOS: the ordinary countdown still applies.
        models.sceneDidChange(.background)
        XCTAssertEqual(graceRequests, 1)
        models.sceneDidChange(.active)

        // Accepted: leaving the app changes nothing.
        session.isRunning = true
        XCTAssertTrue(models.continuesInBackground)
        models.sceneDidChange(.background)
        XCTAssertEqual(graceRequests, 1)
        XCTAssertFalse(models.isHoldingBackgroundGrace)
        XCTAssertNotNil(models.downloading)

        // The user cancels from the Lock Screen: the download stops and the session is closed.
        expire?()
        gate.signal()
        for _ in 0..<500 {
            if !models.isTransferring { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(models.downloading)
        XCTAssertEqual(session.finished, [false])
        XCTAssertFalse(models.continuesInBackground)
    }

    func testModelDownloadAndPublishHoldThirtySecondBackgroundGraceUntilExpirationOrCompletion() async throws {
        var begun: [(String, @MainActor () -> Void)] = []
        var ended: [BackgroundAllowance.Token] = []
        let allowance = BackgroundAllowance(
            begin: { name, expire in
                let token = BackgroundAllowance.Token(rawValue: begun.count + 1)
                begun.append((name, expire))
                return token
            },
            end: { ended.append($0) }
        )

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults(suiteName: "bg-grace-\(UUID().uuidString)")!
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let models = ModelLibrary(directory: directory, defaults: defaults,
                                  transferConfiguration: { cfg }, backgroundAllowance: allowance)

        let holdExpectation = expectation(description: "download started")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        StubProtocol.handler = { _ in
            holdExpectation.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return (404, Data())
        }
        models.install(LocalModel.catalog[0])
        await fulfillment(of: [holdExpectation], timeout: 2.0)

        models.sceneDidChange(.background)
        XCTAssertTrue(models.isHoldingBackgroundGrace)
        XCTAssertEqual(begun.last?.0, "KeelModelTransfer")

        // When iOS expires the ~30s grace window before completion, the token must be ended cleanly.
        begun.last?.1()
        XCTAssertFalse(models.isHoldingBackgroundGrace)
        XCTAssertEqual(ended.count, 1)

        // Cancel also leaves the library idle without leaking a token.
        models.cancel()
        gate.signal()
        for _ in 0..<500 {
            if !models.isTransferring { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(models.downloading)
        XCTAssertFalse(models.isHoldingBackgroundGrace)

        // Check KeelLiveActivitySnapshot reflects active download state & progress.
        let dummyChat = LocalChat(transcript: directory.appendingPathComponent("chat.json"))
        let snap = KeelLiveActivitySnapshot(kind: .modelDownload, title: "Test", subtitle: "Downloading · 42%",
                                            progress: 0.42, isBackgroundGraceActive: true)
        XCTAssertEqual(snap.continuedProcessingIdentifier, KeelLiveActivitySnapshot.modelTransferTaskIdentifier)
        XCTAssertEqual(snap.compactTrailingText, "42%")
        XCTAssertEqual(KeelLiveActivitySnapshot.parsedPercentage(from: "Importing · 87%").map { Int(($0 * 100).rounded()) }, 87)
        XCTAssertNil(KeelLiveActivitySnapshot.current(models: models, chat: dummyChat))
    }

    func testUtilityModelDownloadProducesLiveSnapshotAndDecideSessionPersists() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults(suiteName: "utility-snap-\(UUID().uuidString)")!
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let models = ModelLibrary(directory: directory, defaults: defaults, transferConfiguration: { cfg })
        let dummyChat = LocalChat(transcript: directory.appendingPathComponent("chat.json"))

        let started = expectation(description: "utility download started")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        StubProtocol.handler = { _ in
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return (404, Data())
        }
        models.install(.decide)
        await fulfillment(of: [started], timeout: 2.0)

        let snap = KeelLiveActivitySnapshot.current(models: models, chat: dummyChat)
        XCTAssertEqual(snap?.kind, .modelDownload)
        XCTAssertEqual(snap?.title, LocalModel.decide.name)

        models.cancel()
        gate.signal()
        for _ in 0..<500 {
            if !models.isTransferring { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        // DecideSession persists documents across sheet close / relaunch and excludes from backup.
        let decideURL = directory.appendingPathComponent("decide-session.json")
        let session = DecideSession(defaults: defaults, storageURL: decideURL)
        session.add(pasted: "Invoice 42: Amount due 50 EUR.")
        XCTAssertEqual(session.documents.count, 1)
        let excluded = try decideURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)

        let restored = DecideSession(defaults: defaults, storageURL: decideURL)
        XCTAssertEqual(restored.documents.count, 1)
        XCTAssertEqual(restored.documents.first?.text, "Invoice 42: Amount due 50 EUR.")
    }

    func testMemoryFailureSurvivesRelaunchAndAnotherModelRetriesOriginalMessage() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let failing = try XCTUnwrap(LocalModel.catalog.first { $0.id == "lfm3" })
        let fallback = try XCTUnwrap(LocalModel.catalog.first { $0.id == "2B" })
        let chat = LocalChat(transcript: file, generator: MemoryLimitedLifecycleModel())
        chat.send("Write a quick note", model: failing, path: file.appendingPathComponent("large"))
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(chat.memoryFailureModelID, failing.id)

        let restored = LocalChat(transcript: file, generator: MemoryLimitedLifecycleModel())
        XCTAssertEqual(restored.memoryFailureModelID, failing.id)
        restored.continueReply(model: fallback, path: file.appendingPathComponent("small"))
        for _ in 0..<500 where restored.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(restored.memoryFailureModelID)
        XCTAssertEqual(restored.messages.filter { $0.role == "user" }.map(\.text), ["Write a quick note"])
        XCTAssertEqual(restored.messages.last?.text, "Here's your note.")
    }

    func testContinueReplyResumesPausedPartialAndEmptyRepliesCleanly() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let model = ResumableLifecycleModel()
        let chat = LocalChat(transcript: file, generator: model)

        // 1. Pause mid-reply after streaming a partial answer.
        chat.send("Explain rockets", model: LocalModel.catalog[0], path: file)
        for _ in 0..<500 {
            if chat.messages.last?.text == "Part one." { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.sceneDidChange(.background)
        for _ in 0..<500 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(chat.canContinueReply)

        // Tap Continue: finishes the reply and clears the paused state.
        await model.setPauseFirst(false)
        chat.sceneDidChange(.active)
        chat.continueReply(model: LocalModel.catalog[0], path: file)
        for _ in 0..<500 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(chat.canContinueReply)
        XCTAssertNil(chat.error)
        // One reply that goes on where it stopped, not a second one.
        XCTAssertEqual(chat.messages.last?.text, "Part one.Part two finished.")
        XCTAssertEqual(chat.messages.filter { $0.role == "user" }.map(\.text), ["Explain rockets"])
        XCTAssertNil(chat.messages.last?.resume)
    }

    func testLowMemoryWarningOnEmptyReplyMarksMemoryFailureWithoutPartialReplyNote() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("chat.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let failing = try XCTUnwrap(LocalModel.catalog.first { $0.id == "lfm3" })
        let fallback = try XCTUnwrap(LocalModel.catalog.first { $0.id == "2B" })
        let chat = LocalChat(transcript: file, generator: HangingBeforeFirstTokenModel())
        chat.send("Answer this", model: failing, path: file.appendingPathComponent("large"))
        for _ in 0..<200 {
            if chat.messages.last?.role == "assistant" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.stop(reason: "Your iPhone is low on memory. Try a smaller model or close other apps.", lowMemory: true)
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertEqual(chat.memoryFailureModelID, failing.id)
        XCTAssertEqual(chat.messages.last?.text, "")
        XCTAssertEqual(chat.messages.last?.note, "Stopped")
        XCTAssertTrue(chat.canContinueReply)

        chat.continueReply(model: fallback, path: file.appendingPathComponent("small"))
        for _ in 0..<500 where chat.running { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(chat.memoryFailureModelID)
        XCTAssertEqual(chat.messages.last?.text, "Recovered on smaller model.")
    }
}

private actor HangingBeforeFirstTokenModel: LocalGenerating {
    func generate(path: String, prompt: String, limit: Int, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        if path.hasSuffix("/large") {
            try await Task.sleep(for: .seconds(30))
            try Task.checkCancellation()
        }
        onText("Recovered on smaller model.")
        return 5
    }
}

private actor MemoryLimitedLifecycleModel: LocalGenerating {
    func generate(path: String, prompt: String, limit: Int, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        if path.hasSuffix("/large") { throw LocalModelError.context }
        onText("Here's your note.")
        return 4
    }
}

private actor ResumableLifecycleModel: LocalGenerating {
    private var pauseFirst = true
    func setPauseFirst(_ value: Bool) { pauseFirst = value }
    func generate(path: String, prompt: String, limit: Int, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        if pauseFirst {
            onText("Part one.")
            try await Task.sleep(for: .seconds(30))
            return 2
        }
        onText("Part two finished.")
        return 3
    }
}

private actor SuspendedLifecycleModel: LocalGenerating {
    let finish: Bool
    init(finish: Bool = false) { self.finish = finish }
    func generate(path: String, prompt: String, limit: Int, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        onText("Saved partial")
        if !finish { try await Task.sleep(for: .seconds(30)) }
        try Task.checkCancellation()
        return 2
    }
}

private actor BackgroundCapableModel: LocalGenerating {
    nonisolated var canContinueInBackground: Bool { true }
    func generate(path: String, prompt: String, limit: Int, cancellation: InferenceCancellation,
                  onText: @Sendable (String) -> Void) async throws -> Int {
        onText("Saved partial")
        try await Task.sleep(for: .seconds(30))
        return 2
    }
}

@MainActor
private final class FakeContinuedWork: ContinuedWorkSession {
    var isRunning = false
    private(set) var updates: [(fraction: Double, subtitle: String)] = []
    private(set) var finished: [Bool] = []
    func update(fraction: Double, subtitle: String) { updates.append((fraction, subtitle)) }
    func finish(success: Bool) { finished.append(success); isRunning = false }
}
