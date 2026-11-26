import LatchkeeModel
import SwiftUI

/// Search-and-copy bar: type, pick with the arrow keys, Return copies the
/// password, Command-Return copies the user name, Escape closes.
struct CommandBarView: View {
    let close: () -> Void
    let openMainWindow: () -> Void

    @Environment(VaultModel.self) private var model
    @State private var query = ""
    @State private var results: [EntryReference] = []
    @State private var selection = 0
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                TextField("Search Latchkee", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .focused($fieldFocused)
                    .disabled(!model.isUnlocked)
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onKeyPress(.return, phases: .down) { press in
                        copySelected(userName: press.modifiers.contains(.command))
                        return .handled
                    }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            Group {
                if model.isUnlocked {
                    resultsList
                } else {
                    lockedState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            footer
        }
        .frame(width: 620, height: 380)
        .commandBarGlass()
        .onAppear { fieldFocused = true }
        .task(id: query) { await search() }
        .task(id: model.isUnlocked) {
            await search()
            fieldFocused = true
        }
    }

    // MARK: Parts

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { offset, entry in
                        row(entry, selected: offset == selection)
                            .id(offset)
                            .onTapGesture { selection = offset; copySelected(userName: false) }
                    }
                }
                .padding(8)
            }
            .overlay {
                if results.isEmpty {
                    Text(query.isEmpty ? "Type to search titles, users, and websites." : "No matches for “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: selection) { _, new in proxy.scrollTo(new) }
        }
    }

    private func row(_ entry: EntryReference, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: KeePassIcon.symbol(for: entry.iconID, default: KeePassIcon.entryDefault))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(selected ? .white : KeePassIcon.color(for: entry.iconID))
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                    .lineLimit(1)
                Text([entry.userName, URL(string: entry.url)?.host() ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer()
            if entry.groupPath.count > 1 {
                Text(entry.groupPath.last ?? "")
                    .font(.caption)
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .foregroundStyle(selected ? .white : .primary)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }

    private var lockedState: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(model.databaseURL == nil ? "No database is open." : "Latchkee is locked.")
                .font(.headline)
            if let message = model.errorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            HStack {
                if model.isTouchIDEnrolled {
                    Button {
                        model.unlockWithTouchID()
                    } label: {
                        Label("Unlock with Touch ID", systemImage: "touchid")
                    }
                    .keyboardShortcut(.defaultAction)
                }
                Button(model.databaseURL == nil ? "Open Latchkee" : "Unlock in Latchkee…", action: openMainWindow)
            }
        }
        .padding()
    }

    private var footer: some View {
        HStack(spacing: 16) {
            hint("↩", "Copy password")
            hint("⌘↩", "Copy username")
            hint("esc", "Close")
            Spacer()
            Text("Clipboard clears in 15 s")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(label)
        }
    }

    // MARK: Actions

    private func search() async {
        guard model.isUnlocked else { results = []; return }
        let found = await model.quickSearch(query)
        guard !Task.isCancelled else { return }
        results = found
        selection = 0
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        selection = min(max(selection + delta, 0), results.count - 1)
        return .handled
    }

    private func copySelected(userName: Bool) {
        guard results.indices.contains(selection) else { return }
        let id = results[selection].id
        if userName { model.copyUserName(of: id) } else { model.copyPassword(of: id) }
        close()
    }
}

private extension View {
    /// The bar floats over other apps' windows: Liquid Glass on macOS 26 and
    /// later, the HUD-style material before that.
    @ViewBuilder
    func commandBarGlass() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .clipShape(shape)
        }
    }
}
