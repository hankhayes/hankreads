import Foundation

/// Open Library is the **only** metadata source. No API key, no quota, and —
/// critically — it's the one public book API with a real works→editions model,
/// which is what makes the cover picker possible. See CLAUDE.md.
///
/// Every field here is best-effort. Open Library is crowd-sourced, so any given
/// field may be missing, and a missing blurb or page count is never an error.
struct OpenLibraryClient: Sendable {
    var session: URLSession = .shared

    private static let base = URL(string: "https://openlibrary.org")!

    /// Ask only for what we render. The unfiltered response is enormous.
    private static let workFields = [
        "key", "title", "author_name", "first_publish_year",
        "cover_i", "edition_count", "number_of_pages_median",
    ]

    /// `editions` has to be listed *as well as* its sub-fields — asking for
    /// `editions.title` alone returns no `editions` object at all, and
    /// `editions.*` isn't a thing. Verified against the live API.
    private static let editionFields = [
        "editions", "editions.title", "editions.cover_i", "editions.language",
    ]

    // MARK: - Search

    /// Searches works (not editions) — one row per book, the way a person
    /// thinks about it. Picking the edition is a separate, deliberate step.
    ///
    /// **`language:` filters and re-titles.** `language=eng` keeps only works
    /// with an English edition, which is most of the job. The rest is that a
    /// work's `title` is its *original* title, so Dostoevsky still comes back as
    /// Преступление и наказание — so when a language is chosen we also ask for
    /// `editions`, a sub-query that Open Library filters by the same
    /// `language=`, and take the title and cover from the edition it returns.
    /// Verified live: that field gives "Crime and Punishment" for the work above.
    func search(
        _ query: String,
        language: SearchLanguage = .any,
        limit: Int = 25
    ) async throws -> [WorkResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var fields = Self.workFields
        var components = URLComponents(
            url: Self.base.appending(path: "search.json"),
            resolvingAgainstBaseURL: false
        )!
        var items: [URLQueryItem] = [
            .init(name: "q", value: trimmed),
            .init(name: "limit", value: String(limit)),
        ]

        if let code = language.code {
            items.append(.init(name: "language", value: code))
            fields += Self.editionFields
        }

        items.append(.init(name: "fields", value: fields.joined(separator: ",")))
        components.queryItems = items

        let response: SearchResponse = try await get(components.url!)
        return response.docs.filter { !$0.displayTitle.isEmpty }
    }

    // MARK: - ISBN lookup

    /// The book a scanned or typed ISBN belongs to, or nil if Open Library has none.
    ///
    /// **Two requests, because neither answer is enough alone.** `/isbn/` is the
    /// full edition record (publisher, pages, cover) but often has no author;
    /// search has the work and its authors but only a sliver of the edition.
    /// They're joined on the work key rather than by taking search's first hit,
    /// since one ISBN can be filed under several works (Atomic Habits is under
    /// two).
    ///
    /// Takes no language: the ISBN already says which edition you have.
    func lookUp(isbn: String) async throws -> EditionChoice? {
        async let recordTask = editionRecord(isbn: isbn)
        async let hitsTask = works(matching: "isbn:\(isbn)")
        let (record, hits) = try await (recordTask, hitsTask)

        var work = hits.first { $0.key == record?.workKey }
        // The two can disagree outright; the edition record is the one that
        // names the book, so ask search for *its* work.
        if work == nil, let key = record?.workKey {
            work = try await works(matching: "key:\(key)").first
        }
        guard let work = work ?? hits.first else { return nil }
        return EditionChoice(work: work, scanned: record.map(Edition.init(entry:)))
    }

    /// Nil for a 404, which is an unknown ISBN and not a failure.
    private func editionRecord(isbn: String) async throws -> EditionEntry? {
        do {
            return try await get(Self.base.appending(path: "isbn/\(isbn).json"))
        } catch OpenLibraryError.httpStatus(404) {
            return nil
        }
    }

