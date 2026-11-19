import AppKit
import SwiftUI

@main
struct LatchkeeApp: App {
    @State private var model: VaultModel
    @State private var commandBar: CommandBarController

    init() {
        let model = VaultModel()
        _model = State(initialValue: model)
        _commandBar = State(initialValue: CommandBarController(model: model))
    }

    var body: some Scene {
        Window("Latchkee", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 460)
                .modifier(MainWindowOpener(commandBar: commandBar))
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
                Divider()
                // The global shortcut is set in Settings; it isn't a menu key equivalent.
                Button("Show Command Bar") { commandBar.show() }
            }
        }

        Settings {
            SettingsView()
        }
    }
}

/// Gives the command bar a way to reopen the main window after it was closed.
private struct MainWindowOpener: ViewModifier {
    let commandBar: CommandBarController
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            commandBar.openMainWindow = { openWindow(id: "main") }
        }
    }
}
