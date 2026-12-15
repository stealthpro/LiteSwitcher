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
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }

    /// Spelled out, so tests can build a release without JSON.
    init(tagName: String, htmlURL: URL, draft: Bool, prerelease: Bool, assets: [Asset]) {
        self.tagName = tagName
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
            return .failed(String(format: String(localized: "The release tag %@ is not a version."), release.tagName))
        }
        guard version > currentVersion else { return .upToDate }
        guard let asset = release.assets.first(where: { $0.name == assetName }) else {
            return .failed(String(format: String(localized: "Release %@ has no %@."), release.tagName, assetName))
        }
        return .available(AvailableUpdate(
            version: version,
            tag: release.tagName,
            pageURL: release.htmlURL,
            downloadURL: asset.browserDownloadURL
        ))
    }

    /// The release a tag stands for, as the release page describes it.
    ///
    /// `make-dmg.sh` uploads the disk image under the same name on every release, so the download address follows from
    /// the tag. This is what the check falls back on when the API refuses it: the release page answers without the
    /// quota the API has, and the tag it lands on is all that is needed.
    static func release(tag: String) -> GitHubRelease? {
        guard AppVersion(tag) != nil,
              let page = URL(string: "https://github.com/\(repository)/releases/tag/\(tag)"),
              let download = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(assetName)") else {
            return nil
        }
        return GitHubRelease(
            tagName: tag,
            htmlURL: page,
            draft: false,
            prerelease: false,
            assets: [GitHubRelease.Asset(name: assetName, browserDownloadURL: download)]
        )
    }

    /// What to say when GitHub refuses a check for asking too often. The quota is per network address, so a shared
    /// one reaches it through no fault of the user, and the reset time is more use than the status code.
    static func limitingMessage(until reset: Date?, now: Date = Date()) -> String {
        let message = String(localized: "GitHub allows 60 update checks an hour from one network address, and this one has used them.")
        guard let reset, reset > now else {
            return message + " " + String(localized: "Try again later.")
        }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        let time = formatter.string(from: reset)
        return message + " " + String(format: String(localized: "Try again after %@."), time)
    }

    static func check(currentVersion: AppVersion, completion: @escaping (UpdateCheckResult) -> Void) {
        checkUsingAPI(currentVersion: currentVersion) { result in
            guard case .failed(let message) = result else {
                completion(result)
                return
            }
            // The API is the path that knows about drafts and pre-releases, but it is also the one with the quota.
            // Its refusal, and anything else it fails with, is retried through the release page.
            checkUsingReleasePage(currentVersion: currentVersion) { fallback in
                if case .failed = fallback {
                    completion(.failed(message))
                } else {
                    completion(fallback)
                }
            }
        }
    }

    private static func checkUsingAPI(currentVersion: AppVersion, completion: @escaping (UpdateCheckResult) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            completion(.failed(String(localized: "The GitHub address is not valid.")))
            return
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub asks for a user agent, and answers 403 without one.
        request.setValue("LiteSwitcher", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, response, error in
            let http = response as? HTTPURLResponse
            let result: UpdateCheckResult
            if let error {
                result = .failed(error.localizedDescription)
            } else if let status = http?.statusCode, status != 200 {
                if status == 403 || status == 429 {
                    let reset = http?.value(forHTTPHeaderField: "x-ratelimit-reset")
                        .flatMap(TimeInterval.init)
                        .map { Date(timeIntervalSince1970: $0) }
                    result = .failed(limitingMessage(until: reset))
                } else {
                    result = .failed(String(format: String(localized: "GitHub answered with status %@."), String(status)))
                }
            } else if let data, let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) {
                result = outcome(for: release, currentVersion: currentVersion)
            } else {
                result = .failed(String(localized: "The release information could not be read."))
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// Asks the release page for the latest release, which answers with a redirect to its tag.
    private static func checkUsingReleasePage(currentVersion: AppVersion, completion: @escaping (UpdateCheckResult) -> Void) {
        guard let url = URL(string: "https://github.com/\(repository)/releases/latest") else {
            completion(.failed(String(localized: "The GitHub address is not valid.")))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("LiteSwitcher", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { _, response, error in
            let result: UpdateCheckResult
            if let error {
                result = .failed(error.localizedDescription)
            } else if let tag = response?.url?.lastPathComponent, let release = release(tag: tag) {
                result = outcome(for: release, currentVersion: currentVersion)
            } else {
                result = .failed(String(localized: "The latest release could not be found."))
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
