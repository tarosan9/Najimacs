import Foundation

/// 選択範囲の各行の行頭に文字列を挿入する。文字列に数字があれば、その数字から1ずつ増やして番号を振る。
public enum LinePrefix {
    public struct Result: Equatable {
        /// 置き換える範囲（対象の行全体）
        public var range: NSRange
        public var replacement: String
        /// 文字列を挿入した行の数
        public var lineCount: Int
        /// 選択範囲がなかったときに、カーソルを動かす量
        public var cursorShift: Int
    }

    /// 選択範囲が空なら、カーソルのある行だけを対象にする。
    /// 選択範囲が次の行の行頭で終わっているときは、その行は含めない。空行には挿入しない。
    /// afterTabs なら、行頭のタブの後ろに挿入する（アウトラインの階層を崩さないため）。
    public static func apply(_ template: String, to text: NSString, selection: NSRange, afterTabs: Bool = false) -> Result? {
        guard !template.isEmpty else { return nil }
        var start = 0
        text.getLineStart(&start, end: nil, contentsEnd: nil, for: NSRange(location: selection.location, length: 0))
        var last = selection.upperBound
        if selection.length > 0, last > start, text.character(at: last - 1) == 0x0A {
            last -= 1
        }
        var end = 0
        text.getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: last, length: 0))
        let range = NSRange(location: start, length: max(end, start) - start)

        let prefixes = Numbering(template)
        var count = 0
        var cursorShift = 0
        let lines = text.substring(with: range).components(separatedBy: "\n").map { line -> String in
            guard !line.isEmpty else { return line }
            let prefix = prefixes.prefix(at: count)
            if count == 0 { cursorShift = (prefix as NSString).length }
            count += 1
            let tabs = afterTabs ? line.prefix { $0 == "\t" } : ""
            return tabs + prefix + line.dropFirst(tabs.count)
        }
        guard count > 0 else { return nil }
        return Result(range: range, replacement: lines.joined(separator: "\n"), lineCount: count,
                      cursorShift: cursorShift)
    }

    /// 文字列の中の最初の数字の並びを番号として扱う。全角数字は全角のまま増やす。
    struct Numbering {
        private let before: String
        private let after: String
        private let start: Int?
        private let padWidth: Int
        private let fullWidth: Bool

        init(_ template: String) {
            let characters = Array(template)
            func digitValue(_ c: Character) -> Int? {
                if c.isASCII, let value = c.wholeNumberValue { return value }
                if let scalar = c.unicodeScalars.first, (0xFF10...0xFF19).contains(scalar.value) {
                    return Int(scalar.value - 0xFF10)
                }
                return nil
            }
            guard let first = characters.firstIndex(where: { digitValue($0) != nil }) else {
                (before, after, start, padWidth, fullWidth) = (template, "", nil, 0, false)
                return
            }
            let isFullWidth = !characters[first].isASCII
            var end = first
            while end < characters.count, let _ = digitValue(characters[end]),
                  characters[end].isASCII != isFullWidth, end - first < 9 {
                end += 1
            }
            let digits = characters[first..<end]
            before = String(characters[..<first])
            after = String(characters[end...])
            start = digits.reduce(0) { $0 * 10 + digitValue($1)! }
            padWidth = digits.first.flatMap(digitValue) == 0 ? digits.count : 0
            fullWidth = isFullWidth
        }

        func prefix(at index: Int) -> String {
            guard let start else { return before }
            var digits = String(start + index)
            if digits.count < padWidth {
                digits = String(repeating: "0", count: padWidth - digits.count) + digits
            }
            if fullWidth {
                digits = String(digits.unicodeScalars.map { Character(UnicodeScalar($0.value + 0xFEE0)!) })
            }
            return before + digits + after
        }
    }
}
