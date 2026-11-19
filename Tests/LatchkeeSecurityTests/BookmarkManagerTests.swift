import Foundation
@testable import LatchkeeSecurity
import Testing

@Suite("Bookmark manager")
final class BookmarkManagerTests {
    let directory: URL
    /// The same folder with symlinks resolved (`/private/var/...`), as stored paths are.
    let canonicalDirectory: URL
    let defaults: UserDefaults
    let suiteName = "latchkee.tests.bookmarks.\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("latchkee-bookmarks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suiteName)!
        canonicalDirectory = directory.canonicalFileURL
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private func manager() -> BookmarkManager {
        BookmarkManager(defaults: defaults, securityScoped: false)
    }

    private func makeFile(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("kdbx".utf8).write(to: url)
        return url.canonicalFileURL
    }

    @Test func remembersAndResolvesAFile() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file)
        #expect(record.kind == .file)
        let scoped = try bookmarks.resolve(record.id)
        #expect(scoped.url.path == file.path)
        #expect(scoped.databaseID == record.id)
    }

    @Test func choosingTheSamePathKeepsTheID() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let first = try bookmarks.remember(fileURL: file)
        let second = try bookmarks.remember(fileURL: file)
        #expect(first.id == second.id)
        #expect(bookmarks.records.count == 1)
    }

    @Test func recordsPersistAcrossInstances() throws {
        let file = try makeFile("a.kdbx")
        let record = try manager().remember(fileURL: file)
        var other = manager()
        other.lastDatabaseID = record.id
        other = manager()
        #expect(other.record(for: record.id) == record)
        #expect(other.lastDatabaseID == record.id)
    }

    @Test func followsAFileRenamedOnTheSameVolume() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file)
        let moved = canonicalDirectory.appendingPathComponent("renamed.kdbx")
        try FileManager.default.moveItem(at: file, to: moved)

        let scoped = try bookmarks.resolve(record.id)
        #expect(scoped.url.path == moved.path)
        #expect(bookmarks.record(for: record.id)?.path == moved.path)
        #expect(bookmarks.record(for: record.id)?.id == record.id)
    }

    @Test func deletedFileIsUnavailable() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file)
        try FileManager.default.removeItem(at: file)
        #expect(throws: BookmarkError.unavailable(path: file.path)) {
            try bookmarks.resolve(record.id)
        }
    }

    @Test func folderBookmarkReachesTheFileInside() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file, folderURL: directory)
        #expect(record.kind == .folder)
        #expect(try bookmarks.resolve(record.id).url.path == file.path)
    }

    @Test func folderThatDoesNotHoldTheFileFallsBackToAFileBookmark() throws {
        let file = try makeFile("a.kdbx")
        let record = try manager().remember(fileURL: file, folderURL: FileManager.default.temporaryDirectory)
        #expect(record.kind == .file)
    }

    @Test func forgetRemovesTheRecordAndLastID() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file)
        bookmarks.lastDatabaseID = record.id
        bookmarks.forget(record.id)
        #expect(bookmarks.records.isEmpty)
        #expect(bookmarks.lastDatabaseID == nil)
        #expect(throws: BookmarkError.notRemembered) { try bookmarks.resolve(record.id) }
    }

    @Test func refreshKeepsTheIDAfterTheFileIsReplaced() throws {
        let file = try makeFile("a.kdbx")
        let bookmarks = manager()
        let record = try bookmarks.remember(fileURL: file)
        let scoped = try bookmarks.resolve(record.id)
        // Simulate a save that swaps in a new file at the same path.
        let replacement = try makeFile("new.kdbx")
        _ = try FileManager.default.replaceItemAt(file, withItemAt: replacement)
        try bookmarks.refresh(scoped)
        #expect(try bookmarks.resolve(record.id).url.path == file.path)
    }

    @Test func localTemporaryDirectoryIsLocal() {
        #expect(directory.isOnLocalVolume)
    }
}
