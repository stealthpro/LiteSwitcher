import AppKit
import Combine

/// Checks for new releases, offers them, and installs them. Both the menu item and the Settings row end up here.
@MainActor
final class UpdateController: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case downloading(AppVersion)
        case upToDate
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    var isBusy: Bool {
        switch status {
        case .checking, .downloading: return true
        default: return false
        }
    }

    /// What Settings shows under the button, if anything.
    var statusText: String? {
        switch status {
        case .idle: return nil
        case .checking: return "Checking…"
        case .downloading(let version): return "Downloading \(version)…"
        case .upToDate: return "Up to date"
        case .failed(let message): return message
        }
    }

    /// The daily check. Nothing happens when the user turned automatic checks off or one ran in the last day.
    func checkAutomaticallyIfDue(now: Date = Date()) {
        guard settings.automaticallyChecksForUpdates, !isBusy else { return }
        if let last = settings.lastUpdateCheck, now.timeIntervalSince(last) < 24 * 60 * 60 { return }
        checkForUpdates(userInitiated: false)
    }

    func checkForUpdates(userInitiated: Bool) {
        guard !isBusy else { return }
        guard let current = UpdateChecker.currentVersion() else {
            if userInitiated { showAlert("LiteSwitcher's own version could not be read.") }
            return
        }
        status = .checking
        UpdateChecker.check(currentVersion: current) { [weak self] result in
            guard let self else { return }
            // Even a failed check counts as one, so a broken network doesn't retry on every launch.
            self.settings.lastUpdateCheck = Date()
            switch result {
            case .available(let update):
                self.status = .idle
                self.offer(update)
            case .upToDate:
                self.status = .upToDate
                if userInitiated {
                    self.showAlert("LiteSwitcher \(current) is up to date.")
                }
            case .failed(let message):
                self.status = .failed(message)
                if userInitiated { self.showAlert(message) }
            }
        }
    }

    private func offer(_ update: AvailableUpdate) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "LiteSwitcher \(update.version) is available"
        alert.informativeText = notes(from: update)
        alert.addButton(withTitle: "Download and Install")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Release Notes")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            install(update)
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(update.pageURL)
        default:
            break
        }
    }

    private func install(_ update: AvailableUpdate) {
        status = .downloading(update.version)
        UpdateInstaller.install(update) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                // The helper waits for this process to exit, swaps the bundles and opens the new app.
                self.status = .idle
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    NSApp.terminate(nil)
                }
            case .failure(let error):
                self.status = .failed(error.localizedDescription)
                self.showAlert(error.localizedDescription)
            }
        }
    }

    /// The release notes, kept short enough to read in an alert.
    private func notes(from update: AvailableUpdate) -> String {
        let text = update.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "A new version is ready to install." }
        let limit = 1200
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    private func showAlert(_ message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
