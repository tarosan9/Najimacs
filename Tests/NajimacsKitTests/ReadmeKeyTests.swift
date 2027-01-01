import AppKit
import XCTest
@testable import NajimacsKit

/// README のキー一覧を、実際のキーボード（US配列）と同じイベントで確かめる。
/// CGEvent から作った NSEvent は、文字を現在のキー配列から求めるので、Shift や Option の組み合わせも実物どおりになる。
@MainActor
final class ReadmeKeyTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }
    private var window: NSWindow { controller.window! }

    private let c = CGEventFlags.maskControl
    private let o = CGEventFlags.maskAlternate
    private let s = CGEventFlags.maskShift

    /// US配列のキーコード
    private static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "x": 7, "c": 8, "v": 9, "b": 11, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "2": 19, "-": 27, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, ",": 43, "/": 44, "n": 45, ".": 47, "TAB": 48, "SPC": 49, "DEL": 51, "ESC": 53, "RET": 36,
        "=": 24, "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    override func setUp() async throws {
        _ = NSApplication.shared
        // 試す Mac で AquaSKK などを選んでいても、C-j の結果が変わらないようにする
        SKKInput.selectedInputSource = { _ in "com.apple.keylayout.ABC" }
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        window.setContentSize(NSSize(width: 600, height: 300))
        window.orderBack(nil)
        window.makeFirstResponder(view)
    }

    override func tearDown() async throws {
        window.orderOut(nil)
        document.close()
    }

    private func event(_ key: String, _ flags: CGEventFlags) -> NSEvent {
        let cg = CGEvent(keyboardEventSource: nil, virtualKey: ReadmeKeyTests.codes[key]!, keyDown: true)!
        cg.flags = flags
        return NSEvent(cgEvent: cg)!
    }

    /// NSApplication と同じく、Control付きはキー等価として先に試してから keyDown を送る。
    private func press(_ key: String, _ flags: CGEventFlags = []) {
        let e = event(key, flags)
        let responder = window.firstResponder!
        if !(flags.contains(.maskControl) && responder.performKeyEquivalent(with: e)) {
            responder.keyDown(with: e)
        }
        RunLoop.current.run(until: Date())
    }

    private func setText(_ text: String, point: Int = 0) {
        view.string = text
        view.setSelectedRange(NSRange(location: point, length: 0))
    }

    // MARK: 全キーの対応

    func testEveryReadmeKeyReachesItsCommand() {
        let table: [(String, [(String, CGEventFlags)], EditorCommand)] = [
            ("C-f", [("f", c)], .forwardChar), ("C-b", [("b", c)], .backwardChar),
            ("C-n", [("n", c)], .nextLine), ("C-p", [("p", c)], .previousLine),
            ("C-a", [("a", c)], .beginningOfLine), ("C-e", [("e", c)], .endOfLine),
            ("M-f", [("f", o)], .forwardWord), ("M-b", [("b", o)], .backwardWord),
            ("M-<", [(",", [o, s])], .beginningOfBuffer), ("M->", [(".", [o, s])], .endOfBuffer),
            ("C-v", [("v", c)], .scrollUp), ("M-v", [("v", o)], .scrollDown), ("C-l", [("l", c)], .recenter),
            ("C-Space", [("SPC", c)], .setMark), ("C-@", [("2", [c, s])], .setMark),
            ("C-x Space", [("x", c), ("SPC", [])], .setMark),
            ("C-x C-x", [("x", c), ("x", c)], .exchangePointAndMark), ("C-x h", [("x", c), ("h", [])], .markWholeBuffer),
            ("C-g", [("g", c)], .quit), ("C-w", [("w", c)], .killRegion), ("M-w", [("w", o)], .copyRegion),
            ("C-k", [("k", c)], .killLine), ("M-d", [("d", o)], .killWord), ("M-Delete", [("DEL", o)], .backwardKillWord),
            ("C-y", [("y", c)], .yank), ("M-y", [("y", o)], .yankPop),
            ("C-d", [("d", c)], .deleteChar), ("C-h", [("h", c)], .deleteBackwardChar),
            ("C-/", [("/", c)], .undo), ("C-_", [("-", [c, s])], .undo), ("C-x u", [("x", c), ("u", [])], .undo),
            ("C-o", [("o", c)], .openLine), ("C-j", [("j", c)], .newline), ("C-t", [("t", c)], .transposeChars),
            ("M-u", [("u", o)], .upcaseWord), ("M-l", [("l", o)], .downcaseWord), ("M-c", [("c", o)], .capitalizeWord),
            ("C-c n", [("c", c), ("n", [])], .renumberList), ("C-c TAB", [("c", c), ("TAB", [])], .indentLinesWithTab),
            ("C-c i", [("c", c), ("i", [])], .insertLinePrefix),
            ("C-c t", [("c", c), ("t", [])], .terminal),
            ("C-c o", [("c", c), ("o", [])], .outlineMode), ("C-c d", [("c", c), ("d", [])], .newDaughter),
            ("C-c a", [("c", c), ("a", [])], .newAunt), ("C-c e", [("c", c), ("e", [])], .toggleFold),
            ("C-c +", [("c", c), ("=", [s])], .expandAll), ("C-c -", [("c", c), ("-", [])], .collapseAll),
            ("C-c up", [("c", c), ("up", [])], .moveTopicUp), ("C-c down", [("c", c), ("down", [])], .moveTopicDown),
            ("C-c left", [("c", c), ("left", [])], .moveTopicLeft), ("C-c right", [("c", c), ("right", [])], .moveTopicRight),
            ("C-c j", [("c", c), ("j", [])], .joinTopic), ("C-c s", [("c", c), ("s", [])], .sortDaughters),
            ("C-c f", [("c", c), ("f", [])], .selectFamily),
            ("C-x C-f", [("x", c), ("f", c)], .findFile), ("C-x C-s", [("x", c), ("s", c)], .saveBuffer),
            ("C-x C-w", [("x", c), ("w", c)], .writeFile), ("C-x k", [("x", c), ("k", [])], .killBuffer),
            ("C-x C-c", [("x", c), ("c", c)], .saveBuffersKillEmacs),
            ("C-x C-j", [("x", c), ("j", c)], .skkMode),
            ("C-s", [("s", c)], .isearchForward), ("C-r", [("r", c)], .isearchBackward),
        ]
        for (label, strokes, expected) in table {
            let names = strokes.map { KeyStroke(event: event($0.0, $0.1))?.name ?? "nil" }
            XCTAssertEqual(Keymap.lookup(names), .command(expected), "\(label) が \(names) として届いた")
        }
    }

    // MARK: これまでテストのなかったキーの動作

    func testPageScrollAndRecenter() {
        setText((1...300).map { "行\($0)" }.joined(separator: "\n"))
        press("v", c)
        let afterPage = view.point
        XCTAssertGreaterThan(afterPage, 0)
        press("v", o)
        XCTAssertLessThan(view.point, afterPage)

        press("v", c)
        press("v", c)
        let before = view.visibleRect.minY
        press("l", c)
        XCTAssertNotEqual(view.visibleRect.minY, before)
    }

    func testControlSpaceAndControlXSpaceSetMark() {
        setText("abcdef", point: 1)
        press("SPC", c)
        XCTAssertTrue(view.markActive)
        press("f", c)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 1, length: 1))
        press("g", c)
        press("x", c)
        press("SPC")
        XCTAssertTrue(view.markActive)
        XCTAssertEqual(view.mark, 2)
        XCTAssertEqual(view.string, "abcdef")
    }

    func testControlAtWithShiftSetsMark() {
        setText("abc")
        press("2", [c, s])
        XCTAssertTrue(view.markActive)
        XCTAssertEqual(view.string, "abc")
    }

    func testMetaLessGreaterMoveToEnds() {
        setText("one\ntwo\nthree", point: 5)
        press(".", [o, s])
        XCTAssertEqual(view.point, 13)
        press(",", [o, s])
        XCTAssertEqual(view.point, 0)
        XCTAssertEqual(view.string, "one\ntwo\nthree")
    }

    func testMetaDeleteKillsPreviousWord() {
        setText("hello world", point: 11)
        press("DEL", o)
        XCTAssertEqual(view.string, "hello ")
        press("y", c)
        XCTAssertEqual(view.string, "hello world")
    }

    func testAllUndoKeys() {
        setText("")
        for key in ["a", "b", "c"] {
            view.insertText(key, replacementRange: view.selectedRange())
            view.breakUndoCoalescing()
            RunLoop.current.run(until: Date())
        }
        XCTAssertEqual(view.string, "abc")
        press("/", c)
        XCTAssertEqual(view.string, "ab")
        press("-", [c, s])
        XCTAssertEqual(view.string, "a")
        press("x", c)
        press("u")
        XCTAssertEqual(view.string, "")
    }

    func testNewlineAndTranspose() {
        setText("\tab", point: 3)
        press("j", c)
        XCTAssertEqual(view.string, "\tab\n")
        setText("abc", point: 1)
        press("t", c)
        XCTAssertEqual(view.string, "bac")
    }

    func testWordCaseCommands() {
        setText("one two three")
        press("u", o)
        XCTAssertEqual(view.string, "ONE two three")
        press("c", o)
        XCTAssertEqual(view.string, "ONE Two three")
        press("l", o)
        XCTAssertEqual(view.string, "ONE Two three")
        XCTAssertEqual(view.point, 13)
        setText("HELLO World", point: 0)
        press("l", o)
        press("l", o)
        XCTAssertEqual(view.string, "hello world")
        // 単語の途中からは、そこから後ろだけを変える
        setText("hello", point: 2)
        press("u", o)
        XCTAssertEqual(view.string, "heLLO")
        XCTAssertEqual(view.point, 5)
        // まとめて1回の取り消しで戻る
        press("/", c)
        XCTAssertEqual(view.string, "hello")
    }

    func testControlXControlSSavesAndControlXKCloses() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try "old".write(to: url, atomically: true, encoding: .utf8)
        try document.read(from: url, ofType: "public.plain-text")
        document.fileURL = url
        document.fileType = "public.plain-text"
        view.string = "保存した内容"
        document.updateChangeCount(.changeDone)
        press("x", c)
        press("s", c)
        let deadline = Date().addingTimeInterval(3)
        while (try? String(contentsOf: url, encoding: .utf8)) != "保存した内容", Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "保存した内容")

        window.orderFront(nil)
        press("x", c)
        press("k")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(window.isVisible)
    }

    // MARK: 検索中のキー

    private var inSearch: Bool { window.firstResponder is IsearchField }

    func testIsearchControlYEscAndControlH() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("beta", forType: .string)
        setText("alpha beta gamma")
        press("s", c)
        press("y", c)
        XCTAssertEqual(view.point, 10)
        press("h", c)
        XCTAssertEqual(view.point, 0)
        press("y", c)
        press("ESC")
        XCTAssertFalse(inSearch)
        XCTAssertEqual(view.point, 10)
        XCTAssertEqual(view.mark, 0)
    }
}
