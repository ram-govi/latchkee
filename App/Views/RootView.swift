import SwiftUI

struct RootView: View {
    @Environment(VaultModel.self) private var model

    var body: some View {
        switch model.state {
        case .noDatabase:
            ContentUnavailableView {
                Label("No Database", systemImage: "lock.doc")
            } description: {
                Text("Open a KeePass (KDBX 4) database to get started.")
            } actions: {
                Button("Open Database…") { model.chooseDatabase() }
                    .keyboardShortcut(.defaultAction)
            }
        case .locked, .unlocking:
            UnlockView()
        case .unlocked:
            VaultSplitView()
        }
    }
}
