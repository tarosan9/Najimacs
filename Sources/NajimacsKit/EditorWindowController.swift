import AppKit

/// ターミナルを出す場所。
enum TerminalPosition: String, CaseIterable {
    case bottom, right, left

    var label: String {
        switch self {
        case .bottom: "下"
        case .right: "右"
        case .left: "左"
        }
    }

    /// 本文と左右に並べるか。
    var isBeside: Bool { self != .bottom }
}

enum EditorSettings {
    private static let fontNameKey = "fontName"
    private static let fontSizeKey = "fontSize"
    private static let wrapsLinesKey = "wrapsLines"
    static let fontDidChange = Notification.Name("NajimacsFontDidChange")

    static var font: NSFont {
        get {
            let defaults = UserDefaults.standard
            let size = defaults.double(forKey: fontSizeKey)
            if let name = defaults.string(forKey: fontNameKey), size > 0,
               let font = NSFont(name: name, size: size) {
                return font
            }
            return .monospacedSystemFont(ofSize: 14, weight: .regular)
        }
        set {
            UserDefaults.standard.set(newValue.fontName, forKey: fontNameKey)
            UserDefaults.standard.set(newValue.pointSize, forKey: fontSizeKey)
            NotificationCenter.default.post(name: fontDidChange, object: nil)
        }
    }

    static var wrapsLines: Bool {
        get { UserDefaults.standard.object(forKey: wrapsLinesKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: wrapsLinesKey)
            NotificationCenter.default.post(name: wrapsLinesDidChange, object: nil)
        }
    }

    static let wrapsLinesDidChange = Notification.Name("NajimacsWrapsLinesDidChange")
    static let autoIndentDidChange = Notification.Name("NajimacsAutoIndentDidChange")

    private static let newFileEncodingKey = "newFileEncoding"
    private static let newFileLineEndingKey = "newFileLineEnding"
    private static let newFileTabBarKey = "newFileShowsTabBar"

    /// 新しい文書の文字コードと改行コード。初期値は UTF-8 と LF。
    static var newFileFormat: TextFormat {
        get {
            let defaults = UserDefaults.standard
            return TextFormat(
                encoding: defaults.string(forKey: newFileEncodingKey).flatMap(TextEncoding.init) ?? .utf8,
                lineEnding: defaults.string(forKey: newFileLineEndingKey).flatMap(LineEnding.init) ?? .lf)
        }
        set {
            UserDefaults.standard.set(newValue.encoding.rawValue, forKey: newFileEncodingKey)
            UserDefaults.standard.set(newValue.lineEnding.rawValue, forKey: newFileLineEndingKey)
        }
    }

    /// 新しい文書のウインドウに、タブが1つでもタブバーを出すか。
    /// 決めるまでは、これまでに「表示」メニューで選んだとおり（選んだことがなければ出さない）。
    static var newFileShowsTabBar: Bool {
        get { UserDefaults.standard.object(forKey: newFileTabBarKey) as? Bool ?? rememberedTabBar.values.contains { $0 as? Bool == true } }
        set { UserDefaults.standard.set(newValue, forKey: newFileTabBarKey) }
    }

    /// 「表示」メニューの「タブバーを表示」について、AppKit が覚えている値。次に開くウインドウがこれに従う。
    static var rememberedTabBar: [String: Any] {
        UserDefaults.standard.dictionaryRepresentation().filter {
            $0.key.hasPrefix("NSWindowTabbing") && $0.key.contains("EditorWindowController")
        }
    }

    private static let opensFilesInTabsKey = "opensFilesInTabs"

    /// ファイルを開くとき、手前のウインドウのタブにするか。初期値はしない（Mac の設定「書類をタブで開く」に従う）。
    static var opensFilesInTabs: Bool {
        get { UserDefaults.standard.bool(forKey: opensFilesInTabsKey) }
        set { UserDefaults.standard.set(newValue, forKey: opensFilesInTabsKey) }
    }

    private static let autoIndentKey = "autoIndent"
    private static let windowFrameKey = "editorWindowFrame"
    private static let remoteImagesKey = "previewLoadsRemoteImages"
    static let previewSettingsDidChange = Notification.Name("NajimacsPreviewSettingsDidChange")

    /// Markdownプレビューで http(s) の画像を読み込むか。初期値は読み込まない。
    static var previewLoadsRemoteImages: Bool {
        get { UserDefaults.standard.bool(forKey: remoteImagesKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: remoteImagesKey)
            NotificationCenter.default.post(name: previewSettingsDidChange, object: nil)
        }
    }

    /// 最後に動かしたり大きさを変えたりしたウインドウの枠（NSWindow.frameDescriptor の形式）。
    static var windowFrame: String? {
        get { UserDefaults.standard.string(forKey: windowFrameKey) }
        set { UserDefaults.standard.set(newValue, forKey: windowFrameKey) }
    }

    static var autoIndent: Bool {
        get { UserDefaults.standard.object(forKey: autoIndentKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: autoIndentKey)
            NotificationCenter.default.post(name: autoIndentDidChange, object: nil)
        }
    }

    private static let lineNumbersKey = "showsLineNumbers"
    static let lineNumbersDidChange = Notification.Name("NajimacsLineNumbersDidChange")

    /// 本文の左に行番号を出すか。初期値は出さない。
    static var showsLineNumbers: Bool {
        get { UserDefaults.standard.bool(forKey: lineNumbersKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: lineNumbersKey)
            NotificationCenter.default.post(name: lineNumbersDidChange, object: nil)
        }
    }

    private static let startFolderKey = "startFolder"
    private static let lastFolderKey = "lastFolder"

