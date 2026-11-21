import AppKit
import LatchkeeCore
import LatchkeeModel
import SwiftUI

/// Read-only entry details. Secrets stay in `SecureBytes` and become a `String`
/// only while "Reveal" is on (design item 40). Copies go through
/// `PasteboardService`: secrets are concealed and cleared after 30 seconds.
struct EntryDetailView: View {
    let entry: Entry
    @Environment(VaultModel.self) private var model

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: KeePassIcon.symbol(for: entry.iconID, default: KeePassIcon.entryDefault))
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 24))
                .foregroundStyle(.tint)
                .frame(width: 48, height: 48)
                .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                if let host = URL(string: entry.url)?.host(), !host.isEmpty {
                    Text(host).foregroundStyle(.secondary)
                } else if !entry.userName.isEmpty {
                    Text(entry.userName).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    var body: some View {
        Form {
            Section {
                header
            }
            Section {
                row("Title", entry.title)
                row("User name", entry.userName, copyable: true)
                SecretRow(label: "Password", secret: entry.password)
                if !entry.url.isEmpty {
                    LabeledContent("URL") {
                        if let url = URL(string: entry.url), url.scheme != nil {
                            Link(entry.url, destination: url)
                        } else {
                            Text(entry.url).textSelection(.enabled)
                        }
                    }
                }
                if !entry.tags.isEmpty {
                    row("Tags", entry.tags.joined(separator: ", "))
                }
            }
            if !entry.customFields.isEmpty {
                Section("Fields") {
                    ForEach(entry.customFields, id: \.key) { field in
                        switch field.value {
                        case .text(let text): row(field.key, text, copyable: true)
                        case .protected(let secret): SecretRow(label: field.key, secret: secret)
                        }
                    }
                }
            }
            if !entry.notes.isEmpty {
                Section("Notes") {
                    Text(entry.notes).textSelection(.enabled)
                }
            }
            if !entry.attachments.isEmpty {
                Section("Attachments") {
                    ForEach(entry.attachments, id: \.name) { file in
                        AttachmentDetailRow(entry: entry, file: file)
                    }
                }
            }
            Section("History and times") {
                if let created = entry.times.creation { LabeledContent("Created", value: created.formatted()) }
                if let modified = entry.times.lastModification { LabeledContent("Modified", value: modified.formatted()) }
                if entry.times.expires, let expiry = entry.times.expiry {
                    LabeledContent("Expires", value: expiry.formatted())
                }
                LabeledContent("Previous versions", value: "\(entry.history.count)")
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem {
                Button { model.beginEditingSelectedEntry() } label: { Label("Edit", systemImage: "pencil") }
                    .help("Edit Entry (⌘E)")
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String, copyable: Bool = false) -> some View {
        if !value.isEmpty {
            LabeledContent(label) {
                HStack {
                    Text(value).textSelection(.enabled)
                    if copyable {
                        Button {
                            model.pasteboard.copyPlain(value)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .help("Copy \(label.lowercased())")
                    }
                }
            }
        }
    }
}

/// Masked secret with a Reveal toggle. The decoded `String` exists only while
/// revealed and is dropped when hidden or when the view goes away.
private struct SecretRow: View {
    let label: String
    let secret: SecureBytes?
    @Environment(VaultModel.self) private var model
    @State private var revealed: String?

    var body: some View {
        if let secret, secret.count > 0 {
            LabeledContent(label) {
                HStack {
                    Text(revealed ?? String(repeating: "•", count: 10))
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Button(revealed == nil ? "Reveal" : "Hide") {
                        revealed = revealed == nil ? String(decoding: secret.unsafeCopy(), as: UTF8.self) : nil
                    }
                    .buttonStyle(.borderless)
                    Button {
                        model.pasteboard.copySecret(secret)
                    } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Copy \(label.lowercased()); clears in 30 seconds")
                }
            }
            .onDisappear { revealed = nil }
        }
    }
}

/// One attachment in the inspector (Decision 14): name, size, Export…, and,
/// for a text file of at most 64 KiB, its text with a Copy button. The text is
/// made when the row appears and dropped when it disappears; it can't be
/// selected, so the only copy path is the concealed one.
private struct AttachmentDetailRow: View {
    let entry: Entry
    let file: AttachmentMetadata
    @Environment(VaultModel.self) private var model
    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(file.name) {
                HStack {
                    Text(file.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "missing")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if file.size != nil {
                        Button("Export…") { model.exportAttachment(of: entry, named: file.name) }
                            .buttonStyle(.borderless)
                            .help("Save a decrypted copy to a file you choose")
                    }
                }
            }
            if let text {
                HStack(alignment: .top) {
                    ScrollView {
                        Text(text)
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                    .padding(8)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Text of \(file.name)")
                    Button {
                        if let content = entry.attachmentContent(named: file.name) { model.copyAttachmentText(content) }
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy the text (cleared from the clipboard after 30 seconds)")
                    .accessibilityLabel("Copy text of \(file.name)")
                }
            }
        }
        .onAppear { text = entry.attachmentContent(named: file.name).flatMap(AttachmentFile.inlineText) }
        .onDisappear { text = nil }
    }
}
