import Foundation
import Testing
@testable import LatchkeeCore
@testable import LatchkeeModel

/// Group edits (Decision 15, CUJ 7, Phase 4 step 3).
@Suite("Group edits")
struct GroupEditTests {
    typealias T = TreeEditorTests
    static let cardsID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let visaID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!

    static func deletedObjects(_ editor: TreeEditor) -> [(id: UUID?, time: String?)] {
        editor.document.root.node(at: ["Root", "DeletedObjects"])?.children(named: "DeletedObject").map {
            (KDBXValues.uuid($0.child(named: "UUID")?.text), $0.child(named: "DeletionTime")?.text)
        } ?? []
    }

    static func parentID(of id: UUID, in editor: TreeEditor) -> UUID? {
        func find(_ group: Group) -> UUID? {
            if group.groups.contains(where: { $0.id == id }) || group.entries.contains(where: { $0.id == id }) {
                return group.id
            }
            return group.groups.lazy.compactMap(find).first
        }
        return editor.vault.rootGroup.flatMap(find)
    }

    // MARK: Refused

    @Test func refusedMoves() throws {
        var editor = try T.editor()
        #expect(throws: TreeEditError.invalidMove) { try editor.moveGroup(T.bankingID, to: T.bankingID) }
        #expect(throws: TreeEditError.invalidMove) { try editor.moveGroup(T.bankingID, to: Self.cardsID) }
        #expect(throws: TreeEditError.invalidMove) { try editor.moveGroup(T.rootID, to: T.bankingID) }
        #expect(throws: TreeEditError.invalidMove) { try editor.moveGroup(T.binID, to: T.bankingID) }
        #expect(throws: TreeEditError.invalidMove) { try editor.addGroup(to: T.binID, name: "Inside bin") }
    }

    @Test func refusedDeletes() throws {
        var editor = try T.editor()
        #expect(throws: TreeEditError.cannotDelete) { try editor.deleteGroup(T.rootID) }
        #expect(throws: TreeEditError.cannotDelete) { try editor.deleteGroup(T.binID) }
        // Make Cards (inside Banking) the bin: Banking now contains the bin.
        var nested = try T.editor(T.xml(replacingMeta: "<RecycleBinUUID>\(ModelViewTests.binID)</RecycleBinUUID>",
                                        with: "<RecycleBinUUID>AAAAAAAAAAAAAAAAAAAABA==</RecycleBinUUID>"))
        #expect(throws: TreeEditError.cannotDelete) { try nested.deleteGroup(T.bankingID) }
    }

    @Test func emptyingAMissingOrDisabledBinIsRefused() throws {
        var off = try T.editor(T.xml(replacingMeta: "<RecycleBinEnabled>True</RecycleBinEnabled>",
                                     with: "<RecycleBinEnabled>False</RecycleBinEnabled>"))
        #expect(throws: TreeEditError.cannotDelete) { try off.emptyRecycleBin() }
        var missing = try T.editor(T.xml(replacingMeta: "<RecycleBinUUID>\(ModelViewTests.binID)</RecycleBinUUID>",
                                         with: "<RecycleBinUUID>AAAAAAAAAAAAAAAAAAAAAA==</RecycleBinUUID>"))
        #expect(throws: TreeEditError.cannotDelete) { try missing.emptyRecycleBin() }
    }

    // MARK: Add and edit

    @Test func addGroupAppendsUnderTheParent() throws {
        var editor = try T.editor()
        let id = try editor.addGroup(to: T.bankingID, name: "Savings")
        let banking = try #require(editor.group(id: T.bankingID))
        #expect(banking.groups.map(\.name) == ["Cards", "Savings"])
        let added = try #require(editor.group(id: id))
        #expect(added.iconID == 48)
        #expect(added.times.creation == T.now)
    }

    @Test func updateGroupSetsFieldsAndModificationTime() throws {
        var editor = try T.editor()
        try editor.updateGroup(T.bankingID, name: "Finance", notes: "Accounts", iconID: 37)
        var group = try #require(editor.group(id: T.bankingID))
        #expect(group.name == "Finance")
        #expect(group.notes == "Accounts")
        #expect(group.iconID == 37)
        #expect(group.times.lastModification == T.now)

        try editor.updateGroup(T.bankingID, name: "Finance", notes: "", iconID: 37)
        group = try #require(editor.group(id: T.bankingID))
        #expect(group.node.child(named: "Notes") == nil)
    }

    @Test func standardIconRemovesCustomIcon() throws {
        var editor = try T.editor(T.xml(replacingMeta: "<Name>Banking</Name>",
                                        with: "<Name>Banking</Name><IconID>48</IconID><CustomIconUUID>AAAAAAAAAAAAAAAAAAAAEA==</CustomIconUUID>"))
        try editor.updateGroup(T.bankingID, name: "Banking", notes: "", iconID: 48)
        #expect(editor.group(id: T.bankingID)?.node.child(named: "CustomIconUUID") != nil)
        try editor.updateGroup(T.bankingID, name: "Banking", notes: "", iconID: 12)
        #expect(editor.group(id: T.bankingID)?.node.child(named: "CustomIconUUID") == nil)
    }

    @Test func unchangedUpdateLeavesTheGroupAlone() throws {
        var editor = try T.editor()
        // Banking has no IconID in the sample, so the first call is a change.
        try editor.updateGroup(T.bankingID, name: "Banking", notes: "", iconID: 48)
        let once = try #require(editor.group(id: T.bankingID)).node
        try editor.updateGroup(T.bankingID, name: "Banking", notes: "", iconID: 48)
        #expect(editor.group(id: T.bankingID)?.node == once)
    }

