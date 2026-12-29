import AppKit
import WebKit

/// Markdownのライブプレビュー。本文側のスクリプトは動かさず、更新はアプリからだけ行う。
final class MarkdownPreview: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var isLoaded = false
    private var pendingBody: String?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    /// テーマや基準フォルダが変わったときはページごと作り直す。
    /// 外部の画像を読み込むか。変えたときは load でページを作り直す。
    var allowsRemoteImages = false

    func load(markdown: String, theme: EditorTheme, baseURL: URL?) {
        isLoaded = false
        pendingBody = nil
        webView.loadHTMLString(page(body: render(markdown), theme: theme), baseURL: baseURL)
    }

    /// スクロール位置を保つため、本文だけを差し替える。
    func update(markdown: String) {
        let body = render(markdown)
        guard isLoaded else {
            pendingBody = body
            return
        }
        replaceBody(with: body)
    }

    func scroll(toFraction fraction: CGFloat) {
        guard isLoaded else { return }
        webView.evaluateJavaScript(
            "window.scrollTo(0, \(fraction) * (document.documentElement.scrollHeight - window.innerHeight))")
    }

    private func replaceBody(with body: String) {
        guard let data = try? JSONEncoder().encode(body), let literal = String(data: data, encoding: .utf8) else {
            return
        }
        webView.evaluateJavaScript("document.body.innerHTML = \(literal)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        if let pendingBody {
            self.pendingBody = nil
            replaceBody(with: pendingBody)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.navigationType == .linkActivated else {
            decisionHandler(.allow)
            return
        }
        // リンクはプレビュー内で開かず、既定のブラウザやメールに渡す
        if let url = navigationAction.request.url, ["http", "https", "mailto"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    private func render(_ markdown: String) -> String {
        MarkdownRenderer.html(markdown, allowRemoteImages: allowsRemoteImages)
    }

    private func page(body: String, theme: EditorTheme) -> String {
        // 多層防御: 変換側で外部の画像を止めたうえで、ページ側でも読み込める先を制限する
        let images = allowsRemoteImages ? "img-src file: data: http: https:" : "img-src file: data:"
        return """
        <!doctype html><html lang="ja"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; \(images)">
        <style>
        :root { color-scheme: \(theme.isDark ? "dark" : "light"); }
        body { margin: 0; padding: 20px 28px; background: \(theme.background); color: \(theme.text);
          font: 15px/1.75 -apple-system, "Hiragino Sans", sans-serif; word-wrap: break-word; }
        h1, h2, h3, h4, h5, h6 { color: \(theme.heading); line-height: 1.35; margin: 1.5em 0 .6em; }
        h1 { font-size: 1.8em; } h2 { font-size: 1.45em; } h3 { font-size: 1.2em; }
        body > :first-child { margin-top: 0; }
        h1, h2 { padding-bottom: .25em; border-bottom: 1px solid \(theme.selection); }
        a { color: \(theme.link); }
        code, pre { font-family: ui-monospace, Menlo, monospace; font-size: .92em; }
        code { color: \(theme.code); background: \(theme.currentLine); padding: .1em .35em; border-radius: 4px; }
        pre { background: \(theme.currentLine); padding: 12px 14px; border-radius: 6px; overflow-x: auto; }
        pre code { background: none; padding: 0; }
        blockquote { margin: 1em 0; padding: 0 1em; color: \(theme.quote); border-left: 3px solid \(theme.quote); }
        table { border-collapse: collapse; }
        th, td { border: 1px solid \(theme.selection); padding: 5px 12px; }
        th { background: \(theme.currentLine); }
        hr { border: 0; border-top: 1px solid \(theme.selection); margin: 2em 0; }
        img { max-width: 100%; }
        a.blocked-image { color: \(theme.quote); font-size: .9em; }
        </style></head><body>\(body)</body></html>
        """
    }
}
