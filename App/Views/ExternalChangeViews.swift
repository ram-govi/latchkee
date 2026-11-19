import SwiftUI

/// Shown when the database changed on disk and there are no unsaved edits (CUJ 5).
struct ExternalChangeBanner: View {
    @Environment(VaultModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Database updated externally")
                    .font(.headline)
                Text("Another app or computer changed this file. Reload to see its changes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Not Now") { model.dismissExternalChange() }
            Button("Reload") { Task { await model.reloadFromDisk() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Database updated externally")
    }
}

/// Shown when the database changed on disk while there are unsaved edits, so
/// neither side silently overwrites the other (CUJ 5).
struct ConflictSheet: View {
    @Environment(VaultModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text("The database changed on disk")
                    .font(.title3.weight(.semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
            Text("Another app or computer saved “\(model.databaseURL?.lastPathComponent ?? "this database")” while you have unsaved changes. Saving now would overwrite their changes.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Reload to use the version on disk, or save your version as a separate copy and merge later.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel", role: .cancel) { model.showsConflictSheet = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save as Copy…") { Task { await model.saveCopy() } }
                Button("Reload and Discard Changes", role: .destructive) {
                    Task { await model.reloadFromDisk() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
