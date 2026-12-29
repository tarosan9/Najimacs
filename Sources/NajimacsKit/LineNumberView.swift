import AppKit

/// 各行の先頭の位置。行番号を画面の位置から引くために使う。モードラインと同じく LF だけを行の区切りとする。
struct LineIndex: Equatable {
    private(set) var starts: [Int]

    init(_ string: String) {
        let text = string as NSString
        let length = text.length
        starts = [0]
        var buffer = [unichar](repeating: 0, count: min(length, 65_536))
        var location = 0
        while location < length {
            let count = min(buffer.count, length - location)
            text.getCharacters(&buffer, range: NSRange(location: location, length: count))
            for offset in 0..<count where buffer[offset] == 0x0A { starts.append(location + offset + 1) }
            location += count
        }
    }

    var count: Int { starts.count }

    /// 位置を含む行の番号（0から）。
    func line(at location: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= location { low = middle } else { high = middle }
        }
        return low
    }
}

/// 本文の左に出す行番号。折り返した行は最初の表示行にだけ番号を付け、たたんで隠れている行の番号は飛ばす。
/// NSRulerView は本文の下にもぐり込む形で置かれ、折り返しの幅やスクロール位置の計算がずれるので、横に並べる。
final class LineNumberView: NSView {
    private weak var textView: EmacsTextView?
    private var cachedIndex: LineIndex?
    private var widthConstraint: NSLayoutConstraint!
    var width: CGFloat { widthConstraint.constant }

    var background = NSColor.textBackgroundColor { didSet { if background != oldValue { needsDisplay = true } } }
    var numberColor = NSColor.secondaryLabelColor { didSet { if numberColor != oldValue { needsDisplay = true } } }
    var currentNumberColor = NSColor.labelColor { didSet { if currentNumberColor != oldValue { needsDisplay = true } } }

    init(textView: EmacsTextView) {
        self.textView = textView
        super.init(frame: .zero)
        clipsToBounds = true
        widthConstraint = widthAnchor.constraint(equalToConstant: 0)
        widthConstraint.isActive = true
        updateWidth()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private var lineIndex: LineIndex {
        if let cachedIndex { return cachedIndex }
        let index = LineIndex(textView?.string ?? "")
        cachedIndex = index
        return index
    }

    private var numberFont: NSFont {
        .monospacedDigitSystemFont(ofSize: max(9, (EditorSettings.font.pointSize * 0.8).rounded()), weight: .regular)
    }

    /// 本文が変わったとき。数え直しは次に描くときにまとめて行う。
    func textDidChange() { cachedIndex = nil }

    /// 桁数に合わせて幅を決め直し、描き直す。増えるたびに本文が動かないよう、3桁分は空けておく。
    func refresh() {
        updateWidth()
        needsDisplay = true
    }

    private func updateWidth() {
        guard !isHidden else {
            widthConstraint.constant = 0
            return
        }
        let digits = max(3, String(lineIndex.count).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
        let width = (digitWidth * CGFloat(digits)).rounded(.up) + 14
        if width != widthConstraint.constant { widthConstraint.constant = width }
    }

    struct Label: Equatable {
        /// 1から数えた行番号
        var number: Int
        /// 字の並ぶ線の高さ（テキストビューの座標）
        var baseline: CGFloat
        var isCurrent: Bool
    }

    /// 見えている範囲（テキストビューの座標）に出す番号。
    func labels(in visible: NSRect) -> [Label] {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return [] }
        let index = lineIndex
        let length = (textView.string as NSString).length
        let origin = textView.textContainerOrigin
        let current = index.line(at: min(textView.point, length))
        var result: [Label] = []

        if length > 0 {
            // 字下げした行や空行も漏れないよう、幅いっぱいで探す
            let area = NSRect(x: 0, y: visible.minY - origin.y, width: textView.bounds.width, height: visible.height)
            let glyphs = layoutManager.glyphRange(forBoundingRect: area, in: container)
            let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var line = index.line(at: characters.location)
            while line < index.count, index.starts[line] < length, index.starts[line] <= NSMaxRange(characters) {
                let start = index.starts[line]
                if let hidden = textView.outline?.hiddenRange(containing: start) {
                    line = max(line + 1, index.line(at: NSMaxRange(hidden)) + 1)
                    continue
                }
                let glyph = layoutManager.glyphIndexForCharacter(at: start)
                let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                // 空行の改行には字の並ぶ線がないので、フォントから求める
                let isEmpty = (textView.string as NSString).character(at: start) == 0x0A
                let offset = isEmpty ? layoutManager.defaultBaselineOffset(for: EditorSettings.font)
                                     : layoutManager.location(forGlyphAt: glyph).y
                result.append(Label(number: line + 1,
                                    baseline: rect.minY + offset + origin.y,
                                    isCurrent: line == current))
                line += 1
            }
        }
        // 空の文書と、最後の改行の後ろの行には字がない
        let extra = layoutManager.extraLineFragmentRect
        if extra.height > 0, index.starts[index.count - 1] == length {
            let baseline = extra.minY + layoutManager.defaultBaselineOffset(for: EditorSettings.font) + origin.y
            if baseline >= visible.minY, extra.minY + origin.y <= visible.maxY {
                result.append(Label(number: index.count, baseline: baseline, isCurrent: current == index.count - 1))
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        guard let textView else { return }
        let font = numberFont
        for label in labels(in: textView.visibleRect) {
            let text = "\(label.number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: label.isCurrent ? currentNumberColor : numberColor,
            ]
            let baseline = convert(NSPoint(x: 0, y: label.baseline), from: textView).y
            let width = text.size(withAttributes: attributes).width
            text.draw(at: NSPoint(x: bounds.width - width - 6, y: baseline - font.ascender), withAttributes: attributes)
        }
    }
}
