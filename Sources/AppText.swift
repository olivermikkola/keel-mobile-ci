import Foundation

/// The app's language for text that reaches the screen as a String.
///
/// SwiftUI looks up a literal such as `Text("Done")` by itself. It does not
/// look up a String made elsewhere, so those pass through here when shown. The
/// English text is the key, and text with no translation is shown as it is.
/// Text the model reads or a chat saves stays in English: other code compares it.
enum AppText {
    static func local(_ english: String) -> String {
        english.isEmpty ? "" : Bundle.main.localizedString(forKey: english, value: nil, table: nil)
    }
}
