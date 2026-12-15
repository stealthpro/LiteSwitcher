import XCTest

@MainActor
final class AccessibilityMonitorTests: XCTestCase {
    func testItFollowsThePermissionItReads() {
        var granted = false
        let monitor = AccessibilityMonitor(read: { granted })
        XCTAssertFalse(monitor.isGranted)

        granted = true
        monitor.refresh()
        XCTAssertTrue(monitor.isGranted)

        granted = false
        monitor.refresh()
        XCTAssertFalse(monitor.isGranted)
    }

    func testTheSettingsLinkPointsAtAccessibility() {
        XCTAssertTrue(AccessibilitySettings.url.absoluteString.contains("Privacy_Accessibility"))
    }
}
