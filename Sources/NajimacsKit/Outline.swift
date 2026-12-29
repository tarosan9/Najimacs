import Foundation

/// アウトラインの1行（1つの見出し）。行頭のタブの数が階層の深さになる。
public struct OutlineLine: Equatable {
    public var depth: Int
    /// 行の先頭（タブを含む）
    public var start: Int
    /// 改行を含まない行末
    public var end: Int
    /// タブの後ろ、見出しの文字が始まる位置
    public var bodyStart: Int { start + depth }
    public var isEmpty: Bool { bodyStart == end }
}

/// タブで字下げしたプレーンテキストを、Acta のような階層のある見出しとして扱う。
/// ここでは文字列の計算だけを行い、表示や取り消しは OutlineState と EmacsTextView が受け持つ。
///
/// 用語は Acta にならう。見出し = topic、下位 = daughter、同じ階層 = sister、上位 = mother、
/// 見出しとその下位全部 = family。
public enum Outline {
    /// 並べ替えたあとの1行。元の行の番号と、新しい深さ。
    public struct Piece: Equatable {
        public var source: Int
        public var depth: Int
    }

    /// 改行で終わる文書では、最後に空の行が1つ付く（カーソルを置ける行なので見出しとして扱う）。
    public static func parse(_ text: String) -> [OutlineLine] {
        var lines: [OutlineLine] = []
        var start = 0, depth = 0, position = 0
        var inIndent = true
        for unit in text.utf16 {
            if unit == 0x0A {
                lines.append(OutlineLine(depth: depth, start: start, end: position))
                start = position + 1
                depth = 0
                inIndent = true
            } else if inIndent, unit == 0x09 {
                depth += 1
            } else {
                inIndent = false
            }
            position += 1
        }
        lines.append(OutlineLine(depth: depth, start: start, end: position))
        return lines
    }

