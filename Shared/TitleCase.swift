import Foundation

/// Title-cases a book title on the way into the library.
///
/// Open Library's records are inconsistent about this — plenty of works arrive
/// sentence-cased ("The origins of totalitarianism") — and a shelf of covers
/// where half the spines read like sentences is the thing this fixes. Search
/// results are left exactly as the API gave them; **only `makeBook` runs this**,
/// so what's stored is what's shown everywhere afterwards.
///
/// ## The one rule that keeps it safe: it never *lowers* case
///
/// A word that already contains a capital is passed through untouched. That's
/// what protects "NASA", "McCarthy", "iPhone", "S.P.Q.R." and every other
/// deliberate capital from being flattened by a rule that can't tell them from a
/// mistake — and it means an ALL-CAPS title stays all-caps rather than being
/// second-guessed. Raising case can be wrong about a word; lowering it destroys
/// information, so only the recoverable direction is automatic.
enum TitleCase {
    /// Lowercased inside a title, but never at the start, never at the end, and
    /// never after a colon. Chicago-style: articles, coordinating conjunctions,
    /// and short prepositions.
    ///
    /// Book covers do disagree — plenty print "Over" and "With" — so this list
    /// is the thing to edit if a title comes out wrong, rather than the
    /// algorithm around it.
    static let minorWords: Set<String> = [
        "a", "an", "the",
        "and", "as", "but", "for", "nor", "or", "so", "yet",
        "at", "by", "from", "in", "into", "near", "of", "off", "on", "onto",
        "out", "over", "per", "than", "till", "to", "up", "upon", "via", "with",
    ]

    /// Punctuation that starts a new clause, after which even a minor word is
    /// capitalised — a subtitle begins with "The", not "the".
    private static let clauseEnders: Set<Character> = [":", ";", ".", "?", "!", "—", "–"]

    /// The same idea from the other side: an opening bracket or quote mark
    /// begins a clause of its own, so `("a fragment")` capitalises its "A" —
    /// the word before it ends in nothing at all.
    private static let clauseOpeners: Set<Character> = ["(", "[", "{", "\"", "“", "«", "‘", "'"]

    static func apply(to title: String) -> String {
        // Split on the space itself rather than on whitespace generally, so a
        // double space or a stray tab comes back out unchanged instead of being
        // silently normalised — retitling is not the place to also reflow.
        let words = title.split(separator: " ", omittingEmptySubsequences: false)
        guard let first = words.firstIndex(where: { !$0.isEmpty }),
              let last = words.lastIndex(where: { !$0.isEmpty })
        else { return title }

        var startsClause = true
        let cased = words.enumerated().map { index, word -> String in
            guard !word.isEmpty else { return "" }
            // First and last words are capitalised whatever they are, which is
            // why "What It's All About" doesn't end in a lowercase "about".
            let forced = startsClause || index == first || index == last
                || word.first.map(clauseOpeners.contains) == true
            startsClause = endsClause(word)
            return capitalizing(String(word), forced: forced)
        }
        return cased.joined(separator: " ")
    }

    /// One space-delimited word, hyphenated parts and all.
    ///
    /// Each part is decided separately so "well-being" comes out "Well-Being",
    /// while the minor-word rule still applies inside the compound and leaves
    /// "bread-and-butter" alone.
    private static func capitalizing(_ word: String, forced: Bool) -> String {
        word.split(separator: "-", omittingEmptySubsequences: false)
            .enumerated()
            .map { index, part in capitalizingPart(String(part), forced: forced && index == 0) }
            .joined(separator: "-")
    }

    private static func capitalizingPart(_ part: String, forced: Bool) -> String {
        // Already carries a capital: leave it alone. See the type's doc comment
        // — this is the whole safety property.
        guard !part.contains(where: \.isUppercase) else { return part }
        guard forced || !minorWords.contains(key(of: part)) else { return part }

        // The *first letter*, not the first character: a title in quotes or
        // parentheses would otherwise have its punctuation "capitalised" and
        // the word left alone.
        guard let letter = part.firstIndex(where: \.isLetter) else { return part }
        return part.replacingCharacters(
            in: letter...letter,
            with: part[letter].uppercased()
        )
    }

    /// The word as it would appear in `minorWords` — stripped of the brackets,
    /// quotes and commas that ride along with it.
    private static func key(of part: String) -> String {
        String(part.unicodeScalars.filter(CharacterSet.letters.contains))
    }

    /// Whether the *next* word begins a clause. Trailing quotes and brackets are
    /// stepped over first, so `("a subtitle:")` counts.
    private static func endsClause(_ word: Substring) -> Bool {
        guard let end = word.last(where: { !"\"'’)]}»".contains($0) }) else { return false }
        return clauseEnders.contains(end)
    }
}

extension String {
    /// See `TitleCase` — applied once, on add, and never to search results.
    var titleCased: String { TitleCase.apply(to: self) }
}
