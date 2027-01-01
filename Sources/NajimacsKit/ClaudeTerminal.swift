import AppKit
import SwiftTerm

protocol ClaudeTerminalPaneHost: AnyObject {
    /// 見出しの「×」が押されたとき。
    func claudeTerminalPaneWantsToHide()
}

/// 編集ウインドウの下（設定により右か左）に出すターミナル。開くとシェルを起動し、プロンプトで待つ。
/// そこで `claude` と打って起動した Claude Code は、ウインドウの MCP サーバーを通して、編集中の文書を読み書きできる。
final class ClaudeTerminalPane: NSView, LocalProcessTerminalViewDelegate {
    /// テストではシェルや Claude Code を起動せず、ターミナルの表示だけを作る。
    static var startsProcesses = true
    weak var host: ClaudeTerminalPaneHost?
    private(set) var terminalView: LocalProcessTerminalView?
    private let titleLabel = NSTextField(labelWithString: "ターミナル")
    /// SKK の今のモード。オフの間は空。
    let skkLabel = NSTextField(labelWithString: "")
    private let header = NSView()
    private(set) var isRunning = false
    private var setup: ClaudeTerminalSetup?
    private var server: EditorBridgeServer?
    private let perform: @MainActor (String, [String: Any]) -> EditorToolResult
    private var theme: EditorTheme?

