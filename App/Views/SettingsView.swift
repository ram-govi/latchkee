import LatchkeeSecurity
import SwiftUI

/// Settings window (design item 40). Phase 2 adds the auto-lock timeout; the
/// global hotkey and Touch ID removal join it in later steps.
struct SettingsView: View {
    @AppStorage(AutoLockService.timeoutDefaultsKey)
    private var autoLockMinutes = AutoLockService.defaultTimeoutMinutes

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
                Text("Copied passwords are cleared after 30 seconds, when Latchkee locks, and when it quits — unless you've copied something else since.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Clipboard")
            }
        }
        .formStyle(.grouped)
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
