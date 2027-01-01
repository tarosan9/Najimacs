import AppKit

/// キルリングをシステムのペーストボードと同期させる。
@MainActor
final class SharedKillRing {
    static let shared = SharedKillRing()

    private(set) var ring = KillRing()
    /// まだ取り込んでいないクリップボードの変更番号。-1 にしておき、起動前や最初の C-y より前にコピーした内容も拾う。
    private var seenChangeCount = -1

    /// パスワード管理アプリなどが「履歴に残さないで」と印を付けてコピーしたときの種類（nspasteboard.org の取り決め）。
    static let privateTypes: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ]

    func kill(_ text: String, mode: KillRing.Mode) {
        ring.kill(text, mode: mode)
        publish()
    }

    func yankText() -> String? {
        let pasteboard = NSPasteboard.general
        // パスワードなどは、クリップボードにある間はそこから直接貼り付け、キルリングの履歴には残さない
        if pasteboard.types?.contains(where: SharedKillRing.privateTypes.contains) == true,
           let text = pasteboard.string(forType: .string), !text.isEmpty {
            seenChangeCount = pasteboard.changeCount
            return text
        }
        if pasteboard.changeCount != seenChangeCount {
            seenChangeCount = pasteboard.changeCount
            if let text = pasteboard.string(forType: .string), !text.isEmpty {
                ring.kill(text)
            }
        }
        ring.resetYankPointer()
        return ring.current
    }

    func yankPopText() -> String? { ring.rotate() }

    private func publish() {
        guard let text = ring.current else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        seenChangeCount = pasteboard.changeCount
    }
}

@MainActor
protocol EmacsTextViewHost: AnyObject {
    func echo(_ message: String)
    func beginIsearch(forward: Bool)
    func endIsearchIfActive()
    func appearanceDidChange()
    func prompt(_ label: String, initial: String, completion: @escaping (String) -> Void)
    func focusClaudeTerminal()
    func toggleOutlineMode()
    func toggleSKK()
}

/// Emacsのキーバインドを解釈するNSTextView。
/// キーマップにないキーはそのままAppKitへ渡すので、文字入力やIMEは標準のまま動く。
public final class EmacsTextView: NSTextView {
    weak var host: EmacsTextViewHost?

    /// アウトラインモードの状態。ウインドウ側が用意する。
    var outline: OutlineState?
    /// 組み込みの日本語入力（SKK）。オフの間は何もしない。
    private(set) lazy var skk = SKKInput(view: self)

    /// メニューで選んだ、このウインドウだけの「改行時にインデントを引き継ぐ」。nil なら設定に従う。
    var autoIndentOverride: Bool?
    var autoIndents: Bool { autoIndentOverride ?? EditorSettings.autoIndent }

    var isOutlining: Bool { outline?.isActive == true }

    public private(set) var mark: Int?
    public private(set) var markActive = false

    private var activePoint = 0 {
        didSet { activePointAtLineEnd = false }
    }
    /// 折り返し位置のactivePointを、次の表示行の先頭でなく前の表示行の末尾として扱うか。
    /// C-n/C-pで折り返された行の末尾に着いたときだけ立てる。
    private var activePointAtLineEnd = false
    private var internalSelectionChanges = 0
    private var prefix: [String] = []
    private var metaPending = false
    private var lastCommand: EditorCommand?
    private var lastYank: NSRange?
    /// アウトラインモードで C-y を押したときのカーソルの位置。M-y はここからやり直す。
    private var lastYankOrigin: Int?
    private var goalX: CGFloat?
    private var recenterStep = 0

    /// カーソル行の背景色。nilなら強調しない。
    var currentLineColor: NSColor? {
        didSet { needsDisplay = true }
    }

    /// カーソル位置。リージョン表示中はNSTextViewの選択範囲からは分からないので自前で持つ。
    public var point: Int { markActive ? activePoint : selectedRange().upperBound }

    private var length: Int { (string as NSString).length }

    // MARK: キー入力

    public override func keyDown(with event: NSEvent) {
        // C-x k のような続きのキーは SKK に渡さない
        if prefix.isEmpty, !metaPending, skk.handle(event) {
            lastCommand = nil
            host?.echo("")
            return
        }
        // Shift＋カーソルキーなどはMac標準の選択操作に任せる
        if event.modifierFlags.contains(.shift), EmacsTextView.shiftSelectionKeys.contains(event.keyCode) {
            prefix = []
            metaPending = false
            super.keyDown(with: event)
            return
        }
        // 変換中のキーは必ずIMEへ渡す
        guard !hasMarkedText(), let stroke = KeyStroke(event: event), dispatch(stroke) else {
            super.keyDown(with: event)
            return
        }
    }

