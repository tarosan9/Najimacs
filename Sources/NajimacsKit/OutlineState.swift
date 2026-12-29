import AppKit
import CryptoKit

/// アウトラインモードの表示の状態。どの見出しをたたんでいるかを覚え、たたんだ行の字を隠し、
/// 見出しの左に三角や点を描く。本文はタブで字下げしたプレーンテキストのままで、何も書き加えない。
@MainActor
final class OutlineState: NSObject, @preconcurrency NSTextStorageDelegate, @preconcurrency NSLayoutManagerDelegate {
    private weak var textView: EmacsTextView?
    private(set) var isActive = false
    private(set) var lines: [OutlineLine] = []
    /// たたんだ見出しの、行の先頭の位置。
    private(set) var folds: Set<Int> = []
    /// 隠している範囲。たたんだ見出しの行末から、最後の下位の行末まで（重なりなし、位置の順）。
    private(set) var hidden: [NSRange] = []
    private var needsRefresh = false
    /// いま処理している書き換えの、字の範囲（書き換え前）と増減。字下げの属性を付けた範囲は含まない。
    private var characterEdit: (old: NSRange, delta: Int)?
    /// 隠す範囲が変わって描き直すときに呼ぶ（行番号の描き直しに使う）。
    var didChangeFolds: (() -> Void)?

    var markerColor = NSColor.secondaryLabelColor
    /// ドラッグ中の、落とす先（見出しを入れる高さと深さ）。
    var dropIndicator: (y: CGFloat, depth: Int)? {
        didSet { textView?.needsDisplay = true }
    }

    init(textView: EmacsTextView) {
        self.textView = textView
        super.init()
        textView.textStorage?.delegate = self
        textView.layoutManager?.delegate = self
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if !active { setFolds([]) }
        isActive = active
        lines = active ? Outline.parse(textView?.string ?? "") : []
    }

    // MARK: たたむ・開く

    func isFolded(_ index: Int) -> Bool { folds.contains(lines[index].start) }

    func setFolds(_ positions: Set<Int>) {
        guard isActive else { return }
        folds = positions
        let previous = hidden
        updateHidden()
        if hidden != previous { needsRefresh = true }
        refresh()
    }

    /// 位置が隠れていれば、見えるところまで上位の見出しを開く。
    func reveal(_ location: Int) {
        guard isActive, hiddenRange(containing: location) != nil else { return }
        setFolds(folds.subtracting(foldsHiding(location)))
    }

    private func foldsHiding(_ location: Int) -> [Int] {
        var result: [Int] = []
        var index = Outline.index(in: lines, at: location)
        while let mother = Outline.mother(lines, index) {
            result.append(lines[mother].start)
            index = mother
        }
        return result
    }

    /// 位置を隠している範囲。たたんだ見出しの行末（カーソルを置ける）は含めない。
    func hiddenRange(containing location: Int) -> NSRange? {
        let index = firstHidden(endingAfter: location - 1)
        guard index < hidden.count, hidden[index].location < location else { return nil }
        return hidden[index]
    }

