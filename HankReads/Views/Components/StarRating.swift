import SwiftUI

/// Ratings from 1 to 5 in half-star steps.
///
/// Interactive mode reads the touch's x-position across the whole strip rather
/// than putting a tap target on each star — half-star taps on separate targets
/// are far too small to hit reliably. Dragging across scrubs the value.
struct StarRating: View {
    @Binding var rating: Double?
    var interactive: Bool = false
    var size: CGFloat = 22
    var spacing: CGFloat = 4

    private var totalWidth: CGFloat {
        CGFloat(5) * size + CGFloat(4) * spacing
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...5, id: \.self) { position in
                Image(systemName: symbol(for: position))
                    .font(.system(size: size))
                    .foregroundStyle(rating == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                    .frame(width: size, height: size)
            }
        }
        .contentShape(Rectangle())
        .modifier(RatingGesture(
            enabled: interactive,
            width: totalWidth,
            rating: $rating
        ))
        .accessibilityElement()
        .accessibilityLabel("Rating")
        .accessibilityValue(rating.map { "\($0.formatted()) of 5" } ?? "Not rated")
    }

    private func symbol(for position: Int) -> String {
        let value = rating ?? 0
        let threshold = Double(position)
        if value >= threshold { return "star.fill" }
        if value >= threshold - 0.5 { return "star.leadinghalf.filled" }
        return "star"
    }
}

/// Kept separate so the non-interactive case attaches no gesture at all —
/// otherwise a read-only rating inside a `List` row would swallow the row's
/// own tap.
private struct RatingGesture: ViewModifier {
    let enabled: Bool
    let width: CGFloat
    @Binding var rating: Double?

    func body(content: Content) -> some View {
        if enabled {
            content.gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in update(at: value.location.x) }
            )
        } else {
            content
        }
    }

    private func update(at x: CGFloat) {
        let fraction = min(max(x / width, 0), 1)
        // Round up to the next half-star so the star under your finger fills.
        let steps = (fraction * 10).rounded(.up) / 2
        rating = min(max(steps, ReadingSession.ratingStep), 5.0)
    }
}

/// Compact read-only form for list rows: "★ 4.5".
struct RatingBadge: View {
    let rating: Double

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill").font(.caption2)
            Text(rating.formatted(.number.precision(.fractionLength(0...1))))
                .font(.caption.weight(.medium))
                .monospacedDigit()
        }
        .foregroundStyle(.tint)
    }
}
