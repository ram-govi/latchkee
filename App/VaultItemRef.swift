import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// Declared under `UTExportedTypeDeclarations` in project.yml.
    static let latchkeeItem = UTType(exportedAs: "io.github.ram-govi.latchkee.item")
}

/// A dragged entry or group (design item 52). It carries only a UUID, never
/// a title or a secret, and only Latchkee's own window accepts it.
enum VaultItemRef: Codable, Hashable, Transferable {
    case entry(UUID)
    case group(UUID)

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .latchkeeItem)
    }
}
