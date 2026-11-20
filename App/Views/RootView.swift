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
        case .unavailable(let path):
            ContentUnavailableView {
                Label("Database Unavailable", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text("“\((path as NSString).lastPathComponent)” can't be reached at \(path). If it's on a network volume, connect to the server and try again.")
            } actions: {
                Button("Try Again") { model.retryUnavailable() }
                    .keyboardShortcut(.defaultAction)
                Button("Open Another Database…") { model.chooseDatabase() }
            }
        case .locked, .unlocking:
            UnlockView()
        case .unlocked:
            unlocked
        }
    }

    private var unlocked: some View {
        @Bindable var model = model
        return VaultSplitView()
            .safeAreaInset(edge: .top, spacing: 0) {
                if model.hasExternalChange && !model.showsConflictSheet {
                    ExternalChangeBanner()
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.default, value: model.hasExternalChange)
            .sheet(isPresented: $model.showsConflictSheet) { ConflictSheet() }
            .alert("Couldn't Complete the Action", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.clearError() } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
    }
}
