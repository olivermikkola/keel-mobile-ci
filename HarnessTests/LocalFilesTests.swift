import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class LocalFilesTests: XCTestCase {
    private func call(_ name: String, _ parameters: [(String, String)]) throws -> DirectorCall {
        let body = parameters.map { "<parameter=\($0.0)>\n\($0.1)\n</parameter>" }.joined(separator: "\n")
        return try XCTUnwrap(DirectorCall.parse("<tool_call>\n<function=\(name)>\n\(body)\n</function>\n</tool_call>"))
    }

    func testFilesAreAttachmentsThenAppliedChanges() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "a", operations: [])
        XCTAssertEqual(workspace.identity, LocalFiles.identity)
        XCTAssertFalse(workspace.directoryExists("site"))

        // An applied change to an attached file wins over the attachment.
        let operations = LocalFiles.operations(attachments: [(path: "notes.txt", text: "draft\n")],
                                               changes: [.write(path: "notes.txt", text: "final\n"),
                                                         .write(path: "site/index.html", text: "<h1>Hi</h1>\n")])
        try LocalFiles.prepare(workspace, key: "b", operations: operations)
        XCTAssertEqual(try workspace.read("notes.txt").text, "final\n")
        XCTAssertEqual(try workspace.read("site/index.html").text, "<h1>Hi</h1>\n")
        let listing = try WorkspaceTools(workspace: workspace).execute(try call("list_files", [("path", ".")]).readCall()).text
        XCTAssertTrue(listing.contains("notes.txt") && listing.contains("site"), listing)
    }

    func testReplacesARepositoryWorkspace() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try workspace.setBase(.init(repository: "owner/repo", commit: String(repeating: "a", count: 40), tree: String(repeating: "b", count: 40)),
                              entries: [.init(path: "README.md", mode: "100644", type: "blob", sha: String(repeating: "c", count: 40), size: 3)])
        try LocalFiles.prepare(workspace, key: "x", operations: [.write(path: "a.txt", text: "a\n")])
        XCTAssertEqual(workspace.identity, LocalFiles.identity)
        XCTAssertThrowsError(try workspace.read("README.md"))
        XCTAssertEqual(try workspace.read("a.txt").text, "a\n")
    }

    func testNewFileMayStartAFolderOnlyWhenAllowed() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "a", operations: [])
        let create = try call("create_file", [("path", "site/index.html"), ("new_text", "<h1>Hi</h1>")])
        XCTAssertThrowsError(try EditPlanner.plan(create, workspace: workspace)) {
            XCTAssertEqual($0 as? EditPlanError, .missingFolder)
        }
        let planned = try EditPlanner.plan(create, workspace: workspace, newFolders: true)
        XCTAssertEqual(planned.kind, .create)
        XCTAssertEqual(planned.after, "<h1>Hi</h1>\n")
        let scripted = try EditPlanner.planChanges([(path: "data/out.csv", after: "a,b\n")], workspace: workspace, newFolders: true)
        XCTAssertEqual(scripted.map(\.path), ["data/out.csv"])
        XCTAssertThrowsError(try EditPlanner.planChanges([(path: "data/out.csv", after: "a,b\n")], workspace: workspace))
    }

    func testStillAppliesOnlyToTheContentItWasMadeAgainst() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "a", operations: [.write(path: "a.txt", text: "one\n")])
        XCTAssertTrue(LocalFiles.stillApplies(.create, path: "b.txt", destinationPath: nil, before: "", in: workspace))
        XCTAssertFalse(LocalFiles.stillApplies(.create, path: "a.txt", destinationPath: nil, before: "", in: workspace))
        XCTAssertTrue(LocalFiles.stillApplies(.replace, path: "a.txt", destinationPath: nil, before: "one\n", in: workspace))
        XCTAssertFalse(LocalFiles.stillApplies(.replace, path: "a.txt", destinationPath: nil, before: "two\n", in: workspace))
        XCTAssertFalse(LocalFiles.stillApplies(.delete, path: "gone.txt", destinationPath: nil, before: "", in: workspace))
        XCTAssertTrue(LocalFiles.stillApplies(.rename, path: "a.txt", destinationPath: "c.txt", before: "one\n", in: workspace))
        XCTAssertFalse(LocalFiles.stillApplies(.rename, path: "a.txt", destinationPath: "a.txt", before: "one\n", in: workspace))
    }

    func testLocalPromptIsStableAndSpeaksAboutTheChatsFiles() throws {
        let prompt = AgentPrompt.local()
        XCTAssertEqual(prompt, AgentPrompt.local(), "The prompt must not change between turns, or prefill is redone")
        XCTAssertFalse(prompt.contains("repository"), prompt)
        XCTAssertTrue(prompt.contains("Folders are created as needed."))
        for name in ["search_repo", "read_file", "propose_edit", "create_file", "run_sql", "run_js", ShellTool.name] {
            XCTAssertTrue(prompt.contains("\"name\":\"\(name)\""), name)
        }
        for name in ShellTool.replaces {
            XCTAssertFalse(prompt.contains("\"name\":\"\(name)\""), "\(name) is covered by shell")
        }
        XCTAssertTrue(prompt.contains("shell ls shows them."))
        // Every tool line is still valid JSON after the wording changes.
        let tools = prompt.components(separatedBy: "<tools>\n")[1].components(separatedBy: "\n</tools>")[0]
        for line in tools.split(separator: "\n") {
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(line.utf8)), String(line))
        }
    }

    func testANewFileMayHoldAWholePageButAnEditStaysSmall() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "none", operations: [])
        func create(_ size: Int) throws -> PlannedEdit {
            let call = try XCTUnwrap(DirectorCall.parse("<tool_call>\n<function=create_file>\n<parameter=path>index.html</parameter>\n<parameter=new_text>\(String(repeating: "a", count: size))</parameter>\n</function>\n</tool_call>"))
            return try EditPlanner.plan(call, workspace: workspace, newFolders: true)
        }
        // Bonsai 9B's café page in the Websites eval was about 5 KB.
        XCTAssertEqual(try create(10_000).after.utf8.count, 10_001)
        // Bonsai 4B's coffee roastery site was 24-27 KB (2026-12-25).
        XCTAssertEqual(try create(27_000).after.utf8.count, 27_001)
        XCTAssertThrowsError(try create(33_000)) { XCTAssertEqual($0 as? EditPlanError, .newFileSize) }
    }

    func testALeadingSlashOnABareNameMeansTheTopOfTheChatsFiles() throws {
        let workspace = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(workspace, key: "none", operations: [])
        let page = try call("create_file", [("path", "/index.html"), ("new_text", "<h1>Hi</h1>")])
        XCTAssertEqual(try EditPlanner.plan(page, workspace: workspace, newFolders: true).path, "index.html")
        // A repository's layout is not guessed, and other absolute paths stay refused.
        XCTAssertThrowsError(try EditPlanner.plan(page, workspace: workspace))
        for path in ["/etc/passwd", "//index.html", "/..", "/"] {
            let bad = try call("create_file", [("path", path), ("new_text", "x")])
            XCTAssertThrowsError(try EditPlanner.plan(bad, workspace: workspace, newFolders: true), path)
        }
    }

    func testLocalCreateFileRewritesExistingFileAsReplaceWhileRepoKeepsOccupied() throws {
        let local = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(local, key: "a", operations: [.write(path: "index.html", text: "<h1>Old</h1>\n")])
        let rewrite = try call("create_file", [("path", "index.html"), ("new_text", String(repeating: "x", count: 6_000))])
        let planned = try EditPlanner.plan(rewrite, workspace: local, newFolders: true)
        XCTAssertEqual(planned.kind, .replace)
        XCTAssertEqual(planned.before, "<h1>Old</h1>\n")
        XCTAssertEqual(planned.after.utf8.count, 6_001)

        // Repository mode (newFolders: false) must still reject create_file on an existing path.
        XCTAssertThrowsError(try EditPlanner.plan(rewrite, workspace: local, newFolders: false)) {
            XCTAssertEqual($0 as? EditPlanError, .occupied)
        }
    }

    func testLocalCreateFileCanPopulateAnExistingEmptyFile() throws {
        let local = try TaskWorkspace(path: ":memory:")
        try LocalFiles.prepare(local, key: "empty", operations: [.write(path: "notes.md", text: "")])
        let fill = try call("create_file", [("path", "notes.md"), ("new_text", "# Hello")])
        let planned = try EditPlanner.plan(fill, workspace: local, newFolders: true)
        XCTAssertEqual(planned.kind, .replace)
        XCTAssertEqual(planned.before, "")
        XCTAssertEqual(planned.after, "# Hello\n")

        let unchanged = try call("create_file", [("path", "notes.md"), ("new_text", "")])
        XCTAssertThrowsError(try EditPlanner.plan(unchanged, workspace: local, newFolders: true)) {
            XCTAssertEqual($0 as? EditPlanError, .unchanged)
        }
    }
}
