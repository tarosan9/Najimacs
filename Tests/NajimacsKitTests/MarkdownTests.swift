import AppKit
import XCTest
@testable import NajimacsKit

final class MarkdownRendererTests: XCTestCase {
    private func html(_ markdown: String) -> String { MarkdownRenderer.html(markdown) }

    func testHeadingsAndParagraphs() {
        XCTAssertEqual(html("# 見出し\n\n本文です"), "<h1>見出し</h1>\n<p>本文です</p>")
        XCTAssertEqual(html("タイトル\n===\n"), "<h1>タイトル</h1>")
        XCTAssertEqual(html("### 三 ###"), "<h3>三</h3>")
    }

    func testInline() {
        XCTAssertEqual(html("**太字** *斜体* ~~消~~ `a*b*`"),
                       "<p><strong>太字</strong> <em>斜体</em> <del>消</del> <code>a*b*</code></p>")
        XCTAssertEqual(html("[A](https://a.jp/x_y_z)"), "<p><a href=\"https://a.jp/x_y_z\">A</a></p>")
        XCTAssertEqual(html("![図](a.png)"), "<p><img src=\"a.png\" alt=\"図\"></p>")
        XCTAssertEqual(html(#"\*そのまま\*"#), "<p>*そのまま*</p>")
        XCTAssertEqual(html("snake_case_name"), "<p>snake_case_name</p>")
    }

    func testHardBreak() {
        XCTAssertEqual(html("一行目  \n二行目"), "<p>一行目<br>\n二行目</p>")
    }

    func testRawHTMLIsEscaped() {
        XCTAssertEqual(html("<script>alert(1)</script>"), "<p>&lt;script&gt;alert(1)&lt;/script&gt;</p>")
    }

    func testDangerousLinkIsNotLinked() {
        XCTAssertEqual(html("[x](javascript:alert(1))"), "<p>x)</p>")
    }

    func testFencedCode() {
        XCTAssertEqual(html("```swift\nlet a = \"<b>\"\n# 見出しではない\n```"),
                       "<pre><code class=\"language-swift\">let a = &quot;&lt;b&gt;&quot;\n# 見出しではない</code></pre>")
    }

    func testLists() {
        XCTAssertEqual(html("- a\n- b\n  - c\n- d"),
                       "<ul>\n<li>a</li>\n<li>b\n<ul>\n<li>c</li>\n</ul></li>\n<li>d</li>\n</ul>")
        XCTAssertEqual(html("1. a\n2. b"), "<ol>\n<li>a</li>\n<li>b</li>\n</ol>")
        XCTAssertEqual(html("- [x] 済\n- [ ] 未"),
                       "<ul>\n<li><input type=\"checkbox\" disabled checked> 済</li>\n<li><input type=\"checkbox\" disabled> 未</li>\n</ul>")
    }

    func testQuoteRuleAndTable() {
        XCTAssertEqual(html("> 引用\n> 続き"), "<blockquote>\n<p>引用\n続き</p>\n</blockquote>")
        XCTAssertEqual(html("---"), "<hr>")
        XCTAssertEqual(html("|a|b|\n|-|:-:|\n|1|2|"),
                       "<table>\n<thead>\n<tr><th>a</th><th style=\"text-align:center\">b</th></tr>\n</thead>\n<tbody>\n<tr><td>1</td><td style=\"text-align:center\">2</td></tr>\n</tbody>\n</table>")
    }
}

final class MarkdownHighlighterTests: XCTestCase {
    private func styles(_ text: String) -> [MarkdownHighlighter.Style] {
        MarkdownHighlighter.tokens(in: text as NSString).map(\.style)
    }

    func testBlocks() {
        XCTAssertEqual(styles("# 見出し"), [.heading])
        XCTAssertEqual(styles("> 引用"), [.quote])
        XCTAssertEqual(styles("- 項目"), [.marker])
        XCTAssertEqual(styles("---"), [.marker])
    }

    func testInlineRanges() {
        let tokens = MarkdownHighlighter.tokens(in: "abc **太字** `x`" as NSString)
        XCTAssertEqual(tokens[0], .init(range: NSRange(location: 4, length: 6), style: .bold))
        XCTAssertEqual(tokens[1], .init(range: NSRange(location: 11, length: 3), style: .code))
    }

    func testFenceHidesMarkdown() {
        XCTAssertEqual(styles("```\n# no\n**no**\n```\n# yes"), [.marker, .code, .code, .marker, .heading])
    }
}

final class ThemeTests: XCTestCase {
    func testHexRoundTrip() {
        XCTAssertEqual(NSColor(hex: "#12AB9F")?.hexString, "#12AB9F")
        XCTAssertNil(NSColor(hex: "red"))
    }

    func testDarkDetection() {
        XCTAssertTrue(EditorTheme.solarizedDark.isDark)
        XCTAssertFalse(EditorTheme.sepia.isDark)
    }

    func testSystemFollowsAppearance() {
        XCTAssertEqual(ThemeChoice.system.theme(isSystemDark: true, custom: .sepia), .dark)
        XCTAssertEqual(ThemeChoice.custom.theme(isSystemDark: true, custom: .sepia), .sepia)
    }
}

@MainActor
final class MarkdownEditorTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!

    override func setUp() async throws {
        _ = NSApplication.shared
        document = Document()
        document.markdownOverride = true
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
    }

    override func tearDown() async throws {
        document.close()
    }

    func testHighlightKeepsTextSelectionAndSavedBytes() throws {
        let view = controller.textView
        view.string = "# 見出し\n本文"
        view.setSelectedRange(NSRange(location: 3, length: 0))
        controller.updateHighlighting()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))
        let font = view.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        let data = try document.data(ofType: "public.plain-text")
        XCTAssertEqual(String(data: data, encoding: .utf8), "# 見出し\n本文")
    }

    func testThemeChangeReachesOpenWindow() {
        let original = EditorSettings.themeChoice
        defer { EditorSettings.themeChoice = original }
        EditorSettings.themeChoice = .solarizedDark
        let view = controller.textView
        XCTAssertEqual(view.backgroundColor.hexString, EditorTheme.solarizedDark.background)
        XCTAssertEqual(view.insertionPointColor.hexString, EditorTheme.solarizedDark.caret)
        XCTAssertEqual(controller.window?.appearance?.name, .darkAqua)
    }

    func testCurrentLineRectFollowsPoint() {
        let view = controller.textView
        view.string = "one\ntwo\n"
        view.currentLineColor = .red
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let first = view.currentLineRect()!
        view.setSelectedRange(NSRange(location: 4, length: 0))
        let second = view.currentLineRect()!
        XCTAssertGreaterThan(second.minY, first.minY)
        view.setSelectedRange(NSRange(location: 8, length: 0))
        XCTAssertGreaterThan(view.currentLineRect()!.minY, second.minY)
    }
}
