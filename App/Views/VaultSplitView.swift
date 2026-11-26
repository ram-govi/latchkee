import AppKit
import LatchkeeModel
import SwiftUI

/// Floating Liquid Glass workspace: inset glass sidebar, top command/search bar,
/// and frosted two-pane entries + detail canvas.
struct VaultSplitView: View {
    @Environment(VaultModel.self) private var model
    @Environment(DatabaseManager.self) private var databaseManager
    @Environment(\.openSettings) private var openSettings
    @State private var confirmsPermanentDelete = false
    /// The sidebar row a drag is over (`nil` UUID is All Entries).
    @State private var dropTarget: UUID??
    @State private var showsSidebar = true
    /// Filters which groups appear in the sidebar outline.
    @State private var groupFilter = ""
    /// IDs of groups currently expanded in the sidebar outline.
    @State private var expandedGroupIDs: Set<UUID> = []
    /// User-chosen sidebar width in points; restored across launches.
    @State private var sidebarWidth: CGFloat = 280
    /// Whether a drag-resize of the sidebar divider is in progress.
    @State private var isResizingSidebar = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        ZStack {
            AmbientVaultBackdrop()

            HStack(spacing: 0) {
                if showsSidebar {
                    sidebar
                        .frame(minWidth: 200, idealWidth: sidebarWidth, maxWidth: 440)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                // Resizable divider between sidebar and main canvas.
                if showsSidebar {
                    sidebarDivider
                        .transition(.opacity)
                }

                VStack(spacing: 12) {
                    topBar
                    mainCanvas
                        .overlay(alignment: .bottomTrailing) {
                            ClipboardCountdownPill()
                                .padding(16)
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, databaseManager.hasMultiple ? 0 : 12)
            .padding([.horizontal, .bottom], 12)
        }
        .animation(.snappy(duration: 0.22), value: showsSidebar)
        .background {
            // Hidden button to capture ⌘F for focusing the floating search bar.
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
        .sheet(item: Binding(get: { model.editingEntry }, set: { model.editingEntry = $0 })) { initial in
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

    // MARK: - Floating Glass Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Leave breathing room at the top-left for macOS traffic lights.
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(vaultTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(model.hasUnsavedChanges ? "Edited · Unsaved" : "KDBX 4 · Unlocked")
                        .font(.system(size: 11))
                        .foregroundStyle(model.hasUnsavedChanges ? Color.orange : .secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                // Quick database switcher button
                Button {
                    model.showingDatabaseSwitcher = true
                } label: {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Manage databases…")
            }
            .padding(.top, databaseManager.hasMultiple ? 14 : 36)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // MARK: Vault section
                    VStack(alignment: .leading, spacing: 3) {
                        sidebarSectionHeader("VAULT")
                        SidebarItemRow(
                            title: "All Entries",
                            systemImage: "tray.full",
                            count: model.totalEntryCount,
                            isSelected: !model.showsBookmarksOnly && model.selectedGroupID == nil
                        ) {
                            model.selectAllEntries()
                        }
                        .modifier(GroupDropTarget(groupID: nil, dropTarget: $dropTarget))
                        .contextMenu { groupMenu(for: nil) }

                        SidebarItemRow(
                            title: "Bookmarks",
                            systemImage: "bookmark.fill",
                            count: model.bookmarkedEntryCount,
                            isSelected: model.showsBookmarksOnly,
                            iconTint: .orange
                        ) {
                            model.selectBookmarks()
                        }

                        ForEach(model.bookmarkedGroupItems) { group in
                            SidebarItemRow(
                                title: group.name,
                                systemImage: group.isRecycleBin ? "trash" : KeePassIcon.symbol(for: group.iconID, default: KeePassIcon.groupDefault),
                                count: model.entryCount(for: group.id),
                                isSelected: !model.showsBookmarksOnly && model.selectedGroupID == group.id,
                                isRecycleBin: group.isRecycleBin,
                                iconTint: KeePassIcon.color(for: group.iconID, default: .cyan),
                                bookmarkColor: model.groupBookmarkColor(for: group.id),
                                depth: 1
                            ) {
                                model.selectGroup(group.id)
                            }
                            .contextMenu { groupMenu(for: group) }
                        }
                    }

                    // MARK: Groups section
                    if !model.groups.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                sidebarSectionHeader("GROUPS")
                                Spacer(minLength: 0)
                                // Collapse / Expand All
                                Menu {
                                    Button("Collapse All Groups") {
                                        collapseAllGroups()
                                    }
                                    Button("Expand All Groups") {
                                        expandAllGroups()
                                    }
                                } label: {
                                    Image(systemName: "rectangle.compress.vertical")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .menuIndicator(.hidden)
                                .help("Collapse / Expand All Groups")
                                .disabled(model.groups.allSatisfy { $0.children?.isEmpty ?? true })

                                // New Group
                                Button {
                                    model.beginNewGroup()
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("New Group (⇧⌘N)")
                                .disabled(!model.canAddGroup)
                                .padding(.trailing, 4)
                            }

                            // Group filter field
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)

                                TextField("Filter groups", text: $groupFilter)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))

                                if !groupFilter.isEmpty {
                                    Button {
                                        groupFilter = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )

                            let filtered = filteredTopLevelGroups()
                            if filtered.isEmpty && !groupFilter.isEmpty {
                                // Empty state while filtering
                                VStack(alignment: .center, spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 22))
                                        .foregroundStyle(.tertiary)
                                    Text("No matching groups")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Text("Try a different keyword.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                            } else {
                                ForEach(filtered) { group in
                                    SidebarGroupBranch(
                                        group: group,
                                        depth: 0,
                                        dropTarget: $dropTarget,
                                        expandedGroupIDs: $expandedGroupIDs,
                                        groupMenu: { groupMenu(for: $0) }
                                    )
                                }
                            }
                        }
                    } else {
                        // Empty state when no groups exist at all
                        VStack(alignment: .center, spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 22))
                                .foregroundStyle(.tertiary)
                            Text("No groups yet")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Create one to organize your entries.")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .onAppear {
                expandedGroupIDs = Set(allGroupIDs())
            }
            .onChange(of: model.groups) { _, _ in
                // Keep newly added groups expanded by default; never collapse
                // a group the user has explicitly collapsed.
                expandedGroupIDs.formUnion(Set(allGroupIDs()))
            }

            // Bottom vault status card (inspired by the sidebar footer pill).
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Vault")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(model.totalEntryCount) \(model.totalEntryCount == 1 ? "entry" : "entries")")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(model.hasUnsavedChanges ? Color.orange : Color.accentColor)
                            .frame(width: max(18, geo.size.width * (model.totalEntryCount > 0 ? 0.72 : 0.15)))
                    }
                }
                .frame(height: 4)
            }
            .padding(11)
            .glassCard(cornerRadius: 12)
            .padding(10)
        }
        .frame(maxHeight: .infinity)
        .floatingGlassPanel(cornerRadius: 22)
    }

    /// Draggable vertical divider that lets the user resize the sidebar width.
    private var sidebarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
            .background(
                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(width: 3)
            )
            .onHover { isHovered in
                if isHovered {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isResizingSidebar = true
                        let newWidth = sidebarWidth + value.translation.width
                        sidebarWidth = max(200, min(440, newWidth))
                    }
                    .onEnded { _ in
                        isResizingSidebar = false
                    }
            )
    }

    private func sidebarSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
    }

    // MARK: - Top Floating Glass Bar

    private var topBar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            // Left: Sidebar toggle + Pill search field
            HStack(spacing: 10) {
                Button {
                    showsSidebar.toggle()
                } label: {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsSidebar ? "Hide Sidebar" : "Show Sidebar")
                .accessibilityLabel(showsSidebar ? "Hide Sidebar" : "Show Sidebar")

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("Search titles, users, websites, notes…", text: $model.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .focused($searchFocused)

                    if !model.searchText.isEmpty {
                        Button {
                            model.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    } else {
                        GlassKeycap(text: "⌘F")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }

            Spacer(minLength: 8)

            // Right: Circular glass action buttons
            HStack(spacing: 8) {
                GlassToolbarIconButton(
                    systemImage: "plus",
                    label: "New Entry (⌘N)",
                    isEmphasized: true
                ) {
                    model.beginNewEntry()
                }
                .disabled(!model.canAddEntry)

                GlassToolbarIconButton(
                    systemImage: "square.and.arrow.down",
                    label: "Save (⌘S)",
                    badgeDot: model.hasUnsavedChanges
                ) {
                    Task { await model.saveChanges() }
                }
                .disabled(!model.hasUnsavedChanges || model.isSaving)

                GlassToolbarIconButton(
                    systemImage: "lock",
                    label: "Lock Vault (⌘L)"
                ) {
                    model.requestLock()
                }

                GlassToolbarIconButton(
                    systemImage: "gearshape",
                    label: "Settings"
                ) {
                    openSettings()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .floatingGlassPanel(cornerRadius: 22)
    }

    // MARK: - Main Frosted Content Canvas

    private var mainCanvas: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            // Canvas Header
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: model.showsBookmarksOnly ? "bookmark.fill" : (model.selectedGroupID == nil ? "tray.full" : "folder.fill"))
                            .font(.system(size: 11))
                        Text(model.hasUnsavedChanges ? "Unsaved edits" : "Encrypted KDBX 4")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(model.hasUnsavedChanges ? Color.orange : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                    Text(model.showsBookmarksOnly ? "Bookmarks" : (model.selectedGroupName ?? "All Entries"))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .lineLimit(1)

                    Text(canvasSubtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // Scope selector pill when a group is selected
                if let groupName = model.selectedGroupName {
                    Picker("Search Scope", selection: $model.searchScope) {
                        Text("All Entries").tag(VaultModel.SearchScope.allEntries)
                        Text(groupName).tag(VaultModel.SearchScope.selectedGroup)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 240)
                }

                if model.hasUnsavedChanges {
                    Button {
                        Task { await model.saveChanges() }
                    } label: {
                        Label("Save Changes", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .prominentGlassButton()
                    .disabled(model.isSaving)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider().opacity(0.35)

            // Two-pane Entries List + Entry Detail Inspector
            HStack(spacing: 0) {
                entriesListPane
                    .frame(minWidth: 250, idealWidth: 290, maxWidth: 330)

                Divider().opacity(0.35)

                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frostedContentCanvas(cornerRadius: 22)
    }

    private var canvasSubtitle: String {
        let count = model.results.count
        let noun = count == 1 ? "entry" : "entries"
        if !model.searchText.isEmpty {
            return "\(count) matching \(noun) for “\(model.searchText)”"
        }
        return "\(count) \(noun) in this view"
    }

    private var entriesListPane: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(model.results) { entry in
                    EntryListRow(
                        entry: entry,
                        isSelected: model.selectedEntryID == entry.id,
                        showsGroupPath: model.isSearchingAllEntries || model.showsBookmarksOnly,
                        bookmarkColor: model.bookmarkColor(for: entry.id)
                    )
                    .onTapGesture {
                        model.selectedEntryID = entry.id
                    }
                    .draggable(model.beginDrag(.entry(entry.id)))
                    .contextMenu {
                        Button("Copy Username") {
                            model.selectedEntryID = entry.id
                            model.copyUserName()
                        }
                        .disabled(entry.userName.isEmpty)
                        Button("Copy Password") {
                            model.selectedEntryID = entry.id
                            model.copyPassword()
                        }
                        Divider()
                        Button(model.isBookmarked(entry.id) ? "Remove Bookmark" : "Bookmark") {
                            model.toggleBookmark(entry.id)
                        }
                        Menu("Highlight Color") {
                            ForEach(BookmarkColor.allCases) { color in
                                Button {
                                    model.setBookmark(entry.id, color: color)
                                } label: {
                                    Label(color.label, systemImage: model.bookmarkColor(for: entry.id) == color ? "checkmark" : "circle.fill")
                                }
                            }
                            if model.isBookmarked(entry.id) {
                                Divider()
                                Button("Clear Highlight") {
                                    model.setBookmark(entry.id, color: nil)
                                }
                            }
                        }
                        Divider()
                        Button("Edit…") {
                            model.selectedEntryID = entry.id
                            model.beginEditingSelectedEntry()
                        }
                        Button("Delete…", role: .destructive) {
                            model.selectedEntryID = entry.id
                            requestDelete()
                        }
                    }
                }
            }
            .padding(10)
        }
        .overlay {
            if model.results.isEmpty {
                if model.searchText.isEmpty {
                    ContentUnavailableView(
                        model.showsBookmarksOnly ? "No Bookmarks" : "No Entries",
                        systemImage: model.showsBookmarksOnly ? "bookmark" : "tray",
                        description: Text(model.showsBookmarksOnly
                            ? "Bookmark entries to keep your frequently used items here."
                            : "This group has no entries.")
                    )
                } else {
                    ContentUnavailableView.search(text: model.searchText)
                }
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let id = model.selectedEntryID, let entry = model.vault?.entry(id: id) {
            EntryDetailView(entry: entry)
                .id(id)
        } else {
            ContentUnavailableView {
                Label("No Entry Selected", systemImage: "key.fill")
            } description: {
                Text("Select an entry from the list to view or copy its credentials.")
            }
        }
    }

    // MARK: - Actions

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

    // MARK: - Sidebar group outline helpers

    /// Every group ID in the outline, top-level and nested.
    private func allGroupIDs() -> [UUID] {
        var ids: [UUID] = []
        func collect(_ groups: [GroupItem]) {
            for group in groups {
                ids.append(group.id)
                if let children = group.children { collect(children) }
            }
        }
        collect(model.groups)
        return ids
    }

    /// Top-level groups matching the filter (or all when the filter is empty).
    private func filteredTopLevelGroups() -> [GroupItem] {
        guard !groupFilter.isEmpty else { return model.groups }
        let query = groupFilter.lowercased()
        return model.groups.filter { group in
            group.name.lowercased().contains(query)
        }
    }

    private func collapseAllGroups() {
        expandedGroupIDs.removeAll()
    }

    private func expandAllGroups() {
        expandedGroupIDs = Set(allGroupIDs())
    }
}

// MARK: - Sidebar Subviews

private struct SidebarItemRow: View {
    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    /// When true (Recycle Bin), the row uses a muted, distinct style.
    var isRecycleBin: Bool = false
    var iconTint: Color = .accentColor
    var bookmarkColor: BookmarkColor? = nil
    var depth: Int = 0
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let bookmarkColor {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(bookmarkColor.color)
                        .frame(width: 3, height: 14)
                }

                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(textColor)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let bookmarkColor {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(bookmarkColor.color)
                }

                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(countColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(countBadgeBackground, in: Capsule())
                }
            }
            .padding(.leading, CGFloat(depth * 14) + 10)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.40), lineWidth: 1)
                        )
                } else if let bookmarkColor {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(bookmarkColor.color.opacity(isHovered ? (colorScheme == .dark ? 0.16 : 0.12) : (colorScheme == .dark ? 0.09 : 0.06)))
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var iconColor: Color {
        if isSelected { return Color.accentColor }
        if isRecycleBin { return Color.red.opacity(0.75) }
        return iconTint
    }

    private var textColor: Color {
        if isSelected { return .primary }
        if isRecycleBin { return tertiaryColor }
        return .primary
    }

    private var countColor: Color {
        if isSelected { return .primary }
        if isRecycleBin { return tertiaryColor.opacity(0.85) }
        return tertiaryColor
    }

    /// True tertiary label color (a `Color`, not the `.tertiary` shape style).
    private var tertiaryColor: Color {
        Color(nsColor: .tertiaryLabelColor)
    }

    private var countBadgeBackground: Color {
        Color.primary.opacity(isSelected ? 0.14 : 0.05)
    }
}

private struct SidebarGroupBranch<MenuContent: View>: View {
    @Environment(VaultModel.self) private var model
    let group: GroupItem
    let depth: Int
    @Binding var dropTarget: UUID??
    /// Shared expansion set so "Collapse / Expand All" drives every branch.
    @Binding var expandedGroupIDs: Set<UUID>
    @ViewBuilder let groupMenu: (GroupItem?) -> MenuContent

    private var isExpanded: Bool {
        expandedGroupIDs.contains(group.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                if let children = group.children, !children.isEmpty {
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            if expandedGroupIDs.contains(group.id) {
                                expandedGroupIDs.remove(group.id)
                            } else {
                                expandedGroupIDs.insert(group.id)
                            }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 14, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                SidebarItemRow(
                    title: group.name,
                    systemImage: group.isRecycleBin ? "trash" : KeePassIcon.symbol(for: group.iconID, default: KeePassIcon.groupDefault),
                    count: model.entryCount(for: group.id),
                    isSelected: !model.showsBookmarksOnly && model.selectedGroupID == group.id,
                    isRecycleBin: group.isRecycleBin,
                    iconTint: KeePassIcon.color(for: group.iconID, default: .cyan),
                    bookmarkColor: model.groupBookmarkColor(for: group.id),
                    depth: depth
                ) {
                    model.selectGroup(group.id)
                }
                .draggable(model.beginDrag(.group(group.id)))
                .modifier(GroupDropTarget(groupID: group.id, dropTarget: $dropTarget))
                .contextMenu { groupMenu(group) }
            }

            if isExpanded, let children = group.children {
                ForEach(children) { child in
                    SidebarGroupBranch(
                        group: child,
                        depth: depth + 1,
                        dropTarget: $dropTarget,
                        expandedGroupIDs: $expandedGroupIDs,
                        groupMenu: groupMenu
                    )
                }
            }
        }
    }
}

// MARK: - Entry List Row

private struct EntryListRow: View {
    let entry: EntryReference
    let isSelected: Bool
    let showsGroupPath: Bool
    let bookmarkColor: BookmarkColor?

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let badgeColor = KeePassIcon.color(for: entry.iconID)
        HStack(spacing: 11) {
            if let bookmarkColor {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(bookmarkColor.color)
                    .frame(width: 3.5)
                    .padding(.vertical, 2)
            }

            Image(systemName: KeePassIcon.symbol(for: entry.iconID, default: KeePassIcon.entryDefault))
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(badgeColor)
                .frame(width: 32, height: 32)
                .background(
                    badgeColor.opacity(isSelected ? 0.24 : (colorScheme == .dark ? 0.16 : 0.12)),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(badgeColor.opacity(isSelected ? 0.45 : 0.18), lineWidth: 0.75)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? "(untitled)" : entry.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                let subtitle = entry.userName.isEmpty ? entry.url : entry.userName
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if showsGroupPath, entry.groupPath.count > 1 {
                    Label(entry.groupPath.dropFirst().joined(separator: " › "), systemImage: "folder")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)

            if let bookmarkColor {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(bookmarkColor.color)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.42), lineWidth: 1)
                    )
            } else if let bookmarkColor {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(bookmarkColor.color.opacity(isHovered ? (colorScheme == .dark ? 0.18 : 0.13) : (colorScheme == .dark ? 0.11 : 0.08)))
            } else if isHovered {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

// MARK: - Notifications & Context Menus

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
            Divider()
            Button(model.isGroupBookmarked(group.id) ? "Remove Bookmark" : "Bookmark Folder") {
                model.toggleGroupBookmark(group.id)
            }
            Menu("Highlight Color") {
                ForEach(BookmarkColor.allCases) { color in
                    Button {
                        model.setGroupBookmark(group.id, color: color)
                    } label: {
                        Label(color.label, systemImage: model.groupBookmarkColor(for: group.id) == color ? "checkmark" : "circle.fill")
                    }
                }
                if model.isGroupBookmarked(group.id) {
                    Divider()
                    Button("Clear Highlight") {
                        model.setGroupBookmark(group.id, color: nil)
                    }
                }
            }
            Divider()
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
            .background {
                if dropTarget == .some(groupID), model.canDrop(on: groupID) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.25))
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
