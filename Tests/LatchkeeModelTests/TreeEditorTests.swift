import Foundation
import Testing
@testable import LatchkeeCore
@testable import LatchkeeModel

@Suite("Tree editor")
struct TreeEditorTests {
    static let mailID = UUID(uuidString: "12345678-9ABC-DEF0-1122-334455667788")!
    static let rootID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    static let bankingID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let bankID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let binID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let binnedID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func editor(_ xml: String = ModelViewTests.xml, minorVersion: UInt16 = 1) throws -> TreeEditor {
        let vault = try SyntheticVault.make(xml, binaries: [[1, 2, 3], [UInt8](repeating: 0, count: 2048)],
                                            minorVersion: minorVersion)
        return TreeEditor(document: vault.document, now: { now })
    }

    static func xml(replacingMeta old: String, with new: String) -> String {
        ModelViewTests.xml.replacingOccurrences(of: old, with: new)
    }

    static func secret(_ text: String) -> SecureBytes { SecureBytes(copying: Array(text.utf8)) }

    // MARK: History

    @Test func editCopiesEntryIntoHistory() throws {
        var editor = try Self.editor()
        let before = try #require(editor.vault.entry(id: Self.mailID))
        try editor.setField("Password", to: .protected(Self.secret("correct horse")), in: Self.mailID)

        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(ModelViewTests.string(entry.password) == "correct horse")
        #expect(entry.field("Password")?.isProtected == true)
        #expect(entry.times.lastModification == Self.now)
        #expect(entry.history.map(\.title) == ["Mail (old)", "Mail"])

        let snapshot = try #require(entry.history.last)
        #expect(ModelViewTests.string(snapshot.password) == "hunter2")
        #expect(snapshot.node.child(named: "History") == nil)
        #expect(snapshot.times == before.times)
        // Fields other than the edited one are untouched.
        #expect(entry.userName == "alice")
        #expect(entry.attachments == before.attachments)
    }

    @Test func unchangedEditRecordsNothing() throws {
        var editor = try Self.editor()
        let before = editor.document.root
        try editor.setField("UserName", to: .text("alice"), in: Self.mailID)
        try editor.setField("Password", to: .protected(Self.secret("hunter2")), in: Self.mailID)
        #expect(editor.document.root == before)
    }

