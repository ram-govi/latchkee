import AppKit
import SwiftUI

@main
struct LatchkeeApp: App {
    @State private var model = VaultModel()

    var body: some Scene {
        Window("Latchkee", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 460)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.pasteboard.clearIfOurs()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Database…") { model.chooseDatabase() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Username") { model.copyUserName() }
                    .keyboardShortcut("b")
                    .disabled(!model.canCopyUserName)
                Button("Copy Password") { model.copyPassword() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!model.canCopyPassword)
            }
            CommandMenu("Vault") {
                Button("Lock") { model.lock() }
                    .keyboardShortcut("l")
                    .disabled(!model.isUnlocked)
            }
        }

        Settings {
            SettingsView()
        }
    }
}
