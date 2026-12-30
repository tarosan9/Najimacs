import AppKit
import SwiftTerm

/// 端末に届くバイト列から、kitty キーボードプロトコルの問い合わせと設定（`CSI ? u`、`CSI > 1 u`、
/// `CSI < u`、`CSI = 1 ; 1 u` など）を取り除く。
///
/// SwiftTerm 1.11 はこれらを「カーソル位置を戻す」（`CSI u`）と取り違え、カーソルが画面の上のほうへ飛ぶ。
/// Claude Code は起動時に `CSI ? u` で問い合わせ、その後はカーソルを相対的に動かして描き直すので、
/// 選択肢を上下キーで動かすと、描き直した行が画面のいちばん上に出てしまう。
/// 新しい SwiftTerm では直っているが、キーの送り方が変わらないよう、ここで取り除き続ける。
/// 応答しないので、Claude Code は kitty キーボードプロトコルが使えない端末として扱う。
/// 同じ取り違えのある `CSI > s` などの「カーソル位置を保存」と紛らわしいものも取り除く。
struct KittyKeyboardFilter {
    private var pending: [UInt8] = []
    /// これより長い数字の並びは対象外として、そのまま流す
    private static let maximumLength = 32

    mutating func filter<Bytes: Sequence>(_ input: Bytes) -> [UInt8] where Bytes.Element == UInt8 {
        var output: [UInt8] = []
        output.reserveCapacity(input.underestimatedCount + pending.count)
        for byte in input {
            if pending.isEmpty {
                if byte == 0x1B { pending.append(byte) } else { output.append(byte) }
                continue
            }
            pending.append(byte)
            switch pending.count {
            case 2:
                if byte != UInt8(ascii: "[") { flush(into: &output) }
            case 3:
                if !Self.isPrefix(byte) { flush(into: &output) }
            default:
                if Self.isParameter(byte) {
                    if pending.count > Self.maximumLength { flush(into: &output) }
                } else if byte == UInt8(ascii: "u") || byte == UInt8(ascii: "s") {
                    pending.removeAll()
                } else {
                    flush(into: &output)
                }
            }
        }
        return output
    }

    /// 制御文字の途中で止まっているバイトがあるか。
    var hasPending: Bool { !pending.isEmpty }

    /// 途中で止まっているバイトを、そのまま流す（続きが来ないとき用）。
    mutating func flushPending() -> [UInt8] {
        defer { pending.removeAll() }
        return pending
    }

    /// 対象でなかった途中のバイトを流す。最後が ESC なら、それは次の並びの始まりとして残す。
    private mutating func flush(into output: inout [UInt8]) {
        if pending.count > 1, pending.last == 0x1B {
            output.append(contentsOf: pending.dropLast())
            pending = [0x1B]
        } else {
            output.append(contentsOf: pending)
            pending.removeAll()
        }
    }

    private static func isPrefix(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "?") || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "<") || byte == UInt8(ascii: "=")
    }

    private static func isParameter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: ";") || byte == UInt8(ascii: ":")
    }
}

/// ターミナルペインの端末。
/// - 届いたバイト列から、SwiftTerm が取り違える並びを取り除いてから表示する。
/// - 日本語入力の変換中の文字（マークされた文字列）を、カーソルの位置に重ねて表示する。
///   SwiftTerm 1.11 はこれを何もしない（`setMarkedText` が空、`hasMarkedText` が常に false）ため、
///   変換中の文字が見えず、確定するまで何も出ないように見えていた。
final class ClaudeTerminalView: LocalProcessTerminalView {
    private var filter = KittyKeyboardFilter()
    private var pendingFlushGeneration = 0

