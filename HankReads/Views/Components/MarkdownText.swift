import SwiftUI

/// A read-only Markdown renderer.
///
/// **SwiftUI has no block-level Markdown view.** `Text(AttributedString(markdown:))`
/// styles *inline* runs — bold, italic, links, code spans — and nothing else,
/// so headings, lists and quotes come out as literal `#` and `-` characters.
/// `.full` interpretation does record block structure in `presentationIntent`,
/// but reassembling views from those runs is more work than splitting the
/// source up front, and it leaves nowhere to handle Obsidian's own syntax.
///
/// So blocks are parsed here, and each block's text is handed to
/// `AttributedString(markdown:)` for the inline pass.
struct MarkdownText: View {
    private let blocks: [MarkdownBlock]

    init(_ markdown: String) {
        blocks = MarkdownBlock.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Indexed rather than `Identifiable`: blocks are positional, and a
            // synthesized `UUID` would be regenerated on every re-parse.
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            Text(inline(text))
                .font(headingFont(level))
                .padding(.top, level <= 2 ? 8 : 2)

        case let .paragraph(text):
            Text(inline(text))
                .font(.callout)

        case let .list(items, ordered):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    listRow(item, number: ordered ? index + 1 : nil)
                }
            }

        case let .quote(text):
            HStack(alignment: .top, spacing: 10) {
                Capsule()
                    .fill(.tertiary)
                    .frame(width: 3)
                Text(inline(text))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case let .code(text):
            // Code is the one thing that must not wrap, so it gets its own
            // scroller rather than forcing the page to scroll sideways.
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))

        case .rule:
            Divider()
        }
    }

    private func listRow(_ item: MarkdownBlock.ListItem, number: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let checked = item.checked {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.caption)
                    .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            } else if let number {
                Text("\(number).")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("•")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Text(inline(item.text))
                .font(.callout)
                .strikethrough(item.checked == true, color: .secondary)
                .foregroundStyle(item.checked == true ? .secondary : .primary)
        }
        .padding(.leading, CGFloat(item.indent) * 16)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1:  .title2.weight(.bold)
        case 2:  .title3.weight(.semibold)
        case 3:  .headline
        default: .subheadline.weight(.semibold)
        }
    }

    /// The inline pass. `.returnPartiallyParsedIfPossible` matters: notes are
    /// hand-written and a stray bracket shouldn't blank the whole line.
    private func inline(_ text: String) -> AttributedString {
        let clean = MarkdownBlock.resolvingWikiLinks(text)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: clean, options: options))
            ?? AttributedString(clean)
    }
}