    /// An exact fielded search. Always asks for `editions`, whose first hit is
    /// then the edition that matched, so a translated book comes back under the
    /// title on its cover instead of the work's original one.
    private func works(matching query: String) async throws -> [WorkResult] {
        var components = URLComponents(
            url: Self.base.appending(path: "search.json"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            .init(name: "q", value: query),
            .init(name: "fields", value: (Self.workFields + Self.editionFields).joined(separator: ",")),
        ]
        let response: SearchResponse = try await get(components.url!)
        return response.docs.filter { !$0.displayTitle.isEmpty }
    }

    // MARK: - Work detail (the blurb)

    /// The work-level description. Roughly 90% of books have one; when it's
    /// missing we simply show no blurb, by design.
    func blurb(workKey: String) async throws -> String? {
        let detail: WorkDetail = try await get(Self.base.appending(path: "\(trimKey(workKey)).json"))
        return detail.description?.text
    }

    // MARK: - Editions (the cover picker)

    /// Every published edition of a work, ordered for a wall of covers:
    /// **covered first**, then **in your language**, then newest.
    ///
    /// Sorting here, not filtering — the caller filters, because it's the one
    /// that can offer a way back. **This endpoint ignores `language=`**: asking
    /// `/editions.json?language=eng` still returns 1,179 editions with German
    /// ones near the top, verified live. So the whole language question is
    /// settled on our side of the wire, out of the first `limit` records.
    ///
    /// The preference exists because sorting by year alone buries the edition
    /// you actually own — Blood Meridian has 37 editions, most of them
    /// translations, and the top hit was the Catalan one.
    ///
    /// **Paged and filtered, because the raw first page is mostly junk.**
    ///
    /// Print-on-demand reprints are dropped unless they carry a cover — see
    /// `Edition.isPrintOnDemand`. On Crime and Punishment that turns the first
    /// 50 records from *7 covers and 43 blank title cards* into 40 real
    /// editions, and across the whole work removes 552 of 1,179.
    ///
    /// **There is no server-side lever, so the page is deliberately large.**
    /// `?sort=new` returns a byte-identical response, there's no "has cover"
    /// filter, `fields=` is ignored (144 KB vs 143 KB, same keys), and the
    /// search API's editions sub-query caps at one document. Scanning more
    /// records is the only way to find more covers, and it's nearly free:
    /// measured on the same work, **50 records take 2.9 s and 35 KB, 200 take
    /// 3.6 s and 143 KB** — +0.65 s for twice the editions and three times the
    /// covers (81 kept / 20 covered, against 40 / 7). 400 doubles the wait
    /// again for +31 editions, so 200 is where it stops paying.
    func editions(
        workKey: String,
        language: SearchLanguage = .any,
        limit: Int = 200,
        offset: Int = 0
    ) async throws -> EditionPage {
        var components = URLComponents(
            url: Self.base.appending(path: "\(trimKey(workKey))/editions.json"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            .init(name: "limit", value: String(limit)),
            .init(name: "offset", value: String(offset)),
        ]

        let response: EditionsResponse = try await get(components.url!)
        let scanned = response.entries.map(Edition.init(entry:))
        let kept = scanned.filter { !$0.isPrintOnDemand || $0.coverID != nil }

        return EditionPage(
            editions: Self.sorted(kept, language: language),
            total: response.size,
            scanned: scanned.count
        )
    }

    /// Every remaining edition of a work, fetched as **one fan-out**.
    ///
    /// The first page tells us `total`, so every page after it can be asked for
    /// at once — which is what makes taking the whole catalogue affordable.
    /// Measured on Pride and Prejudice, 4,041 records in five requests:
    /// **6.9 s one after another, 3.1 s together.** The wall-clock cost stops
    /// depending on how many editions a book has and becomes one round trip.
    /// (`limit` is capped at 1,000 — 2,000 returns HTTP 422 — so even the
    /// biggest work is five requests.)
    ///
    /// **Best-effort, and deliberately not `throws`.** This runs behind a wall
    /// of covers that's already on screen; one page failing must degrade to a
    /// slightly smaller wall, never to an error page. What it reports instead
    /// is how far it got.
    func remainingEditions(
        workKey: String,
        language: SearchLanguage = .any,
        from offset: Int,
        total: Int,
        pageSize: Int = 1000
    ) async -> EditionFanout {
        let offsets = Array(stride(from: offset, to: total, by: pageSize))
        guard !offsets.isEmpty else { return EditionFanout(editions: [], scanned: offset, failures: 0) }

        var pages: [Int: EditionPage] = [:]
        await withTaskGroup(of: (Int, EditionPage?).self) { group in
            for start in offsets {
                group.addTask {
                    (start, try? await editions(
                        workKey: workKey, language: language,
                        limit: pageSize, offset: start
                    ))
                }
            }
            for await (start, page) in group { pages[start] = page }
        }

        // **Only the contiguous prefix counts as scanned.** Pages that arrived
        // after a gap are still kept — they're perfectly good editions — but a
        // retry has to resume from the hole, not from past it, or the missing
        // records are missing for good.
        var reached = offset
        for start in offsets {
            guard let page = pages[start] else { break }
            reached = start + page.scanned
            // Only the last page is short, so a short one means the end.
            if page.scanned < pageSize {
                reached = total
                break
            }
        }

        return EditionFanout(
            editions: offsets.compactMap { pages[$0] }.flatMap(\.editions),
            scanned: reached,
            failures: offsets.count - pages.count
        )
    }

    /// What a fan-out came back with.
    struct EditionFanout: Sendable {
        /// Every edition that arrived, from all pages that succeeded.
        let editions: [Edition]
        /// How far the **contiguous** run of successful pages reached. Equals
        /// `total` when nothing failed, which is what retires the Load more
        /// button.
        let scanned: Int
        /// Pages that didn't arrive. Non-zero means the wall is incomplete and
        /// the button should stay.
        let failures: Int
    }

    /// One page of a work's editions, and how many there are in total.
    struct EditionPage: Sendable {
        /// What survived the print-on-demand filter, sorted.
        let editions: [Edition]
        /// The server's count for the whole work, not this page — the number
        /// the picker subtracts from to say how many more it could fetch.
        let total: Int
        /// Records this page consumed, **before** filtering. This and not
        /// `editions.count` is the next request's offset: paging by what
        /// survived would re-read the records that didn't.
        let scanned: Int
    }

    /// Adds newly-arrived editions **without moving anything already on
    /// screen.**
    ///
    /// Re-sorting the whole wall is correct but it's visible: covers that
    /// arrive with the fan-out slide into the middle of the block you're
    /// looking at and everything shuffles a second after the screen opens. So
    /// this keeps `shown` in exactly the order it's already drawn in and puts
    /// each newcomer at the **end of its own block** instead.
    ///
    /// **The split is has-a-cover and nothing else**, so a new cover goes at the
    /// end of the covers and a new title card at the end of the title cards.
    /// Every tile already drawn keeps its exact position — which banding by
    /// language too would *not* achieve, since a newly-arrived English cover
    /// would then displace a foreign cover you can already see.
    ///
    /// The price is a seam: within the covers, the language ordering restarts
    /// where the new ones begin. That's a couple of tiles out of order in a
    /// band of covers, against every cover on screen jumping. Worth it.
    ///
    /// `fresh` is assumed already deduped against `shown`.
    static func appending(
        _ fresh: [Edition],
        to shown: [Edition],
        language: SearchLanguage
    ) -> [Edition] {
        let arriving = sorted(fresh, language: language)
        let covered = { (edition: Edition) in edition.coverID != nil }

        return shown.filter(covered) + arriving.filter(covered)
             + shown.filter { !covered($0) } + arriving.filter { !covered($0) }
    }

    /// **Exposed because pages have to be arranged after they're joined**, not
    /// merely appended: a page-two edition with a cover belongs ahead of a
    /// page-one edition without one, and sorting each page on its own would
    /// leave the wall in blocks. This is the full sort, for the first load;
    /// `appending(_:to:language:)` is the one to use once there's a wall up.
    static func sorted(_ editions: [Edition], language: SearchLanguage) -> [Edition] {
        // With nothing chosen the old rule stands: English floats up, because
        // *something* has to or the Catalan edition wins on year.
        let preferred = language == .any ? .english : language

        return editions.sorted { a, b in
            if (a.coverID != nil) != (b.coverID != nil) { return a.coverID != nil }
            let aPreferred = preferred.includes(a.language)
            let bPreferred = preferred.includes(b.language)
            if aPreferred != bPreferred { return aPreferred }
            return (a.publishYear ?? 0) > (b.publishYear ?? 0)
        }
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        // Open Library asks that clients identify themselves.
        request.setValue("HankReads/0.1 (personal use)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenLibraryError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OpenLibraryError.httpStatus(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw OpenLibraryError.decoding(error)
        }
    }

    /// "/works/OL40879W" and "OL40879W" both appear in the wild depending on
    /// which endpoint handed us the key. Normalize to a leading-slash path.
    private func trimKey(_ key: String) -> String {
        key.hasPrefix("/") ? String(key.dropFirst()) : "works/\(key)"
    }
}

enum OpenLibraryError: Error, LocalizedError {
    case badResponse
    case httpStatus(Int)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .badResponse:          "Open Library sent something unreadable."
        case .httpStatus(let code): "Open Library returned HTTP \(code)."
        case .decoding:             "Couldn't read Open Library's response."
        }
    }
}

