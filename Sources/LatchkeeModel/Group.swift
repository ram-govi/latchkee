import Foundation
import LatchkeeCore

/// Read-only view of a `<Group>` node (design item 28).
public struct Group: Sendable {
    public let node: KDBXNode
    public let path: [Int]
    let binarySizes: [Int]

    public var id: UUID? { KDBXValues.uuid(node.child(named: "UUID")?.text) }
    public var name: String { node.child(named: "Name")?.text ?? "" }
    public var notes: String { node.child(named: "Notes")?.text ?? "" }
    public var iconID: Int? { KDBXValues.int(node.child(named: "IconID")?.text) }
    public var times: ItemTimes { ItemTimes(node.child(named: "Times")) }

    public var groups: [Group] {
        node.children.enumerated().compactMap { index, child in
            child.name == "Group" ? Group(node: child, path: path + [index], binarySizes: binarySizes) : nil
        }
    }

    public var entries: [Entry] {
        node.children.enumerated().compactMap { index, child in
            child.name == "Entry" ? Entry(node: child, path: path + [index], binarySizes: binarySizes) : nil
        }
    }
}
