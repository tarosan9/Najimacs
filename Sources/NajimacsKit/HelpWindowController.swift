import AppKit

/// 「Najimacsの操作方法」のウインドウ。Markdownプレビューと同じ表示を使い、テーマに合わせる。
final class HelpWindowController: NSWindowController {
    static let shared = HelpWindowController()

    let preview = MarkdownPreview()

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Najimacsの操作方法"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 360, height: 240)
        // 編集ウインドウのタブに混ざらないようにする
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.contentView = preview.webView
        window.center()
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeDidChange), name: EditorSettings.themeDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func present() {
        // 開いたままなら、読んでいる位置を保つ
        if window?.isVisible != true { load() }
        showWindow(nil)
    }

    @objc private func themeDidChange() {
        if window?.isVisible == true { load() }
    }

    private func load() {
        let theme = EditorSettings.theme(for: NSApp.effectiveAppearance)
        window?.appearance = EditorSettings.themeChoice == .system ? nil : NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        preview.load(markdown: HelpText.guide, theme: theme, baseURL: nil)
    }
}
