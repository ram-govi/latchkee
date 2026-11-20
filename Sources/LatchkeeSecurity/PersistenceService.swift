import CryptoKit
import Foundation

/// What a database file looked like when it was loaded or last saved, to detect
/// outside changes (Decision 8, CUJ 5).
public struct FileFingerprint: Equatable, Sendable {
    public let modificationDate: Date?
    public let size: Int
    public let sha256: [UInt8]

    public init(modificationDate: Date?, size: Int, sha256: [UInt8]) {
        self.modificationDate = modificationDate
        self.size = size
        self.sha256 = sha256
    }

    /// Fingerprint of bytes already read from `url`, without reading it again.
    public init(data: Data, url: URL) {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        self.init(modificationDate: values?.contentModificationDate, size: data.count,
                  sha256: Array(SHA256.hash(data: data)))
    }

    public static func read(_ url: URL) throws -> FileFingerprint {
        FileFingerprint(data: try Data(contentsOf: url, options: .uncached), url: url)
    }

    /// The file still has these contents. The hash decides; the date can change
    /// without the contents changing (touch, some sync clients).
    func matches(_ other: FileFingerprint) -> Bool {
        size == other.size && sha256 == other.sha256
    }
}

public enum SaveError: Error, Equatable, Sendable {
    /// The file changed on disk since it was loaded; show the conflict sheet.
    case changedOnDisk
    /// The system's temporary folder is on another volume, so the swap would not
    /// be atomic (Decision 5). Offer "Save as copy".
    case notAtomic
    /// The app may only read this file, for example a bookmark from before saving
    /// existed, or a network folder that wasn't granted. Choose it again.
    case noWriteAccess
    case backupFailed(String)
    case writeFailed(String)

    public var userMessage: String {
        switch self {
        case .changedOnDisk:
            "The database was changed by another app or computer since you opened it."
        case .notAtomic:
            "This location can't be saved safely in place. Use Save as Copy to save it somewhere else."
        case .noWriteAccess:
            "Latchkee doesn't have permission to save this database. Open it again with File > Open to grant access."
        case .backupFailed(let reason):
            "The backup copy couldn't be made, so nothing was saved. (\(reason))"
        case .writeFailed(let reason):
            "The database couldn't be saved. The file on disk is unchanged. (\(reason))"
        }
    }
}

/// Saves database bytes without ever leaving a partial file (Goal 7, design item 41).
///
/// - Local and cloud folders (Decision 5): write into the system's
///   item-replacement folder on the same volume, `fsync`, back up, then swap in
///   with `replaceItemAt` inside a coordinated write.
/// - Network volumes (Decision 8): write `.<name>.tmp-<uuid>` next to the
///   database, `fsync`, check for outside changes once more, back up, then
///   `rename(2)` over it. No `NSFileCoordinator`: it only covers this Mac and
///   can stall on network mounts.
///
/// The caller re-creates the bookmark afterwards (step 8), since the swapped
/// file is a new file.
public final class PersistenceService: Sendable {
    public enum Method: Sendable {
        case replace
        case rename

        /// Rename for network volumes, replace otherwise.
        public static func automatic(for url: URL) -> Method {
            url.isOnLocalVolume ? .replace : .rename
        }
    }

    public static let maxBackups = 10

    let backupDirectory: URL
    let maxBackups: Int

    public init(backupDirectory: URL = PersistenceService.defaultBackupDirectory, maxBackups: Int = maxBackups) {
        self.backupDirectory = backupDirectory
        self.maxBackups = maxBackups
    }

    /// `~/Library/Application Support/Latchkee/Backups` (inside the sandbox container).
    public static var defaultBackupDirectory: URL {
        URL.applicationSupportDirectory.appending(components: "Latchkee", "Backups", directoryHint: .isDirectory)
    }

    /// Replaces the database at `url` with `data`.
    ///
    /// - Parameters:
    ///   - expected: the fingerprint from load or the last save; the save stops
    ///     with `.changedOnDisk` if the file no longer matches it.
    ///   - backupKey: names the backup folder; pass the stable database ID.
    /// - Returns: the fingerprint of the saved file, for the next save.
    @discardableResult
    public func save(_ data: Data, to url: URL, expected: FileFingerprint, backupKey: String,
                     method: Method? = nil) throws(SaveError) -> FileFingerprint {
        try checkUnchanged(url, expected: expected)
        switch method ?? .automatic(for: url) {
        case .replace: try replace(url, with: data, backupKey: backupKey)
        case .rename: try rename(url, with: data, expected: expected, backupKey: backupKey)
        }
        return FileFingerprint(data: data, url: url)
    }

