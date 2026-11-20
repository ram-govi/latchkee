import AppKit
import Foundation
import Testing
@testable import LatchkeeSecurity

@Suite("File change monitor")
@MainActor
final class FileChangeMonitorTests {
    let root: URL
    let database: URL
    let center = NotificationCenter()
    var changes = 0

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("latchkee-monitor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = root.appendingPathComponent("Vault.kdbx").canonicalFileURL
        try Data("version 1".utf8).write(to: database)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func makeMonitor(presenter: Bool = false) throws -> FileChangeMonitor {
        FileChangeMonitor(url: database, fingerprint: try FileFingerprint.read(database),
                          usesFilePresenter: presenter, notificationCenter: center) { [weak self] in
            self?.changes += 1
        }
    }

    func becomeActive(_ monitor: FileChangeMonitor) async {
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await monitor.waitForCheck()
    }

    @Test func unchangedFileReportsNothing() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        await becomeActive(monitor)
        #expect(changes == 0)
        #expect(!monitor.changedExternally)
    }

    @Test func becomingActiveFindsChangeOnce() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        try Data("from another computer".utf8).write(to: database)
        await becomeActive(monitor)
        #expect(changes == 1)
        #expect(monitor.changedExternally)

        // Further checks stay quiet until the app reloads or saves.
        await becomeActive(monitor)
        #expect(changes == 1)
    }

    @Test func dateOnlyChangeIsIgnored() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)],
                                              ofItemAtPath: database.path)
        await becomeActive(monitor)
        #expect(changes == 0)
    }

    @Test func deletionCountsAsChange() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        try FileManager.default.removeItem(at: database)
        await becomeActive(monitor)
        #expect(changes == 1)
    }

    @Test func ownSaveIsNotAChange() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        let service = PersistenceService(backupDirectory: root.appendingPathComponent("backups"))
        let saved = try service.save(Data("version 2".utf8), to: database, expected: monitor.expected,
                                     backupKey: "id", method: .rename)
        monitor.update(saved)
        await becomeActive(monitor)
        #expect(changes == 0)
    }

    @Test func acknowledgeRearms() async throws {
        let monitor = try makeMonitor()
        defer { monitor.stop() }
        try Data("version 2".utf8).write(to: database)
        await becomeActive(monitor)
        monitor.acknowledge(try FileFingerprint.read(database))
        #expect(!monitor.changedExternally)

        try Data("version 3".utf8).write(to: database)
        await becomeActive(monitor)
        #expect(changes == 2)
    }

    @Test func stopEndsObserving() async throws {
        let monitor = try makeMonitor()
        monitor.stop()
        try Data("version 2".utf8).write(to: database)
        await becomeActive(monitor)
        #expect(changes == 0)
    }

    @Test func filePresenterSeesCoordinatedWrite() async throws {
        let monitor = try makeMonitor(presenter: true)
        defer { monitor.stop() }
        // Writers that coordinate (sync clients, other apps) notify presenters.
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: database, options: [],
                                                         error: &coordinationError) { url in
            try? Data("synced".utf8).write(to: url)
        }
        #expect(coordinationError == nil)
        for _ in 0..<100 where changes == 0 {
            try await Task.sleep(for: .milliseconds(20))
            await monitor.waitForCheck()
        }
        #expect(changes == 1)
    }
}