    @Test func batchedChangesLeaveOneVersion() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) {
            $0.setField("Title", to: .text("Webmail"))
            $0.setField("UserName", to: .text("bob"))
            $0.setTags(["home", " ", "mail "])
            $0.setIconID(19)
        }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.title == "Webmail")
        #expect(entry.userName == "bob")
        #expect(entry.tags == ["home", "mail"])
        #expect(entry.iconID == 19)
        #expect(entry.history.count == 2)
    }

    @Test func customFieldsAddAndRemove() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) {
            $0.setField("Recovery", to: .protected(Self.secret("abc")))
            $0.removeField("Account")
            $0.removeField("URL")
        }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.customFields.map(\.key) == ["PIN", "Recovery"])
        #expect(entry.field("URL") == .text(""))
        // New strings go after the last string, before attachments.
        let names = entry.node.children.map(\.name)
        #expect(names.lastIndex(of: "String")! < names.firstIndex(of: "Binary")!)
    }

    @Test func historyTrimmedToMaxItems() throws {
        var editor = try Self.editor(Self.xml(replacingMeta: "<HistoryMaxItems>10</HistoryMaxItems>",
                                              with: "<HistoryMaxItems>2</HistoryMaxItems>"))
        for title in ["A", "B", "C"] {
            try editor.setField("Title", to: .text(title), in: Self.mailID)
        }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.title == "C")
        #expect(entry.history.map(\.title) == ["A", "B"])
    }

    @Test func zeroMaxItemsKeepsNoHistory() throws {
        var editor = try Self.editor(Self.xml(replacingMeta: "<HistoryMaxItems>10</HistoryMaxItems>",
                                              with: "<HistoryMaxItems>0</HistoryMaxItems>"))
        try editor.setField("Title", to: .text("A"), in: Self.mailID)
        #expect(try #require(editor.vault.entry(id: Self.mailID)).history.isEmpty)
    }

    @Test func negativeLimitsAreUnlimited() throws {
        var editor = try Self.editor(Self.xml(
            replacingMeta: "<HistoryMaxItems>10</HistoryMaxItems><HistoryMaxSize>6291456</HistoryMaxSize>",
            with: "<HistoryMaxItems>-1</HistoryMaxItems><HistoryMaxSize>-1</HistoryMaxSize>"))
        for i in 0..<15 { try editor.setField("Title", to: .text("T\(i)"), in: Self.mailID) }
        #expect(try #require(editor.vault.entry(id: Self.mailID)).history.count == 16)
    }

    @Test func historyTrimmedToMaxSize() throws {
        // Mail holds a 2,048-byte attachment; allow room for one snapshot of it only.
        let mail = try #require(try Self.editor().vault.entry(id: Self.mailID))
        let limit = TreeEditor.estimatedSize(mail.node.removingChildren(named: "History"),
                                             mail.binaries) + 16
        var editor = try Self.editor(Self.xml(replacingMeta: "<HistoryMaxSize>6291456</HistoryMaxSize>",
                                              with: "<HistoryMaxSize>\(limit)</HistoryMaxSize>"))
        try editor.setField("Title", to: .text("A"), in: Self.mailID)
        var entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.history.map(\.title) == ["Mail"])
        try editor.setField("Title", to: .text("B"), in: Self.mailID)
        entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.history.map(\.title) == ["A"])
    }

    // MARK: Adding

    @Test func addEntryPlacesItBeforeSubgroups() throws {
        var editor = try Self.editor()
        let id = try editor.addEntry(to: Self.rootID, title: "New", userName: "carol",
                                     password: Self.secret("pw"), url: "example.com", tags: ["a", "b"])
        let root = try #require(editor.vault.rootGroup)
        #expect(root.entries.map(\.title) == ["Mail", "New"])
        let names = root.node.children.map(\.name)
        #expect(names.lastIndex(of: "Entry")! < names.firstIndex(of: "Group")!)

        let entry = try #require(editor.vault.entry(id: id))
        #expect(entry.userName == "carol")
        #expect(entry.tags == ["a", "b"])
        // Tags sit before Times, where KeePass writes them.
        let entryNames = entry.node.children.map(\.name)
        #expect(entryNames.firstIndex(of: "Tags")! < entryNames.firstIndex(of: "Times")!)
        #expect(ModelViewTests.string(entry.password) == "pw")
        #expect(entry.field("Password")?.isProtected == true)
        #expect(entry.times.creation == Self.now)
        #expect(entry.times.expires == false)
        #expect(entry.history.isEmpty)
        #expect(editor.vault.entryReferences().contains { $0.id == id })
    }

    // MARK: Deleting and moving

    @Test func deleteMovesToRecycleBinThenRemoves() throws {
        var editor = try Self.editor()
        try editor.deleteEntry(Self.bankID)
        let bin = try #require(editor.group(id: Self.binID))
        #expect(bin.entries.map(\.title) == ["Deleted", "Bank"])
        let binned = try #require(editor.vault.entry(id: Self.bankID))
        #expect(binned.times.locationChanged == Self.now)
        #expect(KDBXValues.uuid(binned.node.child(named: "PreviousParentGroup")?.text) == Self.bankingID)
        #expect(binned.history.isEmpty)
        #expect(!editor.vault.entryReferences().contains { $0.id == Self.bankID })

        try editor.deleteEntry(Self.bankID)
        #expect(editor.vault.entry(id: Self.bankID) == nil)
        let deleted = try #require(editor.document.root.node(at: ["Root", "DeletedObjects"]))
        #expect(deleted.children.map { KDBXValues.uuid($0.child(named: "UUID")?.text) } == [Self.bankID])
        #expect(KDBXValues.date(deleted.children[0].child(named: "DeletionTime")?.text) == Self.now)
    }

    @Test func deleteWithoutRecycleBinRecordsDeletion() throws {
        var editor = try Self.editor(Self.xml(replacingMeta: "<RecycleBinEnabled>True</RecycleBinEnabled>",
                                              with: "<RecycleBinEnabled>False</RecycleBinEnabled>"))
        try editor.deleteEntry(Self.mailID)
        #expect(editor.vault.entry(id: Self.mailID) == nil)
        #expect(editor.document.root.node(at: ["Root", "DeletedObjects", "DeletedObject"]) != nil)
    }

    @Test func deleteCreatesMissingRecycleBin() throws {
        var editor = try Self.editor(Self.xml(
            replacingMeta: "<RecycleBinUUID>\(ModelViewTests.binID)</RecycleBinUUID>",
            with: "<RecycleBinUUID>AAAAAAAAAAAAAAAAAAAAAA==</RecycleBinUUID>"))
        try editor.deleteEntry(Self.mailID)
        let binID = try #require(editor.vault.recycleBinID)
        #expect(binID != Self.rootID)
        let bin = try #require(editor.group(id: binID))
        #expect(bin.name == "Recycle Bin")
        #expect(bin.entries.map(\.id) == [Self.mailID])
        #expect(editor.document.root.node(at: ["Meta", "RecycleBinChanged"]) != nil)
    }

    @Test func moveFindsTargetAfterIndicesShift() throws {
        // Removing Mail from the root group shifts Banking's child index.
        var editor = try Self.editor()
        try editor.moveEntry(Self.mailID, to: Self.bankingID)
        let banking = try #require(editor.group(id: Self.bankingID))
        #expect(banking.entries.map(\.title) == ["Bank", "Mail"])
        #expect(editor.vault.rootGroup?.entries.isEmpty == true)
        let moved = try #require(editor.vault.entry(id: Self.mailID))
        #expect(KDBXValues.uuid(moved.node.child(named: "PreviousParentGroup")?.text) == Self.rootID)
        #expect(moved.history.count == 1)
    }

    @Test func moveInKDBX40OmitsPreviousParentGroup() throws {
        var editor = try Self.editor(minorVersion: 0)
        try editor.moveEntry(Self.mailID, to: Self.bankingID)
        let moved = try #require(editor.vault.entry(id: Self.mailID))
        #expect(moved.node.child(named: "PreviousParentGroup") == nil)
        #expect(moved.times.locationChanged == Self.now)
    }

    @Test func moveToSameGroupDoesNothing() throws {
        var editor = try Self.editor()
        let before = editor.document.root
        try editor.moveEntry(Self.mailID, to: Self.rootID)
        #expect(editor.document.root == before)
    }

    @Test func unknownIDsThrow() throws {
        var editor = try Self.editor()
        let missing = UUID()
        #expect(throws: TreeEditError.entryNotFound(missing)) { try editor.setField("Title", to: .text("x"), in: missing) }
        #expect(throws: TreeEditError.entryNotFound(missing)) { try editor.deleteEntry(missing) }
        #expect(throws: TreeEditError.groupNotFound(missing)) { try editor.moveEntry(Self.mailID, to: missing) }
        #expect(throws: TreeEditError.groupNotFound(missing)) { try editor.addEntry(to: missing) }
    }

    // MARK: Custom fields (Decision 16, Phase 4 step 2)

    @Test(arguments: ["", "   ", "PIN", "Title", "Password", "Notes"])
    func renameRefusesInvalidNames(_ name: String) throws {
        var editor = try Self.editor()
        #expect(throws: TreeEditError.self) {
            try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in try c.renameField("Account", to: name) }
        }
        // A refused rename leaves the entry unchanged, with no History version.
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.customFields.map(\.key) == ["PIN", "Account"])
        #expect(entry.history.count == 1)
    }

    @Test func renameRefusesStandardAndMissingFields() throws {
        var editor = try Self.editor()
        #expect(throws: TreeEditError.invalidFieldName("Title")) {
            try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in try c.renameField("Title", to: "Name") }
        }
        #expect(throws: TreeEditError.invalidFieldName("Missing")) {
            try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in try c.renameField("Missing", to: "Other") }
        }
    }

    @Test func fieldNamedLikeAStandardFieldInOtherCaseIsAllowed() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in try c.renameField("Account", to: "password") }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.customFields.map(\.key) == ["PIN", "password"])
        #expect(ModelViewTests.string(entry.password) == "hunter2")
    }

    @Test func renameKeepsPositionAndValueAndTrims() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in try c.renameField("PIN", to: "  Card PIN ") }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.customFields.map(\.key) == ["Card PIN", "Account"])
        #expect(entry.field("Card PIN")?.isProtected == true)
    }

    @Test func removeThenRenameOntoTheRemovedNameInOneCommit() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            c.removeField("PIN")
            try c.renameField("Account", to: "PIN")
        }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.customFields == [CustomField(key: "PIN", value: .text("42"))])
        #expect(entry.history.count == 2)
    }

    @Test func oneFormSaveAddsOneHistoryVersion() throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            c.removeField("Account")
            try c.renameField("PIN", to: "Card PIN")
            c.setField("Card PIN", to: .protected(Self.secret("9999")))
            c.setField("Recovery code", to: .protected(Self.secret("r-123")))
            c.setField("Title", to: .text("Mail 2"))
        }
        let entry = try #require(editor.vault.entry(id: Self.mailID))
        #expect(entry.history.count == 2)
        #expect(entry.history.last?.customFields.map(\.key) == ["PIN", "Account"])
        #expect(entry.customFields.map(\.key) == ["Card PIN", "Recovery code"])
    }

    @Test func newEntryTakesFieldsWithoutHistory() throws {
        var editor = try Self.editor()
        let plain = try editor.addEntry(to: Self.bankingID, title: "Plain")
        let withFields = try editor.addEntry(to: Self.bankingID, title: "Fields") {
            $0.setField("Recovery code", to: .protected(Self.secret("r-1")))
        }
        #expect(editor.vault.entry(id: plain)?.customFields.isEmpty == true)
        let entry = try #require(editor.vault.entry(id: withFields))
        #expect(entry.history.isEmpty)
        #expect(entry.field("Recovery code")?.isProtected == true)
    }

    @Test func protectedFieldSurvivesSaveAndReopen() async throws {
        var editor = try Self.editor()
        try editor.updateEntry(Self.mailID) {
            $0.setField("Recovery code", to: .protected(Self.secret("r-123")))
        }
        let key = try CompositeKey(password: "test")
        let data = try await KDBX4Writer.serialize(editor.document, key: key)
        let reopened = Vault(document: try await KDBX4Reader.open(data: data, key: key))
        let field = try #require(reopened.entry(id: Self.mailID)?.field("Recovery code"))
        #expect(field.isProtected)
        if case .protected(let secret) = field {
            #expect(ModelViewTests.string(secret) == "r-123")
        }
    }

    // MARK: Saving

    @Test func editsSurviveWriteAndReopen() async throws {
        var editor = try Self.editor()
        try editor.setField("Password", to: .protected(Self.secret("new-secret")), in: Self.mailID)
        let added = try editor.addEntry(to: Self.bankingID, title: "Added", password: Self.secret("added-pw"))
        try editor.deleteEntry(Self.bankID)

        let key = try CompositeKey(password: "test")
        let data = try await KDBX4Writer.serialize(editor.document, key: key)
        let reopened = Vault(document: try await KDBX4Reader.open(data: data, key: key))

        let mail = try #require(reopened.entry(id: Self.mailID))
        #expect(ModelViewTests.string(mail.password) == "new-secret")
        #expect(mail.history.map { ModelViewTests.string($0.password) } == ["hunter1", "hunter2"])
        #expect(ModelViewTests.string(reopened.entry(id: added)?.password) == "added-pw")
        #expect(reopened.allEntries().map(\.entry.title).sorted() == ["Added", "Mail", "Visa"])
        #expect(reopened.entry(id: Self.bankID) != nil)  // in the recycle bin
    }
}

