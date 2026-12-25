import Foundation
import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class ConformanceTests: XCTestCase {
    private struct FixtureFile: Decodable {
        let schema_version: Int
        let id: String
        let input: Input
        let expected: Expected

        struct Input: Decodable {
            let chunks: [String]
        }

        struct Expected: Decodable {
            let kind: String
            let text: String?
            let calls: [ExpectedCall]?
            let error_kind: String?
            let tool_name: String?
            let category: String?
            let matched_pattern: String?
        }

        struct ExpectedCall: Decodable {
            let name: String
            let arguments: [String: String]
        }
    }

    private func locateFixturesDir() throws -> URL {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment["KEEL_CONFORMANCE_DIR"], !envDir.isEmpty {
            let base = URL(fileURLWithPath: envDir)
            let sub = base.appendingPathComponent("fixtures")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue {
                return sub
            }
            if fm.fileExists(atPath: base.path, isDirectory: &isDir), isDir.boolValue {
                return base
            }
            XCTFail("KEEL_CONFORMANCE_DIR=\(envDir) does not exist or is not a directory")
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidates = [
            repoRoot.deletingLastPathComponent().appendingPathComponent("keel-arena/conformance/fixtures"),
            URL(fileURLWithPath: fm.currentDirectoryPath)
                .deletingLastPathComponent()
                .appendingPathComponent("keel-arena/conformance/fixtures"),
        ]
        for candidate in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
        }

        #if os(iOS)
        throw XCTSkip("Conformance fixtures run on host via `swift test` with KEEL_CONFORMANCE_DIR")
        #else
        let checked = candidates.map(\.path).joined(separator: ", ")
        XCTFail(
            "Conformance fixtures not found (checked \(checked); " +
            "set KEEL_CONFORMANCE_DIR or clone keel-arena alongside keel-mobile)"
        )
        throw XCTSkip("Missing fixtures")
        #endif
    }

    func testKeelToolCallProtocolConformance() throws {
        let dir = try locateFixturesDir()
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        XCTAssertGreaterThanOrEqual(
            files.count,
            20,
            "Expected at least 20 conformance fixtures in \(dir.path), found \(files.count)"
        )

        let decoder = JSONDecoder()
        var failures: [String] = []

        for file in files {
            let data = try Data(contentsOf: file)
            let fixture = try decoder.decode(FixtureFile.self, from: data)
            XCTAssertEqual(fixture.schema_version, 1, "Unsupported schema_version in \(file.lastPathComponent)")

            let actual = KeelToolProtocol.parseStream(fixture.input.chunks)
            let exp = fixture.expected
            let mismatch: String?

            switch exp.kind {
            case "calls":
                let expText = exp.text ?? ""
                let expCalls = (exp.calls ?? []).map {
                    KeelToolProtocol.ProtocolCall(name: $0.name, arguments: $0.arguments)
                }
                if case .calls(let actualText, let actualCalls) = actual,
                   actualText == expText,
                   actualCalls == expCalls
                {
                    mismatch = nil
                } else {
                    mismatch = "expected calls(text=\(expText), calls=\(expCalls)), got \(actual)"
                }

            case "plain_text":
                let expText = exp.text ?? ""
                if case .plainText(let actualText) = actual, actualText == expText {
                    mismatch = nil
                } else {
                    mismatch = "expected plainText(\(expText)), got \(actual)"
                }

            case "parse_error":
                let expKind = exp.error_kind ?? ""
                if case .parseError(_, let reason) = actual, reason.contains(expKind) {
                    mismatch = nil
                } else {
                    mismatch = "expected parseError containing '\(expKind)', got \(actual)"
                }

            case "veto":
                let expTool = exp.tool_name ?? ""
                let expCat = exp.category ?? ""
                let expPat = exp.matched_pattern
                if case .veto(let actualTool, let actualCat, let actualPat) = actual,
                   actualTool == expTool,
                   actualCat == expCat,
                   (expPat == nil || actualPat.contains(expPat!))
                {
                    mismatch = nil
                } else {
                    mismatch = "expected veto(tool=\(expTool), cat=\(expCat), pat=\(expPat ?? "nil")), got \(actual)"
                }

            default:
                mismatch = "unknown expected.kind=\(exp.kind)"
            }

            if let mismatch {
                failures.append("  - [\(file.lastPathComponent)] \(fixture.id): \(mismatch)")
            }
        }

        XCTAssertTrue(
            failures.isEmpty,
            "Conformance failures (\(failures.count)/\(files.count)):\n\(failures.joined(separator: "\n"))"
        )
    }

    func testToolCallTextHandlesPairedThinkWithToolCallThoughtTagsAndTildeFences() {
        let pairedWithCall =
            "<think>Maybe I could call <tool_call><function=read_file><parameter=path>a.txt</parameter></function></tool_call>, actually no.</think>\nAll set."
        XCTAssertEqual(ToolCallText.visibleReply(pairedWithCall), "All set.")
        XCTAssertEqual(ToolCallText.cleanReply(pairedWithCall).text, "All set.")

        let thoughtLeak = "Checking options...\n</thought>\nFinal answer."
        XCTAssertEqual(ToolCallText.visibleReply(thoughtLeak), "Final answer.")

        let tildeFenced =
            "Example:\n~~~\n<tool_call><function=read_file><parameter=path>README.md</parameter></function></tool_call>\n~~~"
        let (cleaned, removed) = ToolCallText.cleanReply(tildeFenced)
        XCTAssertFalse(removed)
        XCTAssertEqual(cleaned, tildeFenced)
    }

    func testThoughtTagHygieneAcrossHarnessHelpers() throws {
        XCTAssertEqual(ToolCallText.afterThink("plan</thought>Ready."), "Ready.")
        let normalized = ToolCallText.normalize(
            "checking files</thought>\n<tool_call><function=list_files></function></tool_call>"
        )
        XCTAssertTrue(normalized.repaired)
        XCTAssertEqual(normalized.text, "<tool_call><function=list_files></function></tool_call>")

        XCTAssertEqual(ChatTitle.parse("reasoning</thought>Morning Coffee Plan"), "Morning Coffee Plan")
        XCTAssertNil(ChatTitle.parse("<thought>still reasoning without closing"))

        XCTAssertEqual(
            StepNote.narration("<thought>internal</thought>Checking your notes.<tool_call><function=list_files></function></tool_call>"),
            "Checking your notes."
        )
        XCTAssertEqual(
            StepNote.narration("Checking weather.</parameter></function></tool_call>"),
            "Checking weather."
        )
        XCTAssertEqual(
            SpeechText.spoken(from: "<thought>secret plan</thought>Hello from Keel."),
            "Hello from Keel."
        )
        XCTAssertEqual(
            SpeechText.spoken(from: "leaked reasoning</thought>Spoken reply."),
            "Spoken reply."
        )

        let slides = try CarouselScript.parse(
            "<thought>drafting</thought>\n1. Cover Title | Short subtitle\n2. First Stop | Nice view\n3. Save This | Share later",
            photoCount: 1
        )
        XCTAssertEqual(slides.count, 3)
        XCTAssertEqual(slides[0].headline, "Cover Title")

        let videoLines = try VideoScript.parse(
            "planning</thought>\n1. Welcome to Porvoo. | PORVOO",
            photoCount: 1
        )
        XCTAssertEqual(videoLines.count, 1)
        XCTAssertEqual(videoLines[0].narration, "Welcome to Porvoo.")
    }
}
