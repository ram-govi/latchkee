import LatchkeeCore
import LatchkeeModel
import SwiftUI

/// The fields the editor sheet changes. Custom fields and attachments are kept
/// as they are (design item 29: attachments aren't edited in Phase 3).
///
/// The password is a `String` only while the sheet is open, like Reveal in the
/// detail view; it goes back into `SecureBytes` on commit.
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
    @State var form: EntryForm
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
                Button(form.isNew ? "Add Entry" : "Done") {
                    model.commit(form)
                    form.password = ""
                }
                .keyboardShortcut(.defaultAction)
                .disabled(form.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
        }
        .frame(width: 520, height: 520)
        .navigationTitle(form.isNew ? "New Entry" : "Edit Entry")
        .onAppear { focusedField = .title }
        .onDisappear { form.password = "" }
    }

    private func close() {
        form.password = ""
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
