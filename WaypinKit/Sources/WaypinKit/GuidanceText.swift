import Foundation

/// What the voice says for a guidance line, in each language, as the exact text a clip was made
/// from (docs/plans/turn-by-turn-voice.md 2.2). The words live in `voice.json`, the same file the
/// web app uses (copied from webxr/src/voice.json): numbers written as words (the TTS drops digits),
/// floors as whole phrases, place names as spoken. A place with no spoken name is "your destination",
/// so every route still speaks. ml / ta / hi are drafts until a native speaker has checked them.
public enum GuidanceText {
    public enum Lang: String, CaseIterable, Sendable { case en, ml, ta, hi }

    private struct Table {
        var lines: [String: [String: String]] = [:]
        var metres: [String: [String: String]] = [:]
        var floors: [String: [String: [String: String]]] = [:]
        var names: [String: [String: String]] = [:]
        var destination: [String: String] = [:]
    }

    private static let table: Table = {
        guard let url = Bundle.module.url(forResource: "voice", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Table() }
        var t = Table()
        t.lines = o["lines"] as? [String: [String: String]] ?? [:]
        t.metres = o["metres"] as? [String: [String: String]] ?? [:]
        t.floors = o["floors"] as? [String: [String: [String: String]]] ?? [:]
        t.names = o["names"] as? [String: [String: String]] ?? [:]
        t.destination = o["destination"] as? [String: String] ?? [:]
        return t
    }()

    /// The spoken name of a place, or nil when it has none yet.
    public static func spokenName(_ lang: Lang, _ name: String) -> String? { table.names[lang.rawValue]?[name] }

    /// The words to say for line `key`, or nil when there are none (banner and buzz only).
    public static func speak(_ lang: Lang, key: String, params: SayParams = SayParams()) -> String? {
        guard let template = table.lines[lang.rawValue]?[key] else { return nil }
        var text = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            text += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else { return nil }
            let name = String(rest[rest.index(after: open)..<close])
            let value: String?
            switch name {
            case "m": value = params.m.flatMap { table.metres[lang.rawValue]?[String($0)] }
            case "to", "on": value = params.floor.flatMap { table.floors[lang.rawValue]?[name]?[String($0)] }
            case "name": value = params.name.flatMap { spokenName(lang, $0) } ?? table.destination[lang.rawValue]
            default: value = nil
            }
            guard let value else { return nil }
            text += value
            rest = rest[rest.index(after: close)...]
        }
        text += rest
        return lang == .en ? text.prefix(1).uppercased() + text.dropFirst() : text
    }

    /// Every key the voice has a line for (for tests).
    static var keys: [String] { Array(table.lines["en"]?.keys ?? [:].keys) }
}
