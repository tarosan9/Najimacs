import AppKit

/// 「Najimacs」→「設定…」。いつも効く設定を、種類ごとの画面に分けて並べる。
/// ここで変えたものは、開いているすべてのウインドウと、これから開くウインドウに効く。
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    let tabs = SettingsTabViewController()

    private init() {
        tabs.tabStyle = .toolbar
        for (title, symbol, controller) in [
            ("一般", "gearshape", GeneralSettingsPane()),
            ("新規ファイル", "doc.badge.plus", NewFileSettingsPane()),
            ("外観", "paintpalette", AppearanceSettingsViewController()),
            ("編集", "square.and.pencil", EditingSettingsPane()),
            ("ターミナル", "terminal", TerminalSettingsPane()),
        ] as [(String, String, NSViewController)] {
            controller.title = title
            let item = NSTabViewItem(viewController: controller)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        super.init(window: window)
        tabs.fitWindow()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func present() { showWindow(nil) }
}

/// 選んだ画面の大きさに、ウインドウを合わせる。
final class SettingsTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow()
    }

    func fitWindow() {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex),
              let pane = tabViewItems[selectedTabViewItemIndex].viewController,
              let window = viewIfLoaded?.window else { return }
        window.title = pane.title ?? "設定"
        let fitting = pane.view.fittingSize
        let size = NSSize(width: max(480, fitting.width), height: fitting.height)
        // 上の端を動かさずに、高さを変える
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }
}

/// 見出しと部品を縦に並べる設定画面。部品は今の設定を映し、メニューなどで変わったときも追いかける。
class SettingsPane: NSViewController {
    private var rows: [[NSView]] = []
    private var actions: [ObjectIdentifier: () -> Void] = [:]
    private var refreshers: [() -> Void] = []

    /// 行を足す。
    func build() {}

    override func loadView() {
        view = NSView()
        build()
        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    func reload() { refreshers.forEach { $0() } }

    @discardableResult
    func addPopup(_ label: String, _ titles: [String], get: @escaping () -> Int, set: @escaping (Int) -> Void) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: titles)
        popup.setAccessibilityLabel(label)
        connect(popup) { [unowned popup] in set(popup.indexOfSelectedItem) }
        refreshers.append { [unowned popup] in popup.selectItem(at: get()) }
        rows.append([NSTextField(labelWithString: label), popup])
        return popup
    }

    @discardableResult
    func addCheckbox(_ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> NSButton {
        let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        connect(box) { [unowned box] in set(box.state == .on) }
        refreshers.append { [unowned box] in box.state = get() ? .on : .off }
        rows.append([NSGridCell.emptyContentView, box])
        return box
    }

    func addNote(_ text: String) {
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 320
        note.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        rows.append([NSGridCell.emptyContentView, note])
    }

    func onReload(_ refresh: @escaping () -> Void) { refreshers.append(refresh) }

    private func connect(_ control: NSControl, _ action: @escaping () -> Void) {
        actions[ObjectIdentifier(control)] = action
        control.target = self
        control.action = #selector(controlChanged(_:))
    }

    @objc private func controlChanged(_ sender: NSControl) {
        actions[ObjectIdentifier(sender)]?()
        reload()
    }
}

final class GeneralSettingsPane: SettingsPane {
    override func build() {
        let popup = addPopup("開く・保存を始めるフォルダ", ["前回使ったフォルダ", "いつも同じフォルダ…"],
                             get: { EditorSettings.startFolder == nil ? 0 : 1 },
                             set: { if $0 == 0 { EditorSettings.startFolder = nil } else { StartFolder.choose() } })
        onReload { [unowned popup] in
            popup.item(at: 1)?.title = EditorSettings.startFolder.map { "いつも「\(StartFolder.label($0))」（変更…）" } ?? "いつも同じフォルダ…"
        }
        addCheckbox("ファイルをタブで開く", get: { EditorSettings.opensFilesInTabs }, set: { EditorSettings.opensFilesInTabs = $0 })
        addNote("オンにすると、開いたファイルを、いちばん手前のウインドウのタブに足します。オフのときは、Mac の「書類をタブで開く」の設定に従います。")
    }
}

final class NewFileSettingsPane: SettingsPane {
    override func build() {
        addPopup("保存する文字コード", TextEncoding.allCases.map(\.label),
                 get: { TextEncoding.allCases.firstIndex(of: EditorSettings.newFileFormat.encoding) ?? 0 },
                 set: { EditorSettings.newFileFormat.encoding = TextEncoding.allCases[$0] })
        addPopup("改行コード", LineEnding.allCases.map(\.label),
                 get: { LineEnding.allCases.firstIndex(of: EditorSettings.newFileFormat.lineEnding) ?? 0 },
                 set: { EditorSettings.newFileFormat.lineEnding = LineEnding.allCases[$0] })
        addCheckbox("タブバーを表示する", get: { EditorSettings.newFileShowsTabBar }, set: { EditorSettings.newFileShowsTabBar = $0 })
        addNote("これから作る新しいファイルに使います。開いているファイルは変わりません。今のファイルを変えるときは「フォーマット」と「表示」のメニューを使います。")
    }
}

