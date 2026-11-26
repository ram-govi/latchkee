import LatchkeeSecurity
import SwiftUI

/// Settings window (design item 40). Phase 2 adds the auto-lock timeout; the
/// global hotkey and Touch ID removal join it in later steps.
struct SettingsView: View {
    @AppStorage(AutoLockService.timeoutDefaultsKey)
    private var autoLockMinutes = AutoLockService.defaultTimeoutMinutes
    @State private var touchIDEnrolled = TouchIDEnrollment.hasAny
    @AppStorage(HotKey.defaultsKey) private var hotKeyID = HotKey.default.id
    @State private var confirmTurnOff = false

    var body: some View {
        Form {
            Section {
                Picker("Lock after", selection: $autoLockMinutes) {
                    ForEach(AutoLockService.timeoutChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                    }
                }
                Text("of no keyboard or mouse activity. Latchkee also locks when your Mac sleeps, the screen locks, or you switch users.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Auto-Lock")
            }
            Section {
                Picker("Show command bar", selection: $hotKeyID) {
                    ForEach(HotKey.choices) { key in
                        Text(key.displayString).tag(key.id)
                    }
                    Divider()
                    Text("Off").tag(HotKey.offID)
                }
                Text("Works from any app. Search, then press Return to copy the password or Command-Return to copy the user name.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Command Bar")
            }
            Section {
                LabeledContent("Saved keys") {
                    Button("Turn Off Touch ID…", role: .destructive) { confirmTurnOff = true }
                        .disabled(!touchIDEnrolled)
                }
                Text("Turn Touch ID on for a database from its unlock screen. Adding or removing a fingerprint turns it off automatically.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Touch ID")
            }
            Section {
                Text("Copied passwords are cleared after 15 seconds, when Latchkee locks, and when it quits — unless you've copied something else since.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Clipboard")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Turn off Touch ID for all databases?", isPresented: $confirmTurnOff) {
            Button("Turn Off Touch ID", role: .destructive) {
                TouchIDEnrollment.removeAll()
                touchIDEnrolled = false
            }
        } message: {
            Text("The keys saved for Touch ID are deleted. You'll need each database's master password to unlock it and to turn Touch ID on again.")
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            // An out-of-range stored value (edited by hand) shows as the nearest choice.
            if !AutoLockService.timeoutChoices.contains(autoLockMinutes) {
                autoLockMinutes = AutoLockService.timeoutChoices.min {
                    abs($0 - autoLockMinutes) < abs($1 - autoLockMinutes)
                } ?? AutoLockService.defaultTimeoutMinutes
            }
        }
    }
}
