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

    /// Semantic accent color for a KeePass standard icon ID.
    static func color(for iconID: Int?, default fallback: Color = .accentColor) -> Color {
        guard let iconID else { return fallback }
        switch iconID {
        case 0, 13, 51, 52, 58:
            return .orange          // Keys, locks, credentials
        case 1, 5, 8, 12, 19:
            return .blue            // Web, chat, network, mail
        case 37, 53, 66:
            return .green           // Finance, banknote, checkmark
        case 3, 18, 26, 27, 29, 30, 35, 38, 42, 64, 68:
            return .indigo          // Servers, terminal, hardware, devices
        case 7, 10, 21, 22, 28, 44, 54, 56, 57, 65:
            return .teal            // Notes, documents, books, lists
        case 2, 24, 43, 45:
            return .red             // Warnings, trash, errors
        case 14, 16, 41, 61, 67:
            return .yellow          // Stars, flags, seals, lightning
        case 6, 11, 17, 33, 55, 62:
            return .pink            // Media, photos, puzzle, pawprint
        case 4, 25, 36, 47, 48, 49, 50, 60:
            return .cyan            // Folders, archives, home
        case 63:
            return .mint            // Leaf / eco
        case 15, 20, 23, 31, 32, 34, 39, 40, 46, 59:
            return .purple          // Tools, settings, utilities
        default:
            return fallback
        }
    }
}
