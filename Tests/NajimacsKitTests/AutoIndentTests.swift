import AppKit
import XCTest
@testable import NajimacsKit

final class AutoIndentLogicTests: XCTestCase {
    private func action(_ line: String, _ cursor: Int? = nil) -> AutoIndent.Action {
        AutoIndent.action(forLine: line, cursor: cursor ?? (line as NSString).length)
    }

    func testIndentation() {
        XCTAssertEqual(action("\tabc"), .insert("\t"))
        XCTAssertEqual(action("\t\t  abc"), .insert("\t\t  "))
        XCTAssertEqual(action("    abc"), .insert("    "))
        XCTAssertEqual(action("abc"), .plain)
        XCTAssertEqual(action(""), .plain)
    }

    func testListMarker() {
        XCTAssertEqual(action("- 項目"), .insert("- "))
        XCTAssertEqual(action("\t- 項目"), .insert("\t- "))
        XCTAssertEqual(action("-項目"), .plain)
        XCTAssertEqual(action("-- 項目"), .plain)
    }

    func testNumberedList() {
        XCTAssertEqual(action("1. 項目"), .insert("2. "))
        XCTAssertEqual(action("9. 項目"), .insert("10. "))
        XCTAssertEqual(action("\t12. 項目"), .insert("\t13. "))
        XCTAssertEqual(action("01. 項目"), .insert("02. "))
        XCTAssertEqual(action("09. 項目"), .insert("10. "))
        XCTAssertEqual(action("1. "), .endList)
        XCTAssertEqual(action("1.項目"), .plain)
        XCTAssertEqual(action("1) 項目"), .plain)
        XCTAssertEqual(action("１. 項目"), .plain)
        XCTAssertEqual(action("1.5 の説明"), .plain)
        XCTAssertEqual(action("10. 項目", 2), .plain)
        XCTAssertEqual(action("1234567890. 長すぎる番号"), .plain)
    }

    func testEmptyItemEndsList() {
        XCTAssertEqual(action("- "), .endList)
        XCTAssertEqual(action("\t- "), .endList)
        XCTAssertEqual(action("- ", 1), .plain)
    }

    func testCursorInsidePrefixInheritsNothing() {
        XCTAssertEqual(action("\tabc", 0), .plain)
        XCTAssertEqual(action("- 項目", 1), .plain)
        XCTAssertEqual(action("- 項目", 2), .insert("- "))
        XCTAssertEqual(action("\tabc", 2), .insert("\t"))
    }

    func testWhitespaceOnlyLineKeepsIndent() {
        XCTAssertEqual(action("\t\t"), .insert("\t\t"))
    }
}

/// Returnキーを実際に押したときの動作。
@MainActor
final class AutoIndentEditorTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }

    override func setUp() async throws {
        _ = NSApplication.shared
        // 試す Mac で AquaSKK などを選んでいても、C-j の結果が変わらないようにする
        SKKInput.selectedInputSource = { _ in "com.apple.keylayout.ABC" }
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.makeFirstResponder(view)
        EditorSettings.autoIndent = true
    }

    override func tearDown() async throws {
        document.close()
    }

    private func pressReturn() {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        view.keyDown(with: event)
        RunLoop.current.run(until: Date())
    }

    private func setText(_ text: String) {
        view.string = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    }

    func testTabIsInherited() {
        setText("\tfirst")
        pressReturn()
        view.insertText("second", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string, "\tfirst\n\tsecond")
    }

    func testListContinuesAndEnds() {
        setText("- one")
        pressReturn()
        XCTAssertEqual(view.string, "- one\n- ")
        pressReturn()
        XCTAssertEqual(view.string, "- one\n")
        XCTAssertEqual(view.selectedRange().location, 6)
    }

    func testNumberedListCountsUp() {
        setText("1. one")
        pressReturn()
        view.insertText("two", replacementRange: view.selectedRange())
        pressReturn()
        XCTAssertEqual(view.string, "1. one\n2. two\n3. ")
        pressReturn()
        XCTAssertEqual(view.string, "1. one\n2. two\n")
    }

    func testSplittingLineCarriesPrefix() {
        view.string = "\t- abcdef"
        view.setSelectedRange(NSRange(location: 6, length: 0))
        pressReturn()
        XCTAssertEqual(view.string, "\t- abc\n\t- def")
    }

    func testUndoRemovesNewlineAndPrefixTogether() {
        setText("\t\tx")
        pressReturn()
        XCTAssertEqual(view.string, "\t\tx\n\t\t")
        view.undoManager?.undo()
        XCTAssertEqual(view.string, "\t\tx")
    }

    func testDisabledSettingGivesPlainNewline() {
        EditorSettings.autoIndent = false
        defer { EditorSettings.autoIndent = true }
        setText("\t- x")
        pressReturn()
        XCTAssertEqual(view.string, "\t- x\n")
    }

    func testControlJStaysPlain() {
        setText("\tx")
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38)!
        view.keyDown(with: event)
        XCTAssertEqual(view.string, "\tx\n")
    }
}

