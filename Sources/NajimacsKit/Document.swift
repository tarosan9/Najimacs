import AppKit
import UniformTypeIdentifiers

/// プレーンテキスト専用のドキュメント。本文はNSTextStorageに保持し、改行はLFで扱う。
@objc(NajimacsDocument)
public final class Document: NSDocument {
    public let textStorage = NSTextStorage()
    public private(set) var format = EditorSettings.newFileFormat

    /// メニューで明示的に切り替えたときの値。nilなら拡張子で決める。
    var markdownOverride: Bool?

    public var isMarkdown: Bool {
        markdownOverride ?? ["md", "markdown", "mdown", "mkd"].contains(fileURL?.pathExtension.lowercased() ?? "")
    }

    public override var fileURL: URL? {
        didSet {
            // 名前を付けて保存したら、ふつうの文書として扱う
            if fileURL != nil { isTutorial = false }
            editorController?.scheduleHighlightUpdate()
            editorController?.scheduleModeLineUpdate()
        }
    }

    // MARK: チュートリアル

    /// 練習用の文書か。書き換えても「未保存」とはみなさず、自動保存も、閉じるときの確認もしない。
    private(set) var isTutorial = false

    static func makeTutorial() -> Document {
        let document = Document()
        document.isTutorial = true
        document.displayName = "チュートリアル"
        document.load(HelpText.tutorial, format: TextFormat())
        return document
    }

    /// 開いていればそれを前に出し（練習の続きができる）、なければ新しく開く。
    static func showTutorial() {
        let controller = NSDocumentController.shared
        if let open = controller.documents.first(where: { ($0 as? Document)?.isTutorial == true }) {
            open.showWindows()
            return
        }
        let document = makeTutorial()
        controller.addDocument(document)
        document.makeWindowControllers()
        document.editorController?.textView.setSelectedRange(NSRange(location: 0, length: 0))
        document.showWindows()
    }

    // MARK: 新しい文書

    /// 「新規ウインドウ」か「新規タブ」。タブは beside のウインドウ（なければ、いちばん手前の編集ウインドウ）に足す。
    static func openNew(asTab: Bool, beside: NSWindow? = nil) {
        do {
            guard let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as? Document else { return }
            document.makeWindowControllers()
            document.showNew(asTab: asTab, beside: beside)
        } catch {
            NSApp.presentError(error)
        }
    }

    func showNew(asTab: Bool, beside: NSWindow? = nil) {
        guard let controller = editorController, let window = controller.window else { return }
        if asTab, let parent = beside ?? Self.frontEditorWindow(except: window) {
            hasShownWindows = true
            parent.addTabbedWindow(window, ordered: .above)
            showWindows()
            return
        }
        // 「新規ウインドウ」は、Mac の設定が「書類をタブで開く: 常に」でも、別のウインドウにする
        hasShownWindows = true
        window.tabbingMode = .disallowed
        showWindows()
        window.tabbingMode = .automatic
        // タブを禁じている間は、タブバーを切り替えられない
        controller.setTabBarVisible(asTab || EditorSettings.newFileShowsTabBar)
    }

    private static func frontEditorWindow(except window: NSWindow) -> NSWindow? {
        NSApp.orderedWindows.first {
            $0 !== window && $0.isVisible && !$0.isMiniaturized && $0.windowController is EditorWindowController
        }
    }

    private var hasShownWindows = false

    public override func showWindows() {
        joinFrontWindowAsTab()
        super.showWindows()
        // 起動したときなど、メニューを通らずに開いた新しい文書にも「新規ファイル」の設定を使う
        if !hasShownWindows, fileURL == nil, autosavedContentsFileURL == nil, !isTutorial {
            editorController?.setTabBarVisible(EditorSettings.newFileShowsTabBar)
        }
        hasShownWindows = true
    }

    /// 設定が「タブで開く」なら、初めて出すファイルを手前のウインドウのタブにする。
    /// すでに出ているもの（前回の状態から戻したウインドウなど）は、開き直しても動かさない。
    private func joinFrontWindowAsTab() {
        guard EditorSettings.opensFilesInTabs, !hasShownWindows, fileURL != nil,
              let window = editorController?.window, !window.isVisible, !window.isMiniaturized,
              (window.tabbedWindows?.count ?? 1) <= 1,
              let parent = Self.frontEditorWindow(except: window) else { return }
        parent.addTabbedWindow(window, ordered: .above)
    }

