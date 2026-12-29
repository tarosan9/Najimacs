import XCTest
import SwiftTerm
@testable import NajimacsKit

/// Claude Code が送る kitty キーボードプロトコルの問い合わせで、カーソルが画面の上へ飛ばないこと。
final class KittyKeyboardFilterTests: XCTestCase, TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}

    private func screen(_ bytes: [UInt8], chunk: Int = .max) -> [String] {
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 40, rows: 6))
        var filter = KittyKeyboardFilter()
        var index = 0
        while index < bytes.count {
            let end = min(bytes.count, index + chunk)
            terminal.feed(byteArray: filter.filter(bytes[index..<end]))
            index = end
        }
        return (0..<terminal.rows).map { terminal.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }
    }

    /// Claude Code の描き方を縮めたもの: 3行描き、2行上がって問い合わせ、その行を描き直す。
    private let claudeLike = Array("title\r\n❯ No\r\n  Yes\r\nenter\r\n\u{1B}[3A\u{1B}[?u\u{1B}[>0q\u{1B}[c\r  No\r\u{1B}[1B❯ Yes\r\u{1B}[2B".utf8)

    func testRedrawStaysInPlace() {
        let expected = ["title", "  No", "❯ Yes", "enter", "", ""]
        XCTAssertEqual(screen(claudeLike), expected)
        // 並びがどこで分かれて届いても同じ
        XCTAssertEqual(screen(claudeLike, chunk: 1), expected)
        XCTAssertEqual(screen(claudeLike, chunk: 5), expected)
        // SwiftTerm 1.11 は取り除かないと描き直した行が画面のいちばん上に出たが、今の版では取り違えない
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 40, rows: 6))
        terminal.feed(byteArray: claudeLike)
        XCTAssertEqual(terminal.getLine(row: 0)?.translateToString(trimRight: true), "title")
    }

    func testOnlyKittySequencesAreRemoved() {
        var filter = KittyKeyboardFilter()
        let kitty = "\u{1B}[?u\u{1B}[>1u\u{1B}[<u\u{1B}[=1;1u\u{1B}[>s"
        let others = "a\u{1B}[u\u{1B}[s\u{1B}[?2004h\u{1B}[1A\u{1B}[>0q\u{1B}\u{1B}[?25l\u{1B}(Bz\u{1B}[?1;2c"
        XCTAssertEqual(String(decoding: filter.filter(Array((kitty + others).utf8)), as: UTF8.self), others)
    }

    func testIncompleteSequenceIsKeptForTheNextChunk() {
        var filter = KittyKeyboardFilter()
        XCTAssertEqual(filter.filter(Array("x\u{1B}[?".utf8)), Array("x".utf8))
        XCTAssertEqual(filter.filter(Array("2004h".utf8)), Array("\u{1B}[?2004h".utf8))
        XCTAssertEqual(filter.filter(Array("\u{1B}[?".utf8)), [])
        XCTAssertEqual(filter.filter(Array("u!".utf8)), Array("!".utf8))
    }
}

final class KittyKeyboardFilterPendingTests: XCTestCase, TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}

    func testPendingBytesCanBeFlushed() {
        var filter = KittyKeyboardFilter()
        XCTAssertEqual(filter.filter(Array("abc\u{1B}[".utf8)), Array("abc".utf8))
        XCTAssertTrue(filter.hasPending)
        XCTAssertEqual(filter.flushPending(), Array("\u{1B}[".utf8))
        XCTAssertFalse(filter.hasPending)
    }

    /// 日本語の文字のバイトが分かれて届いても、そのまま表示される（フィルターは文字を止めない）。
    func testSplitUTF8PassesThrough() {
        let terminal = Terminal(delegate: self, options: TerminalOptions(cols: 20, rows: 2))
        var filter = KittyKeyboardFilter()
        for byte in Array("日本語".utf8) {
            let out = filter.filter([byte])
            XCTAssertEqual(out, [byte])
            terminal.feed(byteArray: out)
        }
        XCTAssertFalse(filter.hasPending)
        // 全角の文字は2桁を使い、2桁目は詰め物になる
        XCTAssertEqual(terminal.getLine(row: 0)?.translateToString(trimRight: true).replacingOccurrences(of: "\0", with: ""), "日本語")
    }
}

/// ターミナルでの日本語入力。変換中の文字は端末に送らずに重ねて表示し、確定した文字だけを送る。
@MainActor
final class TerminalInputMethodTests: XCTestCase {
    func testMarkedTextIsShownAndOnlyCommittedTextIsSent() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let view = ClaudeTerminalView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(view)
        // 送った文字をそのまま返す cat で、端末に何が送られたかを見る
        view.startProcess(executable: "/bin/cat", args: [], environment: nil, execName: nil, currentDirectory: "/tmp")
        defer { view.terminate() }
        func screen() -> String {
            let terminal = view.getTerminal()
            // 全角の文字の2桁目（詰め物）は除いて比べる
            return (0..<3).map { terminal.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }.joined(separator: "\n")
                .replacingOccurrences(of: "\0", with: "").replacingOccurrences(of: " ", with: "")
        }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }

        // 「にほんご」と打って変換中
        view.setMarkedText("にほんご", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.hasMarkedText())
        XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 4))
        XCTAssertEqual(view.markedTextLabel?.stringValue, "にほんご")
        XCTAssertFalse(view.markedTextLabel?.isHidden ?? true)
        wait()
        XCTAssertFalse(screen().contains("にほんご"), "変換中の文字は端末に送らない")

        // 変換して確定
        view.setMarkedText(NSAttributedString(string: "日本語"), selectedRange: NSRange(location: 0, length: 3), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.markedTextLabel?.stringValue, "日本語")
        view.insertText("日本語", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertNil(view.markedTextLabel)
        wait()
        XCTAssertTrue(screen().contains("日本語"), screen())

        // 続けて打った次の文字もすぐ届く
        view.insertText(NSAttributedString(string: "を"), replacementRange: NSRange(location: NSNotFound, length: 0))
        wait()
        XCTAssertTrue(screen().contains("日本語を"), screen())

        // 変換を取り消したら表示も消える
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertNil(view.markedTextLabel)
    }
}