    /// 「開く」と新しい文書の「保存」を、いつも始めるフォルダ。nil なら前回使ったフォルダから始める。
    static var startFolder: URL? {
        get { folder(forKey: startFolderKey) }
        set { UserDefaults.standard.set(newValue?.path, forKey: startFolderKey) }
    }

    /// 最後にファイルを開いたか保存したフォルダ。
    static var lastFolder: URL? {
        get { folder(forKey: lastFolderKey) }
        set { UserDefaults.standard.set(newValue?.path, forKey: lastFolderKey) }
    }

    private static func folder(forKey key: String) -> URL? {
        UserDefaults.standard.string(forKey: key).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private static let skkKey = "skkEnabled"
    static let skkDidChange = Notification.Name("NajimacsSKKDidChange")

    /// 組み込みの日本語入力（SKK）を使うか。初期値は使わない。
    static var skkEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: skkKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: skkKey)
            NotificationCenter.default.post(name: skkDidChange, object: nil)
        }
    }

    private static let terminalPositionKey = "terminalPosition"
    static let terminalPositionDidChange = Notification.Name("NajimacsTerminalPositionDidChange")

    /// ターミナルを本文の下、右、左のどこに出すか。初期値は下。
    static var terminalPosition: TerminalPosition {
        get { UserDefaults.standard.string(forKey: terminalPositionKey).flatMap(TerminalPosition.init) ?? .bottom }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: terminalPositionKey)
            NotificationCenter.default.post(name: terminalPositionDidChange, object: nil)
        }
    }

    private static let writingToolsKey = "writingToolsEnabled"
    static let writingToolsDidChange = Notification.Name("NajimacsWritingToolsDidChange")

    /// Apple Intelligenceの作文ツール（校正、書き直し、要約など）を使うか。初期値は使う。
    /// Apple Intelligenceが使えないMacでは、オンにしても何も表示されない。
    static var writingToolsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: writingToolsKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: writingToolsKey)
            NotificationCenter.default.post(name: writingToolsDidChange, object: nil)
        }
    }
}

/// 本文、モードライン、エコーエリアを縦に並べたウインドウ。
public final class EditorWindowController: NSWindowController, NSTextViewDelegate, NSMenuItemValidation, EmacsTextViewHost, ClaudeTerminalPaneHost, EditorBuffer {
    public let textView: EmacsTextView
    /// 本文（とプレビュー）を左右に並べる分割。
    private let splitView = NSSplitView()
    /// 本文とターミナルを並べる分割。ターミナルは下、右、左のどれか（EditorSettings.terminalPosition）。
    private let outerSplitView = NSSplitView()
    private let scrollView = NSScrollView()
    /// 行番号と本文を左右に並べたもの。
    private let editorPane = NSView()
    private(set) var lineNumberView: LineNumberView!
    private var lineNumberUpdatePending = false
    private var preview: MarkdownPreview?
    private(set) var terminalPane: ClaudeTerminalPane?
    private var appliedTheme: EditorTheme?
    private var highlightUpdatePending = false
    private let modeLine = NSTextField(labelWithString: "")
    private let echoLabel = NSTextField(labelWithString: "")
    private let isearchField: IsearchField
    private var isearch: IsearchController!
    private var prompt: PromptController!
    private var modeLineUpdatePending = false
    private var firstResponderObservation: NSKeyValueObservation?

