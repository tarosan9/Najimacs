import AppKit

/// 外観の設定ウインドウ。プリセットを選ぶか、色を個別に変えるとカスタムになる。
final class AppearanceWindowController: NSWindowController {
    static let shared = AppearanceWindowController()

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

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "外観"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent(in: window)
        // 「表示」メニューで切り替えたときも、開いている設定ウインドウを合わせる
        NotificationCenter.default.addObserver(
            self, selector: #selector(lineNumbersSettingDidChange), name: EditorSettings.lineNumbersDidChange, object: nil)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func present() {
        reload()
        window?.center()
        showWindow(nil)
    }

    private func buildContent(in window: NSWindow) {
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
        for (title, _) in AppearanceWindowController.colorRows {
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
        guard let content = window.contentView else { return }
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
        ])
    }

    private func reload() {
        let theme = EditorSettings.theme(for: NSApp.effectiveAppearance)
        presetPopup.selectItem(withTitle: EditorSettings.themeChoice.label)
        currentLineCheckbox.state = EditorSettings.highlightsCurrentLine ? .on : .off
        lineNumbersCheckbox.state = EditorSettings.showsLineNumbers ? .on : .off
        for (well, row) in zip(colorWells, AppearanceWindowController.colorRows) {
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
        for (well, row) in zip(colorWells, AppearanceWindowController.colorRows) {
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
