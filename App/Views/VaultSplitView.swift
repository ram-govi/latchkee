import LatchkeeModel
import SwiftUI

/// Three-pane browser: groups, matching entries, entry details (design item 40).
struct VaultSplitView: View {
    @Environment(VaultModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedGroupID) {
                Label("All Entries", systemImage: "tray.full").tag(UUID?.none)
                OutlineGroup(model.groups, children: \.children) { group in
                    Label(group.name, systemImage: group.isRecycleBin ? "trash" : "folder")
                        .tag(Optional(group.id))
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            List(model.results, selection: $model.selectedEntryID) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                    Text(entry.userName.isEmpty ? entry.url : entry.userName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .tag(entry.id)
            }
            .overlay {
                if model.results.isEmpty {
                    ContentUnavailableView.search(text: model.searchText)
                }
            }
            .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 220, ideal: 280)
        } detail: {
            if let id = model.selectedEntryID, let entry = model.vault?.entry(id: id) {
                EntryDetailView(entry: entry)
                    .id(id)
            } else {
                ContentUnavailableView("No Entry Selected", systemImage: "key")
            }
        }
        .navigationTitle(model.vault?.name.isEmpty == false ? model.vault!.name : "Latchkee")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.lock() } label: { Label("Lock", systemImage: "lock") }
                    .help("Lock (⌘L)")
            }
        }
    }
}
