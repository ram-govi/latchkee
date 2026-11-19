import AppKit
@testable import LatchkeeSecurity
import Testing

@MainActor
@Suite("Auto-lock service")
struct AutoLockServiceTests {
    final class Probe {
        var idle: TimeInterval = 0
        var locks = 0
    }

    let workspace = NotificationCenter()
    let distributed = NotificationCenter()

    private func makeService(_ probe: Probe, interval: Duration = .seconds(60)) -> AutoLockService {
        AutoLockService(
            checkInterval: interval,
            idleSeconds: { probe.idle },
            timeoutSeconds: { 300 },
            workspaceCenter: workspace,
            distributedCenter: distributed,
            onLock: { probe.locks += 1 })
    }

    @Test(arguments: [
        NSWorkspace.willSleepNotification,
        NSWorkspace.screensDidSleepNotification,
        NSWorkspace.sessionDidResignActiveNotification,
    ])
    func locksOnWorkspaceEvent(_ name: Notification.Name) {
        let probe = Probe()
        let service = makeService(probe)
        service.start()
        workspace.post(name: name, object: nil)
        #expect(probe.locks == 1)
        #expect(!service.isRunning)
    }

    @Test func locksWhenScreenIsLocked() {
        let probe = Probe()
        let service = makeService(probe)
        service.start()
        distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        #expect(probe.locks == 1)
    }

    @Test func locksOnceAfterStoppingItself() {
        let probe = Probe()
        let service = makeService(probe)
        service.start()
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(probe.locks == 1)
    }

    @Test func idleCheckRespectsTimeout() {
        let probe = Probe()
        let service = makeService(probe)
        service.start()
        probe.idle = 299
        service.checkIdle()
        #expect(probe.locks == 0)
        probe.idle = 300
        service.checkIdle()
        #expect(probe.locks == 1)
    }

    @Test func timerRunsIdleCheck() async throws {
        let probe = Probe()
        probe.idle = 1_000
        let service = makeService(probe, interval: .milliseconds(20))
        service.start()
        try await Task.sleep(for: .milliseconds(300))
        #expect(probe.locks == 1)
    }

    @Test func stoppedServiceIgnoresEvents() {
        let probe = Probe()
        let service = makeService(probe)
        service.start()
        service.stop()
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        probe.idle = 1_000
        service.checkIdle()
        #expect(probe.locks == 0)
    }

    @Test func storedTimeoutIsClamped() {
        let defaults = UserDefaults.standard
        let key = AutoLockService.timeoutDefaultsKey
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.removeObject(forKey: key)
        #expect(AutoLockService.storedTimeoutSeconds() == 300)
        defaults.set(500, forKey: key)
        #expect(AutoLockService.storedTimeoutSeconds() == 3_600)
        defaults.set(-3, forKey: key)
        #expect(AutoLockService.storedTimeoutSeconds() == 60)
    }

    @Test func systemIdleSecondsIsNonNegative() {
        #expect(AutoLockService.systemIdleSeconds() >= 0)
    }
}
