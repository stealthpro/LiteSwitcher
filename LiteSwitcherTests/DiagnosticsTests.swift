import XCTest

final class DiagnosticsTests: XCTestCase {
    private let logURL = URL(fileURLWithPath: "/tmp/LiteSwitcher.log")

    func testItNamesTheInstallationAndTheMissingPermission() {
        let text = Diagnostics.summary(
            appVersion: "1.3.8",
            macOSVersion: "Version 15.0",
            accessibilityGranted: false,
            debugLogEnabled: true,
            logURL: logURL,
            log: nil
        )
        XCTAssertTrue(text.contains("LiteSwitcher 1.3.8"))
        XCTAssertTrue(text.contains("Accessibility: missing"))
        XCTAssertTrue(text.contains("Debug log: on (/tmp/LiteSwitcher.log)"))
        XCTAssertTrue(text.contains("No log file yet."))
    }

    func testAGrantedPermissionAndAnEmptyLogAreSaidSo() {
        let text = Diagnostics.summary(
            appVersion: "1.3.8",
            macOSVersion: "Version 15.0",
            accessibilityGranted: true,
            debugLogEnabled: false,
            logURL: logURL,
            log: Data()
        )
        XCTAssertTrue(text.contains("Accessibility: granted"))
        XCTAssertTrue(text.contains("Debug log: off"))
        XCTAssertTrue(text.contains("No log file yet."))
    }

    func testALongLogIsCutToItsEnd() throws {
        let log = Data(String(repeating: "a", count: Diagnostics.logTailLimit + 10).utf8)
        let text = Diagnostics.summary(
            appVersion: "1.3.8",
            macOSVersion: "Version 15.0",
            accessibilityGranted: true,
            debugLogEnabled: true,
            logURL: logURL,
            log: log
        )
        let marker = "--- Log (last 64 KB) ---\n"
        let tail = try XCTUnwrap(text.components(separatedBy: marker).last)
        XCTAssertEqual(tail.utf8.count, Diagnostics.logTailLimit)
        XCTAssertTrue(tail.allSatisfy { $0 == "a" })
    }
}
