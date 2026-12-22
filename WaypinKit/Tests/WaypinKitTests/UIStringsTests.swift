import XCTest
@testable import WaypinKit

final class UIStringsTests: XCTestCase {
    func testEnglishIsTheKey() {
        XCTAssertEqual(UIStrings.t("Where would you like to go?", .en), "Where would you like to go?")
        XCTAssertEqual(UIStrings.t("Going to {name}…", .en, ["name": "Pharmacy"]), "Going to Pharmacy…")
    }

    func testTranslatedAndFilled() {
        XCTAssertEqual(UIStrings.t("Where would you like to go?", .hi), "आप कहाँ जाना चाहते हैं?")
        XCTAssertEqual(UIStrings.t("Going to {name}…", .ml, ["name": "ഫാർമസി"]), "ഫാർമസി-ലേക്ക് പോകുന്നു…")
        XCTAssertEqual(UIStrings.t("Start now ({n})", .ta, ["n": "3"]), "இப்போது தொடங்கு (3)")
    }

    func testAnUntranslatedTextShowsInEnglish() {
        XCTAssertEqual(UIStrings.t("Some new text", .ml), "Some new text")
    }

    func testTheWebAppsWordsAreUsedWhereItHasThem() {
        XCTAssertEqual(UIStrings.t("Stop Camera", .ta), "கேமராவை நிறுத்து")
        XCTAssertTrue(UIStrings.has("Location Found", .ml))
    }

    func testEveryTextHasAllThreeLanguagesAndTheSamePlaceholders() {
        let placeholder = try! NSRegularExpression(pattern: "\\{[a-z]+\\}")
        func marks(_ s: String) -> [String] {
            placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }.sorted()
        }
        for key in UIStrings.keys {
            for lang in [GuidanceText.Lang.ml, .ta, .hi] {
                XCTAssertTrue(UIStrings.has(key, lang), "\(lang) \(key)")
                XCTAssertEqual(marks(UIStrings.t(key, lang)), marks(key), "placeholders differ in \(lang): \(key)")
            }
        }
        XCTAssertGreaterThan(UIStrings.keys.count, 60)
    }
}
