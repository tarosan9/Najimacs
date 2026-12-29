import AppKit

/// 「Najimacsについて」に出す、連絡先と応援のリンク。
enum ProjectLinks {
    /// GitHub のリポジトリ。
    static let repository = URL(string: "https://github.com/tarosan9/Najimacs")
    /// note の紹介記事（チップで応援できる）。
    static let article = URL(string: "https://note.com/tarosan9_note/n/nd9158fa3ea14")
}

enum AboutPanel {
    /// 支払いは任意なので、ここに控えめに載せるだけにし、アプリの中で促さない。
    static func credits(repository: URL? = ProjectLinks.repository, article: URL? = ProjectLinks.article) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 4
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ]
        let text = NSMutableAttributedString(string: "「手になじむ」Emacs 風のテキストエディタ\nすべての機能を無料で使えます", attributes: base)
        func add(_ title: String, _ url: URL?) {
            guard let url else { return }
            text.append(NSAttributedString(string: "\n", attributes: base))
            text.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
        }
        add("感想・要望・不具合の連絡（GitHub）", repository?.appendingPathComponent("issues"))
        add("紹介記事と応援（note）", article)
        return text
    }

    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits()])
    }
}
