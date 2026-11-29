import XCTest
@testable import AppCore

/// The language the app speaks from launch. A saved choice that lost to the OS would leave the user unable to change
/// it; Follow system matching whole tags ("ja-JP" against "ja") would give a Japanese Mac English, and taking only the
/// first language, a Mac with French before Japanese.
final class LanguageTests: XCTestCase {
    func testAChoiceWinsAndFollowSystemTakesTheFirstOSLanguageTheAppHas() {
        XCTAssertEqual(LanguageChoice.english.localization(preferredLanguages: ["ja-JP"]), "en")
        XCTAssertEqual(LanguageChoice.japanese.localization(preferredLanguages: ["en-US"]), "ja")
        XCTAssertEqual(LanguageChoice.followSystem.localization(preferredLanguages: ["ja-JP", "en-US"]), "ja")
        XCTAssertEqual(LanguageChoice.followSystem.localization(preferredLanguages: ["en-GB"]), "en")
        XCTAssertEqual(LanguageChoice.followSystem.localization(preferredLanguages: ["fr-FR"]), "en")
        XCTAssertEqual(LanguageChoice.followSystem.localization(preferredLanguages: ["fr-FR", "ja-JP"]), "ja")
    }
}
