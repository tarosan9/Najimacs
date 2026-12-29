import AppKit

/// エコーエリアの入力欄を使う処理（検索と、文字列の入力）。
@MainActor
protocol EchoFieldHandler: AnyObject {
    func handleKey(_ event: NSEvent) -> Bool
    func fieldDidChange(_ text: String)
}

/// エコーエリアの入力欄。日本語はここでIMEを通して入力する。
final class IsearchField: NSTextView {
    weak var controller: EchoFieldHandler?
    private(set) lazy var skk = SKKInput(view: self)

    override func keyDown(with event: NSEvent) {
        if skk.handle(event) { return }
        if hasMarkedText() || controller?.handleKey(event) != true {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window?.firstResponder === self {
            if event.modifierFlags.contains(.command) {
                skk.finish()
            } else if event.modifierFlags.contains(.control), skk.handle(event) {
                return true
            }
        }
        if event.type == .keyDown, window?.firstResponder === self, !hasMarkedText(),
           event.modifierFlags.contains(.control), controller?.handleKey(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func resignFirstResponder() -> Bool {
        skk.finish()
        return super.resignFirstResponder()
    }

    override func unmarkText() {
        if skk.isComposing { skk.finish() }
        super.unmarkText()
    }

    override func mouseDown(with event: NSEvent) {
        skk.finish()
        super.mouseDown(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        // 変換中は確定するまで検索しない
        if !hasMarkedText() { controller?.fieldDidChange(string) }
    }
}

@MainActor
final class IsearchController: EchoFieldHandler {
    private let editor: EmacsTextView
    private let field: IsearchField
    private let prompt: NSTextField
    private var search: IncrementalSearch?

    var isActive: Bool { search != nil }

    init(editor: EmacsTextView, field: IsearchField, prompt: NSTextField) {
        self.editor = editor
        self.field = field
        self.prompt = prompt
        field.controller = self
    }

    func begin(forward: Bool) {
        let search = IncrementalSearch(text: editor.string as NSString, origin: editor.point, forward: forward)
        self.search = search
        field.controller = self
        field.isHidden = false
        field.string = ""
        field.window?.makeFirstResponder(field)
        refresh()
    }

    /// 処理したらtrue。普通の文字はfalseを返し、検索語欄に入力させる。
    func handleKey(_ event: NSEvent) -> Bool {
        guard let search, let stroke = KeyStroke(event: event) else { return false }
        switch stroke.name {
        case "C-s":
            search.repeatSearch(forward: true)
            refresh()
        case "C-r":
            search.repeatSearch(forward: false)
            refresh()
        case "C-g":
            switch search.abort() {
            case .stillSearching: refresh()
            case .aborted: finish(returnToOrigin: true)
            }
        case "RET", "C-m", "ESC":
            finish(returnToOrigin: false)
        case "DEL", "C-h":
            if !search.undoStep() { NSSound.beep() }
            refresh()
        case "C-w":
            yankWord()
        case "C-y":
            if let text = SharedKillRing.shared.yankText() { search.setNeedle(search.state.needle + text) }
            refresh()
        default:
            let isNavigation = ["left", "right", "up", "down", "TAB"].contains(stroke.key)
            guard stroke.ctrl || stroke.meta || isNavigation else { return false }
            // 検索に関係ないコマンドは、検索を確定してからエディタで実行する
            finish(returnToOrigin: false)
            editor.keyDown(with: event)
        }
        return true
    }

    func fieldDidChange(_ text: String) {
        guard let search else { return }
        search.setNeedle(text)
        refresh()
    }

    func endIfActive() {
        if isActive { finish(returnToOrigin: false) }
    }

    /// スクロールで見えてきた範囲の強調表示を更新する。
    func refreshHighlights() {
        if isActive { highlightVisibleMatches() }
    }

    private func yankWord() {
        guard let search else { return }
        let start = search.cursor
        let end = editor.wordEnd(from: start)
        guard end > start else { return }
        let word = (editor.string as NSString).substring(with: NSRange(location: start, length: end - start))
        search.setNeedle(search.state.needle + word.lowercased())
        refresh()
    }

    private func finish(returnToOrigin: Bool) {
        guard let search else { return }
        self.search = nil
        if !search.state.needle.isEmpty { IncrementalSearch.lastNeedle = search.state.needle }
        clearHighlights()
        field.string = ""
        field.isHidden = true
        prompt.stringValue = ""
        prompt.textColor = .labelColor
        field.window?.makeFirstResponder(editor)
        if returnToOrigin {
            editor.movePoint(to: search.origin)
            prompt.stringValue = "Quit"
        } else if search.cursor != search.origin, !editor.markActive {
            let location = search.cursor
            editor.setMark(at: search.origin, activate: false)
            editor.movePoint(to: location)
            prompt.stringValue = "Mark saved where search started"
        }
        editor.scrollRangeToVisible(NSRange(location: editor.point, length: 0))
    }

    private func refresh() {
        guard let search else { return }
        let state = search.state
        prompt.stringValue = search.prompt
        prompt.textColor = state.failing ? .systemRed : .labelColor
        if field.string != state.needle { field.string = state.needle }
        field.setSelectedRange(NSRange(location: (state.needle as NSString).length, length: 0))
        editor.movePoint(to: search.cursor)
        editor.scrollRangeToVisible(state.match ?? NSRange(location: search.cursor, length: 0))
        highlightVisibleMatches()
    }

    private func highlightVisibleMatches() {
        guard let search, let layoutManager = editor.layoutManager,
              let container = editor.textContainer else { return }
        clearHighlights()
        let glyphs = layoutManager.glyphRange(forBoundingRect: editor.visibleRect, in: container)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        for match in search.matches(in: visible) {
            layoutManager.addTemporaryAttributes(
                [.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.45)],
                forCharacterRange: match)
        }
        if let current = search.state.match {
            layoutManager.addTemporaryAttributes(
                [.backgroundColor: NSColor.systemOrange, .foregroundColor: NSColor.black],
                forCharacterRange: current)
        }
    }

    private func clearHighlights() {
        guard let layoutManager = editor.layoutManager else { return }
        let whole = NSRange(location: 0, length: (editor.string as NSString).length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
    }
}