    private func firstHidden(endingAfter location: Int) -> Int {
        var low = 0, high = hidden.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(hidden[middle]) <= location { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func updateHidden() {
        hidden = []
        guard !folds.isEmpty else { return }
        var valid: Set<Int> = []
        var hiddenUntil = 0
        for index in lines.indices where folds.contains(lines[index].start) {
            guard Outline.hasDaughters(lines, index) else { continue }
            valid.insert(lines[index].start)
            guard index >= hiddenUntil else { continue }
            hiddenUntil = Outline.familyEnd(lines, index)
            let start = lines[index].end
            hidden.append(NSRange(location: start, length: lines[hiddenUntil - 1].end - start))
        }
        folds = valid
    }

    /// 書き換えのあとの、たたんだ見出しの位置。書き換えで行ごと消えたものは除く。
    func foldsAfterReplacing(_ range: NSRange, with length: Int, endsWithNewline: Bool) -> Set<Int> {
        let delta = length - range.length
        var result: Set<Int> = []
        for index in lines.indices where folds.contains(lines[index].start) {
            let start = lines[index].start
            if start < range.location {
                result.insert(start)
            } else if start == range.location {
                if range.length == 0 {
                    result.insert(endsWithNewline ? start + delta : start)
                } else if NSMaxRange(range) <= lines[index].end {
                    result.insert(start)
                }
            } else if start >= NSMaxRange(range) {
                result.insert(start + delta)
            }
        }
        return result
    }

    /// 隠す範囲が変わったら、字の並べ直しと描き直しを頼む。
    func refresh() {
        guard needsRefresh, let textView, let layoutManager = textView.layoutManager else { return }
        needsRefresh = false
        let whole = NSRange(location: 0, length: (textView.string as NSString).length)
        layoutManager.invalidateGlyphs(forCharacterRange: whole, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        textView.needsDisplay = true
        didChangeFolds?()
    }

    // MARK: 本文の変化を追う

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard isActive, editedMask.contains(.editedCharacters) else { return }
        let text = textStorage.string as NSString
        let old = NSRange(location: editedRange.location, length: editedRange.length - delta)
        characterEdit = (old, delta)
        // 隠れているところが取り消しや Claude Code で書き換わったら、開いて見せる
        for range in hidden where old.location > range.location && old.location <= NSMaxRange(range) {
            folds.subtract(foldsHiding(old.location))
        }
        let endsWithNewline = editedRange.length > 0 && text.character(at: NSMaxRange(editedRange) - 1) == 0x0A
        folds = foldsAfterReplacing(old, with: editedRange.length, endsWithNewline: endsWithNewline)
        // 前後にずれただけの範囲は、もう隠れているので並べ直さなくてよい
        var isTouched = false
        let shifted = hidden.map { range -> NSRange in
            if NSMaxRange(range) < old.location { return range }
            if range.location >= NSMaxRange(old) { return NSRange(location: range.location + delta, length: range.length) }
            isTouched = true
            return range
        }
        lines = Outline.parse(textStorage.string)
        updateHidden()
        if isTouched || hidden != shifted {
            // レイアウトの作り直しは編集の処理が終わってから（didChangeText か、次のランループ）
            needsRefresh = true
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
        applyParagraphStyles(to: textStorage, in: editedRange)
    }

    /// 書き換えのあとのカーソルの位置。字下げを行全体に付け直すと、AppKit は行全体が書き換わったとみなして
    /// カーソルを次の行の頭へ動かしてしまうので、書き換わった字の範囲だけから決め直す。
    /// 書き換えの処理中でなければ nil。
    func caretAfterEdit(from selection: NSRange) -> Int? {
        guard isActive, let storage = textView?.textStorage, storage.editedMask.contains(.editedCharacters),
              let edit = characterEdit else { return nil }
        characterEdit = nil
        if selection.location >= NSMaxRange(edit.old) { return selection.location + edit.delta }
        if NSMaxRange(selection) <= edit.old.location { return selection.location }
        return NSMaxRange(edit.old) + edit.delta
    }

    // MARK: 字下げ

    /// 1段の幅。三角の幅も同じにして、下位の三角が上位の見出しの字の下に来るようにする。
    var indentWidth: CGFloat { (EditorSettings.font.pointSize * 1.5).rounded() }

    func paragraphStyle(depth: Int) -> NSParagraphStyle {
        let width = indentWidth
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = width
        style.headIndent = width * CGFloat(depth + 1)
        style.tabStops = (0..<(depth + 12)).map { NSTextTab(textAlignment: .left, location: width * CGFloat($0 + 2)) }
        style.defaultTabInterval = width
        return style
    }

    /// 折り返した行が見出しの字の頭にそろうようにする。
    func applyParagraphStyles(to storage: NSTextStorage, in range: NSRange) {
        guard isActive, storage.length > 0 else { return }
        var styles: [Int: NSParagraphStyle] = [:]
        var index = Outline.index(in: lines, at: range.location)
        while index < lines.count, lines[index].start <= NSMaxRange(range) {
            let line = lines[index]
            let style = styles[line.depth] ?? paragraphStyle(depth: line.depth)
            styles[line.depth] = style
            let end = min(line.end + 1, storage.length)
            if end > line.start {
                storage.addAttribute(.paragraphStyle, value: style,
                                     range: NSRange(location: line.start, length: end - line.start))
            }
            index += 1
        }
    }

    // MARK: たたんだ行を隠す

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        let count = glyphRange.length
        guard count > 0, !hidden.isEmpty else { return 0 }
        let characters = NSRange(location: characterIndexes[0], length: characterIndexes[count - 1] - characterIndexes[0] + 1)
        var next = firstHidden(endingAfter: characters.location)
        guard next < hidden.count, hidden[next].location < NSMaxRange(characters) else { return 0 }
        // 改行も含めて「字のないグリフ」にすると、行ごと消えて前の行につながる
        var hiddenProperties = Array(UnsafeBufferPointer(start: properties, count: count))
        for index in 0..<count {
            while next < hidden.count, NSMaxRange(hidden[next]) <= characterIndexes[index] { next += 1 }
            guard next < hidden.count else { break }
            if NSLocationInRange(characterIndexes[index], hidden[next]) { hiddenProperties[index] = .null }
        }
        layoutManager.setGlyphs(glyphs, properties: hiddenProperties, characterIndexes: characterIndexes,
                                font: font, forGlyphRange: glyphRange)
        return count
    }

    // MARK: 三角と点

    /// 見出しの1行目の範囲（テキストビューの座標）。隠れていれば nil。
    func lineRect(_ index: Int) -> NSRect? {
        guard let textView, let layoutManager = textView.layoutManager,
              hiddenRange(containing: lines[index].start) == nil else { return nil }
        let start = lines[index].start
        let rect: NSRect
        if start < (textView.string as NSString).length {
            rect = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: start), effectiveRange: nil)
        } else {
            rect = layoutManager.extraLineFragmentRect
        }
        guard rect.height > 0 else { return nil }
        return rect.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
    }