/// Opt-in: writes an edited copy of the KeePassXC fixture for checking with
/// `keepassxc-cli` (password "test"). Runs only when `LATCHKEE_INTEROP_DIR` is set.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LATCHKEE_INTEROP_DIR"] != nil))
struct TreeEditorInteropTests {
    @Test func writeEditedFixture() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LATCHKEE_INTEROP_DIR"]))
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../LatchkeeCoreTests/Fixtures/kxc-argon2d-aes.kdbx")
        let key = try CompositeKey(password: "test")
        var editor = TreeEditor(document: try await KDBX4Reader.open(data: Data(contentsOf: fixture), key: key))
        let vault = editor.vault
        let root = try #require(vault.rootGroup?.id)
        let first = try #require(vault.allEntries().first?.entry.id)

        try editor.updateEntry(first) {
            $0.setField("Password", to: .protected(SecureBytes(copying: Array("edited-pw".utf8))))
            $0.setField("Recovery", to: .text("code 1234"))
        }
        let added = try editor.addEntry(to: root, title: "Added by Latchkee", userName: "carol",
                                        password: SecureBytes(copying: Array("added-pw".utf8)))
        let doomed = try editor.addEntry(to: root, title: "To Delete")
        try editor.deleteEntry(doomed)
        _ = added

        let data = try await KDBX4Writer.serialize(editor.document, key: key)
        try data.write(to: directory.appendingPathComponent("edited.kdbx"))
    }
}
