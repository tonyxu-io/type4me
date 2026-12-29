import Foundation
import Type4MeIntelliSenseCore

extension PreferenceFilter {
    /// Stricter than what the keyboard goes by: a file can end up anywhere.
    static func isSensitive(_ text: String) -> Bool {
        IntelliSenseSensitiveTextScanner.containsSensitiveContent(text)
            || patterns.contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
    }

    private static let patterns: [NSRegularExpression] = [
        #"[^\s@＠]+[@＠][^\s@＠]+\.[A-Za-z]{2,}"#,
        #"(?i)://|www\."#,
        // Phone, ID, order and account numbers, in digits or characters.
        #"\d(?:[ -]?\d){6,}"#,
        #"[〇零一二三四五六七八九幺]{7,}"#,
        // A key without the prefix the scanner knows.
        #"(?=[A-Za-z_+/=]*\d)(?=[\d_+/=]*[A-Za-z])[A-Za-z0-9_+/=]{20,}"#,
        #"(?i)(?:密码|口令|password|passcode)\s*(?:是|为|is|[:：=])\s*[A-Za-z0-9]"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
}
