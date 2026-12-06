import Foundation

/// A release as the GitHub API describes it.
struct GitHubRelease: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }

    /// Spelled out, so tests can build a release without JSON.
    init(tagName: String, body: String?, htmlURL: URL, draft: Bool, prerelease: Bool, assets: [Asset]) {
        self.tagName = tagName
        self.body = body
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }
}

/// A release that is newer than the running app and can be downloaded.
struct AvailableUpdate: Equatable {
    let version: AppVersion
    let tag: String
    let notes: String
    let pageURL: URL
    let downloadURL: URL
}

enum UpdateCheckResult: Equatable {
    case upToDate
    case available(AvailableUpdate)
    case failed(String)
}

/// Asks GitHub for the latest release and decides whether it is worth installing.
enum UpdateChecker {
    static let repository = "stealthpro/LiteSwitcher"
    /// The name `make-dmg.sh` and the release script give the disk image.
    static let assetName = "LiteSwitcher.dmg"

    static func currentVersion(bundle: Bundle = .main) -> AppVersion? {
        AppVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    /// The decision, without any networking, so it can be tested with hand-written releases.
    static func outcome(for release: GitHubRelease, currentVersion: AppVersion) -> UpdateCheckResult {
        // Drafts and pre-releases are never offered: `/releases/latest` skips them, and this keeps a direct call honest.
        guard !release.draft, !release.prerelease else { return .upToDate }
        guard let version = AppVersion(release.tagName) else {
            return .failed("The release tag \(release.tagName) is not a version.")
        }
        guard version > currentVersion else { return .upToDate }
        guard let asset = release.assets.first(where: { $0.name == assetName }) else {
            return .failed("Release \(release.tagName) has no \(assetName).")
        }
        return .available(AvailableUpdate(
            version: version,
            tag: release.tagName,
            notes: release.body ?? "",
            pageURL: release.htmlURL,
            downloadURL: asset.browserDownloadURL
        ))
    }

    static func check(currentVersion: AppVersion, completion: @escaping (UpdateCheckResult) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            completion(.failed("The GitHub address is not valid."))
            return
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub asks for a user agent, and answers 403 without one.
        request.setValue("LiteSwitcher", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: UpdateCheckResult
            if let error {
                result = .failed(error.localizedDescription)
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                result = .failed("GitHub answered with status \(status).")
            } else if let data, let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) {
                result = outcome(for: release, currentVersion: currentVersion)
            } else {
                result = .failed("The release information could not be read.")
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
