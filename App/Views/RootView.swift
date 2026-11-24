import SwiftUI

struct RootView: View {
    @Environment(VaultModel.self) private var model
    @Environment(DatabaseManager.self) private var databaseManager

    var body: some View {
        ZStack(alignment: .top) {
            AmbientVaultBackdrop()

            VStack(spacing: 0) {
                if databaseManager.hasMultiple {
                    DatabaseTabBar()
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.snappy(duration: 0.22), value: databaseManager.hasMultiple)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .noDatabase:
            noDatabaseView
        case .unavailable(let path):
            unavailableView(path: path)
        case .locked, .unlocking:
            UnlockView()
        case .unlocked:
            unlocked
        }
    }

    private var noDatabaseView: some View {
        ContentUnavailableView {
            Label("No Database", systemImage: "lock.doc")
        } description: {
            Text("Open a KeePass (KDBX 4) database to get started.")
        } actions: {
            Button("Open Database…") { model.chooseDatabase() }
                .keyboardShortcut(.defaultAction)
                .prominentGlassButton()
        }
        .padding(32)
        .frame(maxWidth: 440)
        .floatingGlassPanel(cornerRadius: 28)
        .padding(32)
    }

    private func unavailableView(path: String) -> some View {
        ContentUnavailableView {
            Label("Database Unavailable", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("“\((path as NSString).lastPathComponent)” can't be reached at \(path). If it's on a network volume, connect to the server and try again.")
        } actions: {
            Button("Try Again") { model.retryUnavailable() }
                .keyboardShortcut(.defaultAction)
                .prominentGlassButton()
            Button("Open Another Database…") { model.chooseDatabase() }
                .secondaryGlassButton()
        }
        .padding(32)
        .frame(maxWidth: 480)
        .floatingGlassPanel(cornerRadius: 28)
        .padding(32)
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
            .sheet(isPresented: $model.showingDatabaseSwitcher) {
                DatabaseSwitcherView()
            }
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
