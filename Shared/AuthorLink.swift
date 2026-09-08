import Foundation

/// The author names on a book's page, as tappable links.
///
/// Tapping one opens Library with that name in the search field. That *is* the
/// author view — there's no author screen and no author record: authors are
/// plain strings on a `Book`, Open Library's author keys aren't stored, and two
/// books can spell the same person differently. Searching the text you can see
/// is honest about that, and it leaves the name in a field you can edit when
/// the spelling is the problem.
///
/// ## Why links rather than a button per name
///
/// A book can have several authors, drawn as one comma-separated line that
/// wraps inside a column about 200pt wide. A row of `Button`s doesn't wrap —
/// SwiftUI has no flow layout — and stacking them vertically would move the
/// status block down on exactly the books with the longest author lines.
/// `Text` wraps natively, and a `.link` run makes each *name* tappable without
/// breaking the line into pieces.
///
/// Foundation only, no SwiftUI: `AttributedString` and its `link` attribute
/// belong to Foundation, which is what lets this live in `Shared/` and be
/// checked headlessly. `BookDetailsView` supplies the tap handling.
enum AuthorLink {
    /// A scheme nothing else answers to, so a link handler can tell our taps
    /// from a real URL in the same view.
    ///
    /// **Deliberately not registered in `Info.plist`.** These URLs are built
    /// and consumed inside one screen and never handed to the system; declaring
    /// the scheme would let anything else on the phone drive the Library tab,
    /// which is a door this feature has no reason to open.
    static let scheme = "hankreads"
    private static let host = "author"

    /// The name goes in the **path, not a query item**: query decoding turns
    /// `+` into a space, so an author with one in their name wouldn't survive
    /// the round trip. Paths leave it alone.
    ///
    /// Nil for a name that's empty once trimmed — there'd be nothing to search
    /// for, and a link that lands on the whole library is worse than no link.
    static func url(for name: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        // `URLComponents` percent-encodes what needs it, which is most names
        // with a space in them.
        components.path = "/" + trimmed
        return components.url
    }

    /// The name back out, or **nil for any URL that isn't one of ours** — which
    /// is how the handler passes a real link through untouched instead of
    /// swallowing every URL on the screen.
    static func name(from url: URL) -> String? {
        guard url.scheme == scheme, url.host == host else { return nil }
        let name = String(url.path(percentEncoded: false).dropFirst())
        return name.isEmpty ? nil : name
    }

    /// The author line with each name linked and the separators left plain.
    ///
    /// **Reads identically to `Book.authorLine`**, character for character,
    /// including the "Unknown author" fallback — which is not a link, because
    /// there's nothing to look up. The two are drawn in different places and a
    /// book that renamed itself on the way to a link would be a bug you'd
    /// notice late.
    static func line(for authors: [String]) -> AttributedString {
        guard !authors.isEmpty else { return AttributedString(Book.unknownAuthor) }

        var line = AttributedString()
        for (index, name) in authors.enumerated() {
            if index > 0 { line += AttributedString(", ") }
            var run = AttributedString(name)
            // Nil for a blank entry — an old backup can hold one. It still
            // prints, so the line matches `authorLine`; it just isn't tappable.
            run.link = url(for: name)
            line += run
        }
        return line
    }
}
