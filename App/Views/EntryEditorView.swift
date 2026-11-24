import LatchkeeCore
import LatchkeeModel
import SwiftUI

/// One custom field row in the editor (Decision 16).
struct FieldRow: Identifiable, Equatable {
    let id = UUID()
    /// The field's name when the form opened; nil for a row added in the form.
    let originalName: String?
    var name: String
    /// Like the password, a `String` only while the sheet is open.
    var value: String
    var isProtected: Bool

    var nameRow: CustomFieldNames.Row { CustomFieldNames.Row(originalName: originalName, name: name) }
    var trimmedName: String { nameRow.trimmedName }
    var isRenamed: Bool { nameRow.isRenamed }
}

/// One attachment row in the editor: a file already in the entry, or one added
/// in the form, held in `SecureBytes` until Done (Decision 14).
struct AttachmentRow: Identifiable {
    let id = UUID()
    var name: String
    let size: Int
    /// The bytes of a file added in this form; nil for an existing attachment.
    let pending: SecureBytes?

    var isLarge: Bool { size >= AttachmentFile.warningSize }
}

/// The fields the editor sheet changes.
///
/// The password and custom field values are `String`s only while the sheet is
/// open, like Reveal in the detail view; they go back into `SecureBytes` on
/// commit. The sheet edits the model's copy (`VaultModel.editingEntry`), so
/// auto-lock commits what the user typed.
struct EntryForm: Identifiable {
    let id = UUID()
    /// nil for a new entry.
    let entryID: UUID?
    let groupID: UUID
    var title: String
    var userName: String
    var password: String
    var url: String
    var notes: String
    var tags: String
    var fields: [FieldRow] = []
    /// Original names of fields removed in the form, removed first on commit.
    var removedFields: [String] = []
    var attachments: [AttachmentRow] = []
    /// Names of existing attachments removed in the form.
    var removedAttachments: [String] = []
    /// Why the last Add File failed, shown in the sheet.
    var attachmentError: String?

    init(newIn groupID: UUID) {
        entryID = nil
        self.groupID = groupID
        title = ""
        userName = ""
        password = ""
        url = ""
        notes = ""
        tags = ""
    }

    init(_ entry: Entry) {
        entryID = entry.id
        groupID = UUID()  // unused when editing
        title = entry.title
        userName = entry.userName
        password = entry.password.map { String(decoding: $0.unsafeCopy(), as: UTF8.self) } ?? ""
        url = entry.url
        notes = entry.notes
        tags = entry.tags.joined(separator: ", ")
        attachments = entry.attachments.map { AttachmentRow(name: $0.name, size: $0.size ?? 0, pending: nil) }
        fields = entry.customFields.map { field in
            switch field.value {
            case .text(let text):
                FieldRow(originalName: field.key, name: field.key, value: text, isProtected: false)
            case .protected(let secret):
                FieldRow(originalName: field.key, name: field.key,
                         value: String(decoding: secret.unsafeCopy(), as: UTF8.self), isProtected: true)
            }
        }
    }

    /// Adds a file read into `SecureBytes`, renamed with " (2)" and so on if
    /// the entry already has that name (Question 7).
    mutating func addAttachment(named name: String, bytes: SecureBytes) {
        let unique = AttachmentFile.uniqueName(name, among: Set(attachments.map(\.name)))
        attachments.append(AttachmentRow(name: unique, size: bytes.count, pending: bytes))
    }

    mutating func removeAttachment(_ id: AttachmentRow.ID) {
        guard let i = attachments.firstIndex(where: { $0.id == id }) else { return }
        if attachments[i].pending == nil { removedAttachments.append(attachments[i].name) }
        attachments.remove(at: i)
    }

    mutating func addField() {
        fields.append(FieldRow(originalName: nil, name: "", value: "", isProtected: false))
    }

    mutating func removeField(_ id: FieldRow.ID) {
        guard let i = fields.firstIndex(where: { $0.id == id }) else { return }
        if let original = fields[i].originalName { removedFields.append(original) }
        fields.remove(at: i)
    }

    /// Clears the secret `String`s before the form is dropped.
    mutating func clearSecrets() {
        password = ""
        for i in fields.indices { fields[i].value = "" }
    }