    /// 左右上下、Home、End、Page Up、Page Down
    private static let shiftSelectionKeys: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121]

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window?.firstResponder === self, prefix.isEmpty, !metaPending {
            // ⌘S などの前に、変換中のものを確定する
            if event.modifierFlags.contains(.command) {
                skk.finish()
            } else if event.modifierFlags.contains(.control), skk.handle(event) {
                lastCommand = nil
                return true
            }
        }
        // C-/ のように、keyDownへ届く前にキー等価として消費されるものを拾う
        if event.type == .keyDown, window?.firstResponder === self, !hasMarkedText(),
           event.modifierFlags.contains(.control), let stroke = KeyStroke(event: event),
           Keymap.lookup(prefix + [stroke.name]) != .undefined {
            return dispatch(stroke)
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func resignFirstResponder() -> Bool {
        skk.finish()
        return super.resignFirstResponder()
    }

    /// クリックなどで変換が打ち切られたとき、「▽」などの印を本文に残さず確定する。
    public override func unmarkText() {
        if skk.isComposing { skk.finish() }
        super.unmarkText()
    }

    /// 処理したらtrue。falseならAppKitの標準処理に任せる。
    func dispatch(_ incoming: KeyStroke) -> Bool {
        var stroke = incoming
        let usedEscape = metaPending
        if metaPending {
            metaPending = false
            stroke.meta = true
        } else if prefix.isEmpty, stroke.name == "ESC" {
            metaPending = true
            host?.echo("ESC-")
            return true
        }

        if stroke.name == "C-g" {
            prefix = []
            run(.quit)
            lastCommand = .quit
            return true
        }

        let sequence = prefix + [stroke.name]
        switch Keymap.lookup(sequence) {
        case .prefix:
            prefix = sequence
            host?.echo(sequence.joined(separator: " ") + "-")
            return true
        case .command(let command):
            prefix = []
            host?.echo("")
            run(command)
            lastCommand = command
            return true
        case .undefined:
            lastCommand = nil
            if !prefix.isEmpty || usedEscape {
                prefix = []
                host?.echo(sequence.joined(separator: " ") + " is undefined")
                NSSound.beep()
                return true
            }
            host?.echo("")
            return false
        }
    }

    private func run(_ command: EditorCommand) {
        if command != .recenter { recenterStep = 0 }
        switch command {
        case .forwardChar: move(#selector(moveForward(_:)))
        case .backwardChar: move(#selector(moveBackward(_:)))
        case .nextLine: moveLine(down: true)
        case .previousLine: moveLine(down: false)
        case .beginningOfLine: move(#selector(moveToBeginningOfParagraph(_:)))
        case .endOfLine: move(#selector(moveToEndOfParagraph(_:)))
        case .forwardWord: move(#selector(moveWordForward(_:)))
        case .backwardWord: move(#selector(moveWordBackward(_:)))
        case .beginningOfBuffer: jump(to: 0)
        case .endOfBuffer: jump(to: length)
        case .scrollUp: moveVertically(#selector(pageDown(_:)))
        case .scrollDown: moveVertically(#selector(pageUp(_:)))
        case .recenter: recenter()

        case .setMark:
            setMark(at: point, activate: true)
            host?.echo("Mark set")
        case .exchangePointAndMark: exchangePointAndMark()
        case .markWholeBuffer:
            mark = length
            markActive = true
            activePoint = 0
            showRegion()

        case .killRegion: killRegion()
        case .copyRegion: copyRegion()
        case .killLine: killLine()
        case .killWord:
            killWord(from: point, to: position(after: #selector(moveWordForward(_:))), mode: .append)
        case .backwardKillWord:
            killWord(from: position(after: #selector(moveWordBackward(_:))), to: point, mode: .prepend)
        case .yank: yank()
        case .yankPop: yankPop()

        case .deleteChar: doCommand(by: #selector(deleteForward(_:)))
        case .deleteBackwardChar: doCommand(by: #selector(deleteBackward(_:)))
        case .undo: undoEdit()
        case .quit:
            deactivateMark()
            host?.echo("Quit")

        case .isearchForward: host?.beginIsearch(forward: true)
        case .isearchBackward: host?.beginIsearch(forward: false)

        case .upcaseWord: changeCaseToWordEnd { $0.uppercased() }
        case .downcaseWord: changeCaseToWordEnd { $0.lowercased() }
        case .capitalizeWord: changeCaseToWordEnd { $0.capitalized }
        case .transposeChars: doCommand(by: #selector(transpose(_:)))
        case .openLine:
            if isOutlining {
                let location = selectedRange().location
                insertSisterTopic()
                setSelectedRange(NSRange(location: location, length: 0))
            } else {
                doCommand(by: #selector(insertNewlineIgnoringFieldEditor(_:)))
                moveBack()
            }
        case .newline:
            if isOutlining { insertSisterTopic() } else { doCommand(by: #selector(insertNewlineIgnoringFieldEditor(_:))) }

        case .findFile: NSDocumentController.shared.openDocument(nil)
        case .saveBuffer: currentDocument?.save(nil)
        case .writeFile: currentDocument?.saveAs(nil)
        case .killBuffer: window?.performClose(nil)
        case .saveBuffersKillEmacs: NSApp.terminate(nil)
        case .renumberList: renumberList(nil)
        case .indentLinesWithTab: insertTabAtLineStarts(nil)
        case .insertLinePrefix: insertStringAtLineStarts(nil)
        case .terminal: host?.focusClaudeTerminal()
        case .skkMode: host?.toggleSKK()

        case .outlineMode: host?.toggleOutlineMode()
        case .newDaughter: newDaughterTopic(nil)
        case .newAunt: newAuntTopic(nil)
        case .toggleFold: toggleTopicFold(nil)
        case .expandAll: expandAllTopics(nil)
        case .collapseAll: collapseAllTopics(nil)
        case .moveTopicUp: moveTopicUp(nil)
        case .moveTopicDown: moveTopicDown(nil)
        case .moveTopicLeft: moveTopicLeft(nil)
        case .moveTopicRight: moveTopicRight(nil)
        case .joinTopic: joinNextTopic(nil)
        case .sortDaughters: sortDaughters(nil)
        case .selectFamily: selectTopicFamily(nil)
        }
    }

    private var currentDocument: NSDocument? { window?.windowController?.document as? NSDocument }

    // MARK: 移動

    private func withInternalSelection(_ body: () -> Void) {
        internalSelectionChanges += 1
        body()
        internalSelectionChanges -= 1
    }

    private func move(_ selector: Selector) {
        guard markActive else {
            doCommand(by: selector)
            return
        }
        withInternalSelection {
            setSelectedRange(NSRange(location: activePoint, length: 0))
            doCommand(by: selector)
            activePoint = selectedRange().location
        }
        showRegion()
    }

    /// C-n/C-p。リージョン表示中は選択範囲を畳むたびにAppKitの「折り返し位置がどちらの行か」が
    /// 失われ、短い最後の行などで先へ進めなくなるので、表示行を自分でたどる。
    private func moveLine(down: Bool) {
        guard markActive else {
            doCommand(by: down ? #selector(moveDown(_:)) : #selector(moveUp(_:)))
            return
        }
        guard let layoutManager, let textContainer else { return }
        if lastCommand != .nextLine, lastCommand != .previousLine {
            goalX = caretX(at: activePointAtLineEnd ? activePoint - 1 : activePoint,
                           trailing: activePointAtLineEnd)
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphCount = layoutManager.numberOfGlyphs
        let extraLine = layoutManager.extraLineFragmentRect

        // 今いる表示行。末尾の改行の後ろにいるときは、文字のない最後の行（extra line）
        var current = NSRange(location: glyphCount, length: 0)
        if length > 0, activePoint < length || extraLine.isEmpty {
            let index = min(activePointAtLineEnd ? activePoint - 1 : activePoint, length - 1)
            layoutManager.lineFragmentRect(
                forGlyphAt: layoutManager.glyphIndexForCharacter(at: max(index, 0)), effectiveRange: &current)
        }

        var target = NSRange()
        let targetRect: NSRect
        if down {
            if NSMaxRange(current) < glyphCount {
                targetRect = layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(current), effectiveRange: &target)
            } else {
                // 最後の行からはバッファの末尾へ
                activePoint = length
                showRegion()
                return
            }
        } else {
            guard current.location > 0 else {
                activePoint = 0
                showRegion()
                return
            }
            targetRect = layoutManager.lineFragmentRect(forGlyphAt: current.location - 1, effectiveRange: &target)
        }

        let characters = layoutManager.characterRange(forGlyphRange: target, actualGlyphRange: nil)
        let text = string as NSString
        var upper = NSMaxRange(characters)
        while upper > characters.location,
              let scalar = UnicodeScalar(text.character(at: upper - 1)),
              CharacterSet.newlines.contains(scalar) {
            upper -= 1
        }
        let origin = textContainerOrigin
        let hit = characterIndexForInsertion(
            at: NSPoint(x: (goalX ?? 0) + origin.x, y: targetRect.midY + origin.y))
        let location = min(max(hit, characters.location), upper)
        activePoint = location
        // 改行で終わらない（折り返された）行の末尾は、次の表示行の先頭と同じ位置になる
        activePointAtLineEnd = location == NSMaxRange(characters) && location > characters.location
            && location < length
        showRegion()
    }

    private func moveVertically(_ selector: Selector) {
        guard markActive else {
            doCommand(by: selector)
            return
        }
        // 選択範囲を畳むと標準の桁保持が失われるので、目標の桁を自前で覚える
        if lastCommand != .nextLine, lastCommand != .previousLine,
           lastCommand != .scrollUp, lastCommand != .scrollDown {
            goalX = caretX(at: activePoint)
        }
        withInternalSelection {
            setSelectedRange(NSRange(location: activePoint, length: 0))
            doCommand(by: selector)
            activePoint = selectedRange().location
            if let goalX, activePoint < length, let layoutManager {
                let glyph = layoutManager.glyphIndexForCharacter(at: activePoint)
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let origin = textContainerOrigin
                activePoint = characterIndexForInsertion(
                    at: NSPoint(x: goalX + origin.x, y: line.midY + origin.y))
            }
        }
        showRegion()
    }

    private func caretX(at index: Int, trailing: Bool = false) -> CGFloat {
        guard let layoutManager, let textContainer, length > 0 else { return 0 }
        let atEnd = trailing || index >= length
        let glyph = layoutManager.glyphIndexForCharacter(at: min(index, length - 1))
        let box = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        return atEnd ? box.maxX : box.minX
    }

    private func jump(to location: Int) {
        // M-< と M-> は移動前の位置にマークを残す
        if markActive {
            activePoint = location
            showRegion()
            return
        }
        mark = point
        setSelectedRange(NSRange(location: location, length: 0))
        scrollRangeToVisible(selectedRange())
        host?.echo("Mark set")
    }

    private func moveBack() {
        doCommand(by: #selector(moveBackward(_:)))
    }

    private func recenter() {
        guard let layoutManager, let scrollView = enclosingScrollView else { return }
        var line = layoutManager.extraLineFragmentRect
        if point < length || length > 0 && line.isEmpty {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(point, length - 1))
            line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        let height = scrollView.contentView.bounds.height
        let y: CGFloat
        switch recenterStep % 3 {
        case 0: y = line.midY - height / 2
        case 1: y = line.minY
        default: y = line.maxY - height
        }
        recenterStep += 1
        scroll(NSPoint(x: visibleRect.minX, y: max(0, y)))
    }

    /// 検索などから、リージョンを保ったままカーソルを動かす。
    func movePoint(to location: Int) {
        outline?.reveal(location)
        if markActive {
            activePoint = location
            showRegion()
        } else {
            setSelectedRange(NSRange(location: location, length: 0))
        }
    }

    // MARK: マークとリージョン

    func setMark(at location: Int, activate: Bool) {
        withInternalSelection {
            mark = location
            markActive = activate
            activePoint = location
            if activate { showRegion() }
        }
    }

    private func showRegion() {
        guard let mark else { return }
        let lower = min(mark, activePoint)
        let upper = max(mark, activePoint)
        withInternalSelection {
            setSelectedRange(NSRange(location: lower, length: upper - lower))
        }
        scrollRangeToVisible(NSRange(location: activePoint, length: 0))
    }

    private func deactivateMark() {
        let location = point
        markActive = false
        setSelectedRange(NSRange(location: location, length: 0))
    }

    private func exchangePointAndMark() {
        guard let previousMark = mark else {
            noMark()
            return
        }
        let location = point
        mark = location
        activePoint = previousMark
        markActive = true
        showRegion()
    }

    private func noMark() {
        host?.echo("The mark is not set now")
        NSSound.beep()
    }

    private func region() -> NSRange? {
        let selection = selectedRange()
        if selection.length > 0 { return selection }
        guard let mark else { return nil }
        return NSRange(location: min(mark, point), length: abs(mark - point))
    }

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity,
                                           stillSelecting: Bool) {
        // マウスや⌘Aなど外からの選択変更でリージョンを解除する
        if internalSelectionChanges == 0 { markActive = false }
        var ranges = ranges
        if ranges.count == 1, ranges[0].rangeValue.length == 0, let caret = outline?.caretAfterEdit(from: selectedRange()) {
            ranges = [NSValue(range: NSRange(location: caret, length: 0))]
        }
        if isOutlining, ranges.count == 1 { ranges = [NSValue(range: outlineSelection(ranges[0].rangeValue))] }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if currentLineColor != nil { setNeedsDisplay(visibleRect) }
        updateInactiveSelection()
    }

    // MARK: 入力先でないときの選択範囲

    /// 入力先がターミナルへ移ったときに、選択範囲を見せておく色。nil なら AppKit に任せる。
    /// AppKit の「入力先でないときの選択の色」は薄い灰色で、テーマの背景によっては見えなくなるため。
    var inactiveSelectionColor: NSColor? {
        didSet { updateInactiveSelection() }
    }

    /// 入力先がターミナルにあり、選択範囲を見せておくとき true。ウインドウ側が決める
    /// （isearch の入力欄へ移ったときは、isearch が自分で色を付けるので対象にしない）。
    var keepsSelectionVisible = false {
        didSet { if keepsSelectionVisible != oldValue { updateInactiveSelection() } }
    }

    /// いま色を付けている範囲（テスト用に内部公開）。
    private(set) var inactiveSelectionRanges: [NSRange] = []

    /// 選択範囲を見せておく間は、選択範囲にテーマの選択の色を付ける。本文の属性ではなく一時属性なので、
    /// 保存や取り消し、Markdown の色分けには影響しない。
    func updateInactiveSelection() {
        guard let layoutManager else { return }
        let length = (string as NSString).length
        // Claude Code が本文を書き換えると、色を付けた範囲がずれることがある。付けていたときは文書全体から
        // 消す（この色を付けるのは入力先がターミナルのときだけで、そのとき isearch の色はない）
        if !inactiveSelectionRanges.isEmpty, length > 0 {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        }
        inactiveSelectionRanges = []
        guard keepsSelectionVisible, let inactiveSelectionColor else { return }
        for value in selectedRanges {
            let range = NSIntersectionRange(value.rangeValue, NSRange(location: 0, length: length))
            guard range.length > 0 else { continue }
            layoutManager.addTemporaryAttribute(.backgroundColor, value: inactiveSelectionColor, forCharacterRange: range)
            inactiveSelectionRanges.append(range)
        }
    }

    // MARK: 外観

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if let currentLineColor, selectedRange().length == 0, let line = currentLineRect() {
            currentLineColor.setFill()
            line.intersection(rect).fill()
        }
    }

    /// 三角や点は、選択範囲の色に隠れないよう本文の後に描く。
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        outline?.drawMarkers(in: dirtyRect)
    }

    /// カーソルのある表示行の範囲。テスト用に内部公開している。
    func currentLineRect() -> NSRect? {
        guard let layoutManager else { return nil }
        var line = layoutManager.extraLineFragmentRect
        if point < length || line.isEmpty {
            guard length > 0 else { return nil }
            let glyph = layoutManager.glyphIndexForCharacter(at: min(point, length - 1))
            line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        return NSRect(x: 0, y: line.minY + textContainerOrigin.y, width: bounds.width, height: line.height)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        host?.appearanceDidChange()
    }

    public override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        let allowed = super.shouldChangeText(in: range, replacementString: replacementString)
        if allowed, let replacementString, let current = mark {
            if current >= range.upperBound {
                mark = current - range.length + (replacementString as NSString).length
            } else if current > range.location {
                mark = range.location
            }
        }
        return allowed
    }

    public override func mouseDown(with event: NSEvent) {
        skk.finish()
        host?.endIsearchIfActive()
        if handleMarkerMouseDown(event) { return }
        super.mouseDown(with: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if outline?.marker(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.arrow.set() }
    }

    // MARK: アウトラインモードでの標準の操作

    public override func didChangeText() {
        super.didChangeText()
        outline?.refresh()
    }

    public override func insertTab(_ sender: Any?) {
        if isOutlining { moveTopicRight(sender) } else { super.insertTab(sender) }
    }

    public override func insertBacktab(_ sender: Any?) {
        if isOutlining { moveTopicLeft(sender) } else { super.insertBacktab(sender) }
    }

    public override func deleteBackward(_ sender: Any?) {
        if !joinToPreviousTopic() { super.deleteBackward(sender) }
    }

    public override func deleteForward(_ sender: Any?) {
        if !joinFromEndOfTopic() { super.deleteForward(sender) }
    }

    public override func moveLeft(_ sender: Any?) {
        if !moveToPreviousTopicEnd() { super.moveLeft(sender) }
    }

    public override func moveBackward(_ sender: Any?) {
        if !moveToPreviousTopicEnd() { super.moveBackward(sender) }
    }

    public override func moveRight(_ sender: Any?) {
        if !moveOverHiddenTopics() { super.moveRight(sender) }
    }

    public override func moveForward(_ sender: Any?) {
        if !moveOverHiddenTopics() { super.moveForward(sender) }
    }

    public override func moveWordForward(_ sender: Any?) {
        _ = moveOverHiddenTopics()
        super.moveWordForward(sender)
    }

    public override func moveWordRight(_ sender: Any?) {
        _ = moveOverHiddenTopics()
        super.moveWordRight(sender)
    }

    /// ⌘Delete。行頭のタブは残し、見出しの字だけを消す。
    public override func deleteToBeginningOfLine(_ sender: Any?) {
        guard let outline, outline.isActive, selectedRange().length == 0 else {
            super.deleteToBeginningOfLine(sender)
            return
        }
        let start = outline.lines[Outline.index(in: outline.lines, at: point)].bodyStart
        if point > start { outlineReplace(NSRange(location: start, length: point - start), with: "", caret: start) }
    }

    public override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string), outlinePaste(text) != nil { return }
        super.paste(sender)
    }

    public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action, EmacsTextView.outlineActions.contains(action) { return isOutlining }
        return super.validateUserInterfaceItem(item)
    }

    static let outlineActions: Set<Selector> = [
        #selector(newDaughterTopic(_:)), #selector(newAuntTopic(_:)), #selector(joinNextTopic(_:)),
        #selector(moveTopicUp(_:)), #selector(moveTopicDown(_:)), #selector(moveTopicLeft(_:)),
        #selector(moveTopicRight(_:)), #selector(toggleTopicFold(_:)), #selector(expandAllTopics(_:)),
        #selector(collapseAllTopics(_:)), #selector(sortDaughters(_:)), #selector(selectTopicFamily(_:)),
    ]

    // MARK: キルとヤンク

    private var isContinuingKill: Bool {
        switch lastCommand {
        case .killLine, .killWord, .backwardKillWord, .killRegion, .copyRegion: return true
        default: return false
        }
    }

    private func killRegion() {
        guard let range = region() else {
            noMark()
            return
        }
        kill(from: range.location, to: range.upperBound, mode: .append)
    }

    private func copyRegion() {
        guard let range = region() else {
            noMark()
            return
        }
        let text = (string as NSString).substring(with: range)
        SharedKillRing.shared.kill(text, mode: isContinuingKill ? .append : .new)
        deactivateMark()
    }

    private func killLine() {
        let location = point
        let ns = string as NSString
        guard location < ns.length else {
            host?.echo("End of buffer")
            NSSound.beep()
            return
        }
        var lineEnd = 0, contentsEnd = 0
        ns.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd,
                        for: NSRange(location: location, length: 0))
        if contentsEnd == location, joinFromEndOfTopic() { return }
        kill(from: location, to: contentsEnd > location ? contentsEnd : lineEnd, mode: .append)
    }

    /// 単語のキルは、見えないところ（たたんだ見出しの下位）までは消さない。
    private func killWord(from start: Int, to end: Int, mode: KillRing.Mode) {
        if let outline, outline.hidden.contains(where: { $0.location < end && NSMaxRange($0) > start }) {
            host?.echo("たたんだ見出しは消せません（C-c e で開けます）")
            NSSound.beep()
            return
        }
        kill(from: start, to: end, mode: mode)
    }

    private func kill(from start: Int, to end: Int, mode: KillRing.Mode) {
        guard end > start else { return }
        let range = NSRange(location: start, length: end - start)
        let text = (string as NSString).substring(with: range)
        SharedKillRing.shared.kill(text, mode: isContinuingKill ? mode : .new)
        if !isContinuingKill { breakUndoCoalescing() }
        replace(range, with: "")
    }

    private func yank() {
        guard let text = SharedKillRing.shared.yankText() else {
            host?.echo("Kill ring is empty")
            NSSound.beep()
            return
        }
        if markActive { deactivateMark() }
        breakUndoCoalescing()
        lastYankOrigin = nil
        let origin = selectedRange().location
        if let pasted = outlinePaste(text) {
            mark = pasted.location
            lastYank = pasted
            lastYankOrigin = origin
            return
        }
        if isOutlining { lastYankOrigin = origin }
        let range = selectedRange()
        mark = range.location
        replace(range, with: text)
        lastYank = NSRange(location: range.location, length: (text as NSString).length)
    }

    private func yankPop() {
        guard lastCommand == .yank || lastCommand == .yankPop, let lastYank,
              let text = SharedKillRing.shared.yankPopText() else {
            host?.echo("Previous command was not a yank")
            NSSound.beep()
            return
        }
        if isOutlining, let origin = lastYankOrigin {
            outlineReplace(lastYank, with: "", caret: origin)
            if let pasted = outlinePaste(text) {
                self.lastYank = pasted
                return
            }
            let range = selectedRange()
            replace(range, with: text)
            self.lastYank = NSRange(location: range.location, length: (text as NSString).length)
            return
        }
        replace(lastYank, with: text)
        self.lastYank = NSRange(location: lastYank.location, length: (text as NSString).length)
    }

    /// M-u M-l M-c: カーソルから単語の終わりまでを変換し、カーソルを単語の後ろへ進める。
    /// macOS標準の命令はカーソルを動かさず、続けて押しても同じ単語ばかり変わるので自前で行う。
    private func changeCaseToWordEnd(_ transform: (String) -> String) {
        if markActive { deactivateMark() }
        let start = point
        let end = wordEnd(from: start)
        guard end > start else { return }
        let range = NSRange(location: start, length: end - start)
        breakUndoCoalescing()
        replace(range, with: transform((string as NSString).substring(with: range)))
    }

    /// 単語移動の行き先だけを調べる。
    func wordEnd(from location: Int) -> Int {
        var result = location
        let saved = selectedRange()
        withInternalSelection {
            setSelectedRange(NSRange(location: location, length: 0))
            doCommand(by: #selector(moveWordForward(_:)))
            result = selectedRange().location
            setSelectedRange(saved)
        }
        return result
    }

    private func position(after selector: Selector) -> Int {
        var result = point
        let saved = selectedRange()
        withInternalSelection {
            setSelectedRange(NSRange(location: result, length: 0))
            doCommand(by: selector)
            result = selectedRange().location
            setSelectedRange(saved)
        }
        return result
    }

    private func replace(_ range: NSRange, with text: String) {
        guard let textStorage, shouldChangeText(in: range, replacementString: text) else { return }
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    private func undoEdit() {
        guard let undoManager, undoManager.canUndo else {
            host?.echo("No further undo information")
            NSSound.beep()
            return
        }
        undoManager.undo()
    }

    // MARK: 自動インデント

    /// Returnキー。前の行のインデントと箇条書き記号を引き継ぐ。
    /// C-j と C-o は引き継がないので、素の改行が欲しいときはそちらを使う。
    public override func insertNewline(_ sender: Any?) {
        if isOutlining, !hasMarkedText() {
            insertSisterTopic()
            return
        }
        guard autoIndents, !hasMarkedText() else {
            super.insertNewline(sender)
            return
        }
        let ns = string as NSString
        let selection = selectedRange()
        var lineStart = 0, lineEnd = 0, contentsEnd = 0
        ns.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd,
                        for: NSRange(location: selection.location, length: 0))
        let line = ns.substring(with: NSRange(location: lineStart, length: contentsEnd - lineStart))

        // 選択範囲が行をまたぐときは、置き換え後に行末が変わるので素の改行にする
        let action = selection.upperBound <= contentsEnd
            ? AutoIndent.action(forLine: line, cursor: selection.location - lineStart)
            : .plain
        switch action {
        case .plain:
            super.insertNewline(sender)
        case .insert(let prefix):
            // 番号付きリストの途中なら、後ろの項目の番号も1つずつずらす
            var edits: [AutoIndent.Edit] = []
            if let item = AutoIndent.numberedItem(in: line) {
                edits = AutoIndent.renumberEdits(in: ns, from: lineEnd, indent: item.indent,
                                                 firstNumber: item.number + 2, padWidth: item.padWidth)
            }
            // 改行と振り直しを1回の置き換えにまとめ、取り消しを1回で済ませる
            let inserted = "\n" + prefix
            var replacement = inserted
            var copied = selection.upperBound
            for edit in edits {
                replacement += ns.substring(with: NSRange(location: copied, length: edit.range.location - copied)) + edit.text
                copied = edit.range.upperBound
            }
            insertText(replacement, replacementRange: NSRange(location: selection.location,
                                                             length: copied - selection.location))
            setSelectedRange(NSRange(location: selection.location + (inserted as NSString).length, length: 0))
        case .endList:
            insertText("", replacementRange: NSRange(location: lineStart, length: contentsEnd - lineStart))
        }
        scrollRangeToVisible(selectedRange())
    }

    /// 前回 C-c i で入力した文字列。次回の入力欄に最初から入れておく。
    private static var lastLinePrefix = "1. "

    /// C-c TAB: 選択範囲の各行の行頭にタブを入れる。
    @objc func insertTabAtLineStarts(_ sender: Any?) {
        if isOutlining {
            moveTopicRight(sender)
            return
        }
        insertAtLineStarts("\t")
    }

    /// C-c i: エコーエリアで文字列を入力してもらい、選択範囲の各行の行頭に入れる。
    @objc func insertStringAtLineStarts(_ sender: Any?) {
        host?.prompt("行頭に挿入する文字列（数字は番号になる）:", initial: EmacsTextView.lastLinePrefix) { [weak self] text in
            guard !text.isEmpty else { return }
            EmacsTextView.lastLinePrefix = text
            self?.insertAtLineStarts(text)
        }
    }

    func insertAtLineStarts(_ template: String) {
        let selection = selectedRange()
        guard let result = LinePrefix.apply(template, to: string as NSString, selection: selection, afterTabs: isOutlining),
              let textStorage, shouldChangeText(in: result.range, replacementString: result.replacement) else {
            host?.echo("挿入する行がありません")
            return
        }
        breakUndoCoalescing()
        textStorage.replaceCharacters(in: result.range,
                                      with: NSAttributedString(string: result.replacement, attributes: typingAttributes))
        didChangeText()
        // 続けて実行できるよう、対象の行を選択したままにする
        setSelectedRange(selection.length > 0
            ? NSRange(location: result.range.location, length: (result.replacement as NSString).length)
            : NSRange(location: selection.location + result.cursorShift, length: 0))
        host?.echo("\(result.lineCount)行の行頭に挿入しました")
    }

    /// C-c n: カーソルのある番号付きリストを、先頭の番号から順に振り直す。
    @objc func renumberList(_ sender: Any?) {
        let edits = AutoIndent.renumberListEdits(in: string as NSString, at: point)
        guard let first = edits.first, let last = edits.last else {
            host?.echo(AutoIndent.numberedItem(in: currentLine()) == nil
                       ? "番号付きリストの中にカーソルがありません" : "番号はそろっています")
            return
        }
        let ns = string as NSString
        var replacement = ""
        var copied = first.range.location
        var shift = 0
        let location = point
        for edit in edits {
            replacement += ns.substring(with: NSRange(location: copied, length: edit.range.location - copied)) + edit.text
            copied = edit.range.upperBound
            if edit.range.location < location { shift += (edit.text as NSString).length - edit.range.length }
        }
        let range = NSRange(location: first.range.location, length: last.range.upperBound - first.range.location)
        guard let textStorage, shouldChangeText(in: range, replacementString: replacement) else { return }
        breakUndoCoalescing()
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(NSRange(location: location + shift, length: 0))
        host?.echo("\(edits.count)か所の番号を振り直しました")
    }

    private func currentLine() -> String {
        let ns = string as NSString
        return ns.substring(with: ns.lineRange(for: NSRange(location: min(point, ns.length), length: 0)))
            .trimmingCharacters(in: .newlines)
    }

    // MARK: メニュー

    @objc func isearchForwardFromMenu(_ sender: Any?) { host?.beginIsearch(forward: true) }
    @objc func isearchBackwardFromMenu(_ sender: Any?) { host?.beginIsearch(forward: false) }

    public override func changeFont(_ sender: Any?) {
        super.changeFont(sender)
        if let font { EditorSettings.font = font }
    }
}

/// 本文のレイアウト。入力先がターミナルにある間は、AppKit が選択範囲に重ねる「入力先でないときの色」
/// （薄い灰色）の代わりに、テーマの選択の色で塗る。灰色はテーマの背景によっては見えなくなるため。
final class EditorLayoutManager: NSLayoutManager {
    /// 文書の最後の見出しをたたむと、改行で終わっていないのに空の行が1つ付いてしまうので、それを除く。
    override func setExtraLineFragmentRect(_ fragmentRect: NSRect, usedRect: NSRect, textContainer container: NSTextContainer) {
        let hiddenEnd = MainActor.assumeIsolated {
            (firstTextView as? EmacsTextView)?.outline?.hidden.last.map { NSMaxRange($0) }
        }
        if let hiddenEnd, hiddenEnd == textStorage?.length {
            super.setExtraLineFragmentRect(.zero, usedRect: .zero, textContainer: container)
            return
        }
        super.setExtraLineFragmentRect(fragmentRect, usedRect: usedRect, textContainer: container)
    }

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        if let textView = firstTextView as? EmacsTextView, textView.keepsSelectionVisible,
           let selectionColor = textView.inactiveSelectionColor, color != selectionColor,
           charRange.length > 0,
           textView.selectedRanges.contains(where: { NSEqualRanges(NSIntersectionRange($0.rangeValue, charRange), charRange) }) {
            selectionColor.setFill()
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: selectionColor)
            return
        }
        super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
    }
}
