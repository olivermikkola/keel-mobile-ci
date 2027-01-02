import AppIntents
import SwiftUI

/// What Siri, Spotlight, the Shortcuts app, the Action button or a Control
/// Center control asked Keel to open with. Downloaded models run only in the
/// foreground, so these open Keel; `QuickAnswerIntent` is the one that does not.
enum IntentRequest: Equatable {
    case ask(String)
    case newChat
    /// A new chat with the voice conversation on.
    case talk
}

/// Holds the last request until the chat can take it (models listed, no reply
/// running), the same way a tapped scheduled-task notification waits.
@MainActor
final class IntentInbox: ObservableObject {
    static let shared = IntentInbox()
    @Published var pending: IntentRequest?
    /// Set once a `talk` request has its new chat; the chat screen turns voice on.
    @Published var startsTalking = false
    /// Same bound as a scheduled task's prompt.
    static let maxQuestionBytes = 16_384

    func receive(_ request: IntentRequest) { pending = request }

    /// Developer check on a USB-connected phone, where nobody taps the screen:
    /// `pymobiledevice3 developer dvt launch "com.olivermikkola.keelmobile -KeelSelfTestPrompt 'Say hi'"`
    /// asks once, through the same path as Siri's Ask Keel, with the chosen model.
    /// Only a paired developer tool can pass launch arguments, and they are not
    /// saved, so a normal launch never sees one.
    private var selfTestTaken = false
    func takeSelfTestPrompt(_ defaults: UserDefaults = .standard) {
        guard !selfTestTaken else { return }
        selfTestTaken = true
        guard let prompt = defaults.string(forKey: "KeelSelfTestPrompt")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty, prompt.utf8.count <= Self.maxQuestionBytes else { return }
        pending = .ask(prompt)
    }
}

struct AskKeelIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Keel"
    // App Store Connect rejects intent text naming Apple products (ITMS-90626:
    // "cannot contain 'iphone'"), so say "your device".
    static let description = IntentDescription("Opens a new Keel chat with your question. Keel answers on your device.")
    static let openAppWhenRun = true

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Keel?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= IntentInbox.maxQuestionBytes else {
            throw $question.needsValueError("What do you want to ask Keel? Keep it under 16,000 characters.")
        }
        IntentInbox.shared.receive(.ask(text))
        return .result()
    }
}

/// Answers without opening Keel and hands the text to the next step of a
/// shortcut. Uses the system's own on-device model, the only one iOS lets run
/// in the background; nothing is saved to the chats.
struct QuickAnswerIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Answer from Keel"
    static let description = IntentDescription("Answers a question or works on a piece of text without opening Keel, using the model built into your device. The answer can be used in the next action.")
    static let openAppWhenRun = false
    /// The answer may repeat private text from a shortcut, so not on a locked screen.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Keel?")
    var question: String

    struct Failure: Error, CustomLocalizedStringResourceConvertible {
        let message: String
        var localizedStringResource: LocalizedStringResource { .init(String.LocalizationValue(message)) }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        do {
            let answer = try await QuickAnswer.respond(to: question, modelAvailable: AppleModelRunner.isAvailable) { prompt in
                var text = ""
                _ = try await AppleModelRunner.generate(prompt: prompt, limit: QuickAnswer.replyTokens, temperature: 0.6,
                                                        cancellation: InferenceCancellation()) { text += $0 }
                return text
            }
            return .result(value: answer, dialog: IntentDialog("\(answer)"))
        } catch let problem as QuickAnswer.Problem {
            throw Failure(message: problem.message)
        } catch let failure as AppleModelRunner.Failure {
            throw Failure(message: failure.localizedDescription)
        }
    }
}

/// Phrases Siri knows without setup, and the actions Spotlight, the Action
/// button and the Shortcuts app show for Keel.
struct KeelShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskKeelIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"],
                    shortTitle: "Ask Keel", systemImageName: "bubble.left")
        AppShortcut(intent: QuickAnswerIntent(),
                    phrases: ["Get an answer from \(.applicationName)", "Quick answer from \(.applicationName)"],
                    shortTitle: "Quick Answer", systemImageName: "text.bubble")
        AppShortcut(intent: NewKeelChatIntent(),
                    phrases: ["New chat in \(.applicationName)", "Start a \(.applicationName) chat"],
                    shortTitle: "New Chat", systemImageName: "square.and.pencil")
        AppShortcut(intent: TalkToKeelIntent(),
                    phrases: ["Talk to \(.applicationName)", "Talk with \(.applicationName)"],
                    shortTitle: "Talk to Keel", systemImageName: "waveform")
    }
}