    func markerRect(_ index: Int) -> NSRect? {
        guard let line = lineRect(index), let textView else { return nil }
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        return NSRect(x: line.minX + padding + indentWidth * CGFloat(lines[index].depth), y: line.minY,
                      width: indentWidth, height: line.height)
    }

    /// 描く範囲に見えている見出しの番号。
    func visibleLines(in rect: NSRect) -> [Int] {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
              !lines.isEmpty else { return [] }
        let origin = textView.textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let first = Outline.index(in: lines, at: characters.location)
        var result: [Int] = []
        var index = first
        while index < lines.count, lines[index].start <= NSMaxRange(characters) {
            result.append(index)
            index = isFolded(index) ? Outline.familyEnd(lines, index) : index + 1
        }
        return result
    }

    /// 三角や点の上なら、その見出しの番号。
    func marker(at point: NSPoint) -> Int? {
        guard isActive, let textView else { return nil }
        // 字下げした行は左端に字がないので、幅いっぱいで探す
        return visibleLines(in: NSRect(x: 0, y: point.y, width: textView.bounds.width, height: 1)).first {
            !Outline.isTrailingBlank(lines, $0) && markerRect($0)?.contains(point) == true
        }
    }

    func drawMarkers(in rect: NSRect) {
        guard isActive, let textView else { return }
        let size = (indentWidth * 0.42).rounded()
        for index in visibleLines(in: rect) {
            // 最後の改行の後ろの行は、カーソルがあるときだけ見出しとして見せる
            if Outline.isTrailingBlank(lines, index), textView.point != lines[index].start { continue }
            guard let box = markerRect(index) else { continue }
            let center = NSPoint(x: box.midX, y: box.midY)
            let path = NSBezierPath()
            if Outline.hasDaughters(lines, index) {
                let half = size / 2
                if isFolded(index) {
                    path.move(to: NSPoint(x: center.x - half * 0.8, y: center.y - half))
                    path.line(to: NSPoint(x: center.x + half, y: center.y))
                    path.line(to: NSPoint(x: center.x - half * 0.8, y: center.y + half))
                } else {
                    path.move(to: NSPoint(x: center.x - half, y: center.y - half * 0.8))
                    path.line(to: NSPoint(x: center.x + half, y: center.y - half * 0.8))
                    path.line(to: NSPoint(x: center.x, y: center.y + half))
                }
                path.close()
                markerColor.setFill()
            } else {
                let dot = max(3, size * 0.4)
                path.appendOval(in: NSRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot))
                markerColor.withAlphaComponent(0.6).setFill()
            }
            path.fill()
        }
        if let dropIndicator {
            let x = textView.textContainerOrigin.x + indentWidth * CGFloat(dropIndicator.depth) + 4
            NSColor.controlAccentColor.setFill()
            NSRect(x: x, y: dropIndicator.y - 1, width: max(0, textView.bounds.width - x - 8), height: 2).fill()
        }
    }

    // MARK: ドラッグの行き先

    struct Drop: Equatable {
        var target: Int
        var depth: Int
        var y: CGFloat
    }

    /// ドラッグ中の位置から、入れる場所（target の行の前）と深さを決める。左右の位置で深さが変わる。
    func drop(at point: NSPoint, moving block: Range<Int>) -> Drop? {
        var previous: Int?
        var y: CGFloat?
        for index in visibleLines(in: textView?.visibleRect ?? .zero)
        where !block.contains(index) && !Outline.isTrailingBlank(lines, index) {
            guard let rect = lineRect(index) else { continue }
            if y == nil { y = rect.minY; previous = visibleLine(before: index, excluding: block) }
            if rect.midY >= point.y { break }
            previous = index
            y = bottom(of: index)
        }
        guard let y else { return nil }
        var target = 0
        var deepest = 0
        if let previous {
            target = isFolded(previous) ? Outline.familyEnd(lines, previous) : previous + 1
            deepest = lines[previous].depth + (isFolded(previous) ? 0 : 1)
        }
        // 次の見出しより浅くすると、次の見出しを下位に取り込んでしまう
        let following = target == block.lowerBound ? block.upperBound : target
        let shallowest = following < lines.count ? lines[following].depth : 0
        let padding = textView?.textContainer?.lineFragmentPadding ?? 0
        let wanted = Int(((point.x - (textView?.textContainerOrigin.x ?? 0) - padding) / indentWidth).rounded(.down))
        return Drop(target: target, depth: min(max(wanted, shallowest), max(deepest, shallowest)), y: y)
    }

    private func visibleLine(before index: Int, excluding block: Range<Int>) -> Int? {
        lines[..<index].indices.last { !block.contains($0) && hiddenRange(containing: lines[$0].start) == nil }
    }

    /// 折り返しも含めた、見出しの下端。
    private func bottom(of index: Int) -> CGFloat? {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return nil }
        let line = lines[index]
        let glyphs = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: line.start, length: line.end - line.start), actualCharacterRange: nil)
        guard glyphs.length > 0 else { return lineRect(index)?.maxY }
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: container).maxY + textView.textContainerOrigin.y
    }
}

/// ファイルに添える、アウトラインモードの印とたたみ方。本文には書かず、ファイルの拡張属性に入れる。
struct OutlineRecord: Codable, Equatable {
    static let attribute = "local.najimacs.outline"
    /// たたんだ見出しの行番号（0から）
    var folded: [Int]
    /// 書いたときの本文。ほかのアプリで書き換えられていたら、行番号は当てにしない。
    var digest: String

    static func digest(of text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func read(from url: URL) -> OutlineRecord? {
        read(attribute, from: url) ?? read(LegacyName.outlineAttribute, from: url)
    }

    private static func read(_ attribute: String, from url: URL) -> OutlineRecord? {
        let size = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, size, 0, 0) }
        guard count == size else { return nil }
        return try? JSONDecoder().decode(OutlineRecord.self, from: data)
    }

    static func write(_ record: OutlineRecord?, to url: URL) {
        removexattr(url.path, LegacyName.outlineAttribute, 0)
        guard let record, let data = try? JSONEncoder().encode(record) else {
            removexattr(url.path, attribute, 0)
            return
        }
        _ = data.withUnsafeBytes { setxattr(url.path, attribute, $0.baseAddress, data.count, 0, 0) }
    }
}
