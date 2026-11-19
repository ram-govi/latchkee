import SwiftUI

/// Password, optional key file, and unlock progress (design item 40).
struct UnlockView: View {
    @Environment(VaultModel.self) private var model
    @State private var password = ""
    @State private var noPassword = false
    @State private var keyFileURL: URL?
    @FocusState private var passwordFocused: Bool

    private var isUnlocking: Bool {
        if case .unlocking = model.state { true } else { false }
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(model.databaseURL?.lastPathComponent ?? "Database")
                .font(.title2.weight(.semibold))

            Form {
                SecureField("Master password", text: $password)
                    .focused($passwordFocused)
                    .disabled(noPassword || isUnlocking)
                    .onSubmit(unlock)
                Toggle("This database has no password (key file only)", isOn: $noPassword)
                    .disabled(isUnlocking)
                LabeledContent("Key file") {
                    HStack {
                        Text(keyFileURL?.lastPathComponent ?? "None")
                            .foregroundStyle(keyFileURL == nil ? .secondary : .primary)
                        Button("Choose…") { keyFileURL = model.chooseKeyFile() }
                        if keyFileURL != nil {
                            Button("Clear") { keyFileURL = nil }
                        }
                    }
                    .disabled(isUnlocking)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 440)
            .fixedSize(horizontal: false, vertical: true)

            if let message = model.errorMessage {
                Text(message)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            HStack {
                Button("Open Another…") { model.chooseDatabase() }
                    .disabled(isUnlocking)
                Spacer()
                if isUnlocking {
                    ProgressView().controlSize(.small)
                    Text("Unlocking…").foregroundStyle(.secondary)
                    Button("Cancel") { model.cancelUnlock() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Unlock", action: unlock)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canUnlock)
                }
            }
            .frame(maxWidth: 440)
        }
        .padding(32)
        .onAppear { passwordFocused = true }
    }

    private var canUnlock: Bool {
        noPassword ? keyFileURL != nil : true
    }

    private func unlock() {
        guard canUnlock, !isUnlocking else { return }
        model.unlock(password: noPassword ? nil : password, keyFileURL: keyFileURL)
        // The model has hashed what it needs; don't keep the text in view state.
        password = ""
    }
}
