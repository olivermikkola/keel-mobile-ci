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
}
