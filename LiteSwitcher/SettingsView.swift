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

                Toggle("Convert selections in every app", isOn: $settings.readSelectionViaClipboard)
            } footer: {
                Text("Select text, or place the cursor right after the last word you typed, then press the shortcut. The selection, or that word, is converted to the next keyboard layout and the layout is switched. Press Escape while recording the shortcut to cancel.")
            }

            Section {
                Text("Apps such as Zed and Chromium-based editors don't share the selected text, so it is read with ⌘C and your clipboard is restored. In editors that copy the current line when nothing is selected, a press with a bare cursor converts that line.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                Text("A new version is downloaded from the GitHub releases, installed over this one, and the app reopens. macOS asks for Accessibility permission again after an update.")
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
