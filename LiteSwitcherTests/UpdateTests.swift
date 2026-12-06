import XCTest

@MainActor
final class UpdateTests: XCTestCase {
    // MARK: - Versions

    func testParsesADottedVersion() {
        let version = AppVersion("1.2.3")
        XCTAssertEqual(version?.components, [1, 2, 3])
        XCTAssertEqual(version?.description, "1.2.3")
        XCTAssertEqual(version?.isPrerelease, false)
    }

    func testAcceptsTheReleaseTagPrefix() {
        XCTAssertEqual(AppVersion("v1.2.3"), AppVersion("1.2.3"))
        XCTAssertEqual(AppVersion("V1.2.3"), AppVersion("1.2.3"))
        XCTAssertEqual(AppVersion(" 1.2.3 "), AppVersion("1.2.3"))
    }

    func testTrailingZeroesDoNotMakeADifferentVersion() {
        XCTAssertEqual(AppVersion("1.2"), AppVersion("1.2.0"))
        XCTAssertFalse(AppVersion("1.2")! < AppVersion("1.2.0")!)
        XCTAssertFalse(AppVersion("1.2.0")! < AppVersion("1.2")!)
    }

    func testComparesNumberByNumberNotAsText() {
        XCTAssertLessThan(AppVersion("1.2.9")!, AppVersion("1.2.10")!)
        XCTAssertLessThan(AppVersion("1.2.3")!, AppVersion("1.3.0")!)
        XCTAssertLessThan(AppVersion("1.9.9")!, AppVersion("2.0")!)
        XCTAssertGreaterThan(AppVersion("1.10")!, AppVersion("1.9")!)
    }

    func testAPreReleaseIsOlderThanTheRelease() {
        XCTAssertLessThan(AppVersion("1.3.0-beta")!, AppVersion("1.3.0")!)
        XCTAssertGreaterThan(AppVersion("1.3.1-beta")!, AppVersion("1.3.0")!)
        XCTAssertTrue(AppVersion("1.3.0-beta")!.isPrerelease)
    }

    func testTextThatIsNotAVersionIsRejected() {
        for text in ["", "v", "abc", "1..2", "1.2b", "1.2.3.4x", "-1"] {
            XCTAssertNil(AppVersion(text), "\(text.debugDescription) should not parse")
        }
    }

    // MARK: - Deciding whether to offer a release

    private func release(
        tag: String = "v1.3.0",
        body: String? = "Release notes",
        draft: Bool = false,
        prerelease: Bool = false,
        assets: [GitHubRelease.Asset] = [
            .init(
                name: UpdateChecker.assetName,
                browserDownloadURL: URL(string: "https://example.com/LiteSwitcher.dmg")!
            ),
        ]
    ) -> GitHubRelease {
        GitHubRelease(
            tagName: tag,
            body: body,
            htmlURL: URL(string: "https://github.com/stealthpro/LiteSwitcher/releases/tag/\(tag)")!,
            draft: draft,
            prerelease: prerelease,
            assets: assets
        )
    }

    private func offer(_ result: UpdateCheckResult) -> AvailableUpdate? {
        guard case .available(let update) = result else { return nil }
        return update
    }

    func testANewerReleaseIsOffered() {
        let update = offer(UpdateChecker.outcome(for: release(), currentVersion: AppVersion("1.2.2")!))
        XCTAssertEqual(update?.version, AppVersion("1.3.0"))
        XCTAssertEqual(update?.tag, "v1.3.0")
        XCTAssertEqual(update?.notes, "Release notes")
        XCTAssertEqual(update?.downloadURL.absoluteString, "https://example.com/LiteSwitcher.dmg")
        XCTAssertEqual(update?.pageURL.absoluteString, "https://github.com/stealthpro/LiteSwitcher/releases/tag/v1.3.0")
    }

    func testTheSameOrAnOlderReleaseIsNotOffered() {
        for tag in ["v1.2.2", "v1.2.1", "v1.0"] {
            XCTAssertEqual(
                UpdateChecker.outcome(for: release(tag: tag), currentVersion: AppVersion("1.2.2")!),
                .upToDate,
                "\(tag) is not newer than the running app"
            )
        }
    }

    func testDraftsAndPreReleasesAreNeverOffered() {
        let current = AppVersion("1.2.2")!
        XCTAssertEqual(UpdateChecker.outcome(for: release(draft: true), currentVersion: current), .upToDate)
        XCTAssertEqual(UpdateChecker.outcome(for: release(prerelease: true), currentVersion: current), .upToDate)
    }

