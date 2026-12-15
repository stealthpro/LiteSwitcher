import XCTest

final class LocalizationTests: XCTestCase {
    private var catalogURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("LiteSwitcher/Localizable.xcstrings")
    }

    func testEveryStringHasEnglishAndRussianValuesWithTheSamePlaceholders() throws {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            throw XCTSkip("Needs the source check-out next to the test bundle")
        }
        let data = try Data(contentsOf: catalogURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        XCTAssertFalse(strings.isEmpty)

        for (key, rawEntry) in strings {
            let entry = try XCTUnwrap(rawEntry as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            let english = try value(for: "en", in: localizations, key: key)
            let russian = try value(for: "ru", in: localizations, key: key)

            XCTAssertEqual(english, key, "the source value should be the key")
            XCTAssertEqual(placeholders(in: english), placeholders(in: key), "en: \(key)")
            XCTAssertEqual(placeholders(in: russian), placeholders(in: key), "ru: \(key)")
            XCTAssertFalse(english.replacingOccurrences(of: "%@", with: "").contains("%"), "en: \(key)")
            XCTAssertFalse(russian.replacingOccurrences(of: "%@", with: "").contains("%"), "ru: \(key)")
            XCTAssertFalse(russian.isEmpty, "ru: \(key)")
        }
    }

    private func value(for language: String, in localizations: [String: Any], key: String) throws -> String {
        let localization = try XCTUnwrap(localizations[language] as? [String: Any], "\(key) [\(language)]")
        let unit = try XCTUnwrap(localization["stringUnit"] as? [String: Any], "\(key) [\(language)]")
        return try XCTUnwrap(unit["value"] as? String, "\(key) [\(language)]")
    }

    private func placeholders(in text: String) -> Int {
        text.components(separatedBy: "%@").count - 1
    }
}
