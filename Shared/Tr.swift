import Foundation
import WaypinKit

/// The text in the language the visitor chose (ui-strings.json; English is the key and the fallback).
/// Screens that call this rebuild when the language changes (RootView uses the language as the screen's id).
func tr(_ key: String, _ params: [String: String] = [:]) -> String {
    let raw = UserDefaults.standard.string(forKey: "language") ?? AppLanguage.english.rawValue
    return UIStrings.t(key, (AppLanguage(rawValue: raw) ?? .english).guidanceLang, params)
}