    func testAReleaseWithoutADiskImageFails() {
        let result = UpdateChecker.outcome(
            for: release(assets: [.init(name: "Source.zip", browserDownloadURL: URL(string: "https://example.com/s.zip")!)]),
            currentVersion: AppVersion("1.2.2")!
        )
        guard case .failed(let message) = result else { return XCTFail("expected a failure, got \(result)") }
        XCTAssertTrue(message.contains(UpdateChecker.assetName))
    }

    func testATagThatIsNotAVersionFails() {
        let result = UpdateChecker.outcome(for: release(tag: "latest"), currentVersion: AppVersion("1.2.2")!)
        guard case .failed = result else { return XCTFail("expected a failure, got \(result)") }
    }

    func testReadsTheReleaseJSON() throws {
        let json = """
        {
          "tag_name": "v1.3.0",
          "body": "Fixes and updates",
          "html_url": "https://github.com/stealthpro/LiteSwitcher/releases/tag/v1.3.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {"name": "LiteSwitcher.dmg", "browser_download_url": "https://github.com/stealthpro/LiteSwitcher/releases/download/v1.3.0/LiteSwitcher.dmg"}
          ]
        }
        """
        let decoded = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.tagName, "v1.3.0")
        XCTAssertEqual(decoded.body, "Fixes and updates")
        XCTAssertEqual(decoded.assets.first?.name, "LiteSwitcher.dmg")

        let update = offer(UpdateChecker.outcome(for: decoded, currentVersion: AppVersion("1.2.2")!))
        XCTAssertEqual(update?.version, AppVersion("1.3.0"))
    }

    func testAReleaseWithoutNotesStillDecodes() throws {
        let json = """
        {"tag_name": "v1.3.0", "html_url": "https://example.com", "draft": false, "prerelease": false, "assets": []}
        """
        let decoded = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        XCTAssertNil(decoded.body)
        XCTAssertTrue(decoded.assets.isEmpty)
    }

    // MARK: - Installing

    func testPathsAreQuotedForTheShell() {
        XCTAssertEqual(UpdateInstaller.shellQuoted("/Applications/LiteSwitcher.app"), "'/Applications/LiteSwitcher.app'")
        XCTAssertEqual(UpdateInstaller.shellQuoted("/Users/a/My Apps/LiteSwitcher.app"), "'/Users/a/My Apps/LiteSwitcher.app'")
        XCTAssertEqual(UpdateInstaller.shellQuoted("it's"), "'it'\\''s'")
    }

    func testTheReplacementScriptWaitsForTheAppAndKeepsABackup() {
        let script = UpdateInstaller.replacementScript(
            pid: 4242,
            stagedApp: "/tmp/new/LiteSwitcher.app",
            target: "/Applications/LiteSwitcher.app"
        )
        XCTAssertTrue(script.contains("kill -0 4242"))
        XCTAssertTrue(script.contains("ditto '/tmp/new/LiteSwitcher.app' '/Applications/LiteSwitcher.app'"))
        XCTAssertTrue(script.contains("backup='/Applications/LiteSwitcher.app.old'"))
        XCTAssertTrue(script.contains("open '/Applications/LiteSwitcher.app'"))
    }

    private func makeBundle(identifier: String?, version: String?) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Fake-\(UUID().uuidString).app")
        let contents = root.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var info: [String: Any] = [:]
        info["CFBundleIdentifier"] = identifier
        info["CFBundleShortVersionString"] = version
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return root
    }

    func testReadsTheVersionOfAnAppOnDisk() throws {
        let url = try makeBundle(identifier: "com.av85.LiteSwitcher", version: "1.3.0")
        XCTAssertEqual(
            UpdateInstaller.InstalledApp.read(at: url),
            UpdateInstaller.InstalledApp(identifier: "com.av85.LiteSwitcher", version: AppVersion("1.3.0")!)
        )
    }

    func testAnAppWithoutAVersionOrIdentifierIsNotRead() throws {
        XCTAssertNil(UpdateInstaller.InstalledApp.read(at: try makeBundle(identifier: nil, version: "1.3.0")))
        XCTAssertNil(UpdateInstaller.InstalledApp.read(at: try makeBundle(identifier: "com.av85.LiteSwitcher", version: nil)))
        XCTAssertNil(UpdateInstaller.InstalledApp.read(at: URL(fileURLWithPath: "/nope/LiteSwitcher.app")))
    }

    func testAnAppCanBeReplacedOnlyWhereTheFolderIsWritable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("LiteSwitcher.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        XCTAssertTrue(UpdateInstaller.canInstallOverRunningApp(bundleURL: app))

        // What the app sees when it is run straight from the disk image.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        XCTAssertFalse(UpdateInstaller.canInstallOverRunningApp(bundleURL: app))
    }
}
