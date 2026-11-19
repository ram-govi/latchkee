import Foundation

/// Text normalization and matching for search (design item 37).
///
/// Text is case-, diacritic-, and width-folded ("Café" → "cafe") and compared as
/// UTF-8 bytes, which keeps matching fast enough for thousands of entries.
enum FuzzyMatcher {
    /// How a query term matched a field, strongest first.
    enum Match: Int, Comparable {
        case subsequence = 1   // letters in order, gaps allowed ("gthb" in "github")
        case substring = 2     // anywhere inside a word
        case wordPrefix = 3    // at the start of any word
        case fieldPrefix = 4   // at the very start of the field

        static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    static func normalize(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
    }

    /// Splits normalized text into query terms on whitespace.
    static func terms(_ query: String) -> [[UInt8]] {
        query.split(whereSeparator: \.isWhitespace).map { normalize(String($0)) }.filter { !$0.isEmpty }
    }

    @inline(__always) static func isWordByte(_ b: UInt8) -> Bool {
        // ASCII letters/digits, and any non-ASCII byte (part of a letter in UTF-8).
        (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || b >= 0x80
    }

    /// Best way `term` matches `field`, or nil. `allowSubsequence` limits fuzzy
    /// matching to short fields where it gives useful results.
    static func match(_ term: [UInt8], in field: [UInt8], allowSubsequence: Bool) -> Match? {
        let n = term.count, m = field.count
        guard n > 0, n <= m else { return nil }
        var best: Match?
        var start = 0
        let first = term[0]
        while start + n <= m {
            if field[start] == first, matchesAt(term, field, start) {
                let kind: Match
                if start == 0 { return .fieldPrefix }
                kind = isWordByte(field[start - 1]) ? .substring : .wordPrefix
                if kind == .wordPrefix { return .wordPrefix }
                best = kind
            }
            start += 1
        }
        if best != nil { return best }
        if allowSubsequence, n >= 2, isSubsequence(term, of: field) { return .subsequence }
        return nil
    }

    @inline(__always) private static func matchesAt(_ term: [UInt8], _ field: [UInt8], _ start: Int) -> Bool {
        var i = 1
        while i < term.count {
            if field[start + i] != term[i] { return false }
            i += 1
        }
        return true
    }

    private static func isSubsequence(_ term: [UInt8], of field: [UInt8]) -> Bool {
        var t = 0
        for b in field where b == term[t] {
            t += 1
            if t == term.count { return true }
        }
        return false
    }
}
