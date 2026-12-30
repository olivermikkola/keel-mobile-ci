import BackgroundTasks
import Foundation
import UserNotifications
#if canImport(KeelHarness)
import KeelHarness
#endif

/// The notification about a paired computer. It is made on the phone, from what
/// the phone itself read from the computer: no server is involved.
enum ComputerNotice {
    static let refreshID = "com.olivermikkola.keelmobile.computer"
    static let identifier = "keel.computer"

    /// Asks iOS for a moment to check. iOS picks the time, never sooner than this.
    static func requestCheck() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancelCheck() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshID)
    }

    /// One notification for the computer: a newer one replaces the older.
    static func request(hostName: String, digest: ComputerAwayDigest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = hostName
        content.body = digest.line
        content.sound = .default
        content.userInfo = ["computerThread": digest.threadID]
        return UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }

    static func threadID(identifier: String, userInfo: [AnyHashable: Any]) -> String? {
        guard identifier == Self.identifier else { return nil }
        return userInfo["computerThread"] as? String
    }
}
