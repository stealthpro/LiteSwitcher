import AppKit
import Foundation

/// Installs a downloaded release over the running app.
///
/// The app can't replace itself while it is running, so the copy is staged and a small shell helper does the swap once
/// this process exits: it moves the old bundle aside, copies the new one in, and opens it. If the copy fails the old
/// bundle is put back, so a failed update never leaves the user without an app.
enum UpdateInstaller {
    enum InstallError: LocalizedError, Equatable {
        case readOnlyLocation
        case downloadFailed(String)
        case mountFailed
        case appMissingFromImage
        case versionMismatch(String)
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .readOnlyLocation:
                return String(localized: "LiteSwitcher is running from a read-only place. Move it to the Applications folder and try again.")
            case .downloadFailed(let reason):
                return String(format: String(localized: "The update could not be downloaded. %@"), reason)
            case .mountFailed:
                return String(localized: "The downloaded disk image could not be opened.")
            case .appMissingFromImage:
                return String(localized: "LiteSwitcher was not found in the downloaded disk image.")
            case .versionMismatch(let version):
                return String(
                    format: String(localized: "The downloaded app is version %@, which is not the version offered."),
                    version.description
                )
            case .copyFailed(let reason):
                return String(format: String(localized: "The update could not be prepared. %@"), reason)
            }
        }
    }

    /// The app that a bundle on disk describes, read the way the updater needs it.
    struct InstalledApp: Equatable {
        let identifier: String
        let version: AppVersion

        static func read(at url: URL) -> InstalledApp? {
            guard let bundle = Bundle(url: url),
                  let identifier = bundle.object(forInfoDictionaryKey: "CFBundleIdentifier") as? String,
                  let version = AppVersion(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            else { return nil }
            return InstalledApp(identifier: identifier, version: version)
        }
    }

    /// False when the bundle sits somewhere that can't be written to, such as the disk image it was opened from.
    static func canInstallOverRunningApp(bundleURL: URL = Bundle.main.bundleURL, fileManager: FileManager = .default) -> Bool {
        fileManager.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path)
    }

    static func install(_ update: AvailableUpdate, completion: @escaping (Result<Void, InstallError>) -> Void) {
        let target = Bundle.main.bundleURL
        guard canInstallOverRunningApp(bundleURL: target) else {
            completion(.failure(.readOnlyLocation))
            return
        }

        let session = URLSession(configuration: .ephemeral)
        session.downloadTask(with: update.downloadURL) { location, response, error in
            let result: Result<Void, InstallError>
            if let error {
                result = .failure(.downloadFailed(error.localizedDescription))
            } else if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                result = .failure(.downloadFailed(
                    String(format: String(localized: "GitHub answered with status %@."), String(status))
                ))
            } else if let location {
                result = stage(dmg: location, update: update, target: target)
            } else {
                result = .failure(.downloadFailed(String(localized: "The download produced no file.")))
            }
            // The session is only for this download; release its connections and caches once the task is done.
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// Checks the downloaded image and leaves the app it contains ready for `replacementScript`.
    private static func stage(dmg: URL, update: AvailableUpdate, target: URL) -> Result<Void, InstallError> {
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("LiteSwitcherUpdate-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
            let image = work.appendingPathComponent("LiteSwitcher.dmg")
            try fileManager.moveItem(at: dmg, to: image)

            let mountPoint = work.appendingPathComponent("image", isDirectory: true)
            try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, image.path]) else {
                throw InstallError.mountFailed
            }
            defer { _ = run("/usr/bin/hdiutil", ["detach", mountPoint.path]) }

            let mountedApp = mountPoint.appendingPathComponent("LiteSwitcher.app", isDirectory: true)
            guard let installed = InstalledApp.read(at: mountedApp) else { throw InstallError.appMissingFromImage }
            guard installed.identifier == Bundle.main.bundleIdentifier,
                  installed.version == update.version else {
                throw InstallError.versionMismatch(installed.version.description)
            }

            let staged = work.appendingPathComponent("LiteSwitcher.app", isDirectory: true)
            guard run("/usr/bin/ditto", [mountedApp.path, staged.path]) else {
                throw InstallError.copyFailed(String(localized: "Copying the downloaded app failed."))
            }

            let script = replacementScript(
                pid: ProcessInfo.processInfo.processIdentifier,
                stagedApp: staged.path,
                target: target.path
            )
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", script]
            try helper.run()
            return .success(())
        } catch let error as InstallError {
            return .failure(error)
        } catch {
            return .failure(.copyFailed(error.localizedDescription))
        }
    }

    /// The shell script that swaps the bundles once `pid` is gone, then reopens the app.
    static func replacementScript(pid: Int32, stagedApp: String, target: String) -> String {
        let staged = shellQuoted(stagedApp)
        let destination = shellQuoted(target)
        let backup = shellQuoted(target + ".old")
        return """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done
        backup=\(backup)
        rm -rf "$backup"
        if mv \(destination) "$backup"; then
            if ditto \(staged) \(destination); then
                rm -rf "$backup"
            else
                mv "$backup" \(destination)
            fi
        fi
        xattr -cr \(destination) 2>/dev/null
        open \(destination)
        """
    }

    /// Quotes a path for `/bin/sh`, so spaces and quotes in the Applications folder can't break the script.
    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
