import AppKit
import CoreGraphics

/// Locks the vault when the Mac sleeps, the screen sleeps or locks, the user
/// switches away from this login session, or no input arrives for the timeout
/// (design item 36).
///
/// Idle time is system-wide (`CGEventSource`), so working in another app counts
/// as activity. The timeout is read on every check, so a change in Settings
/// applies without restarting the service.
@MainActor
public final class AutoLockService {
    /// Offered timeouts in minutes; values above 60 are not offered.
    public static let timeoutChoices = [1, 2, 5, 10, 15, 30, 60]
    public static let defaultTimeoutMinutes = 5
    public static let timeoutDefaultsKey = "autoLockMinutes"

    private let checkInterval: Duration
    private let idleSeconds: @MainActor () -> TimeInterval
    private let timeoutSeconds: @MainActor () -> TimeInterval
    private let workspaceCenter: NotificationCenter
    private let distributedCenter: NotificationCenter
    private let onLock: @MainActor () -> Void

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timerTask: Task<Void, Never>?

    public var isRunning: Bool { timerTask != nil }

    public init(
        checkInterval: Duration = .seconds(15),
        idleSeconds: @escaping @MainActor () -> TimeInterval = AutoLockService.systemIdleSeconds,
        timeoutSeconds: @escaping @MainActor () -> TimeInterval = AutoLockService.storedTimeoutSeconds,
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
        onLock: @escaping @MainActor () -> Void
    ) {
        self.checkInterval = checkInterval
        self.idleSeconds = idleSeconds
        self.timeoutSeconds = timeoutSeconds
        self.workspaceCenter = workspaceCenter
        self.distributedCenter = distributedCenter
        self.onLock = onLock
    }

    /// Starts watching. Call when the vault unlocks.
    public func start() {
        guard timerTask == nil else { return }
        let workspaceEvents: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in workspaceEvents { observe(name, on: workspaceCenter) }
        // Lock Screen (Ctrl-Cmd-Q) and the screen saver's lock post this.
        observe(Notification.Name("com.apple.screenIsLocked"), on: distributedCenter)

        let interval = checkInterval
        timerTask = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: interval) } catch { return }
                self?.checkIdle()
            }
        }
    }

    /// Stops watching. Call when the vault locks.
    public func stop() {
        timerTask?.cancel()
        timerTask = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
    }

    /// Locks if input has been idle for at least the timeout.
    func checkIdle() {
        guard isRunning, idleSeconds() >= timeoutSeconds() else { return }
        fire()
    }

    private func observe(_ name: Notification.Name, on center: NotificationCenter) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        observers.append((center, token))
    }

    private func fire() {
        stop()
        onLock()
    }

    /// Seconds since the last keyboard, mouse, or trackpad event in this login session.
    public static func systemIdleSeconds() -> TimeInterval {
        // kCGAnyInputEventType is ~0.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// The timeout chosen in Settings, clamped to 1–60 minutes.
    public static func storedTimeoutSeconds() -> TimeInterval {
        let stored = UserDefaults.standard.integer(forKey: timeoutDefaultsKey)
        let minutes = stored == 0 ? defaultTimeoutMinutes : min(max(stored, 1), 60)
        return TimeInterval(minutes * 60)
    }
}
