import AppKit
import ApplicationServices
import Combine

/// Watches whether macOS has granted Accessibility to this process.
///
/// The system has no notification for this permission, so the monitor reads it once a second while the app runs. That
/// lets the menu and Settings show a warning when the permission is revoked after launch, and lets the app start the
/// wait for the permission to come back.
@MainActor
final class AccessibilityMonitor: ObservableObject {
    @Published private(set) var isGranted: Bool

    private let read: () -> Bool
    private var timer: Timer?

    init(read: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.read = read
        isGranted = read()
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let current = read()
        if current != isGranted {
            isGranted = current
        }
    }
}

/// The system pane that controls Accessibility, shared by the alert, the menu warning and Settings.
enum AccessibilitySettings {
    static let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    static func open() {
        NSWorkspace.shared.open(url)
    }
}
