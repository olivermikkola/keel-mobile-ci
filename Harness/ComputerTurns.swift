import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which requests may be sent to another paired address after a network error.
/// GETs are safe to repeat. A POST is only safe when the host dedupes it with a
/// request id, or when the failure proves the request never reached the host
/// (connection refused, no network, TLS failure before HTTP).
public enum ComputerRequestPolicy {
    public static func mayTryNextBase(
        method: String,
        idempotent: Bool,
        errorCode: URLError.Code
    ) -> Bool {
        if method.uppercased() == "GET" || idempotent { return true }
        switch errorCode {
        case .cannotConnectToHost,
             .cannotFindHost,
             .dnsLookupFailed,
             .notConnectedToInternet,
             .secureConnectionFailed,
             .serverCertificateUntrusted,
             .serverCertificateHasBadDate,
             .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot:
            return true
        default:
            // A timeout or lost connection may happen after the host accepted
            // the request: repeating it could create a second thread, schedule
            // or message.
            return false
        }
    }
}

/// Turn/status and stream rules used by the paired-computer chat store.
public enum ComputerTurnStatus {
    public static func isActive(_ status: String) -> Bool {
        status == "running" || status == "waiting_approval"
    }

    public static func isTerminal(_ status: String) -> Bool {
        status == "done" || status == "error" || status == "idle"
    }

    /// The phase shown to the person. The host's transient "running" phase is
    /// the normal state, so it is not a banner.
    public static func visiblePhase(_ phase: String?) -> String? {
        guard let phase, !phase.isEmpty, phase != "running" else { return nil }
        return phase
    }

    public static func statusLine(
        phase: String?,
        reconnecting: Bool,
        sending: Bool,
        hostName: String,
        modelName: String
    ) -> String? {
        if reconnecting { return "Reconnecting to \(hostName)…" }
        if sending { return "Sending to \(hostName)…" }
        if visiblePhase(phase) == "starting_model" {
            return "Starting \(modelName) on \(hostName)…"
        }
        return nil
    }
}

public enum ComputerStreamRule {
    public static func frameTurnID(_ data: String) -> String? {
        guard let raw = data.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { return nil }
        return object["turn_id"] as? String
    }

    /// Frames from a different turn are ignored. Older hosts do not stamp the
    /// turn id on every frame, so a missing id is still accepted.
    public static func accepts(frameTurnID: String?, expectedTurnID: String?) -> Bool {
        guard let expectedTurnID, let frameTurnID else { return true }
        return expectedTurnID == frameTurnID
    }

    public static func nextCursor(current: UInt64, frameSeq: UInt64) -> UInt64 {
        max(current, frameSeq)
    }

    /// Backoff for stream reconnects: 0.5s, 1s, 2s, 4s, then 5s.
    public static func backoffSeconds(attempt: Int) -> Double {
        let clamped = max(1, min(attempt, 5))
        return min(5.0, 0.5 * pow(2.0, Double(clamped - 1)))
    }

    public static let maxReconnectAttempts = 6

    public static func shouldStopRetrying(_ error: Error) -> Bool {
        guard let hostError = error as? ComputerHostError else { return false }
        switch hostError {
        case .unauthorized:
            return true
        case .http(let code, _):
            return code == 401 || code == 403 || code == 404
        case .invalidPairingLink:
            return true
        case .notPaired, .unreachable, .invalidResponse:
            return false
        }
    }
}
