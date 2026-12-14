import XCTest

final class DebugLogTests: XCTestCase {
    func testTheLogCanBeTurnedOnWithoutRelaunching() {
        let name = "com.av85.LiteSwitcherTests.log." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertFalse(DebugLog.isEnabled(in: defaults))
        defaults.set(true, forKey: "debugLog")
        XCTAssertTrue(DebugLog.isEnabled(in: defaults), "the flag is read again for every line")
        defaults.set(false, forKey: "debugLog")
        XCTAssertFalse(DebugLog.isEnabled(in: defaults))
    }
}
