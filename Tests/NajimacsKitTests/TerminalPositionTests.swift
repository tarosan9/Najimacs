import AppKit
import SwiftTerm
import XCTest
@testable import NajimacsKit

/// ターミナルを本文の下、右、左に出し、開いたまま動かせることを確かめる。
@MainActor
final class TerminalPositionTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var savedPosition: Any?

    override func setUp() async throws {
        _ = NSApplication.shared
        ClaudeTerminalPane.startsProcesses = false
        savedPosition = UserDefaults.standard.object(forKey: "terminalPosition")
        UserDefaults.standard.removeObject(forKey: "terminalPosition")
        document = Document()
        document.makeWindowControllers()
        controller = try XCTUnwrap(document.windowControllers.first as? EditorWindowController)
        controller.window!.setContentSize(NSSize(width: 1400, height: 800))
    }

    override func tearDown() async throws {
        controller.terminalPane?.stop()
        document.close()
        UserDefaults.standard.set(savedPosition, forKey: "terminalPosition")
        ClaudeTerminalPane.startsProcesses = true
    }

    private func choose(_ position: TerminalPosition) {
        let item = NSMenuItem()
        item.representedObject = position
        controller.setTerminalPosition(item)
        controller.window!.layoutIfNeeded()
    }

    /// ウインドウの中での本文とターミナルの枠。
    private func frames() -> (editor: NSRect, terminal: NSRect) {
        let pane = controller.terminalPane!
        let editor = controller.textView.enclosingScrollView!
        return (editor.convert(editor.bounds, to: nil), pane.convert(pane.bounds, to: nil))
    }

    private func check(_ position: TerminalPosition, _ message: String, line: UInt = #line) {
        let (editor, terminal) = frames()
        switch position {
        case .bottom:
            XCTAssertLessThanOrEqual(terminal.maxY, editor.minY, message, line: line)
            XCTAssertEqual(terminal.width, 1400, accuracy: 1, message, line: line)
        case .right:
            XCTAssertGreaterThanOrEqual(terminal.minX, editor.maxX, message, line: line)
            XCTAssertEqual(terminal.height, editor.height, accuracy: 1, message, line: line)
        case .left:
            XCTAssertLessThanOrEqual(terminal.maxX, editor.minX, message, line: line)
            XCTAssertEqual(terminal.height, editor.height, accuracy: 1, message, line: line)
        }
        XCTAssertGreaterThan(editor.width, 300, message, line: line)
        XCTAssertGreaterThan(editor.height, 100, message, line: line)
    }

    func testDefaultIsBottom() {
        controller.focusClaudeTerminal()
        controller.window!.layoutIfNeeded()
        check(.bottom, "初期値")
    }

    func testOpensAtTheChosenPosition() {
        for position in [TerminalPosition.right, .left, .bottom] {
            choose(position)
            controller.focusClaudeTerminal()
            controller.window!.layoutIfNeeded()
            check(position, "\(position) で開く")
            controller.hideClaudeTerminal()
        }
    }

    func testBesideHasEightyColumnsWhenThereIsRoom() {
        choose(.right)
        controller.focusClaudeTerminal()
        controller.window!.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(controller.terminalPane!.terminalView!.getTerminal().cols, 80)
    }

    /// 開いたまま動かしても、同じ端末が表示の中身と入力先を保つ。
    func testMovingKeepsTheTerminalAndFocus() {
        controller.focusClaudeTerminal()
        let terminal = controller.terminalPane!.terminalView!
        let line = String(repeating: "0123456789", count: 6)
        terminal.feed(text: line + "\r\n")
        for position in [TerminalPosition.right, .left, .bottom, .left, .right, .bottom] {
            choose(position)
            check(position, "\(position) へ動かす")
            XCTAssertTrue(controller.terminalPane!.terminalView === terminal)
            XCTAssertTrue(controller.terminalPane!.hasFocus, "\(position)")
            XCTAssertEqual(terminal.getTerminal().getLine(row: 0)?.translateToString(trimRight: true), line, "\(position)")
        }
        controller.window!.makeFirstResponder(controller.textView)
        choose(.left)
        XCTAssertTrue(controller.window!.firstResponder === controller.textView)
    }

    /// 左右に並べたままウインドウを狭くしても、本文が消えない。
    func testNarrowingTheWindowKeepsTheEditor() {
        for position in [TerminalPosition.right, .left] {
            controller.window!.setContentSize(NSSize(width: 1400, height: 800))
            choose(position)
            controller.focusClaudeTerminal()
            controller.window!.setContentSize(NSSize(width: 600, height: 500))
            controller.window!.layoutIfNeeded()
            let (editor, terminal) = frames()
            XCTAssertGreaterThan(editor.width, 200, "\(position)")
            XCTAssertGreaterThan(terminal.width, 200, "\(position)")
        }
    }

    func testChangingWhileHiddenDoesNotShowIt() {
        controller.focusClaudeTerminal()
        controller.hideClaudeTerminal()
        choose(.right)
        XCTAssertTrue(controller.terminalPane!.isHidden)
        XCTAssertEqual(frames().editor.width, 1400, accuracy: 1)
    }

    func testMenuShowsTheCurrentPosition() {
        choose(.left)
        for position in TerminalPosition.allCases {
            let item = NSMenuItem(title: position.label, action: #selector(EditorWindowController.setTerminalPosition(_:)), keyEquivalent: "")
            item.representedObject = position
            XCTAssertTrue(controller.validateMenuItem(item))
            XCTAssertEqual(item.state, position == .left ? .on : .off)
        }
    }

    /// 目で見て確かめるための画像（NAJIMACS_SNAPSHOT にフォルダを指定したときだけ）。
    func testSnapshot() throws {
        guard let path = ProcessInfo.processInfo.environment["NAJIMACS_SNAPSHOT"] else { throw XCTSkip("画像は作らない") }
        controller.textView.string = "# 見出し\n\n本文です。"
        controller.focusClaudeTerminal()
        controller.terminalPane!.terminalView!.feed(text: "$ claude\r\n> こんにちは")
        for position in TerminalPosition.allCases {
            choose(position)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
            // ウインドウ全体を写すと端末の文字の位置がずれることがあるので、端末だけの画像も作る
            for (name, view) in [("position", controller.window!.contentView!), ("terminal", controller.terminalPane!.terminalView!)] {
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name)-\(position.rawValue).png"))
            }
        }
    }
}
