import AppKit

/// ターミナルのカーソルの位置に重ねて、変換中の文字を見せる。
///
/// 行の右端まで来たら次の行の左端へ折り返す。文字のあるところだけを塗るので、左にあるプロンプトなどは隠れない。
final class MarkedTextOverlay: NSView {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer()
    private var background = NSColor.textBackgroundColor
    private var caretColor = NSColor.textColor
    /// 変換中の文字の中のカーソル。文節を選んでいるときは nil。
    private(set) var insertionIndex: Int?

    var stringValue: String { storage.string }

    override init(frame: NSRect) {
        super.init(frame: frame)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    /// クリックやスクロールは下のターミナルに任せる。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `caret` はターミナルのカーソル（親ビューの座標、上が大きい y）。
    func show(_ marked: NSAttributedString, selection: NSRange, font: NSFont, color: NSColor, background: NSColor,
              caretColor: NSColor, at caret: NSRect, in bounds: NSRect) {
        self.background = background
        self.caretColor = caretColor
        let full = NSRange(location: 0, length: marked.length)
        let selected = NSIntersectionRange(selection, full)
        insertionIndex = selection.length == 0 && selection.location <= full.length ? selection.location : nil

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.minimumLineHeight = caret.height
        paragraph.maximumLineHeight = caret.height
        // 右端に1字も入らなければ、次の行から始める
        let startsOnNextLine = caret.minX + font.pointSize > bounds.width
        paragraph.firstLineHeadIndent = startsOnNextLine ? 0 : max(0, caret.minX)
        let text = NSMutableAttributedString(string: marked.string, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        // どの文節を変換しているかは、日本語入力が付けた下線の太さで分かる
        marked.enumerateAttribute(.underlineStyle, in: full) { value, range, _ in
            if let value = value as? Int, value != 0 { text.addAttribute(.underlineStyle, value: value, range: range) }
        }
        if selected.length > 0 {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: selected)
        }
        container.size = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
        storage.setAttributedString(text)
        layout.ensureLayout(for: container)
        let height = max(caret.height, ceil(layout.usedRect(for: container).height))
        let top = startsOnNextLine ? caret.minY : caret.maxY
        // 下にはみ出すときは、打っている末尾が見えるように上へずらす
        frame = NSRect(x: 0, y: max(0, top - height), width: bounds.width, height: height)
        needsDisplay = true
    }

    /// 文字の範囲の場所（このビューの座標）。長さ0なら、その位置のカーソル。
    func rect(for range: NSRange) -> NSRect {
        let length = storage.length
        guard length > 0 else { return .zero }
        let start = min(max(0, range.location), length)
        let index = min(start, length - 1)
        let count = max(1, min(range.length, length - index))
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: index, length: count), actualCharacterRange: nil)
        var line = NSRange()
        _ = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
        // 複数行にわたるときは最初の行だけ
        var rect = layout.boundingRect(forGlyphRange: NSIntersectionRange(glyphs, line), in: container)
        if start == length { rect.origin.x = rect.maxX }
        if range.length == 0 || start == length { rect.size.width = 0 }
        return rect
    }

    override func draw(_ dirtyRect: NSRect) {
        let glyphs = layout.glyphRange(for: container)
        background.setFill()
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, line, _ in
            var filled = self.layout.boundingRect(forGlyphRange: line, in: self.container)
            filled.origin.y = used.minY
            filled.size.height = used.height
            filled.fill()
        }
        layout.drawGlyphs(forGlyphRange: glyphs, at: .zero)
        if let insertionIndex {
            var caret = rect(for: NSRange(location: insertionIndex, length: 0))
            caret.origin.x = min(caret.minX, bounds.width - 2)
            caret.size.width = 2
            caretColor.setFill()
            caret.fill()
        }
    }
}
