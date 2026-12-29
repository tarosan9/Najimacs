import Foundation

/// 改行時に前の行の行頭（タブや空白のインデント、「- 」の箇条書き、「1. 」の番号）を引き継ぐ。
/// 番号付きリストの振り直しもここで計算する。
public enum AutoIndent {
    public enum Action: Equatable {
        /// 普通に改行する。
        case plain
        /// 改行に続けて、この文字列を挿入する。
        case insert(String)
        /// 中身のない箇条書きの行で改行したので、記号を消して箇条書きを終える。
        case endList
    }

    /// 「1. 」で始まる行の情報。
    public struct NumberedItem: Equatable {
        public var indent: String
        public var number: Int
        /// 「01. 」のようにゼロで桁をそろえているときの桁数。そろえていなければ0。
        public var padWidth: Int
        /// 行内での番号の数字部分の範囲（UTF-16単位）。
        public var digitsRange: NSRange
    }

    /// 本文に対する置き換え1件。
    public struct Edit: Equatable {
        public var range: NSRange
        public var text: String
    }

    /// - Parameters:
    ///   - line: カーソルのある行の内容（改行文字を含まない）
    ///   - cursor: 行頭からのカーソル位置（UTF-16単位）
    public static func action(forLine line: String, cursor: Int) -> Action {
        let ns = line as NSString
        let indent = leadingWhitespace(of: line)
        let indentEnd = (indent as NSString).length
        let marker = listMarker(in: line)
        let prefixLength = indentEnd + (marker?.length ?? 0)

        // 行頭より前で改行したときは、何も引き継がない
        guard prefixLength > 0, cursor >= prefixLength else { return .plain }

        if marker != nil, cursor == ns.length,
           ns.substring(from: prefixLength).allSatisfy({ $0 == " " || $0 == "\t" }) {
            return .endList
        }
        return .insert(indent + (marker?.next ?? ""))
    }

    public static func numberedItem(in line: String) -> NumberedItem? {
        let indent = leadingWhitespace(of: line)
        let rest = line.dropFirst(indent.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(digits.count), let number = Int(digits),
              rest.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return NumberedItem(indent: indent, number: number,
                            padWidth: digits.first == "0" ? digits.count : 0,
                            digitsRange: NSRange(location: (indent as NSString).length, length: digits.count))
    }

    /// startの行から下へ、同じインデントの番号をfirstNumberから順に振り直す。
    /// 深いインデントの行（入れ子のリストや続きの行）は飛ばし、空行・浅い行・番号のない行で止まる。
    public static func renumberEdits(in text: NSString, from start: Int, indent: String,
                                     firstNumber: Int, padWidth: Int) -> [Edit] {
        var edits: [Edit] = []
        var number = firstNumber
        var location = start
        while location < text.length {
            var lineEnd = 0, contentsEnd = 0
            text.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd,
                              for: NSRange(location: location, length: 0))
            let line = text.substring(with: NSRange(location: location, length: contentsEnd - location))
            if line.allSatisfy(\.isWhitespace) { break }
            let lineIndent = leadingWhitespace(of: line)
            if lineIndent.count > indent.count, lineIndent.hasPrefix(indent) {
                location = lineEnd
                continue
            }
            guard lineIndent == indent, let item = numberedItem(in: line) else { break }
            let digits = format(number, padWidth: padWidth)
            let current = (line as NSString).substring(with: item.digitsRange)
            if digits != current {
                edits.append(Edit(range: NSRange(location: location + item.digitsRange.location,
                                                 length: item.digitsRange.length), text: digits))
            }
            number += 1
            location = lineEnd
        }
        return edits
    }

    /// locationを含む番号付きリスト全体を、先頭の項目の番号から順に振り直す。
    public static func renumberListEdits(in text: NSString, at location: Int) -> [Edit] {
        guard var itemStart = itemLineStart(in: text, at: location),
              var first = numberedItem(in: line(in: text, at: itemStart)) else { return [] }
        // 同じリストの先頭の項目までさかのぼる
        var cursor = itemStart
        while cursor > 0 {
            let previousStart = lineStart(in: text, at: cursor - 1)
            let previous = line(in: text, at: previousStart)
            if previous.allSatisfy(\.isWhitespace) { break }
            let previousIndent = leadingWhitespace(of: previous)
            if previousIndent.count > first.indent.count, previousIndent.hasPrefix(first.indent) {
                cursor = previousStart
                continue
            }
            guard previousIndent == first.indent, let item = numberedItem(in: previous) else { break }
            first = item
            itemStart = previousStart
            cursor = previousStart
        }
        var lineEnd = 0
        text.getLineStart(nil, end: &lineEnd, contentsEnd: nil, for: NSRange(location: itemStart, length: 0))
        return renumberEdits(in: text, from: lineEnd, indent: first.indent,
                             firstNumber: first.number + 1, padWidth: first.padWidth)
    }

    /// locationの行が番号付きならその行、続きの行や入れ子の中なら親の項目の行の先頭。
    private static func itemLineStart(in text: NSString, at location: Int) -> Int? {
        var start = lineStart(in: text, at: min(location, text.length))
        let original = line(in: text, at: start)
        if numberedItem(in: original) != nil { return start }
        let originalIndent = leadingWhitespace(of: original)
        while start > 0 {
            start = lineStart(in: text, at: start - 1)
            let candidate = line(in: text, at: start)
            if candidate.allSatisfy(\.isWhitespace) { return nil }
            let indent = leadingWhitespace(of: candidate)
            if let item = numberedItem(in: candidate), indent.count < originalIndent.count || original.isEmpty {
                return originalIndent.hasPrefix(item.indent) ? start : nil
            }
            if indent.count < originalIndent.count { return nil }
        }
        return nil
    }

    private static func lineStart(in text: NSString, at location: Int) -> Int {
        var start = 0
        text.getLineStart(&start, end: nil, contentsEnd: nil, for: NSRange(location: location, length: 0))
        return start
    }

    private static func line(in text: NSString, at start: Int) -> String {
        var contentsEnd = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
        return text.substring(with: NSRange(location: start, length: contentsEnd - start))
    }

    private static func leadingWhitespace(of line: String) -> String {
        String(line.prefix { $0 == "\t" || $0 == " " })
    }

    private static func format(_ number: Int, padWidth: Int) -> String {
        let digits = String(number)
        guard digits.count < padWidth else { return digits }
        return String(repeating: "0", count: padWidth - digits.count) + digits
    }

    /// 行頭の記号の長さと、次の行に付ける記号。
    private static func listMarker(in line: String) -> (length: Int, next: String)? {
        let rest = line.dropFirst(leadingWhitespace(of: line).count)
        if rest.hasPrefix("- ") { return (2, "- ") }
        guard let item = numberedItem(in: line) else { return nil }
        return (item.digitsRange.length + 2, format(item.number + 1, padWidth: item.padWidth) + ". ")
    }
}
