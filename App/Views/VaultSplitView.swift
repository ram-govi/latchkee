import LatchkeeModel
import SwiftUI

/// Three-pane browser: groups, matching entries, entry details (design item 40).
struct VaultSplitView: View {
    @Environment(VaultModel.self) private var model
    @State private var confirmsPermanentDelete = false
    /// The sidebar row a drag is over (nil UUID is All Entries).
    @State private var dropTarget: UUID??

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedGroupID) {
                Label("All Entries", systemImage: "tray.full")
                    .modifier(GroupDropTarget(groupID: nil, dropTarget: $dropTarget))
                    .contextMenu { groupMenu(for: nil) }
                    .tag(UUID?.none)
                OutlineGroup(model.groups, children: \.children) { group in
                    Label(group.name, systemImage: group.isRecycleBin
                          ? "trash" : KeePassIcon.symbol(for: group.iconID, default: KeePassIcon.groupDefault))
                        .draggable(model.beginDrag(.group(group.id)))
                        .modifier(GroupDropTarget(groupID: group.id, dropTarget: $dropTarget))
                        .contextMenu { groupMenu(for: group) }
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
                .draggable(model.beginDrag(.entry(entry.id)))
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
        .sheet(item: Binding(get: { model.editingGroup }, set: { model.editingGroup = $0 })) { initial in
            GroupEditorView(form: Binding(
                get: { model.editingGroup ?? initial },
                set: { if model.editingGroup?.id == $0.id { model.editingGroup = $0 } }))
        }
        .confirmationDialog(model.pendingGroupDeletion?.title ?? "",
                            isPresented: Binding(get: { model.pendingGroupDeletion != nil },
                                                 set: { if !$0 { model.pendingGroupDeletion = nil } }),
                            presenting: model.pendingGroupDeletion) { deletion in
            Button("Delete", role: .destructive) { model.confirmGroupDeletion(deletion) }
            Button("Cancel", role: .cancel) { model.pendingGroupDeletion = nil }
        } message: { deletion in
            Text(deletion.message)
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

extension VaultSplitView {
    /// Sidebar context menu (design item 52); each command is disabled where
    /// Decision 15 refuses it. nil is All Entries, which stands for the root.
    @ViewBuilder
    func groupMenu(for group: GroupItem?) -> some View {
        Button("New Group…") {
            model.selectedGroupID = group?.id
            model.beginNewGroup()
        }
        .disabled(!canAddGroup(in: group))
        if let group {
            Button("Edit Group…") {
                model.selectedGroupID = group.id
                model.beginEditingSelectedGroup()
            }
            Button("Delete Group…") { model.requestDeleteGroup(group.id) }
                .disabled(!model.canDeleteGroup(group.id))
            if group.isRecycleBin {
                Divider()
                Button("Empty Recycle Bin…") { model.requestEmptyRecycleBin() }
                    .disabled(!model.canEmptyRecycleBin)
            }
        }
    }

    private func canAddGroup(in group: GroupItem?) -> Bool {
        guard model.isUnlocked else { return false }
        guard let group else { return true }
        return !group.isRecycleBin && !model.isInRecycleBin(group.id)
    }
}

/// Accepts dragged entries and groups on a sidebar row; highlights only when
/// the drop would be allowed, and checks again before moving.
private struct GroupDropTarget: ViewModifier {
    @Environment(VaultModel.self) private var model
    let groupID: UUID?
    @Binding var dropTarget: UUID??

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 2)
            .background {
                if dropTarget == .some(groupID), model.canDrop(on: groupID) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.25))
                }
            }
            .dropDestination(for: VaultItemRef.self) { items, _ in
                dropTarget = nil
                guard let item = items.first, model.canMove(item, to: groupID) else {
                    model.draggingItem = nil
                    return false
                }
                model.moveItem(item, to: groupID)
                return true
            } isTargeted: { targeted in
                if targeted {
                    dropTarget = .some(groupID)
                } else if dropTarget == .some(groupID) {
                    dropTarget = nil
                }
            }
    }
}
