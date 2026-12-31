import AppIntents

/// The actions behind Keel's Control Center, Lock Screen and Action button
/// controls. iOS opens the app for a control only when the app and the widget
/// extension both contain its intent, so this file is compiled into both. iOS
/// runs `perform` in the app; the widget's copy only names the action.
struct NewKeelChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Keel Chat"
    static let description = IntentDescription("Opens Keel on an empty chat.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !KEEL_WIDGET
        IntentInbox.shared.receive(.newChat)
        #endif
        return .result()
    }
}

struct TalkToKeelIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Keel"
    static let description = IntentDescription("Opens Keel ready for a spoken conversation. Keel listens and answers on your device.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !KEEL_WIDGET
        IntentInbox.shared.receive(.talk)
        #endif
        return .result()
    }
}
