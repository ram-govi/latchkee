import Foundation
import LatchkeeModel

/// One searchable entry: its non-secret reference plus its notes text.
public struct SearchDocument: Sendable {
    public let reference: EntryReference
    public let notes: String

    public init(reference: EntryReference, notes: String) {
        self.reference = reference
        self.notes = notes
    }
}

public struct SearchResult: Sendable, Identifiable {
    public let reference: EntryReference
    public let score: Int
    public var id: UUID { reference.id }
}

/// In-memory search over titles, URL hosts, user names, tags, and notes
/// (design item 37, Goal 3). Passwords are never given to the index.
///
/// Every query term must match some field. A term's score is the best
/// (field weight × match strength) over the fields; an entry's score is the sum
/// over terms. Results are sorted by score, then title.
public actor SearchIndex {
    /// Field weights: title > URL host > user name > tags > notes.
    enum Field: Int, CaseIterable {
        case title = 16, host = 8, userName = 4, tags = 2, notes = 1
    }

    struct Indexed {
        let reference: EntryReference
        let title: [UInt8]
        let host: [UInt8]
        let userName: [UInt8]
        let tags: [UInt8]
        let notes: [UInt8]
        let sortKey: String

        func text(_ field: Field) -> [UInt8] {
            switch field {
            case .title: title
            case .host: host
            case .userName: userName
            case .tags: tags
            case .notes: notes
            }
        }
    }

    private var items: [Indexed] = []

    public init(documents: [SearchDocument] = []) {
        items = documents.map(Self.index)
    }

    /// Builds the index for a vault's current entries (recycle bin excluded).
    public init(vault: Vault) {
        let notes = Dictionary(vault.allEntries().compactMap { pair in pair.entry.id.map { ($0, pair.entry.notes) } },
                               uniquingKeysWith: { first, _ in first })
        self.init(documents: vault.entryReferences().map { SearchDocument(reference: $0, notes: notes[$0.id] ?? "") })
    }

    public var count: Int { items.count }

    public func replace(with documents: [SearchDocument]) {
        items = documents.map(Self.index)
    }

    /// Drops everything, including the notes text. Called on lock.
    public func clear() {
        items = []
    }

    public func search(_ query: String, limit: Int? = nil) -> [SearchResult] {
        let terms = FuzzyMatcher.terms(query)
        var results: [(result: SearchResult, sortKey: String)] = []
        if terms.isEmpty {
            results = items.map { (SearchResult(reference: $0.reference, score: 0), $0.sortKey) }
        } else {
            for item in items {
                var total = 0
                var matchedAll = true
                for term in terms {
                    var best = 0
                    for field in Field.allCases {
                        // Fuzzy (subsequence) matching only on short, high-signal fields.
                        let fuzzy = field == .title || field == .host
                        if let match = FuzzyMatcher.match(term, in: item.text(field), allowSubsequence: fuzzy) {
                            best = max(best, field.rawValue * match.rawValue)
                        }
                    }
                    if best == 0 { matchedAll = false; break }
                    total += best
                }
                if matchedAll { results.append((SearchResult(reference: item.reference, score: total), item.sortKey)) }
            }
        }
        results.sort { a, b in
            a.result.score != b.result.score ? a.result.score > b.result.score : a.sortKey < b.sortKey
        }
        let sorted = results.map(\.result)
        if let limit { return Array(sorted.prefix(limit)) }
        return sorted
    }

    static func index(_ document: SearchDocument) -> Indexed {
        let ref = document.reference
        return Indexed(
            reference: ref,
            title: FuzzyMatcher.normalize(ref.title),
            host: FuzzyMatcher.normalize(host(of: ref.url)),
            userName: FuzzyMatcher.normalize(ref.userName),
            tags: FuzzyMatcher.normalize(ref.tags.joined(separator: " ")),
            notes: FuzzyMatcher.normalize(document.notes),
            sortKey: ref.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    }

    /// Host part of a URL without "www."; URLs without a scheme are accepted.
    static func host(of url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var host = URLComponents(string: withScheme)?.host else { return trimmed }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
}
