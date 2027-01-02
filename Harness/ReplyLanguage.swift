import Foundation

/// Guides the model's reply language in every chat, globally and without
/// hardcoding behaviour for one language.
///
/// Stored in `UserDefaults` under `storageKey`:
/// - `""` (`matchMessage`, default): reply in the language of the user's
///   message, falling back to the user's preferred/app language when a short
///   prompt is ambiguous.
/// - `"app"` (`appLanguage`): always reply in the app's current language.
/// - any ISO language code (e.g. `"de"`, `"fr"`, `"es"`, `"fi"`, `"en"`):
///   always reply in that language.
public enum ReplyLanguage {
    public static let storageKey = "keel.replyLanguage"
    public static let matchMessage = ""
    public static let appLanguage = "app"

    public struct Option: Equatable, Identifiable, Sendable {
        public let code: String
        public let englishName: String
        public let nativeName: String
        public var id: String { code }

        public init(code: String, englishName: String, nativeName: String) {
            self.code = code
            self.englishName = englishName
            self.nativeName = nativeName
        }
    }

    /// Languages shown directly in the picker. Any other app/device language
    /// still resolves dynamically through `Locale`.
    public static let options: [Option] = [
        Option(code: "en", englishName: "English", nativeName: "English"),
        Option(code: "de", englishName: "German", nativeName: "Deutsch"),
        Option(code: "es", englishName: "Spanish", nativeName: "Español"),
        Option(code: "fr", englishName: "French", nativeName: "Français"),
        Option(code: "fi", englishName: "Finnish", nativeName: "Suomi"),
        Option(code: "it", englishName: "Italian", nativeName: "Italiano"),
        Option(code: "pt", englishName: "Portuguese", nativeName: "Português"),
        Option(code: "nl", englishName: "Dutch", nativeName: "Nederlands"),
        Option(code: "sv", englishName: "Swedish", nativeName: "Svenska"),
        Option(code: "pl", englishName: "Polish", nativeName: "Polski"),
        Option(code: "ja", englishName: "Japanese", nativeName: "日本語"),
        Option(code: "ko", englishName: "Korean", nativeName: "한국어"),
        Option(code: "zh", englishName: "Chinese", nativeName: "中文"),
    ]

    /// Extracts a 2- or 3-letter lowercase primary language code (e.g. `"de-DE"` -> `"de"`).
    public static func baseCode(from identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        let normalized = trimmed.replacingOccurrences(of: "_", with: "-")
        let first = normalized.split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        guard (2...3).contains(first.count),
              first.unicodeScalars.allSatisfy({ $0.value >= 97 && $0.value <= 122 }) else {
            return ""
        }
        return first
    }

    /// Normalizes a stored or user-supplied setting value.
    public static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return matchMessage }
        if trimmed == appLanguage { return appLanguage }
        let code = baseCode(from: trimmed)
        guard !code.isEmpty, englishName(for: code) != nil else { return matchMessage }
        return code
    }

    /// English name used in the system prompt so small models understand it reliably.
    public static func englishName(for identifier: String) -> String? {
        let code = baseCode(from: identifier)
        guard !code.isEmpty else { return nil }
        if let option = options.first(where: { $0.code == code }) {
            return option.englishName
        }
        guard let localized = Locale(identifier: "en").localizedString(forLanguageCode: code)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !localized.isEmpty,
              localized.lowercased() != code else {
            return nil
        }
        return localized
    }

    /// Display name for the app's current language row in Customize.
    public static func displayName(for identifier: String, in locale: Locale = .current) -> String {
        let code = baseCode(from: identifier)
        guard !code.isEmpty else { return "English" }
        if let localized = locale.localizedString(forLanguageCode: code)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !localized.isEmpty,
           localized.lowercased() != code {
            return localized.prefix(1).uppercased() + localized.dropFirst()
        }
        return options.first(where: { $0.code == code })?.nativeName ?? code.uppercased()
    }

    /// One-line system-prompt instruction for the chosen setting.
    public static func instruction(
        setting: String,
        appLanguageCode: String?,
        preferredLanguageCode: String? = nil
    ) -> String {
        let normalized = normalize(setting)
        let appName = appLanguageCode.flatMap(englishName(for:))
        let preferredName = preferredLanguageCode.flatMap(englishName(for:))
        switch normalized {
        case matchMessage:
            if let fallback = preferredName ?? appName {
                return "Reply in the same language as the user's message. If the language is unclear, reply in \(fallback)."
            }
            return "Reply in the same language as the user's message."
        case appLanguage:
            if let target = appName ?? preferredName {
                return "Always reply in \(target)."
            }
            return "Reply in the same language as the user's message."
        default:
            if let target = englishName(for: normalized) {
                return "Always reply in \(target)."
            }
            return "Reply in the same language as the user's message."
        }
    }

    /// Appends a non-empty language instruction to the system prompt (before
    /// user standing instructions so explicit user overrides still win).
    public static func apply(instruction: String, to systemPrompt: String) -> String {
        let clean = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return systemPrompt }
        return systemPrompt + "\n\n" + clean
    }
}
