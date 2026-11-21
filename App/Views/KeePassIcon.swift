import AppKit
import SwiftUI

/// Maps KeePass's 69 standard icon numbers to SF Symbols.
///
/// Custom icons (`CustomIconUUID`) arrive later; until then they fall back to the
/// standard icon. A name the running system doesn't have falls back too, so a
/// symbol renamed in a future macOS never shows as a blank.
enum KeePassIcon {
    static let entryDefault = "key.fill"
    static let groupDefault = "folder"

    private static let symbols: [String] = [
        "key.fill", "globe", "exclamationmark.triangle", "server.rack", "folder",
        "bubble.left.and.bubble.right", "puzzlepiece", "note.text", "network", "person.text.rectangle",
        "doc.text", "camera", "antenna.radiowaves.left.and.right", "key.2.on.ring", "bolt",
        "scanner", "star.circle", "opticaldisc", "display", "envelope",
        "gearshape", "doc.on.clipboard", "doc.badge.plus", "rectangle.on.rectangle", "bolt.trianglebadge.exclamationmark",
        "tray", "internaldrive", "externaldrive", "doc", "terminal",
        "apple.terminal", "printer", "square.grid.2x2", "play.circle", "wrench.and.screwdriver",
        "desktopcomputer", "archivebox", "banknote", "pc", "clock",
        "magnifyingglass", "flag", "memorychip", "trash", "note",
        "xmark.circle", "info.circle", "shippingbox", "folder", "folder.fill",
        "archivebox", "lock.open", "lock.doc", "checkmark.circle", "pencil",
        "photo", "book", "list.bullet", "person.badge.key", "hammer",
        "house", "star", "pawprint", "leaf", "laptopcomputer",
        "books.vertical", "dollarsign.circle", "checkmark.seal", "iphone",
    ]

    /// KeePass's standard folder icon, used for new groups.
    static let folderID = 48

    /// Icon IDs for the group icon picker, each symbol once: where two IDs
    /// share a symbol (4 and 48 "folder", 36 and 50 "archivebox"), the later
    /// one, which KeePass uses for groups, is kept. Names this system lacks
    /// are left out.
    static let pickerIDs: [Int] = {
        var seen: [String: Int] = [:]
        for (id, name) in symbols.enumerated() { seen[name] = id }
        return seen.filter { NSImage(systemSymbolName: $0.key, accessibilityDescription: nil) != nil }
            .values.sorted()
    }()

    static func symbol(for iconID: Int?, default fallback: String) -> String {
        guard let iconID, symbols.indices.contains(iconID) else { return fallback }
        let name = symbols[iconID]
        return NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? fallback : name
    }
}
