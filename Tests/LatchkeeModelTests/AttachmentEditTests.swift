import Foundation
import Testing
@testable import LatchkeeCore
@testable import LatchkeeModel

/// Attachment edits (Decisions 13 and 14, CUJs 6 and 8, Phase 4 step 4).
@Suite("Attachment edits")
struct AttachmentEditTests {
    typealias T = TreeEditorTests

    static func bytes(_ text: String) -> SecureBytes { SecureBytes(copying: Array(text.utf8)) }

    @Test func addingAppendsAProtectedItemEvenWhenEqualPlainOneExists() throws {
        var editor = try T.editor()
        // Pool item 0 is [1, 2, 3], unflagged.
        let ref = editor.appendProtectedBinary(SecureBytes(copying: [1, 2, 3]))
        #expect(ref == 2)
        try editor.updateEntry(T.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            try c.addAttachment(name: "copy.bin", ref: ref)
        }
        let pool = editor.document.innerHeader.binaries
        #expect(pool.count == 3)
        #expect(pool[2].isProtected)
        #expect(!pool[0].isProtected)
    }

    @Test func takenNameThrows() throws {
        var editor = try T.editor()
        let ref = editor.appendProtectedBinary(Self.bytes("x"))
        #expect(throws: TreeEditError.duplicateAttachmentName("scan.pdf")) {
            try editor.updateEntry(T.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
                try c.addAttachment(name: "scan.pdf", ref: ref)
            }
        }
    }

    @Test func newAttachmentGoesAfterExistingOnes() throws {
        var editor = try T.editor()
        let ref = editor.appendProtectedBinary(Self.bytes("cert"))
        try editor.updateEntry(T.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            try c.addAttachment(name: "server.crt", ref: ref)
        }
        let entry = try #require(editor.vault.entry(id: T.mailID))
        #expect(entry.attachments.map(\.name) == ["scan.pdf", "broken.bin", "server.crt"])
        let names = entry.node.children.map(\.name)
        #expect(names.lastIndex(of: "Binary")! < names.firstIndex(of: "History")!)
        if case .protected(let secret)? = entry.attachmentContent(named: "server.crt") {
            #expect(ModelViewTests.string(secret) == "cert")
        } else {
            Issue.record("attachment content missing or not protected")
        }
    }

    @Test func oneCommitWithTwoFilesAndAFieldChangeIsOneHistoryVersion() throws {
        var editor = try T.editor()
        let a = editor.appendProtectedBinary(Self.bytes("license"))
        let b = editor.appendProtectedBinary(Self.bytes("cert"))
        try editor.updateEntry(T.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            try c.addAttachment(name: "license.txt", ref: a)
            try c.addAttachment(name: "server.crt", ref: b)
            c.setField("Title", to: .text("Mail 2"))
        }
        #expect(editor.vault.entry(id: T.mailID)?.history.count == 2)
    }

    @Test func newEntryCreatedWithAttachmentsHasNoHistory() throws {
        var editor = try T.editor()
        let ref = editor.appendProtectedBinary(Self.bytes("k"))
        let id = try editor.addEntry(to: T.bankingID, title: "Key") { (c: inout EntryChanges) throws(TreeEditError) in
            try c.addAttachment(name: "id.key", ref: ref)
        }
        let entry = try #require(editor.vault.entry(id: id))
        #expect(entry.history.isEmpty)
        #expect(entry.attachments.map(\.name) == ["id.key"])
    }

    @Test func removingKeepsTheReferenceInTheNewHistoryVersion() throws {
        var editor = try T.editor()
        try editor.updateEntry(T.mailID) { $0.removeAttachment("scan.pdf") }
        let entry = try #require(editor.vault.entry(id: T.mailID))
        #expect(entry.attachments.map(\.name) == ["broken.bin"])
        #expect(entry.history.last?.attachments.map(\.name) == ["scan.pdf", "broken.bin"])
    }

    /// CUJ 6 end to end: added files survive save and reopen, protected.
    @Test func addedFilesSurviveSaveAndReopen() async throws {
        var editor = try T.editor()
        let ref = editor.appendProtectedBinary(Self.bytes("LICENSE-KEY-123"))
        try editor.updateEntry(T.mailID) { (c: inout EntryChanges) throws(TreeEditError) in
            try c.addAttachment(name: "license.txt", ref: ref)
        }
        let key = try CompositeKey(password: "test")
        let data = try await KDBX4Writer.serialize(editor.document, key: key)
        let reopened = Vault(document: try await KDBX4Reader.open(data: data, key: key))
        let mail = try #require(reopened.entry(id: T.mailID))
        guard case .protected(let secret)? = mail.attachmentContent(named: "license.txt") else {
            Issue.record("license.txt missing or not protected after reopen")
            return
        }
        #expect(ModelViewTests.string(secret) == "LICENSE-KEY-123")
        // The broken reference (Ref 9) is dropped on save; scan.pdf keeps its bytes.
        #expect(mail.attachments.map(\.name) == ["scan.pdf", "license.txt"])
        #expect(mail.attachments.first?.size == 2048)
    }
}
