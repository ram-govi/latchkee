/// Renumbers and compacts the attachment pool on every save (Decision 13,
/// design item 58), as KeePass 2.x and KeePassXC do. A pure function: the
/// writer compacts a copy, and the in-memory document is left as it is.
///
/// 1. Walk the tree in document order. Within an entry this visits its own
///    `<Binary>` references before those in its `History`.
/// 2. Give each referenced old index a new index in first-use order. Items with
///    equal bytes share one new index; the merged item is protected if any
///    source was.
/// 3. Rewrite every `Value@Ref`. A `<Binary>` whose `Ref` points outside the
///    pool (or isn't a number) is removed: it has no data, and keeping its
///    number could make it point at a different file after renumbering. A
///    `<Binary>` whose `<Value>` has no `Ref` is left unchanged.
/// 4. Drop items nothing refers to.
///
/// Compacting a compacted document changes nothing.
public enum AttachmentCompactor {
    public static func compact(root: KDBXNode, binaries: [InnerHeader.Binary]) -> (KDBXNode, [InnerHeader.Binary]) {
        var newIndex: [Int: Int] = [:]
        var pool: [InnerHeader.Binary] = []

        func assign(_ old: Int) -> Int {
            if let known = newIndex[old] { return known }
            let item = binaries[old]
            if let same = pool.firstIndex(where: { $0.hasSameBytes(as: item) }) {
                if item.isProtected && !pool[same].isProtected {
                    pool[same] = protectedCopy(of: pool[same], flags: pool[same].flags | item.flags)
                } else {
                    pool[same].flags |= item.flags
                }
                newIndex[old] = same
                return same
            }
            pool.append(item)
            newIndex[old] = pool.count - 1
            return pool.count - 1
        }

        func rewrite(_ node: KDBXNode) -> KDBXNode? {
            if node.name == "Binary", let value = node.child(named: "Value"), let ref = value.attribute("Ref") {
                guard let old = Int(ref), binaries.indices.contains(old) else { return nil }
                let index = assign(old)
                var copy = node
                if let i = copy.children.firstIndex(where: { $0.name == "Value" }) {
                    copy.children[i].attributes = copy.children[i].attributes.map {
                        $0.name == "Ref" ? .init(name: "Ref", value: String(index)) : $0
                    }
                }
                return copy
            }
            guard !node.children.isEmpty, subtreeHasBinary(node) else { return node }
            var copy = node
            copy.children = node.children.compactMap(rewrite)
            return copy
        }

        let compacted = rewrite(root) ?? root
        return (compacted, pool)
    }

    /// Skips subtrees with no attachments (most of the tree), which also keeps
    /// packed History without references packed.
    private static func subtreeHasBinary(_ node: KDBXNode) -> Bool {
        node.children.contains { $0.name == "Binary" || subtreeHasBinary($0) }
    }

    private static func protectedCopy(of item: InnerHeader.Binary, flags: UInt8) -> InnerHeader.Binary {
        let secret = item.withUnsafeBytes { SecureBytes(copying: $0) }
        return InnerHeader.Binary(flags: flags | 0x01, content: .protected(secret))
    }
}
