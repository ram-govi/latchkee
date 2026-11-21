import Foundation
import Testing
import LatchkeeCore
@testable import LatchkeeModel

@Suite("Attachment files (Decision 14)")
struct AttachmentFileTests {
    @Test func readsAFileIntoSecureBytes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("latchkee-\(UUID()).txt")
        try Data("license key".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try AttachmentFile.read(url).unsafeCopy() == Array("license key".utf8))
    }

    @Test func emptyFileIsAllowed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("latchkee-\(UUID()).bin")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try AttachmentFile.read(url).count == 0)
    }

    @Test func missingFileOrFolderIsRefused() {
        #expect(throws: AttachmentFile.ReadError.self) {
            try AttachmentFile.read(URL(fileURLWithPath: "/nonexistent/\(UUID())"))
        }
        #expect(throws: AttachmentFile.ReadError.self) {
            try AttachmentFile.read(FileManager.default.temporaryDirectory)
        }
    }

    @Test(arguments: [
        ("a.txt", ["b.txt"], "a.txt"),
        ("a.txt", ["a.txt"], "a (2).txt"),
        ("a.txt", ["a.txt", "a (2).txt"], "a (3).txt"),
        ("README", ["README"], "README (2)"),
        ("archive.tar.gz", ["archive.tar.gz"], "archive.tar (2).gz"),
    ])
    func duplicateNamesGetANumberBeforeTheExtension(_ name: String, _ taken: [String], _ expected: String) {
        #expect(AttachmentFile.uniqueName(name, among: Set(taken)) == expected)
    }

    @Test func inlineTextOnlyForSmallValidUTF8() {
        #expect(AttachmentFile.inlineText(.plain(Array("-----BEGIN CERTIFICATE-----".utf8))) != nil)
        #expect(AttachmentFile.inlineText(.protected(SecureBytes(copying: Array("key".utf8)))) == "key")
        #expect(AttachmentFile.inlineText(.plain([])) == nil)
        #expect(AttachmentFile.inlineText(.plain([0xFF, 0xFE, 0x00])) == nil)
        #expect(AttachmentFile.inlineText(.plain([UInt8](repeating: 0x41, count: 64 * 1024))) != nil)
        #expect(AttachmentFile.inlineText(.plain([UInt8](repeating: 0x41, count: 64 * 1024 + 1))) == nil)
    }
}
