import Foundation
import Testing
@testable import LatchkeeSecurity

@Suite("Persistence")
final class PersistenceServiceTests {
    let root: URL
    let database: URL
    let service: PersistenceService

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("latchkee-persistence-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("db"), withIntermediateDirectories: true)
        database = root.appendingPathComponent("db/Vault.kdbx").canonicalFileURL
        try Data("version 1".utf8).write(to: database)
        service = PersistenceService(backupDirectory: root.appendingPathComponent("backups"), maxBackups: 3)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func contents() throws -> String { String(decoding: try Data(contentsOf: database), as: UTF8.self) }

    func otherFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: database.deletingLastPathComponent().path)
            .filter { $0 != "Vault.kdbx" }
    }

    @Test(arguments: [PersistenceService.Method.replace, .rename])
    func savesAndBacksUp(method: PersistenceService.Method) throws {
        let loaded = try FileFingerprint.read(database)
        let saved = try service.save(Data("version 2".utf8), to: database, expected: loaded,
                                     backupKey: "id", method: method)
        #expect(try contents() == "version 2")
        #expect(saved.matches(try FileFingerprint.read(database)))
        #expect(try otherFiles().isEmpty)  // no temporary file left behind

        let backups = service.backups(for: "id")
        #expect(backups.count == 1)
        #expect(backups.first.map { String(decoding: try! Data(contentsOf: $0), as: UTF8.self) } == "version 1")
        #expect(backups.first?.lastPathComponent.hasPrefix("Vault ") == true)
        let mode = try FileManager.default.attributesOfItem(atPath: backups[0].path)[.posixPermissions] as? Int
        #expect(mode == 0o600)

        // The returned fingerprint is good for the next save.
        try service.save(Data("version 3".utf8), to: database, expected: saved, backupKey: "id", method: method)
        #expect(try contents() == "version 3")
    }

    @Test(arguments: [PersistenceService.Method.replace, .rename])
    func refusesWhenChangedOnDisk(method: PersistenceService.Method) throws {
        let loaded = try FileFingerprint.read(database)
        try Data("written by a sync client".utf8).write(to: database)
        #expect(throws: SaveError.changedOnDisk) {
            try self.service.save(Data("mine".utf8), to: self.database, expected: loaded,
                                  backupKey: "id", method: method)
        }
        #expect(try contents() == "written by a sync client")
        #expect(service.backups(for: "id").isEmpty)
        #expect(try otherFiles().isEmpty)
    }

    @Test func refusesWhenDeleted() throws {
        let loaded = try FileFingerprint.read(database)
        try FileManager.default.removeItem(at: database)
        #expect(throws: SaveError.changedOnDisk) {
            try self.service.save(Data("mine".utf8), to: self.database, expected: loaded, backupKey: "id")
        }
    }

    @Test func onlyTheHashDecidesAChange() throws {
        let loaded = try FileFingerprint.read(database)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)],
                                              ofItemAtPath: database.path)
        try service.save(Data("version 2".utf8), to: database, expected: loaded, backupKey: "id")
        #expect(try contents() == "version 2")
    }

    @Test func keepsNewestBackups() throws {
        var fingerprint = try FileFingerprint.read(database)
        for version in 2...6 {
            fingerprint = try service.save(Data("version \(version)".utf8), to: database,
                                           expected: fingerprint, backupKey: "id")
        }
        let kept = service.backups(for: "id").map { String(decoding: try! Data(contentsOf: $0), as: UTF8.self) }
        #expect(kept == ["version 3", "version 4", "version 5"])
        // Backups of another database are kept apart.
        #expect(service.backups(for: "other").isEmpty)
    }

    @Test func recoveryCopiesSurvivePruning() throws {
        let recovery = try service.saveRecovery(Data("unsaved".utf8), named: "Vault.kdbx", backupKey: "id")
        #expect(recovery.path.contains("/id/Unsaved/Vault unsaved "))
        var fingerprint = try FileFingerprint.read(database)
        for version in 2...6 {
            fingerprint = try service.save(Data("version \(version)".utf8), to: database,
                                           expected: fingerprint, backupKey: "id")
        }
        #expect(service.backups(for: "id").count == 3)
        #expect(String(decoding: try Data(contentsOf: recovery), as: UTF8.self) == "unsaved")
    }

    @Test func failedBackupLeavesFileUnchanged() throws {
        // A file where the backup folder should be makes creating it fail.
        let blocked = PersistenceService(backupDirectory: root.appendingPathComponent("blocker"))
        try Data().write(to: root.appendingPathComponent("blocker"))
        let loaded = try FileFingerprint.read(database)
        #expect {
            try blocked.save(Data("version 2".utf8), to: self.database, expected: loaded, backupKey: "id")
        } throws: { error in
            if case .backupFailed = error as? SaveError { true } else { false }
        }
        #expect(try contents() == "version 1")
        #expect(try otherFiles().isEmpty)
    }

    @Test func readOnlyFolderReportsNoWriteAccess() throws {
        let folder = database.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let loaded = try FileFingerprint.read(database)
        #expect(throws: SaveError.noWriteAccess) {
            try self.service.save(Data("version 2".utf8), to: self.database, expected: loaded,
                                  backupKey: "id", method: .rename)
        }
        #expect(try contents() == "version 1")
    }

    @Test func writeAndSyncNeverOverwrites() throws {
        #expect(throws: SaveError.self) {
            try PersistenceService.writeAndSync(Data("x".utf8), to: self.database)
        }
        #expect(try contents() == "version 1")
    }

    @Test func saveCopyWritesNewFile() throws {
        let copy = root.appendingPathComponent("Copy.kdbx")
        try service.saveCopy(Data("copy".utf8), to: copy)
        #expect(String(decoding: try Data(contentsOf: copy), as: UTF8.self) == "copy")
    }

    @Test func backupNamesSortByTime() {
        let early = PersistenceService.stamp(Date(timeIntervalSince1970: 1_800_000_000.25))
        let late = PersistenceService.stamp(Date(timeIntervalSince1970: 1_800_000_000.5))
        #expect(early == "20270115-080000.250")
        #expect(early < late)
    }

    @Test func sameVolumeForSiblings() {
        #expect(PersistenceService.sameVolume(root, database.deletingLastPathComponent()))
    }
}
