import AppKit

/// アウトラインモードの編集。どの操作も C-/ 1回で取り消せる。
extension EmacsTextView {
    /// アウトラインモードで、変換中でなければその状態。モードでなければ知らせて nil。
    private func activeOutline() -> OutlineState? {
        guard let outline, outline.isActive else {
            host?.echo("アウトラインモードではありません（C-c o で切り替え）")
            NSSound.beep()
            return nil
        }
        return hasMarkedText() ? nil : outline
    }

    private func refuse(_ message: String) {
        host?.echo(message)
        NSSound.beep()
    }

    private func body(_ line: OutlineLine) -> String {
        (string as NSString).substring(with: NSRange(location: line.bodyStart, length: line.end - line.bodyStart))
    }

    // MARK: 書き換え

    /// 取り消したとき、やり直したときに、たたみ方も元に戻す。
    /// 取り消しは登録と逆の順に行われるので、本文の書き換えの前と後の両方で登録する。
    private func registerFolds(_ folds: Set<Int>) {
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.registerFolds(view.outline?.folds ?? [])
                view.outline?.setFolds(folds)
            }
        }
    }

    /// folds を省くと、書き換えに合わせて位置だけずらす。
    @discardableResult
    func outlineReplace(_ range: NSRange, with text: String, folds newFolds: Set<Int>? = nil, caret: Int) -> Bool {
        guard let outline, let textStorage else { return false }
        let folds = newFolds ?? outline.foldsAfterReplacing(
            range, with: (text as NSString).length, endsWithNewline: text.hasSuffix("\n"))
        let previous = outline.folds
        breakUndoCoalescing()
        // 本文の取り消しは shouldChangeText で登録されるので、それより先に登録する
        if !previous.isEmpty || !folds.isEmpty { registerFolds(previous) }
        guard shouldChangeText(in: range, replacementString: text) else { return false }
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        didChangeText()
        outline.setFolds(folds)
        if !previous.isEmpty || !folds.isEmpty { registerFolds(outline.folds) }
        breakUndoCoalescing()
        setSelectedRange(NSRange(location: caret, length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// 並べ替えた結果に置き換える。カーソルや選択範囲、たたみ方は、動いた見出しに付いていく。
    private func apply(_ pieces: [Outline.Piece], moving block: Range<Int>, in outline: OutlineState) {
        let lines = outline.lines
        let old = string
        let selection = selectedRange()
        let caretLine = Outline.index(in: lines, at: point)
        let caretOffset = max(0, point - lines[caretLine].bodyStart)

        var text = ""
        var length = 0
        var starts = [Int](repeating: 0, count: lines.count)
        var depths = starts
        for (index, piece) in pieces.enumerated() {
            if index > 0 { text += "\n"; length += 1 }
            starts[piece.source] = length
            depths[piece.source] = piece.depth
            text += Outline.tabs(piece.depth) + body(lines[piece.source])
            length += piece.depth + lines[piece.source].end - lines[piece.source].bodyStart
        }
        guard let change = TextDiff.minimalReplacement(from: old, to: text) else { return }
        let folds = Set(lines.indices.filter(outline.isFolded).map { starts[$0] })
        let caret = starts[caretLine] + depths[caretLine] + caretOffset
        guard outlineReplace(change.range, with: change.replacement, folds: folds, caret: caret) else { return }
        // 動かした見出しが、たたんだ見出しの下位に入ったときは開いて見せる
        outline.reveal(starts[block.lowerBound])
        if selection.length > 0 {
            let last = block.upperBound - 1
            let end = starts[last] + depths[last] + lines[last].end - lines[last].bodyStart
            setSelectedRange(NSRange(location: starts[block.lowerBound],
                                     length: min(end + 1, (string as NSString).length) - starts[block.lowerBound]))
        } else {
            setSelectedRange(NSRange(location: caret, length: 0))
        }
        scrollRangeToVisible(selectedRange())
    }

    private func rearrange(_ failure: String, _ operation: ([OutlineLine], Range<Int>) -> [Outline.Piece]?) {
        guard let outline = activeOutline() else { return }
        guard let block = Outline.block(outline.lines, selection: selectedRange()) else {
            refuse("階層の違う見出しをまたいで選んでいるので動かせません")
            return
        }
        guard let pieces = operation(outline.lines, block) else {
            refuse(failure)
            return
        }
        apply(pieces, moving: block, in: outline)
    }

    // MARK: 見出しを動かす

    @objc func moveTopicRight(_ sender: Any?) { rearrange("これより右へは動かせません", Outline.moveRight) }
    @objc func moveTopicLeft(_ sender: Any?) { rearrange("これより左へは動かせません", Outline.moveLeft) }
    @objc func moveTopicUp(_ sender: Any?) { rearrange("上に同じ階層の見出しがありません", Outline.moveUp) }
    @objc func moveTopicDown(_ sender: Any?) { rearrange("下に同じ階層の見出しがありません", Outline.moveDown) }

    /// カーソルのある見出しの下位を名前順に並べる。同じ階層の見出しを複数選んでいれば、それらを並べる。
    @objc func sortDaughters(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        let lines = outline.lines
        let selection = selectedRange()
        guard var range = Outline.block(lines, selection: selection) else {
            refuse("階層の違う見出しをまたいで選んでいるので並べ替えられません")
            return
        }
        if Outline.familyEnd(lines, range.lowerBound) >= range.upperBound {
            range = range.lowerBound + 1..<range.upperBound
        }
        guard !range.isEmpty else {
            refuse("下位の見出しがありません")
            return
        }
        guard let pieces = Outline.sort(lines, range, body: { body(lines[$0]) }) else {
            refuse("階層がそろっていないので並べ替えられません")
            return
        }
        apply(pieces, moving: range, in: outline)
    }

    // MARK: 見出しを作る

    /// Return。行末なら同じ階層の次の見出しを作り、途中ならカーソルの位置で見出しを分ける。
    func insertSisterTopic() {
        guard let outline else { return }
        let selection = selectedRange()
        let lines = outline.lines
        let index = Outline.index(in: lines, at: selection.location)
        let line = lines[index]
        let inserted = "\n" + Outline.tabs(line.depth)
        let length = (inserted as NSString).length
        if selection.length == 0, selection.location == line.end {
            // 下位の見出しがあれば、その後ろに作る
            let end = lines[Outline.familyEnd(lines, index) - 1].end
            outlineReplace(NSRange(location: end, length: 0), with: inserted, caret: end + length)
            return
        }
        var folds = outline.foldsAfterReplacing(selection, with: length, endsWithNewline: line.depth == 0)
        if selection.length == 0, folds.remove(line.start) != nil {
            // 下位の見出しは後ろの半分に付くので、たたんだ印も後ろへ移す
            folds.insert(selection.location + 1)
        }
        outlineReplace(selection, with: inserted, folds: folds, caret: selection.location + length)
    }

    /// 下位の見出しを、いちばん上に作る。
    @objc func newDaughterTopic(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        let line = outline.lines[Outline.index(in: outline.lines, at: point)]
        let inserted = "\n" + Outline.tabs(line.depth + 1)
        let range = NSRange(location: line.end, length: 0)
        let length = (inserted as NSString).length
        var folds = outline.foldsAfterReplacing(range, with: length, endsWithNewline: false)
        folds.remove(line.start)
        outlineReplace(range, with: inserted, folds: folds, caret: line.end + length)
    }

    /// 上位の見出しと同じ階層の見出しを、上位の見出しの次に作る。
    @objc func newAuntTopic(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        let lines = outline.lines
        guard let mother = Outline.mother(lines, Outline.index(in: lines, at: point)) else {
            refuse("上位の見出しがありません")
            return
        }
        let end = lines[Outline.familyEnd(lines, mother) - 1].end
        let inserted = "\n" + Outline.tabs(lines[mother].depth)
        outlineReplace(NSRange(location: end, length: 0), with: inserted, caret: end + (inserted as NSString).length)
    }

    // MARK: 見出しをつなぐ

    /// 次の行の見出しを、カーソルのある見出しの後ろにつなぐ。
    @objc func joinNextTopic(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        join(after: Outline.index(in: outline.lines, at: point), spacing: true)
    }

    /// index の行の後ろに次の行をつなぐ。次の見出しの下位は、つないだ見出しの下位になる。
    func join(after index: Int, spacing: Bool) {
        guard let outline else { return }
        let lines = outline.lines
        // index がたたんであれば、次に見えている行が相手になる
        let isFolded = outline.isFolded(index)
        let lower = isFolded ? Outline.familyEnd(lines, index) : index + 1
        guard lower < lines.count else {
            refuse("次の見出しがありません")
            return
        }
        let upperLine = lines[index], lowerLine = lines[lower]
        if lowerLine.isEmpty, !Outline.hasDaughters(lines, lower) {
            // 空の見出しは消すだけ
            let start = lines[lower - 1].end
            outlineReplace(NSRange(location: start, length: lowerLine.end - start), with: "", caret: upperLine.end)
            return
        }
        guard !isFolded else {
            refuse("たたんだ見出しにはつなげません（C-c e で開けます）")
            return
        }
        let upperText = body(upperLine), lowerText = body(lowerLine)
        var joined = ""
        if spacing, let a = upperText.last, let b = lowerText.first, a.isASCII, b.isASCII, !a.isWhitespace, !b.isWhitespace {
            joined = " "
        }
        joined += lowerText
        let end = Outline.familyEnd(lines, lower)
        let shift = upperLine.depth - lowerLine.depth
        var folds = outline.folds.filter { $0 < lowerLine.start }
        var position = upperLine.end + (joined as NSString).length
        for daughter in lower + 1..<end {
            let depth = max(0, lines[daughter].depth + shift)
            if outline.isFolded(daughter) { folds.insert(position + 1) }
            joined += "\n" + Outline.tabs(depth) + body(lines[daughter])
            position += 1 + depth + lines[daughter].end - lines[daughter].bodyStart
        }
        let range = NSRange(location: upperLine.end, length: lines[end - 1].end - upperLine.end)
        let delta = (joined as NSString).length - range.length
        for later in end..<lines.count where outline.isFolded(later) { folds.insert(lines[later].start + delta) }
        // 下の見出しがたたんであり、下位が増えて混ざらないなら、つないだ見出しもたたんでおく
        if outline.isFolded(lower), shift >= 0 { folds.insert(upperLine.start) }
        outlineReplace(range, with: joined, folds: folds, caret: upperLine.end)
    }

    /// 見出しの字の先頭で Delete を押したとき、前の見出しにつなぐ。処理したら true。
    func joinToPreviousTopic() -> Bool {
        guard let outline, outline.isActive, !hasMarkedText(), selectedRange().length == 0 else { return false }
        let lines = outline.lines
        let index = Outline.index(in: lines, at: point)
        guard point == lines[index].bodyStart else { return false }
        guard let previous = visibleTopic(before: index) else {
            // 最初の見出しは、字下げを1つ減らすだけ
            return lines[index].depth == 0
        }
        join(after: previous, spacing: false)
        return true
    }

    /// 見出しの行末で前方に消そうとしたとき、次の見出しをつなぐ。処理したら true。
    func joinFromEndOfTopic() -> Bool {
        guard let outline, outline.isActive, !hasMarkedText(), selectedRange().length == 0 else { return false }
        let index = Outline.index(in: outline.lines, at: point)
        guard point == outline.lines[index].end, index + 1 < outline.lines.count else { return false }
        join(after: index, spacing: false)
        return true
    }

    // MARK: たたむ・開く・選ぶ

    @objc func toggleTopicFold(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        toggleFold(Outline.index(in: outline.lines, at: point))
    }

    func toggleFold(_ index: Int) {
        guard let outline else { return }
        guard Outline.hasDaughters(outline.lines, index) else {
            refuse("下位の見出しがありません")
            return
        }
        outline.setFolds(outline.folds.symmetricDifference([outline.lines[index].start]))
        leaveHiddenText()
    }

    @objc func expandAllTopics(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        outline.setFolds([])
        scrollRangeToVisible(selectedRange())
    }

    @objc func collapseAllTopics(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        outline.setFolds(Set(outline.lines.map(\.start)))
        leaveHiddenText()
    }

    /// カーソルや選択範囲が隠れたら、たたんだ見出しの行末へ移す。
    private func leaveHiddenText() {
        setSelectedRange(selectedRange())
        scrollRangeToVisible(selectedRange())
    }

    @objc func selectTopicFamily(_ sender: Any?) {
        guard let outline = activeOutline() else { return }
        selectFamily(Outline.index(in: outline.lines, at: selectedRange().location))
    }

    func selectFamily(_ index: Int) {
        guard let outline else { return }
        let start = outline.lines[index].start
        let end = outline.lines[Outline.familyEnd(outline.lines, index) - 1].end
        setSelectedRange(NSRange(location: start, length: min(end + 1, (string as NSString).length) - start))
    }

    // MARK: カーソル

    private func visibleTopic(before index: Int) -> Int? {
        guard let outline, index > 0 else { return nil }
        // 前の行が隠れていれば、それをたたんでいる見出しの行
        if let hidden = outline.hiddenRange(containing: outline.lines[index - 1].end) {
            return Outline.index(in: outline.lines, at: hidden.location)
        }
        return index - 1
    }

    /// 行頭のタブの間と、隠れたところにはカーソルを置かない。
    func outlineSelection(_ range: NSRange) -> NSRange {
        guard let outline, outline.isActive, !hasMarkedText() else { return range }
        // 編集の途中で行の情報がまだ古いときは触らない
        guard outline.lines.last?.end == (string as NSString).length else { return range }
        if range.length == 0 {
            if let hidden = outline.hiddenRange(containing: range.location) {
                return NSRange(location: hidden.location, length: 0)
            }
            let line = outline.lines[Outline.index(in: outline.lines, at: range.location)]
            return NSRange(location: max(range.location, line.bodyStart), length: 0)
        }
        let old = selectedRange()
        var start = range.location, end = NSMaxRange(range)
        if let hidden = outline.hiddenRange(containing: start), start < NSMaxRange(hidden) { start = hidden.location }
        if let hidden = outline.hiddenRange(containing: end), end < NSMaxRange(hidden) {
            end = start == old.location && end < NSMaxRange(old) ? hidden.location : NSMaxRange(hidden)
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    /// 見出しの字の先頭から左へ動くと、前の見出しの行末へ。処理したら true。
    func moveToPreviousTopicEnd() -> Bool {
        guard let outline, outline.isActive, selectedRange().length == 0 else { return false }
        let index = Outline.index(in: outline.lines, at: selectedRange().location)
        guard selectedRange().location == outline.lines[index].bodyStart, let previous = visibleTopic(before: index) else {
            return false
        }
        setSelectedRange(NSRange(location: outline.lines[previous].end, length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// たたんだ見出しの行末から右へ動くと、次に見えている見出しへ。処理したら true。
    func moveOverHiddenTopics() -> Bool {
        guard let outline, outline.isActive, selectedRange().length == 0 else { return false }
        guard let hidden = outline.hidden.first(where: { $0.location == selectedRange().location }) else { return false }
        if NSMaxRange(hidden) < (string as NSString).length {
            setSelectedRange(NSRange(location: NSMaxRange(hidden) + 1, length: 0))
            scrollRangeToVisible(selectedRange())
        }
        return true
    }

    // MARK: 貼り付け

    /// 複数行の文字列を、カーソルの階層に合わせて貼り付ける。
    /// 行ごとコピーした見出し（改行で終わるもの）は、見出しの途中には割り込ませず、次の姉妹として入れる。
    /// 戻り値は入れた範囲。ふつうに貼り付ければよいときは nil。
    func outlinePaste(_ text: String) -> NSRange? {
        guard let outline, outline.isActive, !hasMarkedText() else { return nil }
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard text.contains("\n") else { return nil }
        if selectedRange().length > 0 {
            outlineReplace(selectedRange(), with: "", caret: selectedRange().location)
        }
        let location = selectedRange().location
        let lines = outline.lines
        let index = Outline.index(in: lines, at: location)
        let line = lines[index]
        var parts = text.components(separatedBy: "\n")
        let isWhole = parts.last?.isEmpty == true
        if isWhole { parts.removeLast() }
        let pasted = Outline.rebase(parts, to: line.depth)
        var inserted = pasted
        var target = location
        var folds: Set<Int>?
        if isWhole, line.isEmpty, !Outline.hasDaughters(lines, index) {
            // 空の見出しは、貼り付けた見出しで埋める
        } else if isWhole, location == line.bodyStart, !line.isEmpty {
            inserted += "\n" + Outline.tabs(line.depth)
            let length = (inserted as NSString).length
            var shifted = outline.foldsAfterReplacing(NSRange(location: location, length: 0), with: length,
                                                      endsWithNewline: line.depth == 0)
            if shifted.remove(line.start) != nil || outline.isFolded(index) { shifted.insert(line.start + length) }
            folds = shifted
        } else if isWhole {
            inserted = "\n" + Outline.tabs(line.depth) + pasted
            target = lines[Outline.familyEnd(lines, index) - 1].end
        }
        let length = (inserted as NSString).length
        outlineReplace(NSRange(location: target, length: 0), with: inserted, folds: folds, caret: target + length)
        return NSRange(location: target, length: length)
    }

    // MARK: マウス

    /// 三角や点の上でのクリック。クリックで見出しと下位を選び、ダブルクリックで開閉、ドラッグで移動する。
    /// 処理したら true。
    func handleMarkerMouseDown(_ event: NSEvent) -> Bool {
        guard let outline, outline.isActive, !hasMarkedText(),
              let index = outline.marker(at: convert(event.locationInWindow, from: nil)) else { return false }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            setSelectedRange(NSRange(location: outline.lines[index].bodyStart, length: 0))
            toggleFold(index)
            return true
        }
        selectFamily(index)
        guard event.clickCount == 1 else { return true }

        let block = index..<Outline.familyEnd(outline.lines, index)
        var drop: OutlineState.Drop?
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let distance = hypot(next.locationInWindow.x - event.locationInWindow.x,
                                 next.locationInWindow.y - event.locationInWindow.y)
            guard drop != nil || distance > 4 else { continue }
            autoscroll(with: next)
            drop = outline.drop(at: convert(next.locationInWindow, from: nil), moving: block)
            outline.dropIndicator = drop.map { ($0.y, $0.depth) }
        }
        outline.dropIndicator = nil
        if let drop { moveTopics(block, to: drop) }
        return true
    }

    func moveTopics(_ block: Range<Int>, to drop: OutlineState.Drop) {
        guard let outline, !block.dropFirst().contains(drop.target) else { return }
        apply(Outline.move(outline.lines, block, before: drop.target, depth: drop.depth), moving: block, in: outline)
    }
}
