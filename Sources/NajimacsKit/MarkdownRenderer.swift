import Foundation

/// プレビュー用のMarkdown→HTML変換。GitHub Flavored Markdownの主要な記法を扱う。
/// 本文中の生のHTMLは実行させず、すべて文字として表示する。
public enum MarkdownRenderer {
    /// - Parameter allowRemoteImages: falseなら http(s) の画像は読み込まず、画像へのリンクとして表示する。
    ///   開いただけで外部サーバーに通知が届く「Webビーコン」を防ぐため。
    public static func html(_ markdown: String, allowRemoteImages: Bool = false) -> String {
        let previous = remoteImagesAllowed
        remoteImagesAllowed = allowRemoteImages
        defer { remoteImagesAllowed = previous }
        // 内部の目印に使う私用領域の文字が本文に含まれていると、目印の復元が壊れる
        // （範囲外アクセスでのクラッシュや、自分自身を展開し続ける無限ループ）ので、先に置き換える
        let sanitized = String(String.UnicodeScalarView(markdown.unicodeScalars.map {
            markerScalars.contains($0.value) ? "\u{FFFD}" : $0
        }))
        let normalized = sanitized.replacingOccurrences(of: "\t", with: "    ")
        return renderBlocks(normalized.components(separatedBy: "\n"))
    }

    /// 内部の目印に使う文字（U+E000〜U+E003）。
    private static let markerScalars: ClosedRange<UInt32> = 0xE000...0xE003

