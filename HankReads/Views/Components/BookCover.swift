import SwiftUI

/// A book cover at a fixed width, in the standard 2:3 book proportion.
///
/// Takes loose fields rather than a `Book` so the same view renders search
/// results and edition-picker tiles, which aren't books yet.
///
/// Open Library's coverage is good but not total, so the **fallback matters**:
/// a missing cover shows the title and author on a tinted card rather than an
/// empty rectangle, which keeps a shelf of covers scannable.
struct BookCover: View {
    let coverID: Int?
    var title: String = ""
    var authors: String = ""
    var width: CGFloat = 104

    /// Standard book proportion (2:3). Exposed so callers can lay content out
    /// against a cover's bottom edge without duplicating the ratio.
    static let aspectRatio: CGFloat = 1.5

    static func height(forWidth width: CGFloat) -> CGFloat { width * aspectRatio }

    private var height: CGFloat { Self.height(forWidth: width) }
    private var cornerRadius: CGFloat { max(3, width * 0.035) }

    var body: some View {
        content
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                // A hairline keeps pale covers from bleeding into the page.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.18), radius: width * 0.06, x: 0, y: width * 0.03)
    }

    @ViewBuilder
    private var content: some View {
        // `CachedAsyncImage`, not `AsyncImage`: the latter leaves covers stuck
        // on the placeholder after their load is cancelled by a navigation
        // (pushing the edition picker did exactly that to the Home shelf).
        if let url = Book.coverURL(id: coverID, size: width > 130 ? .large : .medium) {
            CachedAsyncImage(url: url) { placeholder }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(.secondarySystemBackground), Color(.tertiarySystemBackground)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: width * 0.05) {
                Text(title)
                    .font(.system(size: max(9, width * 0.11), weight: .semibold, design: .serif))
                    .lineLimit(4)
                    .multilineTextAlignment(.center)
                if !authors.isEmpty {
                    Text(authors)
                        .font(.system(size: max(7, width * 0.085)))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(width * 0.1)
        }
    }
}

extension BookCover {
    init(book: Book, width: CGFloat = 104) {
        self.init(
            coverID: book.coverID,
            title: book.title,
            authors: book.authorLine,
            width: width
        )
    }
}