    override func dataReceived(slice: ArraySlice<UInt8>) {
        let bytes = filter.filter(slice)
        if !bytes.isEmpty {
            feedKeepingScrollPosition(bytes[...])
            followCaretWithMarkedText()
        }
        // 制御文字の途中で止まったまま次が来なければ、少し待って流す（表示を止めない）
        guard filter.hasPending else { return }
        pendingFlushGeneration += 1
        let generation = pendingFlushGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, generation == self.pendingFlushGeneration else { return }
            let rest = self.filter.flushPending()
            if !rest.isEmpty { self.feedKeepingScrollPosition(rest[...]) }
        }
    }

    // MARK: スクロール

    /// プログラムへ送ったバイト列を知らせる（テスト用）。
    var onSend: ((ArraySlice<UInt8>) -> Void)?

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        // 変換中のキーを日本語入力が使わなかったとき、プログラムのカーソルを動かさない
        if isAskingInputMethod, markedText != nil { return }
        onSend?(data)
        super.send(source: source, data: data)
    }

    /// トラックパッドの細かい移動量の端数（行に満たない分）。
    private var wheelRemainder: CGFloat = 0

    /// ホイールとトラックパッドのスクロール。SwiftTerm 1.11 はいつもスクロールバックを動かそうとするが、
    /// Claude Code（2.1.3xx）は代替画面（`CSI ? 1049 h`）に全画面で描き、マウスの報告（`CSI ? 1000/1002/1003/1006 h`）を
    /// 頼んで、ホイールの報告（ボタン 64/65）を受けて自分で回答をスクロールする。代替画面にはスクロールバックが
    /// ないので、SwiftTerm のままでは何も動かなかった。端末の約束どおり、次のように振り分ける。
    /// - プログラムがマウスの報告を頼んでいる: ホイールの報告として送る
    /// - 代替画面だが報告は頼んでいない（less など）: ↑↓キーとして送る（xterm の alternate scroll）
    /// - ふつうの画面: スクロールバックを動かす
    /// SwiftTerm の `scrollWheel(with:)` と `keyDown(with:)` は open でなく上書きできないので、
    /// ウインドウに届くイベントを先に見て、このビュー宛てのものをここで扱う。
    private var eventMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        guard window != nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            switch event.type {
            case .scrollWheel:
                guard self.receivesScroll(at: event.locationInWindow) else { return event }
                self.handleScrollWheel(event)
                return nil
            case .keyDown:
                guard window.firstResponder === self else { return event }
                return self.handleKeyDown(event) ? nil : event
            default:
                return event
            }
        }
    }

    /// SwiftTerm に渡す前に、SKK とスクロールのキーを扱う。処理したら true。
    func handleKeyDown(_ event: NSEvent) -> Bool {
        if skk.handle(event) {
            selectNone()
            return true
        }
        // SwiftTerm は、矢印や Control のキーを日本語入力に見せずにプログラムへ送る。変換中にそうなると、
        // 変換中の文字は直らず、プログラムのカーソルだけが動く。変換中のキーは必ず先に日本語入力へ渡す
        if markedText != nil, !event.modifierFlags.contains(.command) {
            isAskingInputMethod = true
            defer { isAskingInputMethod = false }
            interpretKeyEvents([event])
            return true
        }
        return handlePageScrollKey(event)
    }

    private var isAskingInputMethod = false

    /// ウインドウのこの位置のスクロールが、このビュー（とその中のスクロールバー）宛てか。
    func receivesScroll(at locationInWindow: NSPoint) -> Bool {
        guard let content = window?.contentView,
              let hit = content.hitTest(content.convert(locationInWindow, from: nil)) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }

    func handleScrollWheel(_ event: NSEvent) {
        if event.phase == .began || event.phase == .mayBegin { wheelRemainder = 0 }
        let reportsMouse = allowMouseReporting && terminal.mouseMode != .off
        let lines = wheelSteps(for: event, linesPerStep: reportsMouse ? 2 : 1)
        guard lines != 0 else { return }
        let up = lines > 0
        let count = min(abs(lines), 3 * max(terminal.rows, 1))
        if reportsMouse {
            let cell = cellPosition(for: event)
            let mods = event.modifierFlags
            let flags = terminal.encodeButton(button: up ? 4 : 5, release: false, shift: mods.contains(.shift),
                                              meta: mods.contains(.option), control: mods.contains(.control))
            for _ in 0..<count { terminal.sendEvent(buttonFlags: flags, x: cell.col, y: cell.row) }
        } else if terminal.isCurrentBufferAlternate {
            let key: [UInt8] = up
                ? (terminal.applicationCursor ? EscapeSequences.moveUpApp : EscapeSequences.moveUpNormal)
                : (terminal.applicationCursor ? EscapeSequences.moveDownApp : EscapeSequences.moveDownNormal)
            send(Array([[UInt8]](repeating: key, count: count).joined()))
        } else if up {
            scrollUp(lines: count)
        } else {
            scrollDown(lines: count)
        }
    }

    /// 1回のスクロールで動かす段数（正は上＝前の行へ）。トラックパッドは細かい移動量を
    /// 行の高さ × `linesPerStep` ごとに1段に直し、端数は次へ持ち越す。マウスのホイールは1目盛りを1段以上にする。
    func wheelSteps(for event: NSEvent, linesPerStep: Int) -> Int {
        if event.hasPreciseScrollingDeltas {
            let step = cellHeight * CGFloat(linesPerStep)
            guard step > 0 else { return 0 }
            wheelRemainder += event.scrollingDeltaY
            let steps = Int(wheelRemainder / step)
            wheelRemainder -= CGFloat(steps) * step
            return steps
        }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return 0 }
        let size = max(1, Int(abs(delta).rounded()))
        return delta > 0 ? size : -size
    }

    private var cellHeight: CGFloat { terminal.rows > 0 ? bounds.height / CGFloat(terminal.rows) : 0 }

    private func cellPosition(for event: NSEvent) -> (col: Int, row: Int) {
        let point = convert(event.locationInWindow, from: nil)
        let width = terminal.cols > 0 ? bounds.width / CGFloat(terminal.cols) : 1
        let col = Int(point.x / max(width, 1))
        let row = Int((bounds.height - point.y) / max(cellHeight, 1))
        return (min(max(col, 0), max(terminal.cols - 1, 0)), min(max(row, 0), max(terminal.rows - 1, 0)))
    }

    /// 上へ戻して読んでいる間に出力が届いても、表示を下まで引き戻さない（Terminal.app と同じ）。
    /// SwiftTerm 1.11 は1行増えるたびに表示を末尾へ戻す（そのための `userScrolling` が使われていない）ので、
    /// 届く前にいちばん上に見えていた行を覚えておき、届いたあとにその行が上に来るように戻す。
    /// 何かを打てば、SwiftTerm がカーソルの見える位置まで戻す。
    func feedKeepingScrollPosition(_ bytes: ArraySlice<UInt8>) {
        let buffer = terminal.buffer
        let scrolledBack = !terminal.isCurrentBufferAlternate && canScroll && scrollPosition < 1
        let topLine = scrolledBack ? terminal.getLine(row: 0) : nil
        let oldTop = buffer.yDisp
        feed(byteArray: bytes)
        guard let topLine, terminal.buffer === buffer else { return }
        let bottom = buffer.yDisp
        guard bottom != oldTop else { return }
        // 覚えた行を探す（スクロールバックが一杯なら、古い行が捨てられた分だけ上にずれている）
        var target = 0
        var row = min(oldTop, bottom)
        while row >= 0 {
            buffer.yDisp = row
            if terminal.getLine(row: 0) === topLine { target = row; break }
            row -= 1
        }
        buffer.yDisp = bottom
        if target < bottom { scrollUp(lines: bottom - target) }
    }

    /// キーでのスクロール: ⌘↑ ⌘↓、⇧PageUp ⇧PageDown で1画面ずつ。
    /// 代替画面（Claude Code の全画面表示など）では PageUp/PageDown としてプログラムに送り、プログラムにスクロールさせる。
    func handlePageScrollKey(_ event: NSEvent) -> Bool {
        guard !hasMarkedText(), let up = Self.pageScrollDirection(for: event) else { return false }
        if up { pageUp() } else { pageDown() }
        return true
    }

    /// ⌘↑ ⇧PageUp なら true（上へ）、⌘↓ ⇧PageDown なら false、それ以外は nil。
    static func pageScrollDirection(for event: NSEvent) -> Bool? {
        guard let key = event.charactersIgnoringModifiers?.unicodeScalars.first.map({ Int($0.value) }) else { return nil }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (key, mods) {
        case (NSUpArrowFunctionKey, [.command]), (NSPageUpFunctionKey, [.shift]): return true
        case (NSDownArrowFunctionKey, [.command]), (NSPageDownFunctionKey, [.shift]): return false
        default: return nil
        }
    }

    // MARK: 描き直し

    /// 描き直しはいつもビュー全体にする。SwiftTerm 1.11 は変わった行だけを描き直すよう頼むが、
    /// 少しでも上へスクロールしていると、頼む範囲が実際の行とずれ、書き換わった行が古いまま残る
    /// （新しい字と古い字が混ざって見える。SwiftTerm 1.13 以降で修正）。Claude Code は変わったマスだけを
    /// 書き換えるので、このずれが崩れとして見えやすい。端末の画面は小さく、全体を描いても十分速い。
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        lastInvalidatedRect = bounds
        super.setNeedsDisplay(bounds)
    }

    /// 最後に描き直しを頼んだ範囲（テスト用）。
    private(set) var lastInvalidatedRect: NSRect = .zero

    /// 表示が崩れたときの描き直し。変換中の表示を消し、ビュー全体を描き直し、動いているプログラム
    /// （Claude Code など）にも描き直させる。端末の大きさを一瞬変えて戻すと、大きさが変わったと
    /// 知らせ（SIGWINCH）を受けたプログラムが画面を描き直す。
    func redrawEverything() {
        if markedText != nil {
            inputContext?.discardMarkedText()
            markedText = nil
            updateMarkedOverlay()
        }
        needsDisplay = true
        guard process.running, process.childfd >= 0 else { return }
        var size = getWindowSize()
        guard size.ws_row > 1 else { return }
        var smaller = size
        smaller.ws_row -= 1
        _ = ioctl(process.childfd, TIOCSWINSZ, &smaller)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.process.running else { return }
            size = self.getWindowSize()
            _ = ioctl(self.process.childfd, TIOCSWINSZ, &size)
            self.needsDisplay = true
        }
    }

    // MARK: 日本語入力（NSTextInputClient）

    /// 組み込みの日本語入力（SKK）。ターミナルではまずコマンドを打つので、英数字で始める。
    private(set) lazy var skk = SKKInput(view: self, initialMode: .latin)

    private(set) var markedText: NSAttributedString?
    private var markedSelection = NSRange(location: 0, length: 0)
    private var markedOverlay: MarkedTextOverlay?
    /// 変換中の文字を出している場所。プログラムが画面を書き換えている途中のカーソルに付いて動かないよう、覚えておく。
    private var markedAnchor: NSRect?

    /// 日本語入力から見た文書は、変換中の文字だけでできている（確定した字はプログラムのもので、もう直せない）。
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text: NSAttributedString
        switch string {
        case let attributed as NSAttributedString: text = attributed
        case let plain as String: text = NSAttributedString(string: plain)
        default: text = NSAttributedString()
        }
        var result = text
        var selection = selectedRange
        // 変換中の文字の一部だけを差し替えるよう頼まれることがある
        if let markedText, replacementRange.location != NSNotFound, replacementRange.upperBound <= markedText.length {
            let whole = NSMutableAttributedString(attributedString: markedText)
            whole.replaceCharacters(in: replacementRange, with: text)
            result = whole
            if selection.location != NSNotFound { selection.location += replacementRange.location }
        }
        markedText = result.length > 0 ? result : nil
        markedSelection = selection.location == NSNotFound ? NSRange(location: result.length, length: 0) : selection
        updateMarkedOverlay()
    }

    /// 入力先が離れたとき、変換中のものを見えているとおりに確定する。
    func finishComposition() {
        skk.finish()
        guard let markedText else { return }
        inputContext?.discardMarkedText()
        insertText(markedText.string, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    override func unmarkText() {
        // 変換が外から打ち切られたとき、打ったものを失わないよう確定する
        if skk.isComposing { skk.finish() }
        markedText = nil
        updateMarkedOverlay()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // 確定した文字を送る。変換中の表示は消す
        markedText = nil
        updateMarkedOverlay()
        let text = (string as? NSAttributedString)?.string ?? string
        super.insertText(text, replacementRange: replacementRange)
    }

    override func hasMarkedText() -> Bool { markedText != nil }

    override func markedRange() -> NSRange {
        guard let markedText else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: 0, length: markedText.length)
    }

    override func selectedRange() -> NSRange {
        // SwiftTerm は画面の中の位置を返すが、変換を始めると 0 からの位置に変わり、日本語入力から見て話が合わない
        markedText != nil ? markedSelection : NSRange(location: 0, length: 0)
    }

    override func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let markedText, range.location != NSNotFound else { return nil }
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: markedText.length))
        guard clipped.length > 0 else { return nil }
        actualRange?.pointee = clipped
        return markedText.attributedSubstring(from: clipped)
    }

    override func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .backgroundColor]
    }

    /// 変換中の文字を表示している欄（テスト用）。
    var markedTextLabel: MarkedTextOverlay? { markedOverlay }

    /// 候補の一覧を出す場所。変換している文節のところ。
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard markedText != nil, let markedOverlay, let window, range.location != NSNotFound else {
            return super.firstRect(forCharacterRange: range, actualRange: actualRange)
        }
        actualRange?.pointee = range
        return window.convertToScreen(markedOverlay.convert(markedOverlay.rect(for: range), to: nil))
    }

    /// カーソルの位置（このビューの座標）。SwiftTerm の firstRect は画面の座標で返す。
    private var caretRect: NSRect {
        guard let window else { return .zero }
        let onScreen = super.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)
        guard onScreen != .zero else { return .zero }
        return convert(window.convertFromScreen(onScreen), from: nil)
    }

    private var followGeneration = 0

    /// 確定した字をプログラムが表示してカーソルが動いたら、変換中の文字もそこへ動かす。
    /// 出力が続いている間はカーソルがあちこちへ動くので、落ち着いてから動かす。
    private func followCaretWithMarkedText() {
        guard markedText != nil else { return }
        followGeneration += 1
        let generation = followGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, generation == self.followGeneration, self.markedText != nil else { return }
            self.markedAnchor = self.caretRect
            self.updateMarkedOverlay()
        }
    }

    private func updateMarkedOverlay() {
        guard let markedText else {
            markedOverlay?.removeFromSuperview()
            markedOverlay = nil
            markedAnchor = nil
            return
        }
        let anchor = markedAnchor ?? caretRect
        markedAnchor = anchor
        let overlay = markedOverlay ?? MarkedTextOverlay(frame: .zero)
        markedOverlay = overlay
        // カーソルのビューは後から加わることがあるので、いつもいちばん上に置く
        if subviews.last !== overlay { addSubview(overlay) }
        // ターミナルのフォントは字の幅を半角に固定しているので、ふつうの幅のフォントで描く
        overlay.show(markedText, selection: markedSelection, font: NSFont(name: font.fontName, size: font.pointSize) ?? font,
                     color: nativeForegroundColor, background: nativeBackgroundColor, caretColor: caretColor,
                     at: anchor, in: bounds)
    }
}
