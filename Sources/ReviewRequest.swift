import StoreKit
import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Asks for an App Store rating after a finished reply, when `ReviewPrompt`
/// says the user knows Keel well enough. Counts stay on this device.
struct ReviewRequest: ViewModifier {
    static let key = "keel.reviewPrompt"
    static let writeReview = URL(string: "https://apps.apple.com/app/id6833182988?action=write-review")!

    /// True while asking would interrupt, such as in a voice conversation.
    let paused: Bool
    @EnvironmentObject private var chat: LocalChat
    @Environment(\.requestReview) private var requestReview

    static func load(_ defaults: UserDefaults = .standard) -> ReviewPrompt {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ReviewPrompt.self, from: $0) } ?? ReviewPrompt()
    }

    static func save(_ prompt: ReviewPrompt, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(prompt) { defaults.set(data, forKey: key) }
    }

    func body(content: Content) -> some View {
        content.onChange(of: chat.running) { was, running in
            guard was, !running, !paused, chat.lastReplyFinished else { return }
            var prompt = Self.load()
            prompt.recordReply(at: Date())
            Self.save(prompt)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            guard prompt.shouldAsk(version: version, at: Date()) else { return }
            Task { @MainActor in
                // Let the reply be read first, and never cover the next one.
                try? await Task.sleep(for: .seconds(4))
                guard !chat.running, UIApplication.shared.applicationState == .active else { return }
                var asked = Self.load()
                asked.recordAsk(version: version, at: Date())
                Self.save(asked)
                requestReview()
            }
        }
    }
}