// MARK: - Search results

extension OpenLibraryClient {
    /// What the edition picker opens on: a work, and the exact edition if an
    /// ISBN, scanned or typed, told us which one.
    struct EditionChoice: Sendable, Hashable {
        let work: WorkResult
        var scanned: Edition?
    }

    /// One work (a book as a concept), before an edition is chosen.
    struct WorkResult: Decodable, Sendable, Identifiable, Hashable {
        var id: String { key }
        let key: String
        let title: String
        let authors: [String]
        let firstPublishYear: Int?
        let coverID: Int?
        let editionCount: Int
        /// Work-level median, used as the page-count fallback when the chosen
        /// edition doesn't carry its own (which is common).
        let medianPages: Int?
        /// Present only when the search was filtered to a language: the best
        /// edition in it, and how many there are. Nil for an unfiltered search.
        let match: LanguageMatch?

        private enum CodingKeys: String, CodingKey {
            case key, title, editions
            case authors = "author_name"
            case firstPublishYear = "first_publish_year"
            case coverID = "cover_i"
            case editionCount = "edition_count"
            case medianPages = "number_of_pages_median"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            title = (try? c.decode(String.self, forKey: .title)) ?? ""
            authors = (try? c.decode([String].self, forKey: .authors)) ?? []
            firstPublishYear = try? c.decode(Int.self, forKey: .firstPublishYear)
            coverID = Edition.validCover(try? c.decode(Int.self, forKey: .coverID))
            editionCount = (try? c.decode(Int.self, forKey: .editionCount)) ?? 0
            medianPages = try? c.decode(Int.self, forKey: .medianPages)
            match = (try? c.decode(EditionMatches.self, forKey: .editions))
                .map(LanguageMatch.init(matches:))
        }

        var authorLine: String {
            authors.isEmpty ? Book.unknownAuthor : authors.joined(separator: ", ")
        }

        /// **Everything on screen reads these three, not the raw fields.** A
        /// work's own title and cover are its original-language ones, which for
        /// a translated book is exactly what the language filter was set to
        /// avoid seeing. Each falls back to the work when the matched edition
        /// has nothing to offer — many edition records carry no cover, and an
        /// unfiltered search has no match at all.
        var displayTitle: String {
            let matched = match?.title ?? ""
            return matched.isEmpty ? title : matched
        }

        var displayCoverID: Int? { match?.coverID ?? coverID }

        /// Filtered, this is editions *in that language* — 877 of Crime and
        /// Punishment's 1,179 — which is the number that matches what the
        /// picker will show you.
        var displayEditionCount: Int { match?.editionCount ?? editionCount }
    }

    /// The edition Open Library picked out of the language-filtered sub-query.
    struct LanguageMatch: Sendable, Hashable {
        let title: String?
        let coverID: Int?
        let editionCount: Int

        fileprivate init(matches: EditionMatches) {
            title = matches.docs.first?.title
            coverID = Edition.validCover(matches.docs.first?.coverID)
            editionCount = matches.numFound
        }
    }

    /// The shape of the `editions` sub-object: a miniature search response
    /// nested inside each work.
    fileprivate struct EditionMatches: Decodable {
        let numFound: Int
        let docs: [Doc]

        struct Doc: Decodable {
            let title: String?
            let coverID: Int?

            private enum CodingKeys: String, CodingKey {
                case title
                case coverID = "cover_i"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                title = try? c.decode(String.self, forKey: .title)
                coverID = try? c.decode(Int.self, forKey: .coverID)
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            numFound = (try? c.decode(Int.self, forKey: .numFound)) ?? 0
            docs = (try? c.decode([Doc].self, forKey: .docs)) ?? []
        }

        private enum CodingKeys: String, CodingKey { case numFound, docs }
    }

    private struct SearchResponse: Decodable {
        let docs: [WorkResult]
    }
}

// MARK: - Work detail

extension OpenLibraryClient {
    private struct WorkDetail: Decodable {
        let description: FlexibleText?
    }

