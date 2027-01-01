import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    public override init() { super.init() }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        _ = DocumentController()
        NSApp.mainMenu = makeMainMenu()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.present()
    }

    @objc private func newWindow(_ sender: Any?) { Document.openNew(asTab: false) }

    @objc private func newTab(_ sender: Any?) { Document.openNew(asTab: true) }

    @objc private func showAbout(_ sender: Any?) {
        AboutPanel.show()
    }

    @objc private func showGuide(_ sender: Any?) {
        HelpWindowController.shared.present()
    }

    @objc private func showTutorial(_ sender: Any?) {
        Document.showTutorial()
    }

    // MARK: 開く・保存を始めるフォルダ

    @objc private func useLastFolder(_ sender: Any?) { EditorSettings.startFolder = nil }

    @objc private func chooseStartFolder(_ sender: Any?) { StartFolder.choose() }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let folder = EditorSettings.startFolder
        switch menuItem.action {
        case #selector(useLastFolder(_:)):
            menuItem.state = folder == nil ? .on : .off
        case #selector(chooseStartFolder(_:)):
            menuItem.state = folder == nil ? .off : .on
            menuItem.title = folder.map { "いつも「\(StartFolder.label($0))」（変更…）" } ?? "いつも同じフォルダ…"
        default: break
        }
        return true
    }

    func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = submenu(of: main, title: "Najimacs")
        appMenu.addItem(withTitle: "Najimacsについて", action: #selector(showAbout(_:)), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "設定…", action: #selector(showSettings(_:)), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Najimacsを隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Najimacsを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu(of: main, title: "ファイル")
        file.addItem(withTitle: "新規ウインドウ", action: #selector(newWindow(_:)), keyEquivalent: "n").target = self
        file.addItem(withTitle: "新規タブ", action: #selector(newTab(_:)), keyEquivalent: "t").target = self
        file.addItem(withTitle: "開く…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        file.addItem(.separator())
        file.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: "保存", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAs = file.addItem(withTitle: "別名で保存…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: "保存時点に戻す", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        file.addItem(.separator())
        let folder = submenu(of: file, title: "開く・保存を始めるフォルダ")
        folder.addItem(withTitle: "前回使ったフォルダ", action: #selector(useLastFolder(_:)), keyEquivalent: "").target = self
        folder.addItem(withTitle: "いつも同じフォルダ…", action: #selector(chooseStartFolder(_:)), keyEquivalent: "").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "プリント…", action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")

        let edit = submenu(of: main, title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "インクリメンタルサーチ", action: #selector(EmacsTextView.isearchForwardFromMenu(_:)), keyEquivalent: "f")
        let backward = edit.addItem(withTitle: "後方インクリメンタルサーチ", action: #selector(EmacsTextView.isearchBackwardFromMenu(_:)), keyEquivalent: "f")
        backward.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "SKKで日本語を入力（C-x C-j）", action: #selector(EditorWindowController.toggleSKK(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "SKKの辞書フォルダを開く", action: #selector(EditorWindowController.openSKKFolder(_:)), keyEquivalent: "")
        edit.addItem(.separator())
        // 「作文ツール」のサブメニュー（校正、書き直し、要約など）。中身はシステムが用意する
        if #available(macOS 15.2, *) {
            for item in NSMenuItem.writingToolsItems { edit.addItem(item) }
        }
        edit.addItem(withTitle: "Apple Intelligenceの作文ツールを使う", action: #selector(EditorWindowController.toggleWritingTools(_:)), keyEquivalent: "")

        let format = submenu(of: main, title: "フォーマット")
        let fonts = format.addItem(withTitle: "フォントパネルを表示", action: #selector(NSFontManager.orderFrontFontPanel(_:)), keyEquivalent: "t")
        // ⌘T は「新規タブ」に使う
        fonts.keyEquivalentModifierMask = [.command, .option]
        fonts.target = NSFontManager.shared
        let bigger = format.addItem(withTitle: "大きく", action: #selector(NSFontManager.modifyFont(_:)), keyEquivalent: "+")
        bigger.target = NSFontManager.shared
        bigger.tag = Int(NSFontAction.sizeUpFontAction.rawValue)
        let smaller = format.addItem(withTitle: "小さく", action: #selector(NSFontManager.modifyFont(_:)), keyEquivalent: "-")
        smaller.target = NSFontManager.shared
        smaller.tag = Int(NSFontAction.sizeDownFontAction.rawValue)
        format.addItem(.separator())
        format.addItem(withTitle: "ウインドウの幅で折り返す", action: #selector(EditorWindowController.toggleLineWrapping(_:)), keyEquivalent: "")
        format.addItem(withTitle: "改行時にインデントを引き継ぐ", action: #selector(EditorWindowController.toggleAutoIndent(_:)), keyEquivalent: "")
        format.addItem(withTitle: "番号を振り直す（C-c n）", action: #selector(EmacsTextView.renumberList(_:)), keyEquivalent: "")
        format.addItem(withTitle: "行頭にタブを挿入（C-c TAB）", action: #selector(EmacsTextView.insertTabAtLineStarts(_:)), keyEquivalent: "")
        format.addItem(withTitle: "行頭に文字列を挿入…（C-c i）", action: #selector(EmacsTextView.insertStringAtLineStarts(_:)), keyEquivalent: "")
        format.addItem(.separator())
        addChoices(to: format, title: "保存する文字コード", action: #selector(Document.setSaveEncoding(_:)),
                   choices: TextEncoding.allCases.map { ($0.label, $0) })
        addChoices(to: format, title: "文字コードを指定して読み直す", action: #selector(Document.reopenWithEncoding(_:)),
                   choices: TextEncoding.allCases.map { ($0.label, $0) })
        addChoices(to: format, title: "改行コード", action: #selector(Document.setLineEnding(_:)),
                   choices: LineEnding.allCases.map { ($0.label, $0) })

        addOutlineMenu(to: main)

        let view = submenu(of: main, title: "表示")
        view.addItem(withTitle: "行番号を表示", action: #selector(EditorWindowController.toggleLineNumbers(_:)), keyEquivalent: "")
        view.addItem(.separator())
        view.addItem(withTitle: "Markdownモード", action: #selector(EditorWindowController.toggleMarkdownMode(_:)), keyEquivalent: "")
        let preview = view.addItem(withTitle: "Markdownプレビュー", action: #selector(EditorWindowController.toggleMarkdownPreview(_:)), keyEquivalent: "p")
        preview.keyEquivalentModifierMask = [.command, .option]
        view.addItem(withTitle: "プレビューで外部の画像を読み込む", action: #selector(EditorWindowController.togglePreviewRemoteImages(_:)), keyEquivalent: "")
        view.addItem(.separator())
        let terminal = view.addItem(withTitle: "ターミナル", action: #selector(EditorWindowController.toggleClaudeTerminal(_:)), keyEquivalent: "k")
        terminal.keyEquivalentModifierMask = [.command, .option]
        addChoices(to: view, title: "ターミナルの位置", action: #selector(EditorWindowController.setTerminalPosition(_:)),
                   choices: TerminalPosition.allCases.map { ($0.label, $0) })
        let switchFocus = view.addItem(withTitle: "本文とターミナルを行き来する", action: #selector(EditorWindowController.switchEditorAndTerminal(_:)), keyEquivalent: "j")
        switchFocus.keyEquivalentModifierMask = [.command, .option]
        let redraw = view.addItem(withTitle: "ターミナルを描き直す", action: #selector(EditorWindowController.redrawClaudeTerminal(_:)), keyEquivalent: "l")
        redraw.keyEquivalentModifierMask = [.command, .option]

        let window = submenu(of: main, title: "ウインドウ")
        window.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "拡大/縮小", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        let help = submenu(of: main, title: "ヘルプ")
        help.addItem(withTitle: "Najimacsの操作方法", action: #selector(showGuide(_:)), keyEquivalent: "?").target = self
        help.addItem(withTitle: "チュートリアル", action: #selector(showTutorial(_:)), keyEquivalent: "").target = self
        NSApp.helpMenu = help

        return main
    }

    private func addOutlineMenu(to main: NSMenu) {
        let menu = submenu(of: main, title: "アウトライン")
        func add(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = modifiers
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(code)!) }
        add("アウトラインモード（C-c o）", #selector(EditorWindowController.toggleOutlineMode(_:)), "o", [.command, .option])
        menu.addItem(.separator())
        add("下位の見出しを作る（C-c d）", #selector(EmacsTextView.newDaughterTopic(_:)), "d")
        add("上位の階層に見出しを作る（C-c a）", #selector(EmacsTextView.newAuntTopic(_:)), "d", [.command, .option])
        add("次の見出しをつなぐ（C-c j）", #selector(EmacsTextView.joinNextTopic(_:)))
        menu.addItem(.separator())
        add("上へ移動", #selector(EmacsTextView.moveTopicUp(_:)), arrow(NSUpArrowFunctionKey), [.command, .option])
        add("下へ移動", #selector(EmacsTextView.moveTopicDown(_:)), arrow(NSDownArrowFunctionKey), [.command, .option])
        add("左へ移動（階層を上げる）", #selector(EmacsTextView.moveTopicLeft(_:)), arrow(NSLeftArrowFunctionKey), [.command, .option])
        add("右へ移動（階層を下げる）", #selector(EmacsTextView.moveTopicRight(_:)), arrow(NSRightArrowFunctionKey), [.command, .option])
        menu.addItem(.separator())
        add("たたむ/開く（C-c e）", #selector(EmacsTextView.toggleTopicFold(_:)), "e")
        add("すべて開く（C-c +）", #selector(EmacsTextView.expandAllTopics(_:)), "e", [.command, .shift])
        add("すべてたたむ（C-c -）", #selector(EmacsTextView.collapseAllTopics(_:)), "e", [.command, .option])
        menu.addItem(.separator())
        add("見出しと下位を選択（C-c f）", #selector(EmacsTextView.selectTopicFamily(_:)))
        add("下位を名前順に並べる（C-c s）", #selector(EmacsTextView.sortDaughters(_:)))
    }

    private func submenu(of parent: NSMenu, title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        parent.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    private func addChoices(to menu: NSMenu, title: String, action: Selector, choices: [(String, Any)]) {
        let choicesMenu = submenu(of: menu, title: title)
        for (label, value) in choices {
            choicesMenu.addItem(withTitle: label, action: action, keyEquivalent: "").representedObject = value
        }
    }
}
