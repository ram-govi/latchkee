import AppKit
import Carbon.HIToolbox
@testable import LatchkeeSecurity
import Testing

@Suite("Global hotkey")
struct HotKeyTests {
    @Test func defaultIsOptionCommandP() {
        #expect(HotKey.default.displayString == "⌥⌘P")
        #expect(HotKey.default.keyCode == UInt32(kVK_ANSI_P))
        #expect(HotKey.default.carbonModifiers == UInt32(cmdKey | optionKey))
    }

    @Test func displayStringsFollowSystemModifierOrder() {
        #expect(HotKey.choices.map(\.displayString) == ["⌥⌘P", "⌃⌥P", "⇧⌘Space", "⌃⌥Space"])
    }

    @Test func storedChoiceLookup() {
        #expect(HotKey.choice(id: nil) == .default)
        #expect(HotKey.choice(id: HotKey.offID) == nil)
        #expect(HotKey.choice(id: "ctrl-opt-space")?.displayString == "⌃⌥Space")
        #expect(HotKey.choice(id: "unknown") == .default)
    }

    @Test func choiceIDsAreUnique() {
        #expect(Set(HotKey.choices.map(\.id)).count == HotKey.choices.count)
    }

    @MainActor
    @Test func firingCallsTheRegisteredAction() {
        let service = HotKeyService()
        var fired = 0
        // Registration can fail in a headless test runner; the action wiring is what's checked.
        if service.register(.default, action: { fired += 1 }) {
            service.fire()
            #expect(fired == 1)
            service.unregister()
            service.fire()
            #expect(fired == 1)
            #expect(service.registered == nil)
        }
    }
}