    init(storage: NSTextStorage) {
        let layoutManager = EditorLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        textView = EmacsTextView(frame: .zero, textContainer: container)
        isearchField = IsearchField(frame: .zero)
        textView.outline = OutlineState(textView: textView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.minSize = NSSize(width: 320, height: 200)
        window.tabbingMode = .automatic
        super.init(window: window)

        // 位置は自前で決める。標準の重ね表示は原点(0,0)から始まり、画面の左下に開いてしまう
        shouldCascadeWindows = false
        configureTextView()
        layOut(in: window)
        isearch = IsearchController(editor: textView, field: isearchField, prompt: echoLabel)
        prompt = PromptController(editor: textView, field: isearchField, label: echoLabel)
        applyLineWrapping()
        applyLineNumbers()
        window.initialFirstResponder = textView
        applyTheme()
        placeWindow(window)

        NotificationCenter.default.addObserver(
            self, selector: #selector(fontDidChange), name: EditorSettings.fontDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeDidChange), name: EditorSettings.themeDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(previewSettingsDidChange), name: EditorSettings.previewSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(writingToolsSettingDidChange), name: EditorSettings.writingToolsDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(lineNumbersSettingDidChange), name: EditorSettings.lineNumbersDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(wrapsLinesSettingDidChange), name: EditorSettings.wrapsLinesDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(autoIndentSettingDidChange), name: EditorSettings.autoIndentDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(storageDidChange), name: NSTextStorage.didProcessEditingNotification, object: storage)
        NotificationCenter.default.addObserver(
            self, selector: #selector(skkSettingDidChange), name: EditorSettings.skkDidChange, object: nil)
        // メニューから保存などを選ぶ前に、変換中のものを確定する
        NotificationCenter.default.addObserver(
            self, selector: #selector(finishSKK), name: NSMenu.didBeginTrackingNotification, object: nil)
        textView.skk.modeDidChange = { [weak self] in self?.scheduleModeLineUpdate() }
        if EditorSettings.skkEnabled { SKKLibrary.shared.prepare() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(terminalPositionSettingDidChange),
            name: EditorSettings.terminalPositionDidChange, object: nil)
        // 折り返しや見出しの開閉で行の位置が変わったときも、番号を描き直す
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(textViewFrameDidChange), name: NSView.frameDidChangeNotification, object: textView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollPositionDidChange), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowFrameDidChange), name: name, object: window)
        }
        // 入力先が本文とターミナルの間で移ったら、明るくする側を変える
        firstResponderObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.updatePaneShades() }
            } else {
                DispatchQueue.main.async { self?.updatePaneShades() }
            }
        }
    }

    // MARK: タブ

    /// タブバーの「＋」。このウインドウに新しい文書のタブを足す。
    public override func newWindowForTab(_ sender: Any?) {
        Document.openNew(asTab: true, beside: window)
    }

    /// タブが1つだけのときに、タブバーを出すか隠すか。
    func setTabBarVisible(_ visible: Bool) {
        guard let window, (window.tabbedWindows?.count ?? 1) <= 1,
              (window.tabGroup?.isTabBarVisible ?? false) != visible else { return }
        // AppKit は最後の状態を覚えて、次に開くファイルにも使う。ここで変えるのは
        // このウインドウだけにしたいので、覚えている値を元に戻す
        let remembered = EditorSettings.rememberedTabBar
        window.toggleTabBar(nil)
        for key in EditorSettings.rememberedTabBar.keys where remembered[key] == nil {
            UserDefaults.standard.removeObject(forKey: key)
        }
        for (key, value) in remembered { UserDefaults.standard.set(value, forKey: key) }
    }

    // MARK: ウインドウの位置

    /// 最後に動かしたウインドウの位置と大きさで開く。ほかに開いているウインドウがあれば少しずらす。
    private func placeWindow(_ window: NSWindow) {
        if let saved = EditorSettings.windowFrame {
            window.setFrame(from: saved)
        } else {
            window.center()
        }
        let others = NSApp.orderedWindows.filter {
            $0 !== window && $0.isVisible && $0.windowController is EditorWindowController
        }
        if let front = others.first {
            let topLeft = NSPoint(x: front.frame.minX, y: front.frame.maxY)
            window.cascadeTopLeft(from: window.cascadeTopLeft(from: topLeft))
        }
        keepOnScreen(window)
    }

    /// ディスプレイを外したときなど、保存した位置が画面の外になっていたら画面内に戻す。
    private func keepOnScreen(_ window: NSWindow) {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.visibleFrame.intersects(window.frame) }) ?? NSScreen.main ?? screens.first
        else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: false) }
    }

    @objc private func windowFrameDidChange(_ notification: Notification) {
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        EditorSettings.windowFrame = window.frameDescriptor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func configureTextView() {
        let view = textView
        view.host = self
        view.delegate = self
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.usesFontPanel = true
        view.usesFindBar = false
        view.allowsDocumentBackgroundColorChange = false
        view.drawsBackground = true
        view.font = EditorSettings.font
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]

        // エディタなので勝手に書き換える機能はすべて切る
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.inlinePredictionType = .no
        applyWritingTools()
    }

    // MARK: 作文ツール（Apple Intelligence）

    /// 作文ツールは本人が呼び出したときだけ働き、勝手には書き換えない。
    /// 結果はプレーンテキストに限り、書式や表を差し込ませない。
    private func applyWritingTools() {
        guard #available(macOS 15.0, *) else { return }
        textView.writingToolsBehavior = EditorSettings.writingToolsEnabled ? .complete : .none
        textView.allowedWritingToolsResultOptions = [.plainText]
    }

    @objc private func writingToolsSettingDidChange(_ notification: Notification) {
        applyWritingTools()
    }

    @objc func toggleWritingTools(_ sender: Any?) {
        EditorSettings.writingToolsEnabled.toggle()
    }

    @available(macOS 15.0, *)
    public func textViewWritingToolsDidEnd(_ textView: NSTextView) {
        // 作文ツールの表示中は色分けを止めているので、終わったら付け直す
        scheduleHighlightUpdate()
    }

    /// Markdownモードでは、コードは作文ツールに書き換えさせない。
    @available(macOS 15.0, *)
    public func textView(_ textView: NSTextView, writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange) -> [NSValue] {
        guard (document as? Document)?.isMarkdown == true else { return [] }
        return Self.codeRanges(in: textView.string as NSString, within: enclosingRange).map { NSValue(range: $0) }
    }

    /// Markdownのコード（インラインと```のブロック）のうち、指定範囲と重なる部分。
    static func codeRanges(in text: NSString, within enclosingRange: NSRange) -> [NSRange] {
        MarkdownHighlighter.tokens(in: text).compactMap { token in
            guard token.style == .code, let overlap = token.range.intersection(enclosingRange),
                  overlap.length > 0 else { return nil }
            return overlap
        }
    }

    private func layOut(in window: NSWindow) {
        guard let content = window.contentView else { return }

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        outerSplitView.isVertical = false
        outerSplitView.dividerStyle = .thin
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        lineNumberView = LineNumberView(textView: textView)
        textView.outline?.didChangeFolds = { [weak self] in self?.lineNumberView.needsDisplay = true }
        for view in [lineNumberView, scrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            editorPane.addSubview(view)
            view.topAnchor.constraint(equalTo: editorPane.topAnchor).isActive = true
            view.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor).isActive = true
        }
        // 分割で本文がごく狭くなったときや、まだ大きさのないときに、制約がぶつからないようにする
        let trailing = scrollView.trailingAnchor.constraint(equalTo: editorPane.trailingAnchor)
        trailing.priority = .required - 1
        NSLayoutConstraint.activate([
            lineNumberView.leadingAnchor.constraint(equalTo: editorPane.leadingAnchor),
            scrollView.leadingAnchor.constraint(equalTo: lineNumberView.trailingAnchor),
            trailing,
        ])

        let barFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let modeBar = NSView()
        modeBar.wantsLayer = true
        modeBar.layer?.backgroundColor = NSColor.separatorColor.cgColor
        modeLine.font = barFont
        modeLine.lineBreakMode = .byTruncatingTail
        modeLine.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let echoArea = NSView()
        echoLabel.font = barFont
        echoLabel.lineBreakMode = .byTruncatingTail
        echoLabel.setContentHuggingPriority(.required, for: .horizontal)
        isearchField.font = barFont
        isearchField.textColor = .labelColor
        isearchField.insertionPointColor = .labelColor
        isearchField.isRichText = false
        isearchField.allowsUndo = false
        isearchField.drawsBackground = false
        isearchField.textContainerInset = .zero
        isearchField.isAutomaticQuoteSubstitutionEnabled = false
        isearchField.isAutomaticTextReplacementEnabled = false
        isearchField.isHidden = true

        for (view, parent) in [(outerSplitView, content), (modeBar, content), (echoArea, content),
                               (modeLine, modeBar), (echoLabel, echoArea), (isearchField, echoArea)] as [(NSView, NSView)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(view)
        }
        splitView.addArrangedSubview(editorPane)
        outerSplitView.addArrangedSubview(splitView)

        NSLayoutConstraint.activate([
            outerSplitView.topAnchor.constraint(equalTo: content.topAnchor),
            outerSplitView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            outerSplitView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            outerSplitView.bottomAnchor.constraint(equalTo: modeBar.topAnchor),

            modeBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            modeBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            modeBar.heightAnchor.constraint(equalToConstant: 20),
            modeBar.bottomAnchor.constraint(equalTo: echoArea.topAnchor),
            modeLine.leadingAnchor.constraint(equalTo: modeBar.leadingAnchor, constant: 8),
            modeLine.trailingAnchor.constraint(lessThanOrEqualTo: modeBar.trailingAnchor, constant: -8),
            modeLine.centerYAnchor.constraint(equalTo: modeBar.centerYAnchor),

            echoArea.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            echoArea.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            echoArea.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            echoArea.heightAnchor.constraint(equalToConstant: 24),
            echoLabel.leadingAnchor.constraint(equalTo: echoArea.leadingAnchor, constant: 8),
            echoLabel.centerYAnchor.constraint(equalTo: echoArea.centerYAnchor),
            isearchField.leadingAnchor.constraint(equalTo: echoLabel.trailingAnchor, constant: 6),
            isearchField.trailingAnchor.constraint(equalTo: echoArea.trailingAnchor, constant: -8),
            isearchField.centerYAnchor.constraint(equalTo: echoArea.centerYAnchor),
            isearchField.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    public override func windowDidLoad() {
        super.windowDidLoad()
        updateModeLine()
    }

    // MARK: EmacsTextViewHost

    func echo(_ message: String) {
        if !isearch.isActive, !prompt.isActive { echoLabel.stringValue = message }
    }

    func beginIsearch(forward: Bool) { isearch.begin(forward: forward) }

    func endIsearchIfActive() {
        isearch.endIfActive()
        prompt.cancelIfActive()
    }

    func prompt(_ label: String, initial: String, completion: @escaping (String) -> Void) {
        prompt.begin(prompt: label, initial: initial, completion: completion)
    }

    func appearanceDidChange() {
        if EditorSettings.themeChoice == .system { applyTheme() }
    }

    // MARK: モードライン

    public func textViewDidChangeSelection(_ notification: Notification) {
        lineNumberView.needsDisplay = true
        scheduleModeLineUpdate()
    }

    public func textDidChange(_ notification: Notification) {
        scheduleModeLineUpdate()
        scheduleHighlightUpdate()
    }

    func scheduleModeLineUpdate() {
        guard !modeLineUpdatePending else { return }
        modeLineUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            self?.modeLineUpdatePending = false
            self?.updateModeLine()
        }
    }

    func updateModeLine() {
        guard let document = document as? Document else { return }
        let text = textView.string as NSString
        let location = min(textView.point, text.length)
        var line = 1
        var lineStart = 0
        while true {
            let newline = text.range(of: "\n", options: .literal,
                                     range: NSRange(location: lineStart, length: location - lineStart))
            guard newline.location != NSNotFound else { break }
            line += 1
            lineStart = newline.upperBound
        }
        let state = document.isDocumentEdited ? "**" : "--"
        let format = document.format
        let mode = (textView.skk.modeLabel.map { $0 + " " } ?? "") + (textView.isOutlining ? "Outline " : "") + (document.isMarkdown ? "Markdown " : "")
        modeLine.stringValue =
            "\(state)  \(document.displayName ?? "")   L\(line) C\(location - lineStart)   (\(mode)\(format.encoding.label) \(format.lineEnding.label))"
    }

    // MARK: 色分けとプレビュー

    func scheduleHighlightUpdate() {
        guard !highlightUpdatePending else { return }
        highlightUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            self?.highlightUpdatePending = false
            self?.updateHighlighting()
            self?.updatePreview()
        }
    }

    /// 色と太字はテキストストレージの属性として付ける。保存されるのは文字列だけなので本文は変わらない。
    func updateHighlighting() {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
        // 作文ツールが本文に一時的な属性を付けている間は触らない。終わったら付け直す
        if #available(macOS 15.0, *), textView.isWritingToolsActive { return }
        let theme = EditorSettings.theme(for: textView.effectiveAppearance)
        let base = EditorSettings.font
        let textColor = NSColor(hex: theme.text) ?? .textColor
        let plain: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: textColor]
        let isMarkdown = (document as? Document)?.isMarkdown == true

        storage.beginEditing()
        storage.setAttributes(plain, range: NSRange(location: 0, length: storage.length))
        if isMarkdown, storage.length <= EditorWindowController.highlightLimit {
            let bold = NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
            let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
            for token in MarkdownHighlighter.tokens(in: storage.string as NSString) {
                switch token.style {
                case .heading:
                    storage.addAttributes([.font: bold, .foregroundColor: NSColor(hex: theme.heading) ?? textColor],
                                          range: token.range)
                case .bold:
                    storage.addAttribute(.font, value: bold, range: token.range)
                case .italic:
                    storage.addAttribute(.font, value: italic, range: token.range)
                case .code:
                    storage.addAttribute(.foregroundColor, value: NSColor(hex: theme.code) ?? textColor, range: token.range)
                case .link:
                    storage.addAttribute(.foregroundColor, value: NSColor(hex: theme.link) ?? textColor, range: token.range)
                case .quote, .marker:
                    storage.addAttribute(.foregroundColor, value: NSColor(hex: theme.quote) ?? textColor, range: token.range)
                }
            }
        }
        var typing = plain
        if let outline = textView.outline, outline.isActive {
            outline.applyParagraphStyles(to: storage, in: NSRange(location: 0, length: storage.length))
            let line = outline.lines[Outline.index(in: outline.lines, at: textView.point)]
            typing[.paragraphStyle] = outline.paragraphStyle(depth: line.depth)
        }
        storage.endEditing()
        textView.typingAttributes = typing
    }

    // MARK: 日本語入力（SKK）

    @objc func toggleSKK(_ sender: Any?) { toggleSKK() }

    func toggleSKK() {
        if EditorSettings.skkEnabled {
            // オフにすると確定できなくなるので、その前に全部のウインドウで確定する
            for case let controller as EditorWindowController in NSApp.windows.map(\.windowController) {
                controller.finishSKK()
            }
            EditorSettings.skkEnabled = false
            echo("SKK を終えました")
            return
        }
        SKKLibrary.shared.prepare()
        EditorSettings.skkEnabled = true
        // ターミナルは英数字で始まるが、ターミナルにいるときに SKK を始めたなら、すぐ日本語を打てるようにする
        if let terminalPane, terminalPane.hasFocus { terminalPane.skk?.startJapanese() }
        echo(SKKLibrary.shared.hasDictionary
             ? "SKK: 漢字にする語は頭を大文字か「;」で始め、空白で変換、Return で確定"
             : "SKK: 辞書がありません。「編集」→「SKKの辞書フォルダを開く」に SKK-JISYO.L を入れてください")
    }

    @objc func openSKKFolder(_ sender: Any?) {
        let folder = SKKLibrary.shared.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc private func finishSKK() {
        textView.skk.finish()
        isearchField.skk.finish()
        terminalPane?.skk?.finish()
    }

    @objc private func skkSettingDidChange() {
        scheduleModeLineUpdate()
        terminalPane?.updateSKKLabel()
    }

    // MARK: アウトラインモード

    /// C-c o / ⌥⌘O。本文は書き換えず、見せ方と編集のしかただけを切り替える。
    @objc func toggleOutlineMode(_ sender: Any?) { toggleOutlineMode() }

    func toggleOutlineMode() {
        guard !textView.hasMarkedText() else { return }
        setOutlineMode(!textView.isOutlining)
        echo(textView.isOutlining ? "アウトラインモード: Return で次の見出し、Tab / Shift-Tab で階層を変更"
                                  : "アウトラインモードを終えました")
    }

    private func setOutlineMode(_ active: Bool) {
        textView.outline?.setActive(active)
        updateHighlighting()
        textView.setSelectedRange(textView.selectedRange())
        textView.needsDisplay = true
        updateModeLine()
    }

    /// ファイルに添えて保存する、アウトラインモードの状態。モードでなければ nil。
    var outlineRecord: OutlineRecord? {
        guard let outline = textView.outline, outline.isActive else { return nil }
        return OutlineRecord(folded: outline.lines.indices.filter(outline.isFolded),
                             digest: OutlineRecord.digest(of: textView.string))
    }

    /// ファイルを開いたときに、前に保存したときのモードとたたみ方に戻す。
    func restoreOutline(_ record: OutlineRecord?) {
        setOutlineMode(record != nil)
        guard let record, let outline = textView.outline, !record.folded.isEmpty,
              record.digest == OutlineRecord.digest(of: textView.string) else { return }
        outline.setFolds(Set(record.folded.filter(outline.lines.indices.contains).map { outline.lines[$0].start }))
        textView.setSelectedRange(textView.selectedRange())
    }

    /// 全文を毎回解析するので、極端に大きいファイルでは色分けを止める。
    private static let highlightLimit = 2_000_000

    private func updatePreview() {
        guard let preview, !preview.webView.isHidden else { return }
        preview.update(markdown: textView.string)
    }

    private func reloadPreview() {
        guard let preview, !preview.webView.isHidden else { return }
        let theme = EditorSettings.theme(for: textView.effectiveAppearance)
        let baseURL = (document as? Document)?.fileURL?.deletingLastPathComponent()
        preview.allowsRemoteImages = EditorSettings.previewLoadsRemoteImages
        preview.load(markdown: textView.string, theme: theme, baseURL: baseURL)
    }

    @objc func toggleMarkdownMode(_ sender: Any?) {
        guard let document = document as? Document else { return }
        document.markdownOverride = !document.isMarkdown
        updateHighlighting()
        updateModeLine()
    }

    @objc func togglePreviewRemoteImages(_ sender: Any?) {
        EditorSettings.previewLoadsRemoteImages.toggle()
    }

    @objc private func previewSettingsDidChange() { reloadPreview() }

    @objc func toggleMarkdownPreview(_ sender: Any?) {
        guard let window else { return }
        if let preview, !preview.webView.isHidden {
            preview.webView.isHidden = true
            splitView.adjustSubviews()
            window.makeFirstResponder(textView)
            return
        }
        let preview = self.preview ?? MarkdownPreview()
        if self.preview == nil {
            self.preview = preview
            splitView.addArrangedSubview(preview.webView)
        }
        preview.webView.isHidden = false
        // 分割位置はレイアウト確定後でないと効かない
        splitView.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.splitView.setPosition(self.splitView.bounds.width / 2, ofDividerAt: 0)
        }
        reloadPreview()
        window.makeFirstResponder(textView)
    }

    // MARK: Claude Code（ターミナル）

    @objc private func windowWillClose(_ notification: Notification) {
        terminalPane?.stop()
        (document as? Document)?.reloadsExternalEditsUndoably = false
    }

    private var isTerminalVisible: Bool { terminalPane.map { !$0.isHidden } ?? false }

    /// ⌥⌘K: ターミナルを出す（入力先をターミナルへ）、出ていれば隠す。
    @objc func toggleClaudeTerminal(_ sender: Any?) {
        if isTerminalVisible {
            hideClaudeTerminal()
        } else {
            focusClaudeTerminal()
        }
    }

    /// ⌥⌘J: 入力先を本文とターミナルの間で切り替える。ターミナルが出ていなければ出す。
    @objc func switchEditorAndTerminal(_ sender: Any?) {
        if let terminalPane, isTerminalVisible, terminalPane.hasFocus {
            window?.makeFirstResponder(textView)
        } else {
            focusClaudeTerminal()
        }
    }

    /// ⌥⌘L: ターミナルの表示が崩れたときに描き直す。
    @objc func redrawClaudeTerminal(_ sender: Any?) {
        terminalPane?.redraw()
    }

    /// C-c t: ターミナルを出して入力先にする。初めてなら（終了していたら）シェルを起動する。
    func focusClaudeTerminal() {
        // 作ったばかりのペインは隠れておらず、仮の大きさ（600×240pt）を持っているので、それも大きさを決め直す
        let isNew = terminalPane == nil
        let pane = terminalPane ?? makeTerminalPane()
        if isNew || pane.isHidden || pane.frame.height < 1 || pane.frame.width < 1 {
            pane.isHidden = false
            // シェルを起動する前に、端末の行数と桁数を見えている大きさに合わせておく
            sizeTerminalPane()
        }
        if !pane.isRunning {
            pane.startIfNeeded(workingDirectory: (document as? Document)?.fileURL?.deletingLastPathComponent() ?? StartFolder.current)
        }
        (document as? Document)?.reloadsExternalEditsUndoably = true
        pane.focus()
        updatePaneShades()
    }

    /// 開いたときのターミナルの高さ。全体の4割を目安に、Claude Code の最初の画面が収まる行数は確保する
    /// （フォントが大きいと4割では足りない）。本文にも数行は残す。
    static func terminalHeight(in total: CGFloat, font: NSFont = ClaudeTerminalPane.font) -> CGFloat {
        let needed = ClaudeTerminalPane.height(forRows: ClaudeTerminalPane.minimumRows, font: font)
        let editorMinimum: CGFloat = 120
        return max(0, min(max(180, total * 0.4, needed), total - editorMinimum))
    }

    /// 左右に出したときのターミナルの幅。全体の4割を目安に、ふつうの端末の幅（80桁）を確保する。
    /// ただし本文より広くはしない。
    static func terminalWidth(in total: CGFloat, font: NSFont = ClaudeTerminalPane.font) -> CGFloat {
        let needed = ClaudeTerminalPane.width(forColumns: ClaudeTerminalPane.standardColumns, font: font)
        return max(0, min(max(total * 0.4, needed), total * 0.5))
    }

    /// 今の場所での標準の大きさにする。
    private func sizeTerminalPane() {
        outerSplitView.layoutSubtreeIfNeeded()
        let size = outerSplitView.bounds.size
        let divider: CGFloat
        switch EditorSettings.terminalPosition {
        case .bottom: divider = size.height - Self.terminalHeight(in: size.height)
        case .right: divider = size.width - Self.terminalWidth(in: size.width)
        case .left: divider = Self.terminalWidth(in: size.width)
        }
        outerSplitView.setPosition(divider, ofDividerAt: 0)
        outerSplitView.layoutSubtreeIfNeeded()
    }

    /// 「表示」→「ターミナルの位置」。すべてのウインドウに効く。
    @objc func setTerminalPosition(_ sender: NSMenuItem) {
        guard let position = sender.representedObject as? TerminalPosition else { return }
        EditorSettings.terminalPosition = position
    }

    @objc private func terminalPositionSettingDidChange() {
        guard let terminalPane else { return }
        // 並べ替えると入力先が外れることがあるので、あとで戻す。変換中の文字は先に確定する
        let responder = window?.firstResponder
        finishSKK()
        (terminalPane.terminalView as? ClaudeTerminalView)?.finishComposition()
        arrangeTerminalPane()
        if !terminalPane.isHidden { sizeTerminalPane() }
        if let responder, window?.firstResponder !== responder { window?.makeFirstResponder(responder) }
        updatePaneShades()
    }

    /// 本文とターミナルを、設定した場所の順に並べる。
    private func arrangeTerminalPane() {
        guard let terminalPane else { return }
        let position = EditorSettings.terminalPosition
        let index = position == .left ? 0 : 1
        if outerSplitView.arrangedSubviews.firstIndex(of: terminalPane) != index {
            outerSplitView.insertArrangedSubview(terminalPane, at: index)
        }
        outerSplitView.isVertical = position.isBeside
        // ウインドウの大きさを変えたとき、下に出していれば本文の高さを変えてターミナルの高さは保つ。
        // 左右に出していれば、本文だけが狭くなってなくならないように、両方の幅を同じ強さで保つ
        // （defaultLow より弱いと、中身の幅に合わせて本文が幅0まで縮む）
        let held = NSLayoutConstraint.Priority.defaultLow + 10
        outerSplitView.setHoldingPriority(position.isBeside ? held : .defaultLow - 10, forSubviewAt: 1 - index)
        outerSplitView.setHoldingPriority(held, forSubviewAt: index)
        outerSplitView.adjustSubviews()
    }

    func hideClaudeTerminal() {
        guard let terminalPane else { return }
        terminalPane.isHidden = true
        outerSplitView.adjustSubviews()
        window?.makeFirstResponder(textView)
        updatePaneShades()
    }

    private func makeTerminalPane() -> ClaudeTerminalPane {
        let pane = ClaudeTerminalPane { [weak self] name, arguments in
            guard let self else { return EditorToolResult("ウインドウが閉じられました。", isError: true) }
            return self.performEditorTool(name, arguments: arguments)
        }
        pane.host = self
        terminalPane = pane
        pane.apply(theme: EditorSettings.theme(for: textView.effectiveAppearance))
        arrangeTerminalPane()
        return pane
    }

    func claudeTerminalPaneWantsToHide() { hideClaudeTerminal() }

    /// Claude Code から呼ばれたツールを実行する。書き換えたらエコーエリアで知らせる。
    func performEditorTool(_ name: String, arguments: [String: Any]) -> EditorToolResult {
        let result = EditorTools.call(name, arguments: arguments, on: self)
        if !result.isError, ["edit_document", "insert_text", "replace_document"].contains(name) {
            echo("Claude Codeが本文を書き換えました（C-/ で取り消せます）")
        }
        return result
    }

    // MARK: EditorBuffer（Claude Code から見た文書）

    public var bufferText: String { textView.string }
    public var bufferSelection: NSRange { textView.selectedRange() }
    public var bufferFileURL: URL? { (document as? Document)?.fileURL }
    public var bufferDisplayName: String { (document as? Document)?.displayName ?? "" }
    public var bufferHasUnsavedChanges: Bool { (document as? Document)?.isDocumentEdited ?? false }

    public func bufferReplace(_ range: NSRange, with text: String, selectAfter: Bool) -> Bool {
        let length = (textView.string as NSString).length
        guard NSMaxRange(range) <= length, !textView.hasMarkedText(),
              textView.shouldChangeText(in: range, replacementString: text),
              let storage = textView.textStorage else { return false }
        let selection = textView.selectedRange()
        let inserted = (text as NSString).length
        textView.breakUndoCoalescing()
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: textView.typingAttributes))
        textView.didChangeText()
        textView.breakUndoCoalescing()
        let changed = NSRange(location: range.location, length: inserted)
        if selectAfter {
            textView.setSelectedRange(NSRange(location: NSMaxRange(changed), length: 0))
        } else {
            // 本人の選択範囲は、変わったところと重ならなければそのまま残し（後ろなら一緒にずらす）、
            // 重なったらカーソルだけにする
            let delta = inserted - range.length
            let newLength = (textView.string as NSString).length
            if selection.location >= NSMaxRange(range) {
                textView.setSelectedRange(NSRange(location: selection.location + delta, length: selection.length))
            } else if NSMaxRange(selection) <= range.location {
                textView.setSelectedRange(selection)
            } else {
                var location = selection.location
                if location > range.location { location = NSMaxRange(changed) }
                textView.setSelectedRange(NSRange(location: min(max(0, location), newLength), length: 0))
            }
        }
        textView.scrollRangeToVisible(changed)
        if changed.length > 0 { textView.showFindIndicator(for: changed) }
        return true
    }

    public func bufferSave() -> String? {
        guard let document = document as? Document else { return "文書がありません" }
        document.save(nil)
        return nil
    }

    // MARK: 行番号

    /// メニューで選んだ、このウインドウだけの表示。nil なら設定に従う。設定を変えると、すべてのウインドウがそれに合わせる。
    private var lineNumbersOverride: Bool?
    private var wrapsLinesOverride: Bool?
    var showsLineNumbers: Bool { lineNumbersOverride ?? EditorSettings.showsLineNumbers }
    var wrapsLines: Bool { wrapsLinesOverride ?? EditorSettings.wrapsLines }

    @objc func toggleLineNumbers(_ sender: Any?) {
        lineNumbersOverride = !showsLineNumbers
        applyLineNumbers()
    }

    @objc private func lineNumbersSettingDidChange() {
        lineNumbersOverride = nil
        applyLineNumbers()
    }

    private func applyLineNumbers() {
        lineNumberView.isHidden = !showsLineNumbers
        lineNumberView.refresh()
    }

    @objc private func storageDidChange(_ notification: Notification) {
        guard let storage = notification.object as? NSTextStorage else { return }
        if storage.editedMask.contains(.editedCharacters) { lineNumberView.textDidChange() }
        scheduleLineNumberUpdate()
    }

    @objc private func textViewFrameDidChange() { scheduleLineNumberUpdate() }

    /// 編集の処理が終わり、行の位置が決まってから描き直す。
    private func scheduleLineNumberUpdate() {
        guard showsLineNumbers, !lineNumberUpdatePending else { return }
        lineNumberUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            self?.lineNumberUpdatePending = false
            self?.lineNumberView.refresh()
        }
    }

    // MARK: 表示設定

    @objc private func fontDidChange() {
        textView.font = EditorSettings.font
        scheduleLineNumberUpdate()
        terminalPane?.applyFont()
        updateHighlighting()
    }

    @objc private func themeDidChange() { applyTheme() }

    private func applyTheme() {
        let choice = EditorSettings.themeChoice
        var theme = EditorSettings.theme(for: textView.effectiveAppearance)
        // 固定テーマではタイトルバーやスクロールバーも明暗をそろえる
        window?.appearance = choice == .system ? nil : NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        theme = EditorSettings.theme(for: textView.effectiveAppearance)

        textView.insertionPointColor = NSColor(hex: theme.caret) ?? .textColor
        textView.selectedTextAttributes = [.backgroundColor: NSColor(hex: theme.selection) ?? .selectedTextBackgroundColor]
        // ターミナルへ移っても、選択範囲をテーマの選択の色で見せておく（Claude Code に何が渡るか分かるように）
        textView.inactiveSelectionColor = NSColor(hex: theme.selection)
        textView.outline?.markerColor = NSColor(hex: theme.heading) ?? .secondaryLabelColor
        applyPaneShades(theme: theme)
        guard theme != appliedTheme else { return }
        appliedTheme = theme
        updateHighlighting()
        reloadPreview()
    }

    /// ターミナルを出しているときは、入力先の側（本文かターミナルか）を少し明るくする。
    /// isearch やミニバッファの入力欄は本文の側に数える。
    func updatePaneShades() {
        applyPaneShades(theme: EditorSettings.theme(for: textView.effectiveAppearance))
    }

    private func applyPaneShades(theme: EditorTheme) {
        let terminalFocused = isTerminalVisible && (terminalPane?.hasFocus ?? false)
        // SwiftTerm の resignFirstResponder は上書きできないので、入力先が離れたことをここで知って確定する
        if !terminalFocused { (terminalPane?.terminalView as? ClaudeTerminalView)?.finishComposition() }
        // ターミナルで Claude Code に「選択したところ」を頼むときのために、選択範囲を見せておく
        textView.keepsSelectionVisible = terminalFocused
        let shades = PaneShade.panes(terminalVisible: isTerminalVisible, terminalFocused: terminalPane?.hasFocus ?? false)
        let background = theme.shaded(theme.background, shades.editor) ?? .textBackgroundColor
        if textView.backgroundColor != background {
            textView.backgroundColor = background
            scrollView.backgroundColor = background
        }
        lineNumberView.background = background
        lineNumberView.numberColor = NSColor(hex: theme.quote) ?? .secondaryLabelColor
        lineNumberView.currentNumberColor = NSColor(hex: theme.text) ?? .labelColor
        // 現在行の色も同じだけずらし、背景との差を保つ
        let currentLine = EditorSettings.highlightsCurrentLine ? theme.shaded(theme.currentLine, shades.editor) : nil
        if textView.currentLineColor != currentLine { textView.currentLineColor = currentLine }
        if let terminalPane {
            terminalPane.shade = shades.terminal
            terminalPane.apply(theme: theme)
        }
    }

    @objc private func scrollPositionDidChange() {
        isearch.refreshHighlights()
        lineNumberView.needsDisplay = true
        guard let preview, !preview.webView.isHidden, let documentHeight = scrollView.documentView?.bounds.height else {
            return
        }
        let range = documentHeight - scrollView.contentView.bounds.height
        if range > 0 { preview.scroll(toFraction: scrollView.contentView.bounds.minY / range) }
    }

    @objc func toggleAutoIndent(_ sender: Any?) {
        textView.autoIndentOverride = !textView.autoIndents
    }

    @objc private func autoIndentSettingDidChange() { textView.autoIndentOverride = nil }

    @objc func toggleLineWrapping(_ sender: Any?) {
        wrapsLinesOverride = !wrapsLines
        applyLineWrapping()
    }

    @objc private func wrapsLinesSettingDidChange() {
        wrapsLinesOverride = nil
        applyLineWrapping()
    }

    private func applyLineWrapping() {
        let wraps = wrapsLines
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = !wraps
        textView.autoresizingMask = wraps ? [.width] : []
        guard let container = textView.textContainer else { return }
        container.widthTracksTextView = wraps
        let width = wraps ? scrollView.contentSize.width : CGFloat.greatestFiniteMagnitude
        container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        if wraps {
            textView.frame.size.width = scrollView.contentSize.width
        }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleLineWrapping(_:)) {
            menuItem.state = wrapsLines ? .on : .off
        }
        if menuItem.action == #selector(toggleWritingTools(_:)) {
            menuItem.state = EditorSettings.writingToolsEnabled ? .on : .off
            if #unavailable(macOS 15.0) { return false }
        }
        if menuItem.action == #selector(toggleSKK(_:)) {
            menuItem.state = EditorSettings.skkEnabled ? .on : .off
        }
        if menuItem.action == #selector(toggleLineNumbers(_:)) {
            menuItem.state = showsLineNumbers ? .on : .off
        }
        if menuItem.action == #selector(toggleAutoIndent(_:)) {
            menuItem.state = textView.autoIndents ? .on : .off
        }
        if menuItem.action == #selector(toggleOutlineMode(_:)) {
            menuItem.state = textView.isOutlining ? .on : .off
        }
        if menuItem.action == #selector(toggleMarkdownMode(_:)) {
            menuItem.state = (document as? Document)?.isMarkdown == true ? .on : .off
        }
        if menuItem.action == #selector(togglePreviewRemoteImages(_:)) {
            menuItem.state = EditorSettings.previewLoadsRemoteImages ? .on : .off
        }
        if menuItem.action == #selector(toggleClaudeTerminal(_:)) {
            menuItem.state = isTerminalVisible ? .on : .off
        }
        if menuItem.action == #selector(setTerminalPosition(_:)) {
            menuItem.state = menuItem.representedObject as? TerminalPosition == EditorSettings.terminalPosition ? .on : .off
        }
        if menuItem.action == #selector(toggleMarkdownPreview(_:)) {
            menuItem.state = preview?.webView.isHidden == false ? .on : .off
        }
        if menuItem.action == #selector(redrawClaudeTerminal(_:)) {
            return isTerminalVisible
        }
        return true
    }
}
