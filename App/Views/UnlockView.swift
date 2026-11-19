import AppKit
import SwiftUI

/// Password, optional key file, and unlock progress (design item 40).
struct UnlockView: View {
    @Environment(VaultModel.self) private var model
    @State private var password = ""
    @State private var noPassword = false
    @State private var keyFileURL: URL?
    @State private var enrollTouchID = false
    @FocusState private var passwordFocused: Bool

    private var isUnlocking: Bool {
        if case .unlocking = model.state { true } else { false }
    }

    var body: some View {
        ZStack {
            // Content layer: a quiet wash of the brand colour for the glass to pick up.
            LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.04)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text(model.databaseURL?.lastPathComponent ?? "Database")
                        .font(.title2.weight(.semibold))
                }

                Form {
                    SecureField("Master password", text: $password)
                        .focused($passwordFocused)
                        .disabled(noPassword || isUnlocking)
                        .onSubmit(unlock)
                    Toggle("This database has no password (key file only)", isOn: $noPassword)
                        .disabled(isUnlocking)
                    if model.canEnrollTouchID && !model.isTouchIDEnrolled {
                        Toggle("Unlock with Touch ID next time", isOn: $enrollTouchID)
                            .disabled(isUnlocking)
                    }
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
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)

                if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                }

                HStack {
                    Button("Open Another Database…") { model.chooseDatabase() }
                        .disabled(isUnlocking)
                    Spacer()
                    if isUnlocking {
                        ProgressView().controlSize(.small)
                        Text("Unlocking…").foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelUnlock() }
                            .keyboardShortcut(.cancelAction)
                    } else {
                        if model.isTouchIDEnrolled {
                            Button {
                                model.unlockWithTouchID()
                            } label: {
                                Label("Touch ID", systemImage: "touchid")
                            }
                            .controlSize(.large)
                            .help("Unlock with Touch ID")
                        }
                        Button("Unlock", action: unlock)
                            .keyboardShortcut(.defaultAction)
                            .controlSize(.large)
                            .prominentGlassButton()
                            .disabled(!canUnlock)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 28)
            .frame(maxWidth: 480)
            .glassPanel(cornerRadius: 28)
            .padding(32)
        }
        .onAppear {
            passwordFocused = true
            // Offer Touch ID straight away; cancelling leaves the password field ready.
            if model.isTouchIDEnrolled && model.errorMessage == nil {
                model.unlockWithTouchID()
            }
        }
    }

    private var canUnlock: Bool {
        noPassword ? keyFileURL != nil : true
    }

    private func unlock() {
        guard canUnlock, !isUnlocking else { return }
        model.unlock(password: noPassword ? nil : password, keyFileURL: keyFileURL,
                     enrollTouchID: enrollTouchID && model.canEnrollTouchID)
        // The model has hashed what it needs; don't keep the text in view state.
        password = ""
    }
}

private extension View {
    /// Liquid Glass on macOS 26 and later; the regular material before that.
    /// Used once, for the floating unlock panel (functional layer, not content).
    @ViewBuilder
    func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// The window's one prominent action.
    @ViewBuilder
    func prominentGlassButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}