    /// 変換中だけ有効な設定。プレビューの更新はメインスレッドからしか呼ばれない。
    private nonisolated(unsafe) static var remoteImagesAllowed = false

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static let heading = regex(#"^ {0,3}(#{1,6})(?:\s+(.*?))?\s*#*\s*$"#)
    private static let rule = regex(#"^ {0,3}([-*_])\s*(\1\s*){2,}$"#)
    private static let fence = regex(#"^ {0,3}(`{3,}|~{3,})\s*(\S*).*$"#)
    private static let listItem = regex(#"^( *)([-*+]|\d+[.)])\s+(.*)$"#)
    private static let tableDelimiter = regex(#"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)
    private static let taskItem = regex(#"^\[([ xX])\]\s+(.*)$"#)

    private static func matches(_ pattern: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in line: String) -> String {
        let range = match.range(at: index)
        return range.location == NSNotFound ? "" : (line as NSString).substring(with: range)
    }

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    private static func isQuote(_ line: String) -> Bool {
        line.drop { $0 == " " }.first == ">"
    }

    private static func startsBlock(_ line: String) -> Bool {
        matches(heading, line) != nil || matches(fence, line) != nil || matches(rule, line) != nil
            || isQuote(line) || matches(listItem, line) != nil
    }

    private static func renderBlocks(_ lines: [String]) -> String {
        var output: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if isBlank(line) {
                index += 1
            } else if let match = matches(fence, line) {
                index = renderFence(lines, from: index, match: match, into: &output)
            } else if let match = matches(heading, line) {
                let level = group(match, 1, in: line).count
                output.append("<h\(level)>\(renderInline(group(match, 2, in: line)))</h\(level)>")
                index += 1
            } else if matches(rule, line) != nil {
                output.append("<hr>")
                index += 1
            } else if isTableStart(lines, at: index) {
                index = renderTable(lines, from: index, into: &output)
            } else if isQuote(line) {
                index = renderQuote(lines, from: index, into: &output)
            } else if matches(listItem, line) != nil {
                index = renderList(lines, from: index, into: &output)
            } else {
                index = renderParagraph(lines, from: index, into: &output)
            }
        }
        return output.joined(separator: "\n")
    }

    private static func renderFence(_ lines: [String], from start: Int, match: NSTextCheckingResult,
                                    into output: inout [String]) -> Int {
        let opening = group(match, 1, in: lines[start])
        let language = group(match, 2, in: lines[start]).filter { $0.isLetter || $0.isNumber || "+-_".contains($0) }
        var code: [String] = []
        var index = start + 1
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.count >= opening.count, trimmed.allSatisfy({ $0 == opening.first }) {
                index += 1
                break
            }
            code.append(lines[index])
            index += 1
        }
        let attribute = language.isEmpty ? "" : " class=\"language-\(language)\""
        output.append("<pre><code\(attribute)>\(escape(code.joined(separator: "\n")))</code></pre>")
        return index
    }

    private static func renderQuote(_ lines: [String], from start: Int, into output: inout [String]) -> Int {
        var inner: [String] = []
        var index = start
        while index < lines.count, !isBlank(lines[index]) {
            let line = lines[index]
            guard isQuote(line) else {
                if startsBlock(line) { break }
                inner.append(line)
                index += 1
                continue
            }
            var rest = line.drop { $0 == " " }.dropFirst()
            if rest.first == " " { rest = rest.dropFirst() }
            inner.append(String(rest))
            index += 1
        }
        output.append("<blockquote>\n\(renderBlocks(inner))\n</blockquote>")
        return index
    }

    private static func renderList(_ lines: [String], from start: Int, into output: inout [String]) -> Int {
        guard let first = matches(listItem, lines[start]) else { return start + 1 }
        let baseIndent = group(first, 1, in: lines[start]).count
        let ordered = group(first, 2, in: lines[start]).first?.isNumber == true
        var items: [[String]] = []
        var loose = false
        var index = start

        while index < lines.count {
            let line = lines[index]
            guard let match = matches(listItem, line), group(match, 1, in: line).count <= baseIndent + 1,
                  (group(match, 2, in: line).first?.isNumber == true) == ordered else { break }
            let contentIndent = group(match, 1, in: line).count + group(match, 2, in: line).count + 1
            var item = [group(match, 3, in: line)]
            index += 1
            while index < lines.count {
                let next = lines[index]
                if isBlank(next) {
                    var lookahead = index + 1
                    while lookahead < lines.count, isBlank(lines[lookahead]) { lookahead += 1 }
                    guard lookahead < lines.count else {
                        index = lookahead
                        break
                    }
                    let indent = lines[lookahead].prefix { $0 == " " }.count
                    if indent > baseIndent {
                        item.append("")
                        loose = true
                        index = lookahead
                    } else {
                        if matches(listItem, lines[lookahead]) != nil, indent <= baseIndent + 1 { loose = true }
                        index = lookahead
                        break
                    }
                } else if next.prefix(while: { $0 == " " }).count >= max(contentIndent, baseIndent + 2) {
                    item.append(String(next.dropFirst(contentIndent)))
                    index += 1
                } else if matches(listItem, next) != nil || startsBlock(next) {
                    break
                } else {
                    item.append(next.trimmingCharacters(in: .whitespaces))
                    index += 1
                }
            }
            items.append(item)
        }

        let tag = ordered ? "ol" : "ul"
        var html = ["<\(tag)>"]
        for var item in items {
            var prefix = ""
            if let task = matches(taskItem, item[0]) {
                let checked = group(task, 1, in: item[0]) != " "
                prefix = "<input type=\"checkbox\" disabled\(checked ? " checked" : "")> "
                item[0] = group(task, 2, in: item[0])
            }
            var body = renderBlocks(item)
            if !loose {
                body = body.replacingOccurrences(of: "<p>", with: "").replacingOccurrences(of: "</p>", with: "")
            }
            html.append("<li>\(prefix)\(body)</li>")
        }
        html.append("</\(tag)>")
        output.append(html.joined(separator: "\n"))
        return index
    }

    private static func renderParagraph(_ lines: [String], from start: Int, into output: inout [String]) -> Int {
        var text: [String] = []
        var index = start
        while index < lines.count, !isBlank(lines[index]) {
            let line = lines[index]
            if !text.isEmpty {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.count >= 1, trimmed.allSatisfy({ $0 == "=" }) || trimmed.allSatisfy({ $0 == "-" }) {
                    let level = trimmed.first == "=" ? 1 : 2
                    output.append("<h\(level)>\(renderInline(text.joined(separator: "\n")))</h\(level)>")
                    return index + 1
                }
                if startsBlock(line) { break }
            }
            text.append(line)
            index += 1
        }
        let body = text.enumerated().map { offset, line -> String in
            let hardBreak = line.hasSuffix("  ") && offset < text.count - 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return hardBreak ? trimmed + "\u{E002}" : trimmed
        }.joined(separator: "\n")
        output.append("<p>\(renderInline(body).replacingOccurrences(of: "\u{E002}", with: "<br>"))</p>")
        return index
    }

    private static func isTableStart(_ lines: [String], at index: Int) -> Bool {
        lines[index].contains("|") && index + 1 < lines.count && lines[index + 1].contains("-")
            && lines[index + 1].contains("|") && matches(tableDelimiter, lines[index + 1]) != nil
    }

    private static func tableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        // \| は区切りではなく文字の | として扱う
        return trimmed.replacingOccurrences(of: "\\|", with: "\u{E003}")
            .components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{E003}", with: "|") }
    }

    private static func renderTable(_ lines: [String], from start: Int, into output: inout [String]) -> Int {
        let alignments = tableCells(lines[start + 1]).map { cell -> String in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): return " style=\"text-align:center\""
            case (false, true): return " style=\"text-align:right\""
            default: return ""
            }
        }
        func row(_ line: String, tag: String) -> String {
            let cells = tableCells(line).enumerated().map { offset, cell in
                "<\(tag)\(offset < alignments.count ? alignments[offset] : "")>\(renderInline(cell))</\(tag)>"
            }
            return "<tr>\(cells.joined())</tr>"
        }
        var html = ["<table>", "<thead>", row(lines[start], tag: "th"), "</thead>", "<tbody>"]
        var index = start + 2
        while index < lines.count, !isBlank(lines[index]), lines[index].contains("|") {
            html.append(row(lines[index], tag: "td"))
            index += 1
        }
        html += ["</tbody>", "</table>"]
        output.append(html.joined(separator: "\n"))
        return index
    }

    // MARK: インライン

    private static let codeSpan = regex(#"(`+)(.+?)\1"#)
    private static let backslashEscape = regex(#"\\([\\`*_{}\[\]()#+\-.!>~|])"#)
    private static let image = regex(#"!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#)
    private static let link = regex(#"\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)"#)
    private static let autolink = regex(#"&lt;(https?://[^\s&]+)&gt;"#)
    private static let emphasisRules: [(NSRegularExpression, String)] = [
        (regex(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#), "strong"),
        (regex(#"(?<![\w_])__(?=\S)(.+?)(?<=\S)__(?![\w_])"#), "strong"),
        (regex(#"\*(?=\S)(.+?)(?<=\S)\*"#), "em"),
        (regex(#"(?<![\w_])_(?=\S)(.+?)(?<=\S)_(?![\w_])"#), "em"),
        (regex(#"~~(?=\S)(.+?)(?<=\S)~~"#), "del"),
    ]

    /// コードやURLは強調の解析から守るため、いったん私用文字の目印へ置き換える。
    private static func renderInline(_ text: String) -> String {
        var protected: [String] = []
        func protect(_ html: String) -> String {
            protected.append(html)
            return "\u{E000}\(protected.count - 1)\u{E001}"
        }

        var result = replace(codeSpan, in: text) { line, match in
            protect("<code>\(escape(group(match, 2, in: line).trimmingCharacters(in: .whitespaces)))</code>")
        }
        result = replace(backslashEscape, in: result) { line, match in
            protect(escape(group(match, 1, in: line)))
        }
        result = escape(result)
        result = replace(image, in: result) { line, match in
            let source = group(match, 2, in: line)
            let alt = group(match, 1, in: line)
            guard isSafe(source) else { return alt }
            if isRemote(source), !remoteImagesAllowed {
                let label = alt.isEmpty ? "外部の画像" : "外部の画像: \(alt)"
                return protect("<a class=\"blocked-image\" href=\"\(source)\">[\(label)]</a>")
            }
            return protect("<img src=\"\(source)\" alt=\"\(alt)\">")
        }
        result = replace(link, in: result) { line, match in
            let target = group(match, 2, in: line)
            guard isSafe(target) else { return group(match, 1, in: line) }
            return protect("<a href=\"\(target)\">") + group(match, 1, in: line) + protect("</a>")
        }
        result = replace(autolink, in: result) { line, match in
            let target = group(match, 1, in: line)
            return protect("<a href=\"\(target)\">\(target)</a>")
        }
        for (pattern, tag) in emphasisRules {
            result = replace(pattern, in: result) { line, match in
                "<\(tag)>\(group(match, 1, in: line))</\(tag)>"
            }
        }
        // 保護した内容の中に別の目印が入ることがあるので、なくなるまで戻す
        // 入れ子は画像の代替テキスト内のコードなど数段なので、回数に上限を設けて暴走を防ぐ
        var rounds = 0
        while result.contains("\u{E000}"), rounds <= protected.count {
            let restored = replace(regex("\u{E000}(\\d+)\u{E001}"), in: result) { line, match in
                guard let index = Int(group(match, 1, in: line)), protected.indices.contains(index) else { return "" }
                return protected[index]
            }
            if restored == result { break }
            result = restored
            rounds += 1
        }
        return result.replacingOccurrences(of: "\u{E000}", with: "").replacingOccurrences(of: "\u{E001}", with: "")
    }

    private static func replace(_ pattern: NSRegularExpression, in text: String,
                                with transform: (String, NSTextCheckingResult) -> String) -> String {
        let ns = text as NSString
        var result = ""
        var location = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: location, length: match.range.location - location))
            result += transform(text, match)
            location = match.range.upperBound
        }
        return result + ns.substring(from: location)
    }

    /// javascript: などのURLをリンクにしない。
    /// http、https、mailto と、同じフォルダ内などへの相対パスだけを許す。
    /// 日本語のファイル名を含む相対パスも通すため、URL(string:) ではなく先頭のスキームだけを調べる。
    private static func isSafe(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        // 「//host/…」や「\\host\…」は相対パスに見えて別のホストを指すので許さない
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("\\\\") || trimmed.hasPrefix("/\\") || trimmed.hasPrefix("\\/") {
            return false
        }
        guard let scheme = scheme(of: trimmed) else { return true }
        return ["http", "https", "mailto"].contains(scheme)
    }

    private static func isRemote(_ url: String) -> Bool {
        ["http", "https"].contains(scheme(of: url.trimmingCharacters(in: .whitespacesAndNewlines)) ?? "")
    }

    /// RFC 3986 の形（英字で始まり、英数字と + - . が続いてコロン）に合う先頭部分を小文字で返す。
    private static func scheme(of url: String) -> String? {
        guard let colon = url.firstIndex(of: ":") else { return nil }
        let candidate = url[..<colon]
        guard let first = candidate.first, first.isASCII, first.isLetter,
              candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
        else { return nil }
        return candidate.lowercased()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