    private var editorController: EditorWindowController? {
        windowControllers.first as? EditorWindowController
    }

    public override class var autosavesInPlace: Bool { true }

    public override func makeWindowControllers() {
        StartFolder.remember(fileURL)
        addWindowController(EditorWindowController(storage: textStorage))
        // 拡張子による判定はドキュメントが紐づいてから決まる
        editorController?.updateHighlighting()
        editorController?.updateModeLine()
        if let outlineRecord { editorController?.restoreOutline(outlineRecord) }
    }

    /// ファイルに添えてあった、アウトラインモードの状態。
    private var outlineRecord: OutlineRecord?

    public override func read(from url: URL, ofType typeName: String) throws {
        try super.read(from: url, ofType: typeName)
        outlineRecord = OutlineRecord.read(from: url)
        editorController?.restoreOutline(outlineRecord)
    }

    public override func writeSafely(to url: URL, ofType typeName: String,
                                     for saveOperation: NSDocument.SaveOperationType) throws {
        try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
        if let editorController { OutlineRecord.write(editorController.outlineRecord, to: url) }
        if saveOperation == .saveOperation || saveOperation == .saveAsOperation { StartFolder.remember(url) }
    }

    public override func fileNameExtension(forType typeName: String,
                                           saveOperation: NSDocument.SaveOperationType) -> String? {
        fileURL?.pathExtension.nilIfEmpty ?? "txt"
    }

