import AppKit
import XCTest
import SwiftTerm
@testable import NajimacsKit

/// ターミナルの表示が中身とずれないこと（日本語を確定したときに行が崩れて見えた件）。
@MainActor
final class TerminalRedrawTests: XCTestCase {
    private func makeView(plain: Bool = false) -> (NSWindow, LocalProcessTerminalView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        let frame = window.contentView!.bounds
        let view = plain ? LocalProcessTerminalView(frame: frame) : ClaudeTerminalView(frame: frame)
        window.contentView!.addSubview(view)
        return (window, view)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    /// SwiftTerm 1.11 は、少し上へ戻して見ている間にその場で書き換えられた行を、画面の別の行として
    /// 描き直してしまい、書き換えた行に古い字が残る（SwiftTerm 1.13 以降で直っている）。
    /// どこを描き直すときもビュー全体を描き直して、画面と中身がずれないようにしている。
    func testSmallInvalidationsBecomeTheWholeView() {
        let (_, plainView) = makeView()
        let view = plainView as! ClaudeTerminalView
        view.setNeedsDisplay(NSRect(x: 0, y: 100, width: 50, height: 20))
        XCTAssertEqual(view.lastInvalidatedRect, view.bounds)
        // 端末に字が届いて SwiftTerm が行だけを描き直そうとしても、ビュー全体になる
        view.feed(text: "\u{1B}[3;1Hこんにちは")
        settle()
        XCTAssertEqual(view.lastInvalidatedRect, view.bounds)
    }

    /// 描き直しコマンド: 変換中の表示を消し、動いているプログラムに大きさが変わったと知らせる。
    func testRedrawEverythingClearsMarkedTextAndSignalsTheProgram() {
        let (_, plainView) = makeView()
        let view = plainView as! ClaudeTerminalView
        view.startProcess(executable: "/bin/sh", args: ["-c", "trap 'echo WINCH' WINCH; echo ready; while :; do sleep 0.05; done"],
                          environment: nil, execName: nil, currentDirectory: "/tmp")
        defer { view.terminate() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        view.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.hasMarkedText())

        view.redrawEverything()
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertNil(view.markedTextLabel)
        XCTAssertTrue(view.needsDisplay)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let terminal = view.getTerminal()
        let screen = (0..<terminal.rows).map { terminal.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }.joined(separator: "\n")
        XCTAssertTrue(screen.contains("WINCH"), screen)
        // 大きさは元に戻っている
        var size = winsize()
        _ = ioctl(view.process.childfd, TIOCGWINSZ, &size)
        XCTAssertEqual(Int(size.ws_row), terminal.rows)
    }
}