final class RenumberLogicTests: XCTestCase {
    private func apply(_ text: String, _ edits: [AutoIndent.Edit]) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.reversed() { result.replaceCharacters(in: edit.range, with: edit.text) }
        return result as String
    }

    private func renumberList(_ text: String, at location: Int) -> String {
        apply(text, AutoIndent.renumberListEdits(in: text as NSString, at: location))
    }

    func testRenumbersWholeListFromFirstNumber() {
        let text = "1. a\n3. b\n3. c\n7. d"
        XCTAssertEqual(renumberList(text, at: 10), "1. a\n2. b\n3. c\n4. d")
    }

    func testKeepsStartingNumberAndPadding() {
        XCTAssertEqual(renumberList("5. a\n9. b", at: 0), "5. a\n6. b")
        XCTAssertEqual(renumberList("08. a\n08. b\n08. c", at: 0), "08. a\n09. b\n10. c")
    }

    func testSkipsNestedListsAndContinuationLines() {
        let text = "1. a\n   続きの行\n\t1. 入れ子\n\t5. 入れ子\n5. b"
        XCTAssertEqual(renumberList(text, at: 0), "1. a\n   続きの行\n\t1. 入れ子\n\t5. 入れ子\n2. b")
        XCTAssertEqual(renumberList(text, at: 20), "1. a\n   続きの行\n\t1. 入れ子\n\t2. 入れ子\n5. b")
    }

    func testStopsAtBlankLineAndOtherText() {
        XCTAssertEqual(renumberList("1. a\n1. b\n\n1. c", at: 0), "1. a\n2. b\n\n1. c")
        XCTAssertEqual(renumberList("1. a\n本文\n1. c", at: 0), "1. a\n本文\n1. c")
    }

    func testCursorOnContinuationLineFindsItsItem() {
        XCTAssertEqual(renumberList("1. a\n   続き\n1. b", at: 8), "1. a\n   続き\n2. b")
    }

    func testOutsideListDoesNothing() {
        XCTAssertTrue(AutoIndent.renumberListEdits(in: "本文\n1. a" as NSString, at: 0).isEmpty)
    }
}

@MainActor
final class RenumberEditorTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }

    override func setUp() async throws {
        _ = NSApplication.shared
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.makeFirstResponder(view)
        EditorSettings.autoIndent = true
    }

    override func tearDown() async throws {
        document.close()
    }

    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        view.keyDown(with: event)
        RunLoop.current.run(until: Date())
    }

    func testReturnInMiddleShiftsFollowingNumbers() {
        view.string = "1. a\n2. b\n3. c\n\n1. 別のリスト"
        view.setSelectedRange(NSRange(location: 4, length: 0))
        key("\r", code: 36)
        XCTAssertEqual(view.string, "1. a\n2. \n3. b\n4. c\n\n1. 別のリスト")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))
        view.undoManager?.undo()
        XCTAssertEqual(view.string, "1. a\n2. b\n3. c\n\n1. 別のリスト")
    }

    func testControlCNRenumbersAfterDeletion() {
        view.string = "1. a\n3. c\n4. d"
        view.setSelectedRange(NSRange(location: 12, length: 0))
        key("c", code: 8, flags: .control)
        key("n", code: 45)
        XCTAssertEqual(view.string, "1. a\n2. c\n3. d")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 12, length: 0))
        view.undoManager?.undo()
        XCTAssertEqual(view.string, "1. a\n3. c\n4. d")
    }
}
