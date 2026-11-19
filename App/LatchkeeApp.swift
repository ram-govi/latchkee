import SwiftUI

@main
struct LatchkeeApp: App {
    @State private var model = VaultModel()

    var body: some Scene {
        Window("Latchkee", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 460)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Database…") { model.chooseDatabase() }
                    .keyboardShortcut("o")
            }
            CommandMenu("Vault") {
                Button("Lock") { model.lock() }
                    .keyboardShortcut("l")
                    .disabled(!model.isUnlocked)
            }
        }
    }
}
