import AppKit
import XCTest
@testable import NajimacsKit

/// 実物のウインドウとテキストビューに、合成したキーイベントを送る統合テスト。
@MainActor
final class EditorKeyTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }

    private static let keyCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "x": 7, "c": 8, "v": 9, "b": 11,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "p": 35, "l": 37,
        "k": 40, "n": 45, "m": 46, "j": 38,
    ]

    override func setUp() async throws {
        _ = NSApplication.shared
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.orderBack(nil)
        controller.window?.makeFirstResponder(view)
    }

    override func tearDown() async throws {
        controller.window?.orderOut(nil)
        document.close()
    }

    private func setText(_ text: String, point: Int = 0) {
        view.string = text
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.setSelectedRange(NSRange(location: point, length: 0))
    }

    /// "C-f" "M-b" "RET" "a" のような表記で1打ずつ送る。
    private func press(_ names: String...) {
        for name in names {
            var flags: NSEvent.ModifierFlags = []
            var key = name
            if key.hasPrefix("C-") {
                flags.insert(.control)
                key.removeFirst(2)
            }
            if key.hasPrefix("M-") {
                flags.insert(.option)
                key.removeFirst(2)
            }
            let special: [String: (UInt16, String)] = [
                "RET": (36, "\r"), "DEL": (51, "\u{7F}"), "ESC": (53, "\u{1B}"), "SPC": (49, " "),
                "<": (43, "<"), ">": (47, ">"), "/": (44, "/"),
            ]
            let (code, characters) = special[key]
                ?? (EditorKeyTests.keyCodes[key.first!] ?? 0, key)
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code)!
            let responder = controller.window!.firstResponder
            if !(flags.contains(.control) && responder!.performKeyEquivalent(with: event)) {
                responder!.keyDown(with: event)
            }
            // 実際の操作と同じく、1打ごとにランループへ戻してUndoのグループを閉じる
            RunLoop.current.run(until: Date())
        }
    }

    private var inField: Bool { controller.window?.firstResponder is IsearchField }

    private func typeInSearch(_ text: String) {
        (controller.window!.firstResponder as! NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func testBasicMovement() {
        setText("hello world\nsecond line\n")
        press("C-f", "C-f")
        XCTAssertEqual(view.point, 2)
        press("C-b")
        XCTAssertEqual(view.point, 1)
        press("C-e")
        XCTAssertEqual(view.point, 11)
        press("C-a")
        XCTAssertEqual(view.point, 0)
        press("C-n")
        XCTAssertEqual(view.point, 12)
        press("C-p")
        XCTAssertEqual(view.point, 0)
        press("M-f")
        XCTAssertEqual(view.point, 5)
        press("M-b")
        XCTAssertEqual(view.point, 0)
        press("M->")
        XCTAssertEqual(view.point, 24)
        press("M-<")
        XCTAssertEqual(view.point, 0)
    }

    func testEscapeActsAsMeta() {
        setText("hello world")
        press("ESC", "f")
        XCTAssertEqual(view.point, 5)
    }

    func testRegionKillAndYank() {
        setText("one two three")
        press("C-@", "M-f")
        XCTAssertTrue(view.markActive)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 3))
        press("C-w")
        XCTAssertEqual(view.string, " two three")
        press("M->", "C-y")
        XCTAssertEqual(view.string, " two threeone")
        press("C-/")
        XCTAssertEqual(view.string, " two three")
    }

    func testRegionExtendsAcrossLinesAndKeepsColumn() {
        setText("abcdef\nx\nabcdef\n", point: 4)
        press("C-@", "C-n", "C-n")
        XCTAssertEqual(view.point, 13)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 9))
    }

    func testRegionNextLineCrossesShortWrappedLine() {
        // 折り返された段落の最後の短い行へ C-n で入ると、そこから先へ進めなくなっていた
        let paragraph = String(repeating: "おいしいカレーってどうやったら作れるんだろう？", count: 9) + "おわり"
        let text = paragraph + "\n\n次の行\n"
        setText(text)
        press("C-@")
        for _ in 0..<12 { press("C-n") }
        XCTAssertTrue(view.markActive)
        XCTAssertEqual(view.point, (text as NSString).length)
        press("C-p", "C-p")
        XCTAssertEqual(view.point, (paragraph as NSString).length + 1)
    }

    func testExchangePointAndMark() {
        setText("abcdef", point: 2)
        press("C-@", "C-f", "C-f", "C-x", "C-x")
        XCTAssertEqual(view.point, 2)
        XCTAssertEqual(view.mark, 4)
        press("C-b")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 1, length: 3))
    }

    func testQuitDeactivatesRegion() {
        setText("abcdef")
        press("C-@", "C-f", "C-f", "C-g")
        XCTAssertFalse(view.markActive)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testConsecutiveKillLinesAppend() {
        setText("aa\nbb\ncc")
        press("C-k", "C-k", "C-k")
        XCTAssertEqual(view.string, "\ncc")
        press("C-y")
        XCTAssertEqual(view.string, "aa\nbb\ncc")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "aa\nbb")
    }

    func testYankPop() {
        setText("first second")
        press("M-d")
        press("C-f")
        press("M-d")
        XCTAssertEqual(view.string, " ")
        press("C-y", "M-y")
        XCTAssertEqual(view.string, " first")
    }

    func testCopyRegionAndMarkWholeBuffer() {
        setText("abc")
        press("C-x", "h", "M-w")
        XCTAssertFalse(view.markActive)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "abc")
    }

    func testYankPicksUpExternalClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("外部", forType: .string)
        setText("")
        press("C-y")
        XCTAssertEqual(view.string, "外部")
    }

    func testControlKeysInEditing() {
        setText("ab", point: 1)
        press("C-d")
        XCTAssertEqual(view.string, "a")
        press("C-h")
        XCTAssertEqual(view.string, "")
        setText("ab", point: 1)
        press("C-o")
        XCTAssertEqual(view.string, "a\nb")
        XCTAssertEqual(view.point, 1)
    }

    func testIsearchForwardAndExit() {
        setText("alpha beta alpha beta")
        press("C-s")
        XCTAssertTrue(inField)
        typeInSearch("b")
        typeInSearch("e")
        XCTAssertEqual(view.point, 8)
        press("C-s")
        XCTAssertEqual(view.point, 19)
        press("RET")
        XCTAssertFalse(inField)
        XCTAssertEqual(view.point, 19)
        XCTAssertEqual(view.mark, 0)
    }

    func testIsearchAbortRestoresPoint() {
        setText("alpha beta", point: 2)
        press("C-s")
        typeInSearch("beta")
        XCTAssertEqual(view.point, 10)
        press("C-g")
        XCTAssertFalse(inField)
        XCTAssertEqual(view.point, 2)
    }

    func testIsearchBackwardAndDelete() {
        setText("one two one", point: 11)
        press("C-r")
        typeInSearch("one")
        XCTAssertEqual(view.point, 8)
        press("C-r")
        XCTAssertEqual(view.point, 0)
        press("DEL")
        XCTAssertEqual(view.point, 8)
        press("C-g")
        XCTAssertEqual(view.point, 11)
    }

    func testIsearchWrapAndJapanese() {
        setText("猫と犬と猫", point: 3)
        press("C-s")
        typeInSearch("猫")
        XCTAssertEqual(view.point, 5)
        press("C-s", "C-s")
        XCTAssertEqual(view.point, 1)
        press("RET")
    }

    func testCommandKeyExitsIsearchAndRuns() {
        setText("abc def\nnext", point: 0)
        press("C-s")
        typeInSearch("def")
        press("C-a")
        XCTAssertFalse(inField)
        XCTAssertEqual(view.point, 0)
        press("C-e")
        XCTAssertEqual(view.point, 7)
    }

    func testIsearchRepeatRecallsLast() {
        setText("xx word yy word")
        press("C-s")
        typeInSearch("word")
        press("RET", "M-<", "C-s", "C-s")
        XCTAssertEqual(view.point, 7)
        press("RET")
    }

    func testIsearchYankWord() {
        setText("find Target here Target")
        press("C-s")
        typeInSearch("f")
        press("C-w")
        XCTAssertEqual((controller.window?.firstResponder as? NSTextView)?.string, "find")
        press("C-g", "C-g")
    }

    func testUnknownPrefixSequenceDoesNotInsert() {
        setText("")
        press("C-x", "q")
        XCTAssertEqual(view.string, "")
    }

    func testPlainTypingStillWorks() {
        setText("")
        view.insertText("日本語", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string, "日本語")
    }
}
