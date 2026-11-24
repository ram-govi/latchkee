import AppKit
import SwiftUI

@main
struct LatchkeeApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var databaseManager: DatabaseManager
    @State private var model: VaultModel
    @State private var commandBar: CommandBarController

    init() {
        let databaseManager = DatabaseManager()
        _databaseManager = State(initialValue: databaseManager)
        let model = VaultModel(databaseManager: databaseManager)
        _model = State(initialValue: model)
        _commandBar = State(initialValue: CommandBarController(model: model))
    }

    var body: some Scene {
        Window("Latchkee", id: "main") {
            RootView()
                .environment(model)
                .environment(databaseManager)
                .frame(minWidth: 820, minHeight: 500)
                .modifier(MainWindowOpener(commandBar: commandBar))
                .onAppear { appDelegate.model = model }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.pasteboard.clearIfOurs()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Entry") { model.beginNewEntry() }
                    .keyboardShortcut("n")
                    .disabled(!model.canAddEntry)
                Button("New Group…") { model.beginNewGroup() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!model.canAddGroup)
                Button("Open Database…") { model.chooseDatabase() }
                    .keyboardShortcut("o")
                if databaseManager.hasMultiple {
                    Divider()
                    Button("Switch Database…") { model.showingDatabaseSwitcher = true }
                        .keyboardShortcut("o", modifiers: [.command, .shift])
                }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { Task { await model.saveChanges() } }
                    .keyboardShortcut("s")
                    .disabled(!model.hasUnsavedChanges || model.isSaving)
                Button("Save as Copy…") { Task { await model.saveCopy() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!model.isUnlocked)
                Button("Revert to Saved") { model.discardChanges() }
                    .disabled(!model.hasUnsavedChanges)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Username") { model.copyUserName() }
                    .keyboardShortcut("b")
                    .disabled(!model.canCopyUserName)
                Button("Copy Password") { model.copyPassword() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!model.canCopyPassword)
                Divider()
                Button("Edit Entry…") { model.beginEditingSelectedEntry() }
                    .keyboardShortcut("e")
                    .disabled(!model.canEditSelectedEntry)
                Button("Delete Entry…") {
                    NotificationCenter.default.post(name: .deleteSelectedEntry, object: nil)
                }
                .keyboardShortcut(.delete)
                .disabled(!model.canEditSelectedEntry)
                Divider()
                Button("Edit Group…") { model.beginEditingSelectedGroup() }
                    .disabled(!model.canEditSelectedGroup)
                Button("Delete Group…") {
                    if let id = model.selectedGroupID { model.requestDeleteGroup(id) }
                }
                .disabled(!model.canDeleteSelectedGroup)
                Button("Empty Recycle Bin…") { model.requestEmptyRecycleBin() }
                    .disabled(!model.canEmptyRecycleBin)
            }
            CommandMenu("Vault") {
                Button("Lock") { model.requestLock() }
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

/// Asks "Save / Don't Save / Cancel" before quitting with unsaved edits
/// (Decision 9). The main window may be closed, so the prompt is an `NSAlert`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: VaultModel?

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedChanges || model.editingEntry != nil || model.editingGroup != nil else {
            return .terminateNow
        }
        Task { @MainActor in
            let proceed = await model.resolveUnsavedChanges()
            sender.reply(toApplicationShouldTerminate: proceed)
        }
        return .terminateLater
    }
}
