import SwiftUI

/// Sheet for switching between registered databases, with options to open
/// another, remove, or rename entries (design: multi-database support).
struct DatabaseSwitcherView: View {
    @Environment(DatabaseManager.self) private var manager
    @Environment(VaultModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var renamingInfo: DatabaseInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Databases")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .prominentGlassButton()
            }
            .padding(20)

            Divider().opacity(0.35)

            if manager.databases.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("No databases")
                        .font(.headline)
                    Text("Open a KeePass database to get started.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Open Database…") {
                        dismiss()
                        model.chooseDatabase()
                    }
                    .prominentGlassButton()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(40)
            } else {
                List {
                    ForEach(manager.databases) { info in
                        DatabaseRow(
                            info: info,
                            isActive: manager.activeDatabaseID == info.id,
                            isUnlocked: model.isDatabaseUnlocked(info.id),
                            hasMultiple: manager.hasMultiple
                        ) {
                            Task { switchTo(info.id) }
                        } onRemove: {
                            model.closeDatabase(info.id)
                        } onRename: {
                            renamingInfo = info
                        }
                    }
                }
                .listStyle(.inset)

                Divider().opacity(0.35)

                HStack(spacing: 10) {
                    Button("Open Another Database…") {
                        dismiss()
                        model.chooseDatabase()
                    }
                    .controlSize(.small)
                    .secondaryGlassButton()

                    Spacer()

                    if manager.hasMultiple {
                        Menu {
                            ForEach(manager.databases) { info in
                                if info.id != manager.activeDatabaseID {
                                    Button(info.name) {
                                        Task { switchTo(info.id) }
                                        dismiss()
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "square.on.square")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .menuIndicator(.hidden)
                        .controlSize(.small)
                        .help("Switch to another database")
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 460, height: 420)
        .floatingGlassPanel(cornerRadius: 22)
        .sheet(item: $renamingInfo) { info in
            RenameDatabaseView(info: info) { newName in
                if let id = info.id as UUID? {
                    manager.rename(id, to: newName)
                }
                renamingInfo = nil
            } onCancel: {
                renamingInfo = nil
            }
        }
    }

    private func switchTo(_ id: UUID) {
        model.switchToDatabase(id)
        dismiss()
    }
}

/// A single row in the database switcher list.
private struct DatabaseRow: View {
    let info: DatabaseInfo
    let isActive: Bool
    let isUnlocked: Bool
    let hasMultiple: Bool
    let onSwitch: () -> Void
    let onRemove: () -> Void
    let onRename: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isUnlocked ? "externaldrive.connected.badge.line.horizontal" : "externaldrive")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isUnlocked ? .green : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.name)
                        .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .lineLimit(1)
                    if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.green)
                    }
                }
                if let url = info.url {
                    Text(url.path)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 0)

            if isUnlocked {
                Button {
                    onSwitch()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Switch to “\(info.name)”")
                .disabled(isActive)
            }

            Button {
                onRemove()
            } label: {
                Image(systemName: "minus.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove from list")
            .disabled(!hasMultiple)

            Button {
                onRename()
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Rename")
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            if !isActive {
                onSwitch()
            }
        }
        .onHover { isHovered = $0 }
        .background {
            if isHovered && !isActive {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            }
        }
    }
}

/// Sheet for renaming a registered database.
private struct RenameDatabaseView: View {
    let info: DatabaseInfo
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(info: DatabaseInfo, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.info = info
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: info.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename “\(info.name)”")
                .font(.headline)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Rename") {
                    onSave(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .prominentGlassButton()
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
        .floatingGlassPanel(cornerRadius: 20)
    }
}
