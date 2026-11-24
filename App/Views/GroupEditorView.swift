import LatchkeeModel
import SwiftUI

/// The fields the group sheet changes (Decision 15).
struct GroupForm: Identifiable {
    let id = UUID()
    /// nil for a new group.
    let groupID: UUID?
    /// Where a new group goes.
    let parentID: UUID
    var name: String
    var notes: String
    var iconID: Int

    init(newIn parentID: UUID) {
        groupID = nil
        self.parentID = parentID
        name = ""
        notes = ""
        iconID = KeePassIcon.folderID
    }

    init(_ group: LatchkeeModel.Group) {
        groupID = group.id
        parentID = UUID()  // unused when editing
        name = group.name
        notes = group.notes
        iconID = group.iconID ?? KeePassIcon.folderID
    }

    var isNew: Bool { groupID == nil }

    /// Done is enabled; auto-lock commits only such a form.
    var canCommit: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// A permanent delete waiting for the user to confirm.
struct GroupDeletion: Identifiable, Equatable {
    enum Kind: Equatable {
        case group(UUID)
        case recycleBin
    }

    let kind: Kind
    let groups: Int
    let entries: Int

    var id: String {
        switch kind {
        case .group(let id): id.uuidString
        case .recycleBin: "recycle-bin"
        }
    }

    var title: String {
        switch kind {
        case .group: "Delete this group permanently?"
        case .recycleBin: "Empty the Recycle Bin?"
        }
    }

    /// "Delete N groups and M entries permanently? This can't be undone."
    var message: String {
        let parts = [
            groups > 0 ? "\(groups) \(groups == 1 ? "group" : "groups")" : nil,
            entries > 0 ? "\(entries) \(entries == 1 ? "entry" : "entries")" : nil,
        ].compactMap { $0 }
        let what = parts.isEmpty ? "everything in it" : parts.joined(separator: " and ")
        return "Delete \(what) permanently? This can't be undone."
    }
}

/// Sheet for creating or editing a group: name, notes, and a standard icon.
struct GroupEditorView: View {
    @Environment(VaultModel.self) private var model
    @Binding var form: GroupForm
    @FocusState private var nameFocused: Bool

    private let columns = Array(repeating: GridItem(.fixed(32), spacing: 6), count: 10)

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $form.name, prompt: Text("Required"))
                    .focused($nameFocused)
                Section("Notes") {
                    TextEditor(text: $form.notes)
                        .frame(minHeight: 60)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Notes")
                }
                Section("Icon") {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(KeePassIcon.pickerIDs, id: \.self) { iconID in
                            Button {
                                form.iconID = iconID
                            } label: {
                                Image(systemName: KeePassIcon.symbol(for: iconID, default: KeePassIcon.groupDefault))
                                    .foregroundStyle(KeePassIcon.color(for: iconID))
                                    .frame(width: 28, height: 28)
                                    .background(form.iconID == iconID ? KeePassIcon.color(for: iconID).opacity(0.22) : .clear,
                                                in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Icon \(iconID)")
                            .accessibilityAddTraits(form.iconID == iconID ? .isSelected : [])
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.editingGroup = nil }
                    .keyboardShortcut(.cancelAction)
                    .secondaryGlassButton()
                Button(form.isNew ? "Add Group" : "Done") { model.commitGroup(form) }
                    .keyboardShortcut(.defaultAction)
                    .prominentGlassButton()
                    .disabled(!form.canCommit)
            }
            .padding(16)
        }
        .frame(width: 440, height: 480)
        .navigationTitle(form.isNew ? "New Group" : "Edit Group")
        .onAppear { nameFocused = true }
    }
}
