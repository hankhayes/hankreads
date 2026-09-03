import SwiftUI

/// In-memory image cache. Bounded by `countLimit`; `NSCache` evicts under
/// memory pressure on its own.
///
/// `@unchecked Sendable` is justified rather than papering over a race:
/// `NSCache` is documented thread-safe, and `cache` is an immutable `let`, so
/// there is no other mutable state to protect. Swift 6 can't see the former, so
/// the shared instance needs the annotation to be usable from a `Task`.
private final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    private let cache = NSCache<NSURL, UIImage>()

    private init() {
        // **Bounded by bytes, not by count.** An edition wall can be far bigger
        // than a shelf — Pride and Prejudice has 989 editions with covers — and
        // a count limit that fits them all would be an unbounded amount of
        // memory, while one that doesn't would evict covers the user is still
        // scrolling past. Decoded pixels are the thing that actually costs, so
        // that's what's capped; `countLimit` stays only as a coarse backstop.
        cache.countLimit = 1200
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func get(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func set(_ image: UIImage, for url: URL) {
        // Decoded size, which is what a `UIImage` occupies once drawn — not the
        // JPEG's byte count, which is roughly a tenth of it.
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        cache.setObject(image, forKey: url as NSURL, cost: Int(pixels) * 4)
    }
}

/// Drop-in replacement for `AsyncImage(url:content:placeholder:)` that keeps
/// loaded images in an `NSCache`. Ported from the `open-ended-mobile` project,
/// which hit the same two `AsyncImage` quirks:
///
/// 1. **No persistent cache** — re-entering a view refetches every image.
/// 2. **A cancelled task poisons the URL.** `AsyncImage` cancels its load when
///    the view disappears, and a *later* `AsyncImage` for that same URL can come
///    back stuck on the placeholder forever.
///
/// (2) is what broke covers here: pushing the edition picker cancels the Home
/// shelf's in-flight loads, so returning after adding a book left those covers
/// blank until the app was relaunched. A cache hit renders **synchronously with
/// no task at all**, which sidesteps the cancellation path entirely.
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        // `id: url` restarts the load if the view is reused for another cover.
        .task(id: url) {
            if let cached = ImageCache.shared.get(url) {
                image = cached
                return
            }
            do {
                // **`.returnCacheDataElseLoad`, not the default policy.** A
                // cover URL is an immutable asset keyed by id —
                // `/b/id/8231856-L.jpg` will never return a different image —
                // so freshness is a meaningless question to ask about it.
                //
                // Open Library sends `cache-control: public, max-age=10800`,
                // which `URLSession` honours by revalidating after three hours.
                // Offline that revalidation fails and this throws, so covers we
                // *already have on disk* were being thrown away and the title
                // card shown instead. The bytes were always there; the default
                // policy just refused to use them.
                //
                // Note this changes only retrieval. Storage is governed by the
                // response headers (`public` = storable) and retention by
                // `URLCache`, so nothing accumulates without a ceiling.
                var request = URLRequest(url: url)
                request.cachePolicy = .returnCacheDataElseLoad
                let (data, _) = try await URLSession.shared.data(for: request)
                guard let loaded = UIImage(data: data) else { return }
                ImageCache.shared.set(loaded, for: url)
                if !Task.isCancelled { image = loaded }
            } catch {
                // Silent: the placeholder stays up. For covers that's the title
                // card, which is a reasonable resting state for a book that
                // genuinely has no artwork.
            }
        }
    }
}