    init(perform: @escaping @MainActor (String, [String: Any]) -> EditorToolResult) {
        self.perform = perform
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 240))
        buildHeader()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        // ウインドウを閉じたときは stop() が呼ばれているはずだが、念のため
        server?.stop()
    }

    private func buildHeader() {
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor.separatorColor.cgColor
        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let close = NSButton(title: "隠す", target: self, action: #selector(hidePane(_:)))
        close.bezelStyle = .inline
        close.controlSize = .small
        close.font = .systemFont(ofSize: 11)
        close.toolTip = "ターミナルを隠す（⌥⌘K）。中のプログラムは動いたままです"
        skkLabel.font = .systemFont(ofSize: 11, weight: .medium)
        skkLabel.textColor = .labelColor
        skkLabel.toolTip = "C-j で日本語、l で英数字"
        for view in [header, titleLabel, skkLabel, close] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(header)
        header.addSubview(titleLabel)
        header.addSubview(skkLabel)
        header.addSubview(close)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: skkLabel.leadingAnchor, constant: -8),
            skkLabel.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -8),
            skkLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -6),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
    }

    @objc private func hidePane(_ sender: Any?) { host?.claudeTerminalPaneWantsToHide() }

    /// まだ動いていなければ、新しいターミナルを始める。
    func startIfNeeded(workingDirectory: URL?) {
        guard !isRunning else { return }
        terminalView?.removeFromSuperview()
        server?.stop()
        server = nil
        if let directory = setup?.directory { try? FileManager.default.removeItem(at: directory) }

        let terminal = ClaudeTerminalView(frame: bounds)
        terminal.processDelegate = self
        terminal.optionAsMetaKey = true
        // 画面に出ただけのファイル名や URL は、⌘クリックで開くリンクにしない（プログラムがリンクとして出したものだけ）
        terminal.linkReporting = .explicit
        terminal.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.topAnchor.constraint(equalTo: header.bottomAnchor),
            terminal.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminal.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminal.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        terminalView = terminal
        terminal.skk.modeDidChange = { [weak self] in self?.updateSKKLabel() }
        updateSKKLabel()
        applyFont()
        if let theme { apply(theme: theme) }
        titleLabel.stringValue = "ターミナルを起動しています…"
        isRunning = true

        // 一時フォルダの場所は短くする（ソケットのパスは104バイトまで）
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("najimacs-" + String(UUID().uuidString.prefix(8)), isDirectory: true)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cwd = workingDirectory ?? home
        guard Self.startsProcesses else { return }
        // claude の場所を探すときにログインシェルを起動することがあるので、メインスレッドの外で探す
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let claude = ClaudeExecutable.find()
            DispatchQueue.main.async {
                self?.launch(in: terminal, directory: directory, claudePath: claude, workingDirectory: cwd)
            }
        }
    }

    private func launch(in terminal: LocalProcessTerminalView, directory: URL, claudePath: String?, workingDirectory: URL) {
        guard terminal === terminalView else { return }
        let setup = ClaudeTerminalSetup(
            directory: directory, claudePath: claudePath,
            appExecutable: Bundle.main.executablePath ?? CommandLine.arguments[0],
            shell: ClaudeTerminalSetup.userShell())
        self.setup = setup
        do {
            try setup.write()
            let server = EditorBridgeServer(socketPath: setup.socketPath, perform: perform)
            try server.start()
            self.server = server
        } catch {
            terminal.feed(text: "Claude Code との連携を準備できませんでした: \(error.localizedDescription)\r\n")
        }
        let command = setup.launch(inherited: ProcessInfo.processInfo.environment)
        let environment = command.environment.map { "\($0.key)=\($0.value)" }
        terminal.startProcess(executable: command.executable, args: command.arguments,
                              environment: environment, execName: nil,
                              currentDirectory: workingDirectory.path)
        TerminalProcess.closeOnExec(terminal.process.childfd)
        titleLabel.stringValue = "ターミナル"
    }

    /// プロセスを終わらせ、MCP サーバーと一時フォルダを片づける。ウインドウを閉じるときに呼ぶ。
    func stop() {
        // まだ起動していなければ（claude の場所を探している間に閉じたとき）、シェルのプロセスIDは 0
        if isRunning, let terminalView {
            if let process = terminalView.process, process.running {
                TerminalProcess.hangUp(shell: process.shellPid, terminal: process.childfd)
            }
            terminalView.terminate()
        }
        // 起動の準備が後から終わっても、閉じたターミナルでは起動しない
        terminalView?.removeFromSuperview()
        terminalView = nil
        isRunning = false
        server?.stop()
        server = nil
        if let directory = setup?.directory { try? FileManager.default.removeItem(at: directory) }
        setup = nil
    }

    /// 表示が崩れたときに描き直す（⌥⌘L）。
    func redraw() {
        (terminalView as? ClaudeTerminalView)?.redrawEverything()
    }

    var skk: SKKInput? { (terminalView as? ClaudeTerminalView)?.skk }

    func updateSKKLabel() { skkLabel.stringValue = skk?.modeLabel ?? "" }

    func focus() {
        guard let terminalView else { return }
        window?.makeFirstResponder(terminalView)
    }

    var hasFocus: Bool {
        guard let terminalView, let responder = window?.firstResponder as? NSView else { return false }
        return responder === terminalView || responder.isDescendant(of: terminalView)
    }

    // MARK: 見た目

    /// 入力先かどうかによる色合い。本文の側が決める。
    var shade: PaneShade = .plain {
        didSet {
            guard shade != oldValue, let theme else { return }
            apply(theme: theme)
        }
    }

    func apply(theme: EditorTheme) {
        self.theme = theme
        // 入力先のときは見出しにアクセントカラーを薄く重ねる
        header.layer?.backgroundColor = (shade == .focused
            ? NSColor.separatorColor.blended(withFraction: 0.35, of: .controlAccentColor) ?? .separatorColor
            : NSColor.separatorColor).cgColor
        guard let terminalView else { return }
        if let background = theme.shaded(theme.background, shade) {
            terminalView.nativeBackgroundColor = background
            terminalView.needsDisplay = true
        }
        if let text = NSColor(hex: theme.text) { terminalView.nativeForegroundColor = text }
        if let caret = NSColor(hex: theme.caret) { terminalView.caretColor = caret }
        if let selection = NSColor(hex: theme.selection) { terminalView.selectedTextBackgroundColor = selection }
    }

    /// ターミナルは等幅でないと桁がずれるので、本文のフォントの大きさだけを合わせる。
    func applyFont() {
        terminalView?.font = Self.font
    }

    static var font: NSFont {
        terminalFont(editorFont: EditorSettings.font, size: max(10, EditorSettings.font.pointSize - 1))
    }

    /// ターミナルのフォント。端末は全角の文字に半角2文字分の幅を取るので、日本語の字が半角のちょうど2倍の
    /// 幅を持つ等幅フォントでないと、日本語の後ろに隙間が空いて見える（SF Mono の半角は 0.62em、
    /// 代わりに使われるヒラギノの全角は約 0.92em）。
    /// 本文のフォントがそういうフォントならそれを、そうでなければ macOS に入っている Osaka−等幅を使う。
    static func terminalFont(editorFont: NSFont, size: CGFloat) -> NSFont {
        let candidates = [NSFont(descriptor: editorFont.fontDescriptor, size: size), NSFont(name: "Osaka-Mono", size: size)]
        for case let font? in candidates where hasEvenJapaneseWidth(font) {
            // SwiftTerm は「W」という名前のグリフの幅をマスの幅にするが、Osaka−等幅などの日本語フォントには
            // その名前のグリフがなく、全角の幅（.notdef）になってマスが倍に広がる。
            // 字の幅を半角の幅に固定しておく。SwiftTerm は字をマスごとに置くので、全角の字は2マスに収まる。
            let half = font.pointSize / 2
            guard let fixed = NSFont(descriptor: font.fontDescriptor.addingAttributes([.fixedAdvance: half]), size: font.pointSize)
            else { continue }
            return fixed
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// 半角の英数字がすべて同じ幅で、日本語（かな、漢字、句読点）をそのフォント自身が持ち、その幅が半角のちょうど2倍か。
    static func hasEvenJapaneseWidth(_ font: NSFont) -> Bool {
        func advance(_ character: String) -> CGFloat? {
            var units = Array(character.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            guard units.count == 1, CTFontGetGlyphsForCharacters(font, &units, &glyphs, 1) else { return nil }
            var size = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &size, 1)
            return size.width
        }
        // SwiftTerm は「W」の幅をマスの幅にする
        guard let cell = advance("W"), cell > 0 else { return false }
        let tolerance = cell * 0.01
        for half in ["i", "m", "0", "-"] {
            guard let width = advance(half), abs(width - cell) <= tolerance else { return false }
        }
        for full in ["あ", "ア", "漢", "。"] {
            guard let width = advance(full), abs(width - cell * 2) <= tolerance * 2 else { return false }
        }
        return true
    }

    /// 見出しの高さ。
    static let headerHeight: CGFloat = 22

    /// Claude Code の最初の画面（フォルダを信頼するかの確認や入力欄）が収まる行数。
    /// 端末がこれより低いと、Claude Code の表示が崩れて下のほうの選択肢が見えなくなる。
    static let minimumRows = 20

    /// ターミナルに rows 行が入るペインの高さ（見出しを含む）。
    static func height(forRows rows: Int, font: NSFont = font) -> CGFloat {
        // SwiftTerm と同じく、行の高さは ascent + descent + leading を切り上げたもの
        let cell = ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
        return headerHeight + cell * CGFloat(rows) + 1
    }

    /// ふつうの端末の桁数。左右に出すときの幅の目安。
    static let standardColumns = 80

    /// ターミナルに columns 桁が入るペインの幅。
    static func width(forColumns columns: Int, font: NSFont = font) -> CGFloat {
        // SwiftTerm は「W」の幅をマスの幅にし、右端にスクロールバーの分を空ける
        let cell = ("W" as NSString).size(withAttributes: [.font: font]).width
        return ceil(cell * CGFloat(columns)) + NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) + 1
    }

    // MARK: LocalProcessTerminalViewDelegate（SwiftTerm はメインスレッドで呼ぶ）

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.titleLabel.stringValue = title.isEmpty ? "ターミナル" : "ターミナル — \(title)"
            }
        }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        let id = ObjectIdentifier(source)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.terminalDidExit(id) }
        }
    }

    private func terminalDidExit(_ id: ObjectIdentifier) {
        guard let terminalView, ObjectIdentifier(terminalView) == id, isRunning else { return }
        isRunning = false
        server?.stop()
        server = nil
        terminalView.feed(text: "\r\n[ターミナルは終了しました。⌥⌘K で開き直すと、新しいターミナルを起動します]\r\n")
        titleLabel.stringValue = "ターミナル（終了）"
    }
}