    /// 位置を含む行の番号。
    public static func index(in lines: [OutlineLine], at location: Int) -> Int {
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].start <= location { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// 見出しとその下位全部の、次の行の番号。
    public static func familyEnd(_ lines: [OutlineLine], _ index: Int) -> Int {
        var end = index + 1
        while end < lines.count, lines[end].depth > lines[index].depth { end += 1 }
        return end
    }

    public static func hasDaughters(_ lines: [OutlineLine], _ index: Int) -> Bool {
        index + 1 < lines.count && lines[index + 1].depth > lines[index].depth
    }

    public static func mother(_ lines: [OutlineLine], _ index: Int) -> Int? {
        lines[..<index].lastIndex { $0.depth < lines[index].depth }
    }

    /// 文書の最後の改行の後ろにある、文字のない行か。見出しではないので動かす対象にしない。
    public static func isTrailingBlank(_ lines: [OutlineLine], _ index: Int) -> Bool {
        index > 0 && index == lines.count - 1 && lines[index].start == lines[index].end
    }

    /// 選択範囲が指す見出しと、その下位。先頭より上の階層の見出しが混ざっていれば nil。
    public static func block(_ lines: [OutlineLine], selection: NSRange) -> Range<Int>? {
        let first = index(in: lines, at: selection.location)
        var last = index(in: lines, at: NSMaxRange(selection))
        if last > first, lines[last].start == NSMaxRange(selection) || isTrailingBlank(lines, last) { last -= 1 }
        guard lines[first...last].allSatisfy({ $0.depth >= lines[first].depth }) else { return nil }
        var end = last + 1
        while end < lines.count, lines[end].depth > lines[first].depth { end += 1 }
        return first..<end
    }

    // MARK: 並べ替え

    private static func pieces(_ lines: [OutlineLine], _ range: Range<Int>, shift: Int = 0) -> [Piece] {
        range.map { Piece(source: $0, depth: max(0, lines[$0].depth + shift)) }
    }

    /// 1段下げて、すぐ上の姉妹の下位にする。
    public static func moveRight(_ lines: [OutlineLine], _ block: Range<Int>) -> [Piece]? {
        let first = block.lowerBound
        guard first > 0, lines[first].depth <= lines[first - 1].depth else { return nil }
        return pieces(lines, 0..<first) + pieces(lines, block, shift: 1)
            + pieces(lines, block.upperBound..<lines.count)
    }

    /// 1段上げて、上位の見出しの次の姉妹にする。後ろにいた姉妹は、元の見出しの下位のまま残る。
    public static func moveLeft(_ lines: [OutlineLine], _ block: Range<Int>) -> [Piece]? {
        let depth = lines[block.lowerBound].depth
        guard depth > 0 else { return nil }
        guard let mother = mother(lines, block.lowerBound) else {
            return pieces(lines, 0..<block.lowerBound) + pieces(lines, block, shift: -1)
                + pieces(lines, block.upperBound..<lines.count)
        }
        return move(lines, block, before: familyEnd(lines, mother), depth: lines[mother].depth)
    }

    /// 上の姉妹（とその下位）と入れ替える。
    public static func moveUp(_ lines: [OutlineLine], _ block: Range<Int>) -> [Piece]? {
        let depth = lines[block.lowerBound].depth
        guard let sister = lines[..<block.lowerBound].lastIndex(where: { $0.depth <= depth }),
              lines[sister].depth == depth else { return nil }
        return move(lines, block, before: sister, depth: depth)
    }

    /// 下の姉妹（とその下位）と入れ替える。
    public static func moveDown(_ lines: [OutlineLine], _ block: Range<Int>) -> [Piece]? {
        let depth = lines[block.lowerBound].depth, next = block.upperBound
        guard next < lines.count, lines[next].depth == depth, !isTrailingBlank(lines, next) else { return nil }
        return move(lines, block, before: familyEnd(lines, next), depth: depth)
    }

    /// target の行の前へ、先頭が depth の深さになるように移す。target は block の外（端は可）。
    public static func move(_ lines: [OutlineLine], _ block: Range<Int>, before target: Int, depth: Int) -> [Piece] {
        let moved = pieces(lines, block, shift: depth - lines[block.lowerBound].depth)
        if target <= block.lowerBound {
            return pieces(lines, 0..<target) + moved + pieces(lines, target..<block.lowerBound)
                + pieces(lines, block.upperBound..<lines.count)
        }
        return pieces(lines, 0..<block.lowerBound) + pieces(lines, block.upperBound..<target) + moved
            + pieces(lines, target..<lines.count)
    }

    /// range に並ぶ姉妹を、下位を連れたまま名前順に並べる。階層がそろっていなければ nil。
    public static func sort(_ lines: [OutlineLine], _ range: Range<Int>, body: (Int) -> String) -> [Piece]? {
        guard !range.isEmpty else { return nil }
        var families: [Range<Int>] = []
        var next = range.lowerBound
        while next < range.upperBound {
            guard lines[next].depth == lines[range.lowerBound].depth else { return nil }
            let end = min(familyEnd(lines, next), range.upperBound)
            families.append(next..<end)
            next = end
        }
        let sorted = families.map { (family: $0, name: body($0.lowerBound)) }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.family.lowerBound < $1.family.lowerBound : order == .orderedAscending
            }
        return pieces(lines, 0..<range.lowerBound) + sorted.flatMap { pieces(lines, $0.family) }
            + pieces(lines, range.upperBound..<lines.count)
    }

    // MARK: 貼り付け

    /// 複数行の文字列を、先頭の行が depth の深さになるように字下げし直す。先頭の行のタブは取り除く。
    public static func rebase(_ parts: [String], to depth: Int) -> String {
        let depths = parts.map { $0.prefix { $0 == "\t" }.count }
        var base = depths.first ?? 0
        if base == 0 {
            // 見出しの文字の途中から選んでコピーしたものは、先頭の行だけタブが欠けている
            let others = zip(parts, depths).dropFirst().filter { !$0.0.isEmpty }.map(\.1)
            base = max(0, (others.min() ?? 0) - 1)
        }
        return zip(parts, depths).enumerated().map { index, part in
            let body = String(part.0.dropFirst(part.1))
            return index == 0 ? body : tabs(max(0, part.1 - base + depth)) + body
        }.joined(separator: "\n")
    }

    public static func tabs(_ count: Int) -> String { String(repeating: "\t", count: count) }
}
