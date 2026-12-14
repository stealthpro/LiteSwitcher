import Foundation

/// Writes what a conversion did to a file, for the presses that go wrong in an app whose Accessibility answers late.
///
/// Off unless the `debugLog` default is set, which is how a build is asked to explain itself on a machine that shows
/// a problem another one does not. The lines are appended from a background queue, so a press never waits on the disk,
/// and the file starts over once it grows past its limit, so a log left on cannot fill the disk.
///
///     defaults write com.av85.LiteSwitcher debugLog -bool YES
///     defaults delete com.av85.LiteSwitcher debugLog
///
/// The file is `~/Library/Logs/LiteSwitcher.log`.
enum DebugLog {
    /// Read for every line, so turning the log on takes effect on the next press rather than on the next launch.
    nonisolated static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: "debugLog")
    }

    nonisolated static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/LiteSwitcher.log")

    /// Past this many bytes the file starts over.
    private nonisolated static let limit = 512 * 1024

    private nonisolated static let queue = DispatchQueue(label: "LiteSwitcher.DebugLog")
    private nonisolated static let startedAt = Date()

    /// Appends one line: the seconds since this process started, then the message. The message is a closure so that it
    /// is only built when the log is on, and not on every press otherwise.
    static func write(_ message: () -> String) {
        guard isEnabled() else { return }
        let line = String(format: "%.3f ", Date().timeIntervalSince(startedAt)) + message() + "\n"
        queue.async {
            let manager = FileManager.default
            if let size = try? manager.attributesOfItem(atPath: fileURL.path)[.size] as? Int, size > limit {
                try? manager.removeItem(at: fileURL)
            }
            let data = Data(line.utf8)
            guard let handle = try? FileHandle(forWritingTo: fileURL) else {
                try? data.write(to: fileURL)
                return
            }
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }
}
