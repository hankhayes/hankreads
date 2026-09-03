import Foundation

/// The language you're searching in.
///
/// Open Library's catalogue is every edition ever printed, in every language, so
/// an unfiltered search for a translated classic is mostly translations —
/// "crime and punishment" returns 3,771 works, and the top hit is the Russian
/// work record, titled *Преступление и наказание*. This is the answer: one
/// stored choice, read by the search screen and the edition picker alike.
///
/// **Raw values are MARC bibliographic codes**, not ISO 639 — `ger`, not `deu`;
/// `fre`, not `fra`. That's what Open Library files editions under
/// (`/languages/ger`) and what its `language=` search parameter expects, so
/// converting would only be a chance to get it wrong.
enum SearchLanguage: String, CaseIterable, Sendable {
    /// Everything, unfiltered — the way search worked before this existed.
    case any = ""

    case english = "eng"
    case french = "fre"
    case german = "ger"
    case spanish = "spa"
    case italian = "ita"
    case portuguese = "por"
    case dutch = "dut"
    case russian = "rus"
    case japanese = "jpn"
    case chinese = "chi"
    case korean = "kor"
    case arabic = "ara"

    /// English, not "any" — filtering is the point of the feature, and a fresh
    /// install that showed every translation would need fixing before it was
    /// useful. `.any` stays one tap away.
    static let `default`: SearchLanguage = .english
    static let storageKey = "searchLanguage"

    /// What Open Library wants in `language=`. Nil means "don't filter".
    var code: String? { rawValue.isEmpty ? nil : rawValue }

    /// **Named by `Locale`, not by hand.** Checked before writing a table of
    /// names: `localizedString(forLanguageCode:)` resolves the bibliographic
    /// codes correctly — `fre` → French, `ger` → German, `dut` → Dutch, `chi` →
    /// Chinese — and localizes into the phone's own language for free.
    var title: String {
        guard let code else { return "Any language" }
        return Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
    }

    /// The toolbar's version, where the button sits beside a title and a Cancel
    /// button and every character costs.
    var buttonTitle: String { self == .any ? "Any" : title }

    /// Whether an edition counts as being in this language. `nil` is what Open
    /// Library gives for an edition with no language recorded, which is common.
    ///
    /// **An unlabelled edition counts as English and nothing else.** Roughly
    /// half of a popular work's edition records carry no language at all
    /// (24 of Crime and Punishment's first 50), and they're overwhelmingly
    /// English in practice — dropping them would empty the cover picker for the
    /// one language this app is mostly used in. Counting them as, say, Russian
    /// would do the opposite and fill it with noise.
    func includes(_ editionLanguage: String?) -> Bool {
        guard let code else { return true }
        guard let editionLanguage else { return self == .english }
        return editionLanguage == code
    }

    /// "Any language" first, then the rest by name.
    ///
    /// Sorted at runtime rather than written in order: the names come from
    /// `Locale`, so on a phone set to another language the declaration order
    /// would no longer be alphabetical.
    static var menuOrder: [SearchLanguage] {
        [.any] + allCases
            .filter { $0 != .any }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