    /// The Decision 16 problem with a row's name, as shown under the row.
    func fieldError(_ row: FieldRow) -> String? {
        guard let index = fields.firstIndex(where: { $0.id == row.id }) else { return nil }
        switch CustomFieldNames.problem(at: index, in: fields.map(\.nameRow)) {
        case nil: return nil
        case .empty: return "Enter a field name."
        case .standard(let name): return "“\(name)” is a standard field name."
        case .duplicate(let name): return "Another field is already named “\(name)”."
        case .swap: return "Rename one of these fields first; two fields can't swap names in one edit."
        }
    }

    var hasFieldErrors: Bool { CustomFieldNames.problems(fields.map(\.nameRow)).contains { $0 != nil } }

    /// Done is enabled; auto-lock commits only such a form.
    var canCommit: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !hasFieldErrors
    }

    var isNew: Bool { entryID == nil }

    var tagList: [String] {
        tags.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Sheet for creating or editing an entry (⌘N, ⌘E). Done applies the changes
/// to the open database in memory; ⌘S writes them to disk.
struct EntryEditorView: View {
    @Environment(VaultModel.self) private var model
    /// The model's copy (`VaultModel.editingEntry`), so every keystroke is
    /// what auto-lock commits.
    @Binding var form: EntryForm
    @State private var revealsPassword = false
    @State private var showsGenerator = false
    @FocusState private var focusedField: Field?

    enum Field { case title }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Title", text: $form.title, prompt: Text("Required"))
                        .focused($focusedField, equals: .title)
                    TextField("User name", text: $form.userName)
                        .textContentType(.username)
                    LabeledContent("Password") {
                        HStack(spacing: 6) {
                            Group {
                                if revealsPassword {
                                    TextField("Password", text: $form.password)
                                } else {
                                    SecureField("Password", text: $form.password)
                                }
                            }
                            .labelsHidden()
                            .font(.body.monospaced())
                            .textContentType(.password)
                            Button {
                                revealsPassword.toggle()
                            } label: {
                                Image(systemName: revealsPassword ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.borderless)
                            .help(revealsPassword ? "Hide password" : "Show password")
                            .accessibilityLabel(revealsPassword ? "Hide password" : "Show password")
                            Button {
                                showsGenerator = true
                            } label: {
                                Image(systemName: "wand.and.sparkles")
                            }
                            .buttonStyle(.borderless)
                            .help("Generate a password")
                            .accessibilityLabel("Generate a password")
                            .popover(isPresented: $showsGenerator, arrowEdge: .trailing) {
                                PasswordGeneratorView { generated in
                                    form.password = generated
                                    showsGenerator = false
                                }
                            }
                        }
                    }
                    TextField("Website", text: $form.url, prompt: Text("https://example.com"))
                        .textContentType(.URL)
                    TextField("Tags", text: $form.tags, prompt: Text("Separate with commas"))
                }
                fieldsSection
                attachmentsSection
                Section("Notes") {
                    TextEditor(text: $form.notes)
                        .font(.body)
                        .frame(minHeight: 90)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Notes")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if !form.isNew {
                    Text("Done keeps the current version in the entry's history.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .secondaryGlassButton()
                Button(form.isNew ? "Add Entry" : "Done") {
                    model.commit(form)
                    form.clearSecrets()
                }
                .keyboardShortcut(.defaultAction)
                .prominentGlassButton()
                .disabled(!form.canCommit)
            }
            .padding(16)
        }
        .frame(width: 560, height: 600)
        .navigationTitle(form.isNew ? "New Entry" : "Edit Entry")
        .onAppear { focusedField = .title }
        .onDisappear { form.clearSecrets() }
    }

    /// Custom fields (Decision 16): name, value, protect, remove.
    private var fieldsSection: some View {
        Section {
            ForEach($form.fields) { $row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        TextField("Name", text: $row.name, prompt: Text("Name"))
                            .labelsHidden()
                            .frame(width: 150)
                            .accessibilityLabel("Field name")
                        Group {
                            if row.isProtected {
                                SecureField("Value", text: $row.value)
                            } else {
                                TextField("Value", text: $row.value)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(row.trimmedName.isEmpty ? "Field value" : "\(row.trimmedName) value")
                        Toggle(isOn: $row.isProtected) {
                            Image(systemName: row.isProtected ? "lock.fill" : "lock.open")
                        }
                        .toggleStyle(.button)
                        .buttonStyle(.borderless)
                        .help(row.isProtected ? "Protected: hidden and encrypted in memory" : "Protect this field")
                        .accessibilityLabel("Protected")
                        Button {
                            form.removeField(row.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this field")
                        .accessibilityLabel("Remove field \(row.trimmedName)")
                    }
                    if let error = form.fieldError(row) {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            Button {
                form.addField()
            } label: {
                Label("Add Field", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Fields")
        }
    }

    /// Attachments (Decision 14): name, size, Remove; Add File… or drop files
    /// here. Added files are flagged and held in `SecureBytes`.
    private var attachmentsSection: some View {
        Section {
            ForEach(form.attachments) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: "paperclip").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(row.size), countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Button {
                            form.removeAttachment(row.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this attachment")
                        .accessibilityLabel("Remove attachment \(row.name)")
                    }
                    if row.isLarge {
                        Text("Large file. Every save and unlock handles it in full, which takes longer.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            if let error = form.attachmentError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Button {
                model.chooseAttachments()
            } label: {
                Label("Add File…", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Attachments")
        } footer: {
            Text("Drop files here to attach them. Attached files are encrypted with the database.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.addAttachments(files)
            return true
        }
    }

    private func close() {
        form.clearSecrets()
        model.editingEntry = nil
    }
}

/// Generator options, remembered between uses (design item 27).
struct PasswordGeneratorView: View {
    let use: (String) -> Void

    @AppStorage("generatorLength") private var length = PasswordGenerator.defaultLength
    @AppStorage("generatorLowercase") private var lowercase = true
    @AppStorage("generatorUppercase") private var uppercase = true
    @AppStorage("generatorDigits") private var digits = true
    @AppStorage("generatorSymbols") private var symbols = true
    @AppStorage("generatorExcludeLookAlikes") private var excludeLookAlikes = false
    @State private var candidate = ""

    private var generator: PasswordGenerator {
        var sets: PasswordGenerator.CharacterSets = []
        if lowercase { sets.insert(.lowercase) }
        if uppercase { sets.insert(.uppercase) }
        if digits { sets.insert(.digits) }
        if symbols { sets.insert(.symbols) }
        return PasswordGenerator(length: length, characterSets: sets, excludeLookAlikes: excludeLookAlikes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(candidate.isEmpty ? "Choose at least one character set" : candidate)
                    .font(.body.monospaced())
                    .foregroundStyle(candidate.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    regenerate()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Generate another")
                .accessibilityLabel("Generate another password")
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            strength

            LabeledContent("Length") {
                HStack {
                    Slider(value: Binding(get: { Double(length) }, set: { length = Int($0) }),
                           in: Double(PasswordGenerator.lengthRange.lowerBound)...Double(PasswordGenerator.lengthRange.upperBound),
                           step: 1)
                    .accessibilityLabel("Length")
                    .accessibilityValue("\(length) characters")
                    Text("\(length)")
                        .monospacedDigit()
                        .frame(width: 32, alignment: .trailing)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Toggle("Lowercase (a–z)", isOn: $lowercase)
                    Toggle("Uppercase (A–Z)", isOn: $uppercase)
                }
                GridRow {
                    Toggle("Digits (0–9)", isOn: $digits)
                    Toggle("Symbols (!@#…)", isOn: $symbols)
                }
            }
            Toggle("Avoid look-alike characters (I l 1 | O 0 o)", isOn: $excludeLookAlikes)

            HStack {
                Spacer()
                Button("Use Password") {
                    use(candidate)
                    candidate = ""
                }
                .keyboardShortcut(.defaultAction)
                .disabled(candidate.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 380)
        .onAppear(perform: regenerate)
        .onChange(of: generator) { regenerate() }
        .onDisappear { candidate = "" }
    }

    private var strength: some View {
        let bits = generator.entropyBits
        let (label, tint): (String, Color) = switch bits {
        case ..<50: ("Weak", .red)
        case ..<80: ("Fair", .orange)
        case ..<110: ("Strong", .green)
        default: ("Very strong", .green)
        }
        return HStack(spacing: 8) {
            Gauge(value: min(bits, 128), in: 0...128) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
                .tint(tint)
            Text("\(label) · \(Int(bits)) bits")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Strength: \(label), \(Int(bits)) bits")
    }

    private func regenerate() {
        guard let secret = try? generator.generate() else {
            candidate = ""
            return
        }
        candidate = String(decoding: secret.unsafeCopy(), as: UTF8.self)
        secret.wipe()
    }
}
