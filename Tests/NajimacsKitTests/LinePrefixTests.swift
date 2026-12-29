import AppKit
import XCTest
@testable import NajimacsKit

final class LinePrefixLogicTests: XCTestCase {
    private func apply(_ template: String, _ text: String, _ selection: NSRange) -> String? {
        guard let result = LinePrefix.apply(template, to: text as NSString, selection: selection) else { return nil }
        return (text as NSString).replacingCharacters(in: result.range, with: result.replacement)
    }

    func testTabOnEveryLineOfSelection() {
        let text = "a\nb\nc\nd"
        XCTAssertEqual(apply("\t", text, NSRange(location: 2, length: 3)), "a\n\tb\n\tc\nd")
    }

    func testSelectionEndingAtLineStartExcludesThatLine() {
        XCTAssertEqual(apply("\t", "a\nb\nc", NSRange(location: 0, length: 4)), "\ta\n\tb\nc")
    }

    func testNoSelectionUsesCurrentLine() {
        let result = LinePrefix.apply("- ", to: "a\nbc\nd" as NSString, selection: NSRange(location: 3, length: 0))
        XCTAssertEqual(result?.replacement, "- bc")
        XCTAssertEqual(result?.cursorShift, 2)
    }

    func testBlankLinesAreSkippedAndNotCounted() {
        XCTAssertEqual(apply("1. ", "a\n\nb\nc", NSRange(location: 0, length: 6)), "1. a\n\n2. b\n3. c")
    }

    func testNumberingVariants() {
        let text = "a\nb\nc"
        let all = NSRange(location: 0, length: 5)
        XCTAssertEqual(apply("第1章 ", text, all), "第1章 a\n第2章 b\n第3章 c")
        XCTAssertEqual(apply("(9) ", text, all), "(9) a\n(10) b\n(11) c")
        XCTAssertEqual(apply("09. ", text, all), "09. a\n10. b\n11. c")
        XCTAssertEqual(apply("第１章 ", text, all), "第１章 a\n第２章 b\n第３章 c")
        XCTAssertEqual(apply("Q1-1 ", text, all), "Q1-1 a\nQ2-1 b\nQ3-1 c")
        XCTAssertEqual(apply("> ", text, all), "> a\n> b\n> c")
    }

    func testEmptyTemplateOrOnlyBlankLines() {
        XCTAssertNil(LinePrefix.apply("", to: "a" as NSString, selection: NSRange(location: 0, length: 0)))
        XCTAssertNil(LinePrefix.apply("- ", to: "\n\n" as NSString, selection: NSRange(location: 0, length: 1)))
    }
}

@MainActor
final class LinePrefixEditorTests: XCTestCase {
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
    }

    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        let responder = controller.window!.firstResponder!
        if !(flags.contains(.control) && responder.performKeyEquivalent(with: event)) {
            responder.keyDown(with: event)
        }
        RunLoop.current.run(until: Date())
    }

    private let right = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
    private let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))

    func testShiftArrowSelects() {
        view.string = "abc\ndef"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        key(right, code: 124, flags: [.shift, .function, .numericPad])
        key(right, code: 124, flags: [.shift, .function, .numericPad])
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 2))
        key(down, code: 125, flags: [.shift, .function, .numericPad])
        XCTAssertEqual(view.selectedRange().location, 0)
        XCTAssertGreaterThan(view.selectedRange().length, 2)
        // Shiftなしの矢印は今までどおり移動だけ
        key(right, code: 124, flags: [.function, .numericPad])
        XCTAssertEqual(view.selectedRange().length, 0)
    }

    func testShiftSelectionThenKillRegion() {
        view.string = "abcdef"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        key(right, code: 124, flags: [.shift, .function, .numericPad])
        key(right, code: 124, flags: [.shift, .function, .numericPad])
        key("w", code: 13, flags: .control)
        XCTAssertEqual(view.string, "cdef")
    }

    func testControlCTabIndentsSelectionAndCanRepeat() {
        view.string = "a\nb\nc"
        view.setSelectedRange(NSRange(location: 0, length: 3))
        key("c", code: 8, flags: .control)
        key("\t", code: 48)
        XCTAssertEqual(view.string, "\ta\n\tb\nc")
        key("c", code: 8, flags: .control)
        key("\t", code: 48)
        XCTAssertEqual(view.string, "\t\ta\n\t\tb\nc")
        view.undoManager?.undo()
        XCTAssertEqual(view.string, "\ta\n\tb\nc")
    }

    func testControlCIPromptsAndNumbers() {
        view.string = "準備\n実行\n確認"
        view.setSelectedRange(NSRange(location: 0, length: 8))
        key("c", code: 8, flags: .control)
        key("i", code: 34)
        let field = controller.window?.firstResponder as? NSTextView
        XCTAssertTrue(field is IsearchField)
        field?.insertText("手順1: ", replacementRange: field!.selectedRange())
        key("\r", code: 36)
        XCTAssertEqual(view.string, "手順1: 準備\n手順2: 実行\n手順3: 確認")
        XCTAssertTrue(controller.window?.firstResponder === view)
    }

    func testPromptCanBeCancelled() {
        view.string = "a"
        key("c", code: 8, flags: .control)
        key("i", code: 34)
        key("g", code: 5, flags: .control)
        XCTAssertEqual(view.string, "a")
        XCTAssertTrue(controller.window?.firstResponder === view)
    }
}
