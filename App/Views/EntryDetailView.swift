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

    private var headerCard: some View {
        let iconColor = KeePassIcon.color(for: entry.iconID)
        return HStack(spacing: 14) {
            Image(systemName: KeePassIcon.symbol(for: entry.iconID, default: KeePassIcon.entryDefault))
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 24))
                .foregroundStyle(iconColor)
                .frame(width: 52, height: 52)
                .background(iconColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(iconColor.opacity(0.32), lineWidth: 1)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .lineLimit(2)
                if let host = URL(string: entry.url)?.host(), !host.isEmpty {
                    Text(host)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !entry.userName.isEmpty {
                    Text(entry.userName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if let password = entry.password, password.count > 0 {
                    Button {
                        model.pasteboard.copySecret(password)
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Copy Password", systemImage: "key.fill")
                            Image(systemName: "key.fill")
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .secondaryGlassButton()
                    .help("Copy password (⇧⌘C); clears in 30 seconds")
                }

                Button {
                    model.beginEditingSelectedEntry()
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Edit", systemImage: "pencil")
                        Image(systemName: "pencil")
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                .prominentGlassButton()
                .help("Edit Entry (⌘E)")
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 16)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard

                if hasCredentials {
                    detailCard {
                        if !entry.title.isEmpty {
                            row("Title", entry.title)
                        }
                        if !entry.userName.isEmpty {
                            cardDivider(after: !entry.title.isEmpty)
                            row("User name", entry.userName, copyable: true)
                        }
                        if let secret = entry.password, secret.count > 0 {
                            cardDivider(after: !entry.title.isEmpty || !entry.userName.isEmpty)
                            SecretRow(label: "Password", secret: secret)
                        }
                        if !entry.url.isEmpty {
                            cardDivider(after: !entry.title.isEmpty || !entry.userName.isEmpty || (entry.password?.count ?? 0) > 0)
                            detailRow("URL") {
                                if let url = URL(string: entry.url), url.scheme != nil {
                                    Link(entry.url, destination: url)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                } else {
                                    Text(entry.url).textSelection(.enabled)
                                }
                            }
                        }
                        if !entry.tags.isEmpty {
                            cardDivider(after: true)
                            detailRow("Tags") {
                                HStack(spacing: 6) {
                                    ForEach(entry.tags, id: \.self) { tag in
                                        Text(tag)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.primary.opacity(0.07), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }

                if !entry.customFields.isEmpty {
                    sectionLabel("Fields")
                    detailCard {
                        ForEach(Array(entry.customFields.enumerated()), id: \.element.key) { index, field in
                            if index > 0 { cardDivider(after: true) }
                            switch field.value {
                            case .text(let text): row(field.key, text, copyable: true)
                            case .protected(let secret): SecretRow(label: field.key, secret: secret)
                            }
                        }
                    }
                }

                if !entry.notes.isEmpty {
                    sectionLabel("Notes")
                    detailCard {
                        Text(entry.notes)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                }

                if !entry.attachments.isEmpty {
                    sectionLabel("Attachments")
                    detailCard {
                        ForEach(Array(entry.attachments.enumerated()), id: \.element.name) { index, file in
                            if index > 0 { cardDivider(after: true) }
                            AttachmentDetailRow(entry: entry, file: file)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                        }
                    }
                }

                sectionLabel("History & Times")
                detailCard {
                    VStack(spacing: 0) {
                        if let created = entry.times.creation {
                            detailRow("Created") {
                                Text(created.formatted()).foregroundStyle(.secondary)
                            }
                            cardDivider(after: true)
                        }
                        if let modified = entry.times.lastModification {
                            detailRow("Modified") {
                                Text(modified.formatted()).foregroundStyle(.secondary)
                            }
                            cardDivider(after: true)
                        }
                        if entry.times.expires, let expiry = entry.times.expiry {
                            detailRow("Expires") {
                                Text(expiry.formatted()).foregroundStyle(.orange)
                            }
                            cardDivider(after: true)
                        }
                        detailRow("Previous versions") {
                            Text("\(entry.history.count)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private var hasCredentials: Bool {
        !entry.title.isEmpty
            || !entry.userName.isEmpty
            || (entry.password?.count ?? 0) > 0
            || !entry.url.isEmpty
            || !entry.tags.isEmpty
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    private func detailCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .glassCard(cornerRadius: 16)
    }

    @ViewBuilder
    private func cardDivider(after condition: Bool) -> some View {
        if condition {
            Divider().opacity(0.35).padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func detailRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String, copyable: Bool = false) -> some View {
        if !value.isEmpty {
            detailRow(label) {
                HStack(spacing: 8) {
                    Text(value).textSelection(.enabled)
                    if copyable {
                        Button {
                            model.pasteboard.copyPlain(value)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .foregroundStyle(.secondary)
                        }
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
            HStack(alignment: .center, spacing: 12) {
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)
                Spacer()
                HStack(spacing: 8) {
                    Text(revealed ?? String(repeating: "•", count: 10))
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Button(revealed == nil ? "Reveal" : "Hide") {
                        revealed = revealed == nil ? String(decoding: secret.unsafeCopy(), as: UTF8.self) : nil
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .medium))
                    Button {
                        model.pasteboard.copySecret(secret)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Copy \(label.lowercased()); clears in 30 seconds")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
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
            HStack {
                Text(file.name)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(file.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "missing")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if file.size != nil {
                    Button("Export…") { model.exportAttachment(of: entry, named: file.name) }
                        .buttonStyle(.borderless)
                        .help("Save a decrypted copy to a file you choose")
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
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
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