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

    // MARK: - Search

    /// Searches works (not editions) — one row per book, the way a person
    /// thinks about it. Picking the edition is a separate, deliberate step.
    func search(_ query: String, limit: Int = 25) async throws -> [WorkResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(
            url: Self.base.appending(path: "search.json"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            .init(name: "q", value: trimmed),
            .init(name: "limit", value: String(limit)),
            // Ask only for what we render. The unfiltered response is enormous.
            .init(name: "fields", value: [
                "key", "title", "author_name", "first_publish_year",
                "cover_i", "edition_count", "number_of_pages_median",
            ].joined(separator: ",")),
        ]

        let response: SearchResponse = try await get(components.url!)
        return response.docs.filter { !$0.title.isEmpty }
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
    /// **covered first**, then **English**, then newest.
    ///
    /// Language is a *sort* key, not a filter — a work's editions are often
    /// mostly translations (Blood Meridian: 37 editions, most non-English), and
    /// sorting by year alone buries the edition you actually own. Foreign
    /// editions still appear, just lower down.
    func editions(workKey: String, limit: Int = 50) async throws -> [Edition] {
        var components = URLComponents(
            url: Self.base.appending(path: "\(trimKey(workKey))/editions.json"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [.init(name: "limit", value: String(limit))]

        let response: EditionsResponse = try await get(components.url!)
        return response.entries
            .map(Edition.init(entry:))
            .sorted { a, b in
                if (a.coverID != nil) != (b.coverID != nil) { return a.coverID != nil }
                if a.isEnglish != b.isEnglish { return a.isEnglish }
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

        private enum CodingKeys: String, CodingKey {
            case key, title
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
        }

        var authorLine: String {
            authors.isEmpty ? "Unknown author" : authors.joined(separator: ", ")
        }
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

        /// Editions with no recorded language count as English — being wrong
        /// here only nudges sort order, and unlabelled editions are usually
        /// English in practice.
        var isEnglish: Bool { language == nil || language == "eng" }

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

        struct LanguageRef: Decodable, Sendable { let key: String }

        private enum CodingKeys: String, CodingKey {
            case key, title, publishers, covers, languages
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
        }
    }

    private struct EditionsResponse: Decodable {
        let entries: [EditionEntry]
    }
}

// MARK: - Assembling a Book

extension OpenLibraryClient {
    /// Combines a work, a chosen edition, and the blurb into a shelf-ready
    /// `Book`, filling each field from the most specific source that has it.
    static func makeBook(
        work: WorkResult,
        edition: Edition?,
        blurb: String?
    ) -> Book {
        Book(
            title: edition?.title.isEmpty == false ? edition!.title : work.title,
            authors: work.authors,
            publishedDate: edition?.publishDate ?? work.firstPublishYear.map(String.init),
            publisher: edition?.publisher,
            blurb: blurb,
            isbn: edition?.isbn,
            // The chosen edition's own count is best; the work-level median is
            // the fallback, since most editions don't carry one.
            pageCount: edition?.pageCount ?? work.medianPages,
            coverID: edition?.coverID ?? work.coverID,
            workKey: work.key,
            editionKey: edition?.key
        )
    }
}
