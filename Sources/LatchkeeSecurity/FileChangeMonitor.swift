import AppKit
import Foundation

/// Notices when the open database changes on disk outside the app (design item
/// 42, CUJ 5).
///
/// The file's size and SHA-256 are compared with the fingerprint from load or
/// the last save. Checks run:
/// - when an `NSFilePresenter` callback reports a change (local and cloud
///   folders only; it can't see writes from other machines on network volumes),
/// - when the app becomes active (all volumes),
/// - before every save (`PersistenceService` checks again itself).
///
/// `onChange` runs once per outside change; after that the monitor stays quiet
/// until `acknowledge(_:)` or `update(_:)` gives it a new fingerprint.
@MainActor
public final class FileChangeMonitor {
    public private(set) var url: URL
    public private(set) var expected: FileFingerprint
    /// True from the first detected change until a reload or save.
    public private(set) var changedExternally = false

    private let onChange: @MainActor () -> Void
    private let notificationCenter: NotificationCenter
    private var presenter: Presenter?
    private var observer: NSObjectProtocol?
    private var checkTask: Task<Void, Never>?
    private var pendingCheck = false

    /// - Parameter usesFilePresenter: false for network volumes (Decision 8).
    public init(url: URL, fingerprint: FileFingerprint, usesFilePresenter: Bool? = nil,
                notificationCenter: NotificationCenter = .default,
                onChange: @escaping @MainActor () -> Void) {
        self.url = url
        expected = fingerprint
        self.notificationCenter = notificationCenter
        self.onChange = onChange

        if usesFilePresenter ?? url.isOnLocalVolume {
            let presenter = Presenter(url: url) { [weak self] in self?.check() }
            NSFileCoordinator.addFilePresenter(presenter)
            self.presenter = presenter
        }
        observer = notificationCenter.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                  object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// Call when the database closes. The file presenter stays registered with
    /// `NSFileCoordinator` until then (its callback holds the monitor weakly).
    public func stop() {
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        if let observer { notificationCenter.removeObserver(observer) }
        observer = nil
        checkTask?.cancel()
        checkTask = nil
    }

    /// After this app saved: the new file is the expected one.
    public func update(_ fingerprint: FileFingerprint) {
        expected = fingerprint
        changedExternally = false
    }

    /// After reloading from disk: same as `update`.
    public func acknowledge(_ fingerprint: FileFingerprint) {
        update(fingerprint)
    }

    /// Reads the file off the main thread and compares. Checks requested while
    /// one runs are merged into one more check afterwards.
    public func check() {
        guard checkTask == nil else {
            pendingCheck = true
            return
        }
        let url = url
        checkTask = Task { [weak self] in
            let current = await Task.detached { try? FileFingerprint.read(url) }.value
            guard let self, !Task.isCancelled else { return }
            checkTask = nil
            // Compare with the expectation now, not when the check began: a save
            // may have finished meanwhile.
            if !changedExternally, current.map({ !$0.matches(expected) }) ?? true {
                changedExternally = true
                onChange()
            }
            if pendingCheck {
                pendingCheck = false
                check()
            }
        }
    }

    /// Waits for the running check, for tests.
    func waitForCheck() async {
        while let task = checkTask { await task.value }
    }

    /// Bridges `NSFilePresenter` callbacks, which arrive on a background queue.
    private final class Presenter: NSObject, NSFilePresenter, @unchecked Sendable {
        private let lock = NSLock()
        private var url: URL
        private let changed: @MainActor () -> Void
        let presentedItemOperationQueue: OperationQueue = {
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            return queue
        }()

        init(url: URL, changed: @escaping @MainActor () -> Void) {
            self.url = url
            self.changed = changed
        }

        var presentedItemURL: URL? { lock.withLock { url } }

        func presentedItemDidChange() { notify() }

        func presentedItemDidMove(to newURL: URL) {
            // A sync client replacing the file can look like a move; keep watching
            // the original path, which is where the app saves.
            notify()
        }

        func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
            notify()
            completionHandler(nil)
        }

        private func notify() {
            let changed = changed
            Task { @MainActor in changed() }
        }
    }
}
