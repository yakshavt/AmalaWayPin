import Foundation

/// The app's screen texts in Malayalam, Tamil and Hindi, kept as data (`ui-strings.json`) so a CMS can
/// feed them later. The key is the English text; English is returned as it is, and any text without a
/// translation shows in English. `{name}`, `{m}`, `{n}` are filled from `params`. The drafts listed in
/// the file's `_drafts` still need a native speaker to check them.
public enum UIStrings {
    private static let table: [String: [String: String]] = {
        guard let url = Bundle.module.url(forResource: "ui-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let s = o["strings"] as? [String: [String: String]] else { return [:] }
        return s
    }()

    public static func t(_ key: String, _ lang: GuidanceText.Lang, _ params: [String: String] = [:]) -> String {
        var text = lang == .en ? key : (table[key]?[lang.rawValue] ?? key)
        for (k, v) in params { text = text.replacingOccurrences(of: "{\(k)}", with: v) }
        return text
    }

    /// Every key with a translation (for tests).
    static var keys: [String] { Array(table.keys) }

    /// A translation exists for this text in this language.
    public static func has(_ key: String, _ lang: GuidanceText.Lang) -> Bool { lang == .en || table[key]?[lang.rawValue] != nil }
}