final class EditingSettingsPane: SettingsPane {
    override func build() {
        addCheckbox("ウインドウの幅で折り返す", get: { EditorSettings.wrapsLines }, set: { EditorSettings.wrapsLines = $0 })
        addCheckbox("改行時にインデントを引き継ぐ", get: { EditorSettings.autoIndent }, set: { EditorSettings.autoIndent = $0 })
        let writingTools = addCheckbox("Apple Intelligenceの作文ツールを使う",
                                       get: { EditorSettings.writingToolsEnabled }, set: { EditorSettings.writingToolsEnabled = $0 })
        if #unavailable(macOS 15.0) { writingTools.isEnabled = false }
        addCheckbox("Markdownプレビューで外部の画像を読み込む",
                    get: { EditorSettings.previewLoadsRemoteImages }, set: { EditorSettings.previewLoadsRemoteImages = $0 })
    }
}

final class TerminalSettingsPane: SettingsPane {
    override func build() {
        addPopup("ターミナルを出す位置", TerminalPosition.allCases.map(\.label),
                 get: { TerminalPosition.allCases.firstIndex(of: EditorSettings.terminalPosition) ?? 0 },
                 set: { EditorSettings.terminalPosition = TerminalPosition.allCases[$0] })
        addNote("ターミナルは ⌥⌘K で開きます。")
    }
}

/// 「外観」の設定。プリセットを選ぶか、色を個別に変えるとカスタムになる。
final class AppearanceSettingsViewController: NSViewController {
    private static let colorRows: [(String, WritableKeyPath<EditorTheme, String>)] = [
        ("背景", \.background),
        ("文字", \.text),
        ("カーソル", \.caret),
        ("選択範囲", \.selection),
        ("カーソル行", \.currentLine),
        ("見出し", \.heading),
        ("リンク", \.link),
        ("コード", \.code),
        ("引用", \.quote),
    ]

    private let presetPopup = NSPopUpButton()
    private let currentLineCheckbox = NSButton(checkboxWithTitle: "カーソル行を強調する", target: nil, action: nil)
    private let lineNumbersCheckbox = NSButton(checkboxWithTitle: "行番号を表示する", target: nil, action: nil)
    private var colorWells: [NSColorWell] = []

    override func loadView() {
        view = NSView()
        buildContent(in: view)
        // メニューや、開き直したときにも、今の設定に合わせる
        NotificationCenter.default.addObserver(
            self, selector: #selector(lineNumbersSettingDidChange), name: EditorSettings.lineNumbersDidChange, object: nil)
        reload()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reload()
    }

    private func buildContent(in content: NSView) {
        for choice in ThemeChoice.allCases {
            presetPopup.addItem(withTitle: choice.label)
            presetPopup.lastItem?.representedObject = choice.rawValue
        }
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)
        currentLineCheckbox.target = self
        currentLineCheckbox.action = #selector(currentLineChanged)
        lineNumbersCheckbox.target = self
        lineNumbersCheckbox.action = #selector(lineNumbersChanged)

        var rows: [[NSView]] = [[NSTextField(labelWithString: "テーマ"), presetPopup]]
        for (title, _) in Self.colorRows {
            let well = NSColorWell()
            well.target = self
            well.action = #selector(colorChanged)
            colorWells.append(well)
            rows.append([NSTextField(labelWithString: title), well])
        }
        rows.append([NSGridCell.emptyContentView, currentLineCheckbox])
        rows.append([NSGridCell.emptyContentView, lineNumbersCheckbox])

        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        for well in colorWells {
            well.widthAnchor.constraint(equalToConstant: 56).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
        ])
    }

    private func reload() {
        let theme = EditorSettings.theme(for: NSApp.effectiveAppearance)
        presetPopup.selectItem(withTitle: EditorSettings.themeChoice.label)
        currentLineCheckbox.state = EditorSettings.highlightsCurrentLine ? .on : .off
        lineNumbersCheckbox.state = EditorSettings.showsLineNumbers ? .on : .off
        for (well, row) in zip(colorWells, Self.colorRows) {
            well.color = NSColor(hex: theme[keyPath: row.1]) ?? .black
        }
    }

    @objc private func presetChanged() {
        guard let raw = presetPopup.selectedItem?.representedObject as? String,
              let choice = ThemeChoice(rawValue: raw) else { return }
        EditorSettings.themeChoice = choice
        reload()
    }

    @objc private func colorChanged() {
        var theme = EditorSettings.theme(for: NSApp.effectiveAppearance)
        for (well, row) in zip(colorWells, Self.colorRows) {
            theme[keyPath: row.1] = well.color.hexString
        }
        EditorSettings.customTheme = theme
        EditorSettings.themeChoice = .custom
        presetPopup.selectItem(withTitle: ThemeChoice.custom.label)
    }

    @objc private func currentLineChanged() {
        EditorSettings.highlightsCurrentLine = currentLineCheckbox.state == .on
    }

    @objc private func lineNumbersChanged() {
        EditorSettings.showsLineNumbers = lineNumbersCheckbox.state == .on
    }

    @objc private func lineNumbersSettingDidChange() {
        lineNumbersCheckbox.state = EditorSettings.showsLineNumbers ? .on : .off
    }
}
