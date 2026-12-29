import AppKit
import XCTest
@testable import NajimacsKit

/// 脆弱性診断の指摘に対する回帰テスト。
final class MarkdownSecurityTests: XCTestCase {
    private func html(_ markdown: String, remote: Bool = false) -> String {
        MarkdownRenderer.html(markdown, allowRemoteImages: remote)
    }

    // 指摘1: 内部の目印と同じ文字を含む本文でクラッシュしていた
    func testMarkerCharactersDoNotCrash() {
        XCTAssertEqual(html("a \u{E000}9999\u{E001} b"), "<p>a \u{FFFD}9999\u{FFFD} b</p>")
        XCTAssertEqual(html("\u{E002}\u{E003}"), "<p>\u{FFFD}\u{FFFD}</p>")
    }

    // 指摘2: コードの中に目印を書くと、自分自身を展開し続けて止まらなかった
    func testSelfReferencingMarkerTerminates() {
        XCTAssertEqual(html("`\u{E000}0\u{E001}`"), "<p><code>\u{FFFD}0\u{FFFD}</code></p>")
        XCTAssertEqual(html("![`a`](b.png) `c`"), "<p><img src=\"b.png\" alt=\"<code>a</code>\"> <code>c</code></p>")
    }

    // 指摘3: プレビューを開いただけで外部の画像を取りに行っていた
    func testRemoteImagesAreNotLoadedByDefault() {
        XCTAssertEqual(html("![追跡](https://tracker.example/p.png)"),
                       "<p><a class=\"blocked-image\" href=\"https://tracker.example/p.png\">[外部の画像: 追跡]</a></p>")
        XCTAssertEqual(html("![](http://tracker.example/p.png)"),
                       "<p><a class=\"blocked-image\" href=\"http://tracker.example/p.png\">[外部の画像]</a></p>")
        XCTAssertEqual(html("![図](https://example.com/a.png)", remote: true),
                       "<p><img src=\"https://example.com/a.png\" alt=\"図\"></p>")
        XCTAssertEqual(html("![図](images/図1.png)"), "<p><img src=\"images/図1.png\" alt=\"図\"></p>")
    }

    // 指摘4: URLの検査
    func testURLSchemesAreRestricted() {
        XCTAssertEqual(html("[x](javascript:alert(1))"), "<p>x)</p>")
        XCTAssertEqual(html("[x](JaVaScRiPt:alert(1))"), "<p>x)</p>")
        XCTAssertEqual(html("[x](data:text/html,hi)"), "<p>x</p>")
        XCTAssertEqual(html("[x](file:///etc/passwd)"), "<p>x</p>")
        XCTAssertEqual(html("[x](//evil.example/)"), "<p>x</p>")
        XCTAssertEqual(html("![x](//evil.example/t.png)"), "<p>x</p>")
        // 実体参照はさらにエスケープされ、ただの相対パスとして扱われる（スクリプトにはならない）
        XCTAssertEqual(html("[x](javascript&colon;alert)"), "<p><a href=\"javascript&amp;colon;alert\">x</a></p>")
        XCTAssertEqual(html("[x](mailto:a@example.com)"), "<p><a href=\"mailto:a@example.com\">x</a></p>")
        XCTAssertEqual(html("[x](docs/手順.md#a:b)"), "<p><a href=\"docs/手順.md#a:b\">x</a></p>")
    }

    func testAttributeInjectionIsEscaped() {
        XCTAssertEqual(html("![a\" onerror=\"x](p.png)"),
                       "<p><img src=\"p.png\" alt=\"a&quot; onerror=&quot;x\"></p>")
    }
}

// 指摘5: パスワード管理アプリからのコピーをキルリングに残していた
@MainActor
final class PrivateClipboardTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }

    override func setUp() async throws {
        _ = NSApplication.shared
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.makeFirstResponder(view)
    }

    override func tearDown() async throws {
        document.close()
        NSPasteboard.general.clearContents()
    }

    private func yank() {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: "y", charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16)!
        if !view.performKeyEquivalent(with: event) { view.keyDown(with: event) }
        RunLoop.current.run(until: Date())
    }

    private func copy(_ text: String, private isPrivate: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        var types: [NSPasteboard.PasteboardType] = [.string]
        if isPrivate { types.append(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
        pasteboard.declareTypes(types, owner: nil)
        pasteboard.setString(text, forType: .string)
        if isPrivate { pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }

    func testConcealedTextIsPastedButNotKept() {
        copy("ふつうの文", private: false)
        view.string = ""
        yank()
        copy("p@ssw0rd", private: true)
        yank()
        XCTAssertEqual(view.string, "ふつうの文p@ssw0rd")
        yank()
        XCTAssertEqual(view.string, "ふつうの文p@ssw0rdp@ssw0rd")
        XCTAssertFalse(SharedKillRing.shared.ring.items.contains("p@ssw0rd"))
        XCTAssertTrue(SharedKillRing.shared.ring.items.contains("ふつうの文"))
    }
}
