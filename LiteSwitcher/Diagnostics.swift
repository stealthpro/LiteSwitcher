import Foundation

/// Builds the text behind "Copy Diagnostics": enough about this installation and the end of the log to explain a
/// problem without asking the user to find files.
///
/// The labels stay in English on purpose: this is a technical report for a bug report, and keeping it in one language
/// keeps it searchable regardless of the interface language.
enum Diagnostics {
    /// The end of the log copied into the report. The log itself starts over past 512 KB, so this is only a tail.
    nonisolated static let logTailLimit = 64 * 1024

    nonisolated static func summary(
        appVersion: String,
        macOSVersion: String,
        accessibilityGranted: Bool,
        debugLogEnabled: Bool,
        logURL: URL,
        log: Data?
    ) -> String {
        var lines = [
            "LiteSwitcher \(appVersion)",
            "macOS \(macOSVersion)",
            "Accessibility: \(accessibilityGranted ? "granted" : "missing")",
            "Debug log: \(debugLogEnabled ? "on" : "off") (\(logURL.path))",
            "",
        ]
        if let log, !log.isEmpty {
            let tail = String(decoding: log.suffix(logTailLimit), as: UTF8.self)
            lines.append("--- Log (last \(logTailLimit / 1024) KB) ---")
            lines.append(tail)
        } else {
            lines.append("No log file yet.")
        }
        return lines.joined(separator: "\n")
    }
}