    // MARK: Moves

    @Test func movingAGroupSetsLocationAndPreviousParent() throws {
        var editor = try T.editor()
        try editor.moveGroup(Self.cardsID, to: T.rootID)
        #expect(Self.parentID(of: Self.cardsID, in: editor) == T.rootID)
        let cards = try #require(editor.group(id: Self.cardsID))
        #expect(KDBXValues.uuid(cards.node.child(named: "PreviousParentGroup")?.text) == T.bankingID)
        #expect(cards.times.locationChanged == T.now)
        let names = cards.node.children.map(\.name)
        if let previous = names.firstIndex(of: "PreviousParentGroup"), let times = names.firstIndex(of: "Times") {
            #expect(previous < times)
        }
        // Its entry moved with it.
        #expect(Self.parentID(of: Self.visaID, in: editor) == Self.cardsID)
    }

    @Test func kdbx40OmitsPreviousParentGroup() throws {
        var editor = try T.editor(minorVersion: 0)
        try editor.moveGroup(Self.cardsID, to: T.rootID)
        #expect(editor.group(id: Self.cardsID)?.node.child(named: "PreviousParentGroup") == nil)
    }

    @Test func movingToTheCurrentParentChangesNothing() throws {
        var editor = try T.editor()
        let before = editor.document.root
        try editor.moveGroup(Self.cardsID, to: T.bankingID)
        #expect(editor.document.root == before)
    }

    // MARK: Deletes

    @Test func deletingAGroupOutsideTheBinMovesItIn() throws {
        var editor = try T.editor()
        try editor.deleteGroup(T.bankingID)
        #expect(Self.parentID(of: T.bankingID, in: editor) == T.binID)
        #expect(Self.deletedObjects(editor).isEmpty)
    }

    @Test func deletingAGroupInsideTheBinIsPermanentAndRecordsEverything() throws {
        var editor = try T.editor()
        try editor.deleteGroup(T.bankingID)
        try editor.deleteGroup(Self.cardsID)  // two levels inside the bin now
        #expect(editor.group(id: Self.cardsID) == nil)
        let records = Self.deletedObjects(editor)
        #expect(Set(records.compactMap(\.id)) == [Self.cardsID, Self.visaID])
        #expect(Set(records.map(\.time)).count == 1)
    }

    @Test func entryInASubgroupOfTheBinIsDeletedPermanently() throws {
        var editor = try T.editor()
        try editor.deleteGroup(T.bankingID)
        try editor.deleteEntry(Self.visaID)
        #expect(editor.vault.entry(id: Self.visaID) == nil)
        #expect(Self.deletedObjects(editor).map(\.id) == [Self.visaID])
    }

    @Test func permanentDeleteWithTheBinOffRecordsNestedItemsAtOneTime() throws {
        var editor = try T.editor(T.xml(replacingMeta: "<RecycleBinEnabled>True</RecycleBinEnabled>",
                                        with: "<RecycleBinEnabled>False</RecycleBinEnabled>"))
        try editor.deleteGroup(T.bankingID)
        let records = Self.deletedObjects(editor)
        #expect(Set(records.compactMap(\.id)) == [T.bankingID, T.bankID, Self.cardsID, Self.visaID])
        #expect(Set(records.map(\.time)).count == 1)
    }

    @Test func emptyingTheBinLeavesItEmptyAndRecordsEachItem() throws {
        var editor = try T.editor()
        try editor.deleteGroup(T.bankingID)
        #expect(editor.deletionCounts(of: T.binID) == (groups: 2, entries: 3))
        try editor.emptyRecycleBin()
        let bin = try #require(editor.group(id: T.binID))
        #expect(bin.groups.isEmpty && bin.entries.isEmpty)
        #expect(Set(Self.deletedObjects(editor).compactMap(\.id))
                == [T.binnedID, T.bankingID, T.bankID, Self.cardsID, Self.visaID])
    }

    @Test func deletedGroupNamedInMetaIsReset() throws {
        let cards = "AAAAAAAAAAAAAAAAAAAABA=="
        var editor = try T.editor(T.xml(
            replacingMeta: "<RecycleBinEnabled>True</RecycleBinEnabled>",
            with: "<RecycleBinEnabled>False</RecycleBinEnabled><EntryTemplatesGroup>\(cards)</EntryTemplatesGroup>"
                + "<LastSelectedGroup>\(cards)</LastSelectedGroup><LastTopVisibleGroup>AAAAAAAAAAAAAAAAAAAAAg==</LastTopVisibleGroup>"))
        try editor.deleteGroup(Self.cardsID)
        let meta = try #require(editor.document.root.child(named: "Meta"))
        #expect(KDBXValues.uuid(meta.child(named: "LastSelectedGroup")?.text) == KDBXValues.zeroUUID)
        #expect(KDBXValues.uuid(meta.child(named: "EntryTemplatesGroup")?.text) == KDBXValues.zeroUUID)
        #expect(meta.child(named: "EntryTemplatesGroupChanged") != nil)
        // Banking was not deleted, so the pointer to it stays.
        #expect(KDBXValues.uuid(meta.child(named: "LastTopVisibleGroup")?.text) == T.bankingID)
    }

    @Test func isInsideCoversGroupsAndEntriesAtAnyDepth() throws {
        let editor = try T.editor()
        #expect(editor.isInside(Self.visaID, group: T.bankingID))
        #expect(editor.isInside(Self.cardsID, group: T.bankingID))
        #expect(editor.isInside(T.bankingID, group: T.bankingID))
        #expect(!editor.isInside(T.mailID, group: T.bankingID))
    }
}
