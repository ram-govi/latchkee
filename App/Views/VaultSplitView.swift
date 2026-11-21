import LatchkeeModel
import SwiftUI

/// Three-pane browser: groups, matching entries, entry details (design item 40).
struct VaultSplitView: View {
    @Environment(VaultModel.self) private var model
    @State private var confirmsPermanentDelete = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedGroupID) {
                Label("All Entries", systemImage: "tray.full").tag(UUID?.none)
                OutlineGroup(model.groups, children: \.children) { group in
                    Label(group.name, systemImage: group.isRecycleBin
                          ? "trash" : KeePassIcon.symbol(for: group.iconID, default: KeePassIcon.groupDefault))
                        .tag(Optional(group.id))
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            List(model.results, selection: $model.selectedEntryID) { entry in
                HStack(spacing: 10) {
                    Image(systemName: KeePassIcon.symbol(for: entry.iconID, default: KeePassIcon.entryDefault))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                        Text(entry.userName.isEmpty ? entry.url : entry.userName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        // groupPath starts at the root group, which the sidebar shows as All Entries.
                        if model.isSearchingAllEntries, entry.groupPath.count > 1 {
                            Label(entry.groupPath.dropFirst().joined(separator: " › "), systemImage: "folder")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 2)
                .tag(entry.id)
                .contextMenu {
                    Button("Edit…") {
                        model.selectedEntryID = entry.id
                        model.beginEditingSelectedEntry()
                    }
                    Button("Delete…") {
                        model.selectedEntryID = entry.id
                        requestDelete()
                    }
                }
            }
            .overlay {
                if model.results.isEmpty {
                    if model.searchText.isEmpty {
                        ContentUnavailableView("No Entries", systemImage: "tray",
                                               description: Text("This group has no entries."))
                    } else {
                        ContentUnavailableView.search(text: model.searchText)
                    }
                }
            }
            .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search titles, users, websites, notes")
            .searchScopes($model.searchScope) {
                // Only meaningful once a group is selected.
                if let group = model.selectedGroupName {
                    Text("All Entries").tag(VaultModel.SearchScope.allEntries)
                    Text(group).tag(VaultModel.SearchScope.selectedGroup)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        } detail: {
            if let id = model.selectedEntryID, let entry = model.vault?.entry(id: id) {
                EntryDetailView(entry: entry)
                    .id(id)
            } else {
                ContentUnavailableView("No Entry Selected", systemImage: "key")
            }
        }
        .navigationTitle(vaultTitle)
        .navigationSubtitle(model.hasUnsavedChanges ? "Edited" : "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.beginNewEntry() } label: { Label("New Entry", systemImage: "plus") }
                    .help("New Entry (⌘N)")
                    .disabled(!model.canAddEntry)
                Button { Task { await model.saveChanges() } } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .help("Save (⌘S)")
                .disabled(!model.hasUnsavedChanges || model.isSaving)
                Button { model.requestLock() } label: { Label("Lock", systemImage: "lock") }
                    .help("Lock (⌘L)")
            }
        }
        .sheet(item: Binding(get: { model.editingEntry }, set: { model.editingEntry = $0 })) { initial in
            // Edits go straight to the model's copy. While the sheet closes,
            // `editingEntry` is already nil, so reads fall back to the form it
            // opened with and writes are dropped.
            EntryEditorView(form: Binding(
                get: { model.editingEntry ?? initial },
                set: { if model.editingEntry?.id == $0.id { model.editingEntry = $0 } }))
        }
        .confirmationDialog("Delete this entry permanently?", isPresented: $confirmsPermanentDelete) {
            Button("Delete Permanently", role: .destructive) { model.deleteSelectedEntry() }
        } message: {
            Text("It isn't in a recycle bin, so it can't be restored after you save.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .deleteSelectedEntry)) { _ in requestDelete() }
    }

    /// Moving to the recycle bin needs no confirmation; deleting for good does.
    private func requestDelete() {
        guard model.canEditSelectedEntry else { return }
        if model.deletingSelectedEntryIsPermanent {
            confirmsPermanentDelete = true
        } else {
            model.deleteSelectedEntry()
        }
    }

    private var vaultTitle: String {
        guard let name = model.vault?.name, !name.isEmpty else { return "Latchkee" }
        return name
    }
}

extension Notification.Name {
    /// Sent by Edit > Delete so the split view can confirm a permanent delete.
    static let deleteSelectedEntry = Notification.Name("LatchkeeDeleteSelectedEntry")
}
