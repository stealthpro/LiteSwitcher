import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    @ObservedObject var permission: AccessibilityMonitor
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginNeedsApproval = LaunchAtLogin.requiresApproval
    @State private var loginError: String?
    @State private var diagnosticsCopied = false

    var body: some View {
        Form {
            Section {
                Toggle("Start on login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LaunchAtLogin.setEnabled(enabled)
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                        loginNeedsApproval = LaunchAtLogin.requiresApproval
                    }
                if loginNeedsApproval {
                    Text("Approve LiteSwitcher in System Settings → General → Login Items.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Text("Switch layout")
                    Spacer()
                    Button(shortcutLabel) {
                        if settings.isRecordingHotkey {
                            settings.cancelRecordingHotkey()
                        } else {
                            settings.beginRecordingHotkey()
                        }
                    }
                    .frame(minWidth: 110, alignment: .trailing)

                    if settings.hotkey != .defaultShortcut {
                        Button("Reset") { settings.hotkey = .defaultShortcut }
                    }
                }
                if let notice = settings.hotkeyNotice {
                    Text(hotkeyNoticeMessage(notice))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(isOn: $settings.readSelectionViaClipboard) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Convert selections in apps that don't report them")
                        Text("Reads them with ⌘C and puts your clipboard back.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .help("In editors that copy the current line when nothing is selected, pressing the shortcut with a bare cursor converts that line.")
            } footer: {
                Text("Select text and press the shortcut, or press it right after the last word you typed. Escape cancels recording the shortcut. A shortcut that includes a key is captured in every application.")
            }

            Section {
                Toggle("Check for updates automatically", isOn: $settings.automaticallyChecksForUpdates)
                LabeledContent("Version", value: appVersion)
                HStack {
                    Text(updates.statusText ?? " ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") {
                        updates.checkForUpdates(userInitiated: true)
                    }
                    .disabled(updates.isBusy)
                }
            } footer: {
                Text("Downloads, installs and reopens the app. macOS asks for Accessibility permission again after an update.")
            }

            Section {
                HStack {
                    Text("Accessibility")
                    Spacer()
                    if permission.isGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Missing", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
                if !permission.isGranted {
                    Text("LiteSwitcher cannot watch the keyboard or convert text without this permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Open System Settings") { AccessibilitySettings.open() }
                    }
                }
                Toggle("Write a debug log", isOn: $settings.debugLogging)
                HStack {
                    Button("Reveal Log") { revealLog() }
                    Spacer()
                    Button {
                        copyDiagnostics()
                    } label: {
                        if diagnosticsCopied {
                            Text("Copied")
                        } else {
                            Text("Copy Diagnostics")
                        }
                    }
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("The debug log records the layout, the word in the field and each step of a conversion. It can contain the text you typed, and it stays on this Mac.")
            }

            Section {
                HStack {
                    Spacer()
                    Button("Quit LiteSwitcher") {
                        NSApp.terminate(nil)
                    }
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onAppear {
            // The window is reused, so pick up changes made in System Settings while it was closed.
            launchAtLogin = LaunchAtLogin.isEnabled
            loginNeedsApproval = LaunchAtLogin.requiresApproval
        }
    }

    private var shortcutLabel: String {
        settings.isRecordingHotkey ? String(localized: "Press shortcut…") : settings.hotkey.displayString
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private func hotkeyNoticeMessage(_ notice: HotkeyNotice) -> String {
        switch notice {
        case .rejected(let hotkey, let conflict):
            return String(
                format: String(localized: "%@ can't be used as a global shortcut: %@"),
                hotkey.displayString,
                hotkeyConflictReason(conflict)
            )
        case .reset(let hotkey, let conflict):
            return String(
                format: String(localized: "The saved shortcut %@ was reset to %@: %@"),
                hotkey.displayString,
                Hotkey.defaultShortcut.displayString,
                hotkeyConflictReason(conflict)
            )
        }
    }

    private func hotkeyConflictReason(_ conflict: HotkeyConflict) -> String {
        switch conflict {
        case .typesCharacters:
            return String(localized: "those keys type characters")
        case .menuShortcut:
            return String(localized: "applications use it for their own commands")
        case .systemShortcut:
            return String(localized: "macOS uses it")
        }
    }

    private func revealLog() {
        let url = DebugLog.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func copyDiagnostics() {
        let log = try? Data(contentsOf: DebugLog.fileURL)
        let text = Diagnostics.summary(
            appVersion: appVersion,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            accessibilityGranted: permission.isGranted,
            debugLogEnabled: settings.debugLogging,
            logURL: DebugLog.fileURL,
            log: log
        )
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        diagnosticsCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            diagnosticsCopied = false
        }
    }
}