    /// Open Library returns `description` as **either** a bare string **or** a
    /// `{"type": "/type/text", "value": "…"}` object, varying book to book
    /// (verified: both shapes occur across a 16-book sample). Synthesized
    /// `Decodable` throws on whichever shape it wasn't expecting, so this
    /// accepts both. Don't "simplify" it back to `String`.
    struct FlexibleText: Decodable, Sendable {
        let text: String

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let s = try? single.decode(String.self) {
                text = s
                return
            }
            let c = try decoder.container(keyedBy: Keys.self)
            text = try c.decode(String.self, forKey: .value)
        }

        private enum Keys: String, CodingKey { case value }
    }
}

// MARK: - Editions

extension OpenLibraryClient {
    /// One published edition — the thing the user actually picks.
    struct Edition: Sendable, Identifiable, Hashable {
        var id: String { key }
        let key: String
        let title: String
        let publisher: String?
        let publishDate: String?
        let pageCount: Int?
        let isbn: String?
        let coverID: Int?
        let physicalFormat: String?
        /// e.g. "eng". Nil when Open Library doesn't record one.
        let language: String?

        init(entry: EditionEntry) {
            key = entry.key
            title = entry.title ?? ""
            publisher = entry.publishers?.first
            publishDate = entry.publishDate
            pageCount = entry.numberOfPages
            isbn = entry.isbn13?.first ?? entry.isbn10?.first
            coverID = Self.validCover(entry.covers?.first { ($0 ?? -1) > 0 } ?? nil)
            physicalFormat = entry.physicalFormat
            // Languages arrive as refs: [{"key": "/languages/eng"}].
            language = entry.languages?.first?.key
                .split(separator: "/").last.map(String.init)
        }

        /// A print-on-demand reprint of a public-domain text.
        ///
        /// **These are half the catalogue for an old classic and they're
        /// almost all empty.** Counted across every one of Crime and
        /// Punishment's 1,179 editions: Independently Published 303, CreateSpace
        /// 258 — **48% of the work, with ten covers between them.** They carry
        /// no cover, no page count and no useful publisher, so they're 43 of the
        /// first 50 tiles on the wall and none of them is a book anyone owns.
        ///
        /// Matched case-insensitively because both spellings appear
        /// (`Createspace Independent Publishing Platform`, ×4;
        /// `Independently published`, ×3). A bare "Independent Publishing"
        /// (×1) is deliberately **not** matched — too generic to risk against a
        /// real imprint.
        var isPrintOnDemand: Bool {
            guard let publisher = publisher?.lowercased() else { return false }
            return publisher.contains("independently published")
                || publisher.contains("createspace")
        }

        /// **Open Library uses `-1` as a "no cover" sentinel** inside `covers`,
        /// sometimes alongside real ids (e.g. `[14247175, -1]`). Requesting
        /// cover `-1` yields a broken image, so anything non-positive is nil.
        static func validCover(_ raw: Int?) -> Int? {
            guard let raw, raw > 0 else { return nil }
            return raw
        }

        var coverURL: URL? { Book.coverURL(id: coverID) }

        var publishYear: Int? {
            guard let publishDate else { return nil }
            let runs = publishDate.split(whereSeparator: { !$0.isNumber })
            return runs.first(where: { $0.count == 4 }).flatMap { Int($0) }
        }

        /// "Picador · 2015 · paperback" — the caption under each cover.
        var subtitle: String {
            [publisher, publishYear.map(String.init), physicalFormat]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }
    }

    /// Raw edition JSON. Every field is optional and decoded with `try?`
    /// because Open Library's edition records are wildly inconsistent — a
    /// single surprising field must degrade to nil, not throw away the edition.
    struct EditionEntry: Decodable, Sendable {
        let key: String
        let title: String?
        let publishers: [String]?
        let publishDate: String?
        let numberOfPages: Int?
        let isbn13: [String]?
        let isbn10: [String]?
        let covers: [Int?]?
        let physicalFormat: String?
        let languages: [LanguageRef]?
        /// The work this belongs to. Only the barcode lookup needs it;
        /// everywhere else the work is what we asked by.
        let workKey: String?

