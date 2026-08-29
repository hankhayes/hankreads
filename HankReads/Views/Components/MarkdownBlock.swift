import Foundation

/// The block structure of a Markdown document, and the parser that finds it.
///
/// Foundation-only and separate from `MarkdownText` on purpose: the view can't
/// compile outside iOS (`Color(.secondarySystemBackground)` is UIKit), and the
/// parser is the part worth checking in a headless `swiftc` harness.
enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(items: [ListItem], ordered: Bool)
    case quote(String)
    case code(String)
    case rule

    struct ListItem {
        let text: String
        /// Nil for an ordinary bullet; set for a `- [ ]` / `- [x]` task.
        let checked: Bool?
        let indent: Int
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        // Split manually rather than `components(separatedBy: .newlines)`,
        // which treats CRLF as two separators and injects blank lines.
        let lines = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = skippingFrontMatter(lines)

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                var body: [String] = []
                index += 1
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[index])
                    index += 1
                }
                index += 1 // the closing fence
                blocks.append(.code(body.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                index += 1
                continue
            }

            if let heading = heading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var body: [String] = []
                while index < lines.count {
                    let quoted = lines[index].trimmingCharacters(in: .whitespaces)
                    guard quoted.hasPrefix(">") else { break }
                    body.append(quoted.dropFirst().trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(body.joined(separator: "\n")))
                continue
            }

            if let first = listItem(line) {
                flushParagraph()
                var items = [first.item]
                let ordered = first.ordered
                index += 1
                while index < lines.count, let next = listItem(lines[index]), next.ordered == ordered {
                    items.append(next.item)
                    index += 1
                }
                blocks.append(.list(items: items, ordered: ordered))
                continue
            }

            paragraph.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    /// Obsidian opens notes with a YAML metadata block. It's properties, not
    /// prose, so it isn't rendered.
    private static func skippingFrontMatter(_ lines: [String]) -> Int {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return 0 }
        guard let close = lines.dropFirst().firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "---"
        }) else { return 0 }
        return close + 1
    }

    private static func isRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        return ["-", "*", "_"].contains { marker in
            trimmed.allSatisfy { String($0) == marker }
        }
    }

    private static func heading(_ trimmed: String) -> MarkdownBlock? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ line: String) -> (item: ListItem, ordered: Bool)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.count
        var rest = Substring(line.drop { $0 == " " || $0 == "\t" })
        var ordered = false

        if let marker = rest.first, "-*+".contains(marker), rest.dropFirst().first == " " {
            rest = rest.dropFirst(2)
        } else if let dot = rest.firstIndex(of: "."),
                  !rest[..<dot].isEmpty,
                  rest[..<dot].allSatisfy(\.isNumber),
                  rest[rest.index(after: dot)...].first == " " {
            ordered = true
            rest = rest[rest.index(after: dot)...].dropFirst()
        } else {
            return nil
        }

        var checked: Bool?
        let body = rest.trimmingCharacters(in: .whitespaces)
        var text = body
        if body.hasPrefix("[ ]") {
            checked = false
            text = String(body.dropFirst(3))
        } else if body.lowercased().hasPrefix("[x]") {
            checked = true
            text = String(body.dropFirst(3))
        }

        return (
            ListItem(
                text: text.trimmingCharacters(in: .whitespaces),
                checked: checked,
                // Obsidian indents with a tab or two/four spaces; halving keeps
                // all three from running off the right edge.
                indent: min(indent / 2, 3)
            ),
            ordered
        )
    }

    /// Obsidian's `[[Note]]` and `[[Note|Alias]]` links aren't Markdown, so the
    /// inline parser leaves the brackets sitting in the text. Reduce them to
    /// what a reader wants to see — nothing here can follow a link to another
    /// note anyway. `![[embeds]]` collapse to their name for the same reason.
    static func resolvingWikiLinks(_ text: String) -> String {
        var out = ""
        var rest = Substring(text.replacingOccurrences(of: "![[", with: "[["))

        while let open = rest.range(of: "[["),
              let close = rest[open.upperBound...].range(of: "]]") {
            out += rest[..<open.lowerBound]
            let inner = rest[open.upperBound..<close.lowerBound]
            out += inner.split(separator: "|").last.map(String.init) ?? ""
            rest = rest[close.upperBound...]
        }

        return out + rest
    }
}
