import SwiftUI

/// Text clamped to a line limit, faded out at the bottom, with a Read more /
/// Read less toggle.
///
/// The toggle and the fade appear **only when the text actually overflows** —
/// a blurb that fits renders plainly, with no fade and no button. That check is
/// the fiddly part: SwiftUI won't tell you whether a `Text` got truncated, so
/// `truncationProbe` renders the full string unclamped behind the clamped one
/// and uses `ViewThatFits` to notice when it doesn't fit.
struct ExpandableText: View {
    let text: String
    var lineLimit: Int = 6

    @State private var isExpanded = false
    @State private var isTruncated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .lineLimit(isExpanded ? nil : lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .mask { fadeMask }
                .background { truncationProbe }

            if isTruncated {
                Button(isExpanded ? "Read less" : "Read more") {
                    withAnimation(.easeInOut(duration: 0.22)) { isExpanded.toggle() }
                }
                .font(.caption.weight(.semibold))
                // The caller tints the body text (usually `.secondary`), which
                // would otherwise swallow the button too.
                .foregroundStyle(.tint)
            }
        }
    }

    /// Fades the last stretch of the clamped block to transparent.
    ///
    /// This masks **the text itself** rather than overlaying a gradient in the
    /// background colour, so it works on any background — no assumption that
    /// what's behind is white.
    @ViewBuilder
    private var fadeMask: some View {
        if isTruncated && !isExpanded {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.65),
                    .init(color: .black.opacity(0), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            // A plain rect masks nothing — full opacity once expanded.
            Rectangle()
        }
    }

    /// Sized to the clamped text by `.background`. If the full string needs
    /// more height than that, `ViewThatFits` falls through to the second
    /// branch, which is how we learn the text is being cut off.
    private var truncationProbe: some View {
        ViewThatFits(in: .vertical) {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
            Color.clear.onAppear { isTruncated = true }
        }
    }
}