        struct LanguageRef: Decodable, Sendable { let key: String }

        private enum CodingKeys: String, CodingKey {
            case key, title, publishers, covers, languages, works
            case publishDate = "publish_date"
            case numberOfPages = "number_of_pages"
            case isbn13 = "isbn_13"
            case isbn10 = "isbn_10"
            case physicalFormat = "physical_format"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            title = try? c.decode(String.self, forKey: .title)
            publishers = try? c.decode([String].self, forKey: .publishers)
            publishDate = try? c.decode(String.self, forKey: .publishDate)
            numberOfPages = try? c.decode(Int.self, forKey: .numberOfPages)
            isbn13 = try? c.decode([String].self, forKey: .isbn13)
            isbn10 = try? c.decode([String].self, forKey: .isbn10)
            covers = try? c.decode([Int?].self, forKey: .covers)
            physicalFormat = try? c.decode(String.self, forKey: .physicalFormat)
            languages = try? c.decode([LanguageRef].self, forKey: .languages)
            // The same {"key": …} shape as a language.
            workKey = (try? c.decode([LanguageRef].self, forKey: .works))?.first?.key
        }
    }

    private struct EditionsResponse: Decodable {
        let entries: [EditionEntry]
        /// The work's whole edition count, not this page's. Absent on some
        /// responses, in which case what we were sent is all there is.
        let size: Int

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            entries = try c.decode([EditionEntry].self, forKey: .entries)
            size = (try? c.decode(Int.self, forKey: .size)) ?? entries.count
        }

        private enum CodingKeys: String, CodingKey { case entries, size }
    }
}

// MARK: - Assembling a Book

extension OpenLibraryClient {
    /// Points a book already on the shelf at a different edition.
    ///
    /// **Returns a mutated copy, never a fresh `Book`.** The `id` carrying over
    /// is what keeps everything: reading sessions are stored separately and
    /// keyed by book id, so they aren't touched here at all, and `dateAdded`,
    /// `wantToRead` and the shelf derived from those sessions come along
    /// untouched for the same reason.
    ///
    /// **The title and the blurb are deliberately not edition fields here.** The
    /// menu item says *Change cover*, the title is how you find the book on your
    /// shelf, and both are editable on their own sheet — silently replacing an
    /// edited title with some reprint's is the one way this could lose
    /// something. What does move is what the edition genuinely determines: the
    /// cover, the edition key, and the publisher, date, page count and ISBN
    /// printed alongside it, which would otherwise be describing a different
    /// book from the one on screen.
    static func changingEdition(of book: Book, to edition: Edition) -> Book {
        var updated = book
        updated.coverID = edition.coverID
        updated.editionKey = edition.key
        updated.publisher = edition.publisher
        updated.publishedDate = edition.publishDate
        updated.isbn = edition.isbn
        // Per-edition page counts are sparse (Demon Copperhead: 3 of 11), and
        // keeping the one the book already had beats blanking it.
        updated.pageCount = edition.pageCount ?? book.pageCount
        return updated
    }

    /// Combines a work, a chosen edition, and the blurb into a shelf-ready
    /// `Book`, filling each field from the most specific source that has it.
    static func makeBook(
        work: WorkResult,
        edition: Edition?,
        blurb: String?
    ) -> Book {
        Book(
            // **The one place a title is normalised** — see `TitleCase`. Search
            // results keep the API's own casing; what lands on the shelf gets
            // "The origins of totalitarianism" fixed on the way in.
            title: (edition?.title.isEmpty == false ? edition!.title : work.displayTitle)
                .titleCased,
            authors: work.authors,
            publishedDate: edition?.publishDate ?? work.firstPublishYear.map(String.init),
            publisher: edition?.publisher,
            blurb: blurb,
            isbn: edition?.isbn,
            // The chosen edition's own count is best; the work-level median is
            // the fallback, since most editions don't carry one.
            pageCount: edition?.pageCount ?? work.medianPages,
            coverID: edition?.coverID ?? work.displayCoverID,
            workKey: work.key,
            editionKey: edition?.key
        )
    }
}