    public override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        savePanel.allowsOtherFileTypes = true
        savePanel.allowedContentTypes = []
        // 保存したことのある文書の「別名で保存」は、その文書のフォルダのままにする
        if fileURL == nil, let folder = StartFolder.current { savePanel.directoryURL = folder }
        return true
    }

    public override func read(from data: Data, ofType typeName: String) throws {
        let decoded = TextCodec.decode(data)
        load(decoded.text, format: decoded.format)
    }

    /// SKK で変換中の文字（「▽かんじ」など）を除いた本文。変換中に自動保存が働いても、印をファイルに残さない。
    private var bodyText: String {
        guard let textView = editorController?.textView, textView.skk.isComposing, textView.hasMarkedText() else {
            return textStorage.string
        }
        return (textStorage.string as NSString).replacingCharacters(in: textView.markedRange(), with: "")
    }

    public override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                                  contextInfo: UnsafeMutableRawPointer?) {
        editorController?.textView.skk.finish()
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    public override func data(ofType typeName: String) throws -> Data {
        editorController?.textView.breakUndoCoalescing()
        let text = bodyText
        if let data = TextCodec.encode(text, format: format) { return data }
        // 今の文字コードで表せない文字が入ったら、文字を失わないようUTF-8へ切り替える
        format.encoding = .utf8
        editorController?.echo("元の文字コードで表せない文字があるため、UTF-8で保存しました")
        editorController?.scheduleModeLineUpdate()
        guard let data = TextCodec.encode(text, format: format) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return data
    }

    public override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(isTutorial ? .changeCleared : change)
        editorController?.scheduleModeLineUpdate()
    }

    public override func updateChangeCount(withToken token: Any, for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: token, for: saveOperation)
        editorController?.scheduleModeLineUpdate()
    }

    private func load(_ text: String, format: TextFormat) {
        textStorage.setAttributedString(NSAttributedString(string: text, attributes: [.font: EditorSettings.font]))
        self.format = format
        editorController?.scheduleHighlightUpdate()
        editorController?.scheduleModeLineUpdate()
    }

    // MARK: 外からの書き換え（ターミナルの Claude Code など）

    /// ターミナルを開いている間は、ほかのプログラムがファイルを書き換えたとき、
    /// NSDocument の黙っての読み直し（取り消せない）ではなく、C-/ で取り消せる形で読み込む。
    var reloadsExternalEditsUndoably = false

    public override func presentedItemDidChange() {
        guard reloadsExternalEditsUndoably else {
            super.presentedItemDidChange()
            return
        }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.loadExternalEdit() }
        }
    }

    private var isAskingAboutExternalEdit = false

    @MainActor
    private func loadExternalEdit() {
        guard fileChangedOnDisk() else { return }
        guard isDocumentEdited else {
            if reloadAfterExternalEdit() {
                editorController?.echo("ファイルが外で書き換えられたので読み込みました（C-/ で取り消せます）")
            }
            return
        }
        // エディタにも保存していない変更があるときは、勝手に上書きせずに尋ねる
        guard !isAskingAboutExternalEdit, let window = editorController?.window else { return }
        isAskingAboutExternalEdit = true
        let alert = NSAlert()
        alert.messageText = "ファイルが外で書き換えられました"
        alert.informativeText = "エディタにも保存していない変更があります。ファイルの内容を読み込みますか？読み込んだ後も C-/ でエディタの内容に戻せます。"
        alert.addButton(withTitle: "読み込む")
        alert.addButton(withTitle: "エディタの内容を残す")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.isAskingAboutExternalEdit = false
            if response == .alertFirstButtonReturn, self.reloadAfterExternalEdit() {
                self.editorController?.echo("ファイルの内容を読み込みました（C-/ で取り消せます）")
            }
        }
    }

    /// ディスク上のファイルがエディタの内容と違うか。
    func fileChangedOnDisk() -> Bool {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return false }
        return TextCodec.decode(data).text != bodyText
    }

    /// 外から書き換えられたファイルを、C-/ で取り消せる形で読み込む。変わったところだけを置き換える。
    /// 読み込んだら true。
    @discardableResult
    func reloadAfterExternalEdit() -> Bool {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return false }
        editorController?.textView.skk.finish()
        let decoded = TextCodec.decode(data)
        let date = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let change = TextDiff.minimalReplacement(from: textStorage.string, to: decoded.text) else {
            if !isDocumentEdited { fileModificationDate = date }
            return false
        }
        if let textView = editorController?.textView,
           textView.shouldChangeText(in: change.range, replacementString: change.replacement) {
            textView.breakUndoCoalescing()
            textStorage.replaceCharacters(in: change.range, with: NSAttributedString(
                string: change.replacement, attributes: [.font: EditorSettings.font]))
            textView.didChangeText()
            textView.breakUndoCoalescing()
            textView.scrollRangeToVisible(NSRange(location: change.range.location, length: (change.replacement as NSString).length))
        } else {
            textStorage.replaceCharacters(in: change.range, with: change.replacement)
        }
        format = decoded.format
        fileModificationDate = date
        // 中身はディスクと同じになったので、未保存の印は消す（取り消すとまた付く）
        updateChangeCount(.changeCleared)
        editorController?.scheduleHighlightUpdate()
        return true
    }

    // MARK: 文字コードと改行のメニュー

    /// 次回の保存で使う文字コードを変える。
    @objc func setSaveEncoding(_ sender: NSMenuItem) {
        guard let encoding = sender.representedObject as? TextEncoding else { return }
        format.encoding = encoding
        updateChangeCount(.changeDone)
    }

    /// 判定を誤ったファイルを、指定の文字コードで読み直す。
    @objc func reopenWithEncoding(_ sender: NSMenuItem) {
        guard let encoding = sender.representedObject as? TextEncoding else { return }
        guard let fileURL, !isDocumentEdited else {
            editorController?.echo("未保存の変更があるか、ファイルがないため読み直せません")
            NSSound.beep()
            return
        }
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = TextCodec.decode(data, as: encoding) else {
            editorController?.echo("\(encoding.label) として読み込めませんでした")
            NSSound.beep()
            return
        }
        load(decoded.text, format: decoded.format)
        undoManager?.removeAllActions()
    }

    @objc func setLineEnding(_ sender: NSMenuItem) {
        guard let lineEnding = sender.representedObject as? LineEnding else { return }
        format.lineEnding = lineEnding
        updateChangeCount(.changeDone)
    }

    public override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(setSaveEncoding(_:)):
            menuItem.state = menuItem.representedObject as? TextEncoding == format.encoding ? .on : .off
            return true
        case #selector(setLineEnding(_:)):
            menuItem.state = menuItem.representedObject as? LineEnding == format.lineEnding ? .on : .off
            return true
        case #selector(reopenWithEncoding(_:)):
            return fileURL != nil && !isDocumentEdited
        default:
            return super.validateMenuItem(menuItem)
        }
    }

    // MARK: 印刷

    public override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: info.paperSize.height))
        view.string = textStorage.string
        view.font = EditorSettings.font
        view.textColor = .black
        view.sizeToFit()
        return NSPrintOperation(view: view, printInfo: info)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
