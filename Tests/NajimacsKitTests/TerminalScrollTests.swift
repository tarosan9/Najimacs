import AppKit
import XCTest
import SwiftTerm
@testable import NajimacsKit

/// ターミナルのスクロール（Claude Code の回答がスクロールできなかった件）。
@MainActor
final class TerminalScrollTests: XCTestCase {
    private var window: NSWindow!

    private func makeView() -> ClaudeTerminalView {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = ClaudeTerminalView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(view)
        return view
    }

    /// 行単位（マウスのホイール）のスクロール。正は上。
    private func wheel(_ lines: Int32) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
        return NSEvent(cgEvent: cg)!
    }

    /// ピクセル単位（トラックパッド）のスクロール。
    private func trackpad(_ pixels: Int32) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0)!
        return NSEvent(cgEvent: cg)!
    }

    private func sent(by view: ClaudeTerminalView, _ action: () -> Void) -> String {
        var bytes: [UInt8] = []
        view.onSend = { bytes += $0 }
        action()
        view.onSend = nil
        return String(decoding: bytes, as: UTF8.self)
    }

    private func numberedLines(_ range: ClosedRange<Int>) -> String {
        range.map { "line \($0)\r\n" }.joined()
    }

    private func topText(_ view: ClaudeTerminalView) -> String {
        view.getTerminal().getLine(row: 0)?.translateToString(trimRight: true) ?? ""
    }

    /// Claude Code は代替画面に全画面で描き、マウスの報告（SGR）を頼んで、ホイールの報告で回答をスクロールする。
    /// SwiftTerm 1.11 はホイールをスクロールバックにしか使わず、Claude Code に何も届かなかった。
    func testWheelIsReportedWhenTheProgramAsksForMouseEvents() {
        let view = makeView()
        view.feed(text: "\u{1B}[?1049h\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1003h\u{1B}[?1006h")
        let up = sent(by: view) { view.handleScrollWheel(wheel(1)) }
        XCTAssertTrue(up.hasPrefix("\u{1B}[<64;"), up.debugDescription)
        XCTAssertTrue(up.hasSuffix("M"))
        let down = sent(by: view) { view.handleScrollWheel(wheel(-1)) }
        XCTAssertTrue(down.hasPrefix("\u{1B}[<65;"), down.debugDescription)
    }

    /// 代替画面でマウスの報告を頼んでいないプログラム（less など）には、↑↓キーとして送る。
    func testWheelBecomesArrowKeysOnTheAlternateScreen() {
        let view = makeView()
        view.feed(text: "\u{1B}[?1049h")
        XCTAssertEqual(sent(by: view) { view.handleScrollWheel(wheel(1)) }, "\u{1B}[A")
        XCTAssertEqual(sent(by: view) { view.handleScrollWheel(wheel(-1)) }, "\u{1B}[B")
        view.feed(text: "\u{1B}[?1h") // アプリケーションカーソルモード
        XCTAssertEqual(sent(by: view) { view.handleScrollWheel(wheel(1)) }, "\u{1B}OA")
    }

    /// ふつうの画面ではスクロールバックを動かし、プログラムには何も送らない。
    func testWheelScrollsTheScrollbackOnTheNormalScreen() {
        let view = makeView()
        view.feed(text: numberedLines(1...100))
        let bottom = view.getTerminal().buffer.yDisp
        XCTAssertEqual(sent(by: view) { view.handleScrollWheel(wheel(3)) }, "")
        XCTAssertEqual(view.getTerminal().buffer.yDisp, bottom - 3)
        view.handleScrollWheel(wheel(-3))
        XCTAssertEqual(view.getTerminal().buffer.yDisp, bottom)
    }

    /// トラックパッドの小さな移動量も捨てずに足し合わせ、1行分たまったら動かす。
    func testTrackpadDeltasAccumulate() {
        let view = makeView()
        view.feed(text: numberedLines(1...100))
        let bottom = view.getTerminal().buffer.yDisp
        let event = trackpad(4)
        XCTAssertTrue(event.hasPreciseScrollingDeltas)
        let lineHeight = view.bounds.height / CGFloat(view.getTerminal().rows)
        let needed = Int((lineHeight / event.scrollingDeltaY).rounded(.up))
        for _ in 0..<(needed - 1) { view.handleScrollWheel(event) }
        XCTAssertEqual(view.getTerminal().buffer.yDisp, bottom)
        view.handleScrollWheel(event)
        XCTAssertEqual(view.getTerminal().buffer.yDisp, bottom - 1)
    }

    /// 上へ戻して読んでいる間に出力が届いても、見ている行がそのまま残る。
    func testOutputDoesNotPullTheViewBackDown() {
        let view = makeView()
        view.feed(text: numberedLines(1...100))
        view.scrollUp(lines: 30)
        let top = topText(view)
        view.dataReceived(slice: Array(numberedLines(101...140).utf8)[...])
        XCTAssertEqual(topText(view), top)
        XCTAssertLessThan(view.scrollPosition, 1)
    }

    /// スクロールバックが一杯で古い行が捨てられていくときも、見ている行を追いかける。
    func testOutputDoesNotPullTheViewBackDownWhenTheScrollbackIsFull() {
        let view = makeView()
        view.feed(text: numberedLines(1...800))
        view.scrollUp(lines: 50)
        let top = topText(view)
        view.dataReceived(slice: Array(numberedLines(801...820).utf8)[...])
        XCTAssertEqual(topText(view), top)
    }

    /// いちばん下で見ているときは、これまでどおり出力について下へ進む。
    func testOutputFollowsWhenAtTheBottom() {
        let view = makeView()
        view.feed(text: numberedLines(1...100))
        view.dataReceived(slice: Array(numberedLines(101...110).utf8)[...])
        XCTAssertEqual(view.scrollPosition, 1)
        let rows = view.getTerminal().rows
        XCTAssertEqual(view.getTerminal().getLine(row: rows - 2)?.translateToString(trimRight: true), "line 110")
    }

    private func key(_ scalar: Int, _ mods: NSEvent.ModifierFlags) -> NSEvent {
        let s = String(UnicodeScalar(scalar)!)
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!
    }

    func testPageScrollKeys() {
        XCTAssertEqual(ClaudeTerminalView.pageScrollDirection(for: key(NSUpArrowFunctionKey, [.command, .function, .numericPad])), true)
        XCTAssertEqual(ClaudeTerminalView.pageScrollDirection(for: key(NSDownArrowFunctionKey, [.command, .function])), false)
        XCTAssertEqual(ClaudeTerminalView.pageScrollDirection(for: key(NSPageUpFunctionKey, [.shift, .function])), true)
        XCTAssertEqual(ClaudeTerminalView.pageScrollDirection(for: key(NSPageDownFunctionKey, [.shift, .function])), false)
        // ↑ だけ、⇧↑ は Claude Code に渡す
        XCTAssertNil(ClaudeTerminalView.pageScrollDirection(for: key(NSUpArrowFunctionKey, [.function])))
        XCTAssertNil(ClaudeTerminalView.pageScrollDirection(for: key(NSUpArrowFunctionKey, [.shift, .function])))

        let view = makeView()
        view.feed(text: numberedLines(1...100))
        let bottom = view.getTerminal().buffer.yDisp
        XCTAssertTrue(view.handlePageScrollKey(key(NSUpArrowFunctionKey, [.command, .function])))
        XCTAssertEqual(view.getTerminal().buffer.yDisp, bottom - view.getTerminal().rows)
        // 代替画面では PageUp としてプログラムに送る（Claude Code が回答をスクロールする）
        view.feed(text: "\u{1B}[?1049h")
        XCTAssertEqual(sent(by: view) { _ = view.handlePageScrollKey(key(NSUpArrowFunctionKey, [.command, .function])) }, "\u{1B}[5~")
    }

    /// 実際のイベントの流れ（アプリのイベントキュー）を通っても、ターミナル宛てのホイールとキーをここで扱う。
    func testEventsFromTheQueueReachTheTerminal() {
        let view = makeView()
        view.feed(text: "\u{1B}[?1049h\u{1B}[?1000h\u{1B}[?1006h")
        window.makeFirstResponder(view)
        var bytes: [UInt8] = []
        view.onSend = { bytes += $0 }

        let s = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .function], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: s,
                                   charactersIgnoringModifiers: s, isARepeat: false, keyCode: 126)!
        NSApp.postEvent(key, atStart: false)
        // キューに先にほかのイベントがあれば、それも流してから
        let deadline = Date().addingTimeInterval(2)
        while bytes.isEmpty, Date() < deadline,
              let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true) {
            NSApp.sendEvent(next)
        }
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("\u{1B}[5~"), text.debugDescription)
        // ホイールは、ポインタがターミナルの上にあるときだけ受け取る
        let viewRect = view.convert(view.bounds, to: nil)
        XCTAssertTrue(view.receivesScroll(at: NSPoint(x: viewRect.midX, y: viewRect.midY)))
        let other = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
        window.contentView!.addSubview(other)
        XCTAssertFalse(view.receivesScroll(at: NSPoint(x: 10, y: 10)))
    }
}
