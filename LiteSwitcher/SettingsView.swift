import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginNeedsApproval = LaunchAtLogin.requiresApproval
    @State private var loginError: String?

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
                Text("Select text and press the shortcut, or press it right after the last word you typed. Escape cancels recording the shortcut.")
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
        settings.isRecordingHotkey ? "Press shortcut…" : settings.hotkey.displayString
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
