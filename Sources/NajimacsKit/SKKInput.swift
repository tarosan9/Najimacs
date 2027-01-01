import AppKit
import SKKCore

/// すべてのウインドウで共有する SKK の辞書。
///
/// 辞書は ~/Library/Application Support/Najimacs/SKK/ に置く。「SKK-JISYO.」で始まるファイルをすべて使う。
@MainActor
final class SKKLibrary {
    static var shared = SKKLibrary(folder: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Najimacs/SKK", isDirectory: true))

    let folder: URL
    let user: SKKUserDictionary
    private var loader: Loader

    init(folder: URL) {
        self.folder = folder
        user = SKKUserDictionary(url: folder.appendingPathComponent("user-dictionary.txt"))
        loader = Loader(files: SKKLibrary.files(in: folder))
        user.saveDidFail = { error in NSLog("SKK の利用者辞書を保存できません: %@", error.localizedDescription) }
    }

    static func files(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("SKK-JISYO.") && $0.pathExtension != "gz" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    var hasDictionary: Bool { !loader.files.isEmpty }

    /// 辞書を裏で読み始める。前に読んだときからファイルが変わっていれば読み直す。
    func prepare() {
        let files = SKKLibrary.files(in: folder)
        if files != loader.files { loader = Loader(files: files) }
        loader.start()
    }

    /// 読み込みが終わっていなければ待つ。待たないと、辞書にある言葉まで「登録」になってしまう。
    func dictionaries() -> [SKKDictionarySource] { loader.wait() }

    private final class Loader: @unchecked Sendable {
        let files: [URL]
        private let lock = NSLock()
        private var loaded: [SKKDictionary]?

        init(files: [URL]) { self.files = files }

        func start() {
            DispatchQueue.global(qos: .userInitiated).async { _ = self.wait() }
        }

        func wait() -> [SKKDictionary] {
            lock.lock()
            defer { lock.unlock() }
            if let loaded { return loaded }
            let result = files.compactMap { try? Data(contentsOf: $0) }.map(SKKDictionary.init(data:))
            loaded = result
            return result
        }
    }
}

/// 文字を入れるビューのキー入力を SKK に通す。本文、検索語の欄、ターミナルで使う。
@MainActor
final class SKKInput {
    private unowned let view: NSView & NSTextInputClient
    private let initialMode: SKKEngine.Mode
    private lazy var engine = SKKEngine(user: SKKLibrary.shared.user, mode: initialMode) {
        MainActor.assumeIsolated { SKKLibrary.shared.dictionaries() }
    }
    private let panel = SKKCandidatePanel()
    /// 自分で本文を書き換えている間。そのときに呼ばれる unmarkText で確定し直さないため。
    private var isApplying = false
    var modeDidChange: (() -> Void)?

    init(view: NSView & NSTextInputClient, initialMode: SKKEngine.Mode = .hiragana) {
        self.view = view
        self.initialMode = initialMode
    }

    var isEnabled: Bool { EditorSettings.skkEnabled }
    var isComposing: Bool { isEnabled && engine.isComposing }
    var modeLabel: String? { isEnabled ? "SKK:\(engine.mode.rawValue)" : nil }

    /// 処理したら true。false なら、変換中だったものは確定してあるので、キーを本来の働きに回す。
    func handle(_ event: NSEvent) -> Bool {
        guard isEnabled else { return passToExternalSKK(event) }
        // SKK に切り替える前から Mac の日本語入力で変換中なら、そちらを終えてもらう
        if view.hasMarkedText(), !engine.isComposing { return false }
        guard let key = SKKInput.key(for: event) else {
            guard engine.isComposing else { return false }
            if engine.isRegistering, !event.modifierFlags.contains(.command) {
                // 登録の途中でカーソルを動かすと、打った言葉を失うので動かさない
                NSSound.beep()
                return true
            }
            finish()
            return false
        }
        let mode = engine.mode
        let output = engine.handle(key)
        apply(output.commit)
        if engine.mode != mode { modeDidChange?() }
        return output.handled
    }

    /// 今選ばれている入力ソースの ID。テストで差し替える。
    static var selectedInputSource: (NSView) -> String? = { $0.inputContext?.selectedKeyboardInputSource }
    /// Mac の入力ソースにキーを渡す。テストで差し替える。
    static var sendToInputSource: (NSView, NSEvent) -> Void = { $0.interpretKeyEvents([$1]) }

    /// AquaSKK や macSKK を選んでいる間は、C-j を改行にせず渡す。日本語に切り替えるキーなので、
    /// こちらで使うと英数字から戻れなくなる。変換中のキーは、もともと各ビューが渡している。
    private func passToExternalSKK(_ event: NSEvent) -> Bool {
        guard SKKInput.key(for: event) == .kakutei, !view.hasMarkedText(),
              SKKInput.selectedInputSource(view)?.localizedCaseInsensitiveContains("skk") == true else { return false }
        SKKInput.sendToInputSource(view, event)
        return true
    }

    /// 英数字になっていれば、日本語に戻す（C-j と同じ）。
    func startJapanese() {
        guard isEnabled, engine.mode == .latin || engine.mode == .wide else { return }
        apply(engine.handle(.kakutei).commit)
        modeDidChange?()
    }

    /// 変換中のものを確定して本文に入れる。
    func finish() {
        guard !isApplying, engine.isComposing else { return }
        apply(engine.finish())
    }

    private func apply(_ commit: String) {
        isApplying = true
        defer { isApplying = false }
        if !commit.isEmpty {
            view.insertText(commit, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let marked = engine.marked
        if !marked.isEmpty || view.hasMarkedText() {
            view.setMarkedText(marked, selectedRange: NSRange(location: (marked as NSString).length, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
            if marked.isEmpty { view.unmarkText() }
        }
        if let text = view as? NSTextView { text.scrollRangeToVisible(text.selectedRange()) }
        panel.show(engine.choices, remaining: engine.remainingChoices, below: view)
    }

    static func key(for event: NSEvent) -> SKKEngine.Key? {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 36, 76: return flags.isEmpty ? .enter : nil
        case 51: return flags.isEmpty ? .backspace : nil
        case 53: return flags.isEmpty ? .cancel : nil
        case 48: return flags.isEmpty && !event.modifierFlags.contains(.shift) ? .tab : nil
        default: break
        }
        if flags == .control {
            switch KeyStroke(event: event)?.name {
            case "C-j": return .kakutei
            case "C-g": return .cancel
            case "C-h": return .backspace
            case "C-m": return .enter
            default: return nil
            }
        }
        guard flags.isEmpty, let characters = event.characters, characters.count == 1, let c = characters.first,
              let value = c.asciiValue, (0x20...0x7E).contains(value) else { return nil }
        return .character(c)
    }
}

/// 候補の一覧。カーソルのすぐ下に出し、入力先は本文のままにする。
@MainActor
final class SKKCandidatePanel {
    private lazy var label: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.maximumNumberOfLines = 0
        return label
    }()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView?.addSubview(label)
        return panel
    }()
    private(set) var text = ""

    func show(_ choices: [SKKEngine.Choice], remaining: Int, below view: NSView & NSTextInputClient) {
        guard !choices.isEmpty, let window = view.window else {
            if !text.isEmpty {
                text = ""
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
            return
        }
        text = choices.map { "\($0.label.uppercased())  \($0.word)" }.joined(separator: "\n")
            + (remaining > 0 ? "\n空白: 次へ（残り\(remaining)）" : "")
        label.font = .systemFont(ofSize: max(14, EditorSettings.font.pointSize))
        label.stringValue = text
        label.sizeToFit()
        let inset: CGFloat = 8
        label.setFrameOrigin(NSPoint(x: inset, y: inset))
        let size = NSSize(width: label.frame.width + inset * 2, height: label.frame.height + inset * 2)
        let cursor = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        var origin = NSPoint(x: cursor.minX, y: cursor.minY - size.height - 4)
        if let screen = (window.screen ?? NSScreen.main)?.visibleFrame {
            if origin.y < screen.minY { origin.y = cursor.maxY + 4 }
            origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
        }
        panel.appearance = window.appearance
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }
}
