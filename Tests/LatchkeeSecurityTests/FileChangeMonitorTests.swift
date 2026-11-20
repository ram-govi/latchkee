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

        // `addFilePresenter` registers with the coordination daemon
        // asynchronously, so a write issued right away can miss the monitor's
        // presenter. Register a probe presenter after it and rewrite the same
        // bytes until the probe hears about it: by then the monitor's presenter
        // (registered first) is live too, and identical bytes are not a change.
        let probe = ProbePresenter(url: database)
        NSFileCoordinator.addFilePresenter(probe)
        defer { NSFileCoordinator.removeFilePresenter(probe) }
        let original = try Data(contentsOf: database)
        var registered = false
        for _ in 0..<20 where !registered {
            try coordinatedWrite(original)
            registered = try await waitUntil(seconds: 1) { probe.changeCount > 0 }
        }
        try #require(registered, "file presenters never became active")
        try await Task.sleep(for: .milliseconds(200))
        await monitor.waitForCheck()
        #expect(changes == 0)

        // Writers that coordinate (sync clients, other apps) notify presenters.
        try coordinatedWrite(Data("synced".utf8))
        // Callbacks hop through the presenter queue and the main actor; slow CI
        // runners can take seconds.
        let seen = try await waitUntil(seconds: 10) {
            await monitor.waitForCheck()
            return changes > 0
        }
        #expect(seen)
        #expect(changes == 1)
        #expect(monitor.changedExternally)
    }

    private func coordinatedWrite(_ data: Data) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: database, options: [],
                                                         error: &coordinationError) { url in
            do { try data.write(to: url) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    /// Polls `condition` every 20 ms until it holds or `seconds` pass.
    private func waitUntil(seconds: Double,
                           _ condition: @MainActor () async -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return await condition()
    }
}

/// Counts change callbacks for one file, to tell when presenters are live.
private final class ProbePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()

    init(url: URL) {
        presentedItemURL = url
    }

    var changeCount: Int { lock.withLock { count } }

    func presentedItemDidChange() { lock.withLock { count += 1 } }
}
