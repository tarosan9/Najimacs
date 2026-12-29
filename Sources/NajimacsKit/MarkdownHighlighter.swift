import Foundation

/// エディタ上の色分け用に、Markdown記法の範囲を求める。本文は書き換えない。
public enum MarkdownHighlighter {
    public enum Style: Equatable {
        case heading, bold, italic, code, link, quote, marker
    }

    public struct Token: Equatable {
        public var range: NSRange
        public var style: Style
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static let fence = regex(#"^ {0,3}(`{3,}|~{3,})"#)
    private static let heading = regex(#"^ {0,3}#{1,6}(\s|$)"#)
    private static let quote = regex(#"^ {0,3}>"#)
    private static let listMarker = regex(#"^\s*([-*+]|\d+[.)])\s"#)
    private static let rule = regex(#"^ {0,3}([-*_])\s*(\1\s*){2,}$"#)

    private static let inlineRules: [(NSRegularExpression, Style)] = [
        (regex(#"\*\*[^\s*](?:.*?[^\s*])?\*\*|__[^\s_](?:.*?[^\s_])?__"#), .bold),
        (regex(#"(?<![*\w])\*[^\s*](?:[^*]*[^\s*])?\*(?!\*)|(?<![_\w])_[^\s_](?:[^_]*[^\s_])?_(?![_\w])"#), .italic),
        (regex(#"!?\[[^\]\n]*\]\([^)\n]*\)|<https?://[^>\s]+>"#), .link),
        (regex(#"`+[^`\n]+`+"#), .code),
    ]

    public static func tokens(in text: NSString) -> [Token] {
        var tokens: [Token] = []
        var openFence: Character?
        var location = 0
        while location < text.length {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            location = lineRange.upperBound
            let line = text.substring(with: lineRange).trimmingCharacters(in: .newlines)
            let whole = NSRange(location: 0, length: (line as NSString).length)
            let contentRange = NSRange(location: lineRange.location, length: whole.length)

            if let match = fence.firstMatch(in: line, range: whole) {
                let mark = (line as NSString).substring(with: match.range(at: 1)).first
                if openFence == nil {
                    openFence = mark
                } else if openFence == mark {
                    openFence = nil
                }
                tokens.append(Token(range: contentRange, style: .marker))
                continue
            }
            if openFence != nil {
                tokens.append(Token(range: contentRange, style: .code))
                continue
            }
            if heading.firstMatch(in: line, range: whole) != nil {
                tokens.append(Token(range: contentRange, style: .heading))
                continue
            }
            if rule.firstMatch(in: line, range: whole) != nil {
                tokens.append(Token(range: contentRange, style: .marker))
                continue
            }
            if quote.firstMatch(in: line, range: whole) != nil {
                tokens.append(Token(range: contentRange, style: .quote))
            }
            if let match = listMarker.firstMatch(in: line, range: whole) {
                let marker = match.range(at: 1)
                tokens.append(Token(range: NSRange(location: lineRange.location + marker.location, length: marker.length),
                                    style: .marker))
            }
            for (pattern, style) in inlineRules {
                for match in pattern.matches(in: line, range: whole) {
                    tokens.append(Token(range: NSRange(location: lineRange.location + match.range.location,
                                                       length: match.range.length), style: style))
                }
            }
        }
        return tokens
    }
}
