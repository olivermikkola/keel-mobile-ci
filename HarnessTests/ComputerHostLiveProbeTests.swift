import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

/// Real sockets, no mocks: the client must turn an actual network failure into the plain hint.
final class ComputerHostLiveProbeTests: XCTestCase {
    private let fp = String(repeating: "a", count: 64)
    private let token = "0123456789abcdef0123"

    func testClosedPortOnRealSocketSaysKeelIsNotAccepting() async throws {
        let client = try ComputerHostClient(urls: ["https://127.0.0.1:1"], fingerprint: fp, token: token, timeoutSeconds: 5)
        do {
            _ = try await client.info()
            XCTFail("expected failure")
        } catch let err as ComputerHostError {
            print("LIVE refused ->", err.errorDescription ?? "")
            XCTAssertEqual(err, .unreachable(ComputerHostReachability.refusedHint))
        }
    }

    func testSilentAddressSaysFirewall() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_LIVE_BLACKHOLE"] == "1" else {
            throw XCTSkip("set KEEL_LIVE_BLACKHOLE=1 to probe a dropped address")
        }
        let client = try ComputerHostClient(urls: ["https://10.255.255.1:11488", "https://10.255.255.2:11488"], fingerprint: fp, token: token, timeoutSeconds: 3)
        let start = Date()
        do {
            _ = try await client.info()
            XCTFail("expected failure")
        } catch let err as ComputerHostError {
            print("LIVE dropped ->", err.errorDescription ?? "", String(format: "(%.1fs for 2 addresses)", Date().timeIntervalSince(start)))
            XCTAssertEqual(err, .unreachable(ComputerHostReachability.firewallHint))
        }
    }

    /// Against a real `keel-desktop-cli host` with a session "live-thread" that
    /// has three waiting edits: change notes.txt, create b.txt, create c.txt.
    /// On Linux the system has to trust the computer's certificate, because
    /// pinning needs Apple's Security framework.
    func testApplySeveralAndUndoOnARealHost() async throws {
        guard let raw = ProcessInfo.processInfo.environment["KEEL_LIVE_PAIRING"] else {
            throw XCTSkip("set KEEL_LIVE_PAIRING to a pairing link")
        }
        let bundle = try ComputerPairingBundle.parse(raw)
        let client = try ComputerHostClient(urls: bundle.urls, fingerprint: bundle.fingerprint, token: bundle.token)
        let info = try await client.info()
        XCTAssertTrue(info.canUndoEdits)
        XCTAssertTrue(info.canApplySeveralEdits)

        let id = "live-thread"
        let thread = try await client.threadDetail(id: id)
        XCTAssertEqual(ComputerActivity.saved(thread.messages).map(\.summary), ["read_file notes.txt"])
        let waiting = ComputerReviews.waiting(thread.staged_edits)
        XCTAssertEqual(ComputerReviews.applyAllConsequence(waiting), "Changes 1 file, creates 2.")

        do {
            _ = try await client.applyEdits(threadID: id, editIDs: [waiting[0].id, "gone"])
            XCTFail("an unknown edit must stop everything")
        } catch let error as ComputerHostError {
            print("LIVE refused ->", error.errorDescription ?? "")
        }
        let reply = try await client.applyEdits(threadID: id, editIDs: waiting.map(\.id))
        XCTAssertEqual(reply.applied, waiting.map(\.id))
        XCTAssertNil(ComputerReviews.applyAllProblem(reply, in: waiting))
        try await client.resolveEdit(threadID: id, editID: waiting[0].id, action: "undo")
        let after = try await client.threadDetail(id: id)
        print("LIVE statuses ->", after.staged_edits.map(\.status))
        XCTAssertEqual(after.staged_edits.map(\.status), ["reverted", "applied", "applied"])
    }
}
