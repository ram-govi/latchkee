import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut: a virtual key code plus modifiers.
public struct HotKey: Equatable, Sendable, Identifiable {
    public let id: String
    public let keyCode: UInt32
    public let modifiers: NSEvent.ModifierFlags
    let keyLabel: String

    /// Shortcuts offered in Settings. Recording an arbitrary shortcut can come later.
    public static let choices: [HotKey] = [
        HotKey(id: "opt-cmd-p", keyCode: UInt32(kVK_ANSI_P), modifiers: [.option, .command], keyLabel: "P"),
        HotKey(id: "ctrl-opt-p", keyCode: UInt32(kVK_ANSI_P), modifiers: [.control, .option], keyLabel: "P"),
        HotKey(id: "shift-cmd-space", keyCode: UInt32(kVK_Space), modifiers: [.shift, .command], keyLabel: "Space"),
        HotKey(id: "ctrl-opt-space", keyCode: UInt32(kVK_Space), modifiers: [.control, .option], keyLabel: "Space"),
    ]
    public static let `default` = choices[0]
    public static let defaultsKey = "commandBarHotKey"
    /// Stored value meaning "no global shortcut".
    public static let offID = "off"

    public static func choice(id: String?) -> HotKey? {
        guard let id else { return .default }
        if id == offID { return nil }
        return choices.first { $0.id == id } ?? .default
    }

    /// The shortcut chosen in Settings; nil when turned off.
    public static var stored: HotKey? {
        choice(id: UserDefaults.standard.string(forKey: defaultsKey))
    }

    /// Carbon modifier mask for `RegisterEventHotKey`.
    var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= UInt32(cmdKey) }
        if modifiers.contains(.option) { mask |= UInt32(optionKey) }
        if modifiers.contains(.control) { mask |= UInt32(controlKey) }
        if modifiers.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }

    /// Display form in the system order: ⌃⌥⇧⌘ then the key, e.g. "⌥⌘P".
    public var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyLabel
    }
}

/// Registers one system-wide shortcut with Carbon's `RegisterEventHotKey`
/// (design item 34). It works without Accessibility permission and only sees
/// the registered key combination, not other typing. Keep one instance for the
/// app's lifetime: the Carbon handler holds an unretained pointer to it.
@MainActor
public final class HotKeyService {
    private static let signature: OSType = 0x4C54_4348  // "LTCH"

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var action: (@MainActor () -> Void)?
    public private(set) var registered: HotKey?

    public init() {}

    /// Replaces any current shortcut. Returns false if macOS refused it,
    /// usually because another app already uses the combination.
    @discardableResult
    public func register(_ hotKey: HotKey, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        hotKeyRef = ref
        registered = hotKey
        self.action = action
        return true
    }

    public func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        registered = nil
        action = nil
    }

    func fire() { action?() }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotKeyService.signature else { return OSStatus(eventNotHandledErr) }
            let service = Unmanaged<HotKeyService>.fromOpaque(context).takeUnretainedValue()
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated { service.fire() }
            return noErr
        }, 1, &eventType, context, &handlerRef)
    }
}