    /// Keeps unsaved edits that couldn't be saved in place (for example when
    /// auto-lock fires after an outside change). Written to
    /// `<backups>/<key>/Unsaved/`, which pruning never touches.
    /// - Returns: the new file.
    public func saveRecovery(_ data: Data, named name: String, backupKey: String) throws(SaveError) -> URL {
        let folder = backupDirectory.appending(components: backupKey, "Unsaved", directoryHint: .isDirectory)
        let stem = (name as NSString).deletingPathExtension
        let url = folder.appendingPathComponent("\(stem) unsaved \(Self.stamp(Date())).kdbx")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw Self.map(error)
        }
        try Self.writeAndSync(data, to: url)
        return url
    }

    /// Writes a new file, for "Save as copy". Fails rather than overwrite unless
    /// the user confirmed replacing (the save panel asks).
    public func saveCopy(_ data: Data, to url: URL) throws(SaveError) {
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: Decision 5

    private func replace(_ url: URL, with data: Data, backupKey: String) throws(SaveError) {
        let temporaryFolder: URL
        do {
            temporaryFolder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                          appropriateFor: url, create: true)
        } catch {
            throw Self.map(error)
        }
        defer { try? FileManager.default.removeItem(at: temporaryFolder) }  // step 9

        guard Self.sameVolume(temporaryFolder, url.deletingLastPathComponent()) else { throw .notAtomic }
        let temporaryFile = temporaryFolder.appendingPathComponent(url.lastPathComponent)
        try Self.writeAndSync(data, to: temporaryFile)
        try backUp(url, key: backupKey)

        var coordinationError: NSError?
        var replaceError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing,
                                                         error: &coordinationError) { target in
            do {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: temporaryFile,
                                                          backupItemName: nil, options: [])
            } catch {
                replaceError = error
            }
        }
        if let error = coordinationError ?? replaceError { throw Self.map(error) }
    }

    // MARK: Decision 8

    private func rename(_ url: URL, with data: Data, expected: FileFingerprint,
                        backupKey: String) throws(SaveError) {
        let folder = url.deletingLastPathComponent()
        let temporaryFile = folder.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try Self.writeAndSync(data, to: temporaryFile)
        var renamed = false
        defer { if !renamed { unlink(temporaryFile.path) } }

        // Another machine may have written while this one was writing.
        try checkUnchanged(url, expected: expected)
        try backUp(url, key: backupKey)
        guard Foundation.rename(temporaryFile.path, url.path) == 0 else {
            throw Self.map(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
        }
        renamed = true
        Self.syncDirectory(folder)
    }

    // MARK: Steps

    private func checkUnchanged(_ url: URL, expected: FileFingerprint) throws(SaveError) {
        let current: FileFingerprint
        do {
            current = try FileFingerprint.read(url)
        } catch {
            // A missing file counts as changed: something moved or deleted it.
            throw .changedOnDisk
        }
        guard current.matches(expected) else { throw .changedOnDisk }
    }

    /// Step 6: copies the current file into the backup folder, keeping the newest
    /// `maxBackups`. Names sort by time: `<name> 20261120-075107.123.kdbx`.
    func backUp(_ url: URL, key: String) throws(SaveError) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let folder = backupDirectory.appendingPathComponent(key, isDirectory: true)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "kdbx" : url.pathExtension
        let stamp = Self.stamp(Date())
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            var target = folder.appendingPathComponent("\(stem) \(stamp).\(ext)")
            var suffix = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(stem) \(stamp)-\(suffix).\(ext)")
                suffix += 1
            }
            try FileManager.default.copyItem(at: url, to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            try pruneBackups(in: folder)
        } catch {
            throw .backupFailed(error.localizedDescription)
        }
    }

    private func pruneBackups(in folder: URL) throws {
        for old in Self.backupFiles(in: folder).dropLast(maxBackups) {
            try FileManager.default.removeItem(at: old)
        }
    }

    public func backups(for key: String) -> [URL] {
        Self.backupFiles(in: backupDirectory.appendingPathComponent(key, isDirectory: true))
    }

    /// Backup files oldest first; the `Unsaved` folder and hidden files are skipped.
    private static func backupFiles(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// UTC `yyyyMMdd-HHmmss.SSS`, which sorts by time.
    static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "-" + pad(c.hour, 2) + pad(c.minute, 2)
            + pad(c.second, 2) + "." + pad((c.nanosecond ?? 0) / 1_000_000, 3)
    }

    // MARK: File system

    /// Step 5: writes a new file (never an existing one) and flushes it to disk.
    static func writeAndSync(_ data: Data, to url: URL) throws(SaveError) {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw map(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)) }
        var failure: POSIXErrorCode?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = POSIXErrorCode(rawValue: errno) ?? .EIO
                    return
                }
                offset += written
            }
        }
        // F_FULLFSYNC asks the drive to flush its cache too; fsync is the fallback
        // for file systems (such as NFS) that don't support it.
        if failure == nil, fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 {
            failure = POSIXErrorCode(rawValue: errno) ?? .EIO
        }
        close(fd)
        if let failure {
            unlink(url.path)
            throw map(POSIXError(failure))
        }
    }

    private static func syncDirectory(_ folder: URL) {
        let fd = open(folder.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        fsync(fd)
        close(fd)
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let first = try? a.resourceValues(forKeys: keys).volumeIdentifier as? NSObject,
              let second = try? b.resourceValues(forKeys: keys).volumeIdentifier as? NSObject else { return false }
        return first.isEqual(second)
    }

    static func map(_ error: Error) -> SaveError {
        if let error = error as? SaveError { return error }
        let nsError = error as NSError
        let posix = nsError.domain == NSPOSIXErrorDomain ? Int32(nsError.code)
            : (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
                $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil
            }
        if posix == EACCES || posix == EPERM || posix == EROFS
            || nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileWriteNoPermission.rawValue {
            return .noWriteAccess
        }
        return .writeFailed(error.localizedDescription)
    }
}
