import AppKit
import XCTest
@testable import NajimacsKit

/// アウトラインモードを、実物のウインドウとテキストビューで確かめる。
@MainActor
final class OutlineTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var view: EmacsTextView { controller.textView }
    private var outline: OutlineState { view.outline! }

    private let sample = "A\n\tA1\n\t\tA1a\n\tA2\nB\n\tB1\nC"

    override func setUp() async throws {
        _ = NSApplication.shared
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.setContentSize(NSSize(width: 600, height: 400))
        controller.window?.orderBack(nil)
        controller.window?.makeFirstResponder(view)
        controller.toggleOutlineMode()
    }

    override func tearDown() async throws {
        controller.window?.orderOut(nil)
        document.close()
    }

    private func spin() { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }

    /// 「|」をカーソルの位置とする。
    private func setText(_ marked: String) {
        let location = (marked as NSString).range(of: "|").location
        view.string = marked.replacingOccurrences(of: "|", with: "")
        view.setSelectedRange(NSRange(location: location == NSNotFound ? 0 : location, length: 0))
        spin()
        view.undoManager?.removeAllActions()
    }

    private var marked: String {
        (view.string as NSString).replacingCharacters(in: NSRange(location: view.point, length: 0), with: "|")
    }

    private func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        if !(flags.contains(.control) && view.performKeyEquivalent(with: event)) { view.keyDown(with: event) }
        spin()
    }

    private func pressReturn() { press(36, "\r") }
    private func pressTab() { press(48, "\t") }
    private func pressShiftTab() { press(48, "\u{19}", .shift) }
    private func pressDelete() { press(51, "\u{7F}") }
    private func pressC(_ code: UInt16, _ key: String) { press(8, "c", .control); press(code, key) }
    private func undo() { press(44, "/", .control) }
    private func type(_ text: String) {
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        spin()
    }

    /// 見えている行の数。
    private var visibleLineCount: Int {
        let manager = view.layoutManager!
        manager.ensureLayout(for: view.textContainer!)
        var count = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, _, _, _, _ in count += 1 }
        return count + (manager.extraLineFragmentRect.height > 0 ? 1 : 0)
    }

    private func foldLine(_ text: String) {
        let location = (view.string as NSString).range(of: text).location
        view.setSelectedRange(NSRange(location: location, length: 0))
        view.toggleTopicFold(nil)
        spin()
    }

    // MARK: 見出しを作る

    func testTypingAnOutline() {
        setText("|")
        type("A"); pressReturn(); pressTab(); type("A1"); pressReturn(); type("A2")
        pressReturn(); pressShiftTab(); type("B")
        XCTAssertEqual(marked, "A\n\tA1\n\tA2\nB|")
    }

    func testReturnMakesSisterAfterTheFamily() {
        setText("A|\n\tA1\nB")
        pressReturn()
        XCTAssertEqual(marked, "A\n\tA1\n|\nB")
        undo()
        XCTAssertEqual(view.string, "A\n\tA1\nB")
    }

    func testReturnInTheMiddleSplitsAndKeepsFold() {
        setText("\tab\n\t\tc\nD")
        foldLine("ab")
        view.setSelectedRange(NSRange(location: 2, length: 0))
        pressReturn()
        XCTAssertEqual(marked, "\ta\n\t|b\n\t\tc\nD")
        XCTAssertTrue(outline.isFolded(1))
        XCTAssertEqual(visibleLineCount, 3)
    }

    func testDaughterAuntAndJoin() {
        setText("A|\n\tA1\nB")
        pressC(2, "d")
        XCTAssertEqual(marked, "A\n\t|\n\tA1\nB")
        setText("A\n\tA1|\n\tA2\nB")
        pressC(0, "a")
        XCTAssertEqual(marked, "A\n\tA1\n\tA2\n|\nB")
        setText("foo|\nbar\n\tbaz\nB")
        pressC(38, "j")
        XCTAssertEqual(marked, "foo| bar\n\tbaz\nB")
        setText("日本|\n\t語\n\t\t字\nB")
        pressC(38, "j")
        XCTAssertEqual(marked, "日本|語\n\t字\nB")
    }

    func testDeleteAtStartOfTopic() {
        setText("A\n\t|B\n\t\tC\nD")
        pressDelete()
        XCTAssertEqual(marked, "A|B\n\tC\nD")
        setText("A\n\t|\nD")
        pressDelete()
        XCTAssertEqual(marked, "A|\nD")
        setText("A|\n\tB")
        press(40, "k", .control)
        XCTAssertEqual(marked, "A|B")
    }

    /// 字を消したあと、カーソルが次の行の頭へ飛ばない。
    func testCaretStaysAfterDeleting() {
        func deleteForward() { press(2, "d", .control) }
        setText("題\n\t- あい|う\n\t- かき\n終")
        press(0, "a", .control)
        deleteForward(); deleteForward()
        XCTAssertEqual(marked, "題\n\t|あいう\n\t- かき\n終")
        undo(); undo()
        XCTAssertEqual(view.string, "題\n\t- あいう\n\t- かき\n終")
        setText("|あ\nい\n")
        deleteForward()
        XCTAssertEqual(marked, "|\nい\n")
        setText("\tあ|いう\n\tえ")
        deleteForward()
        XCTAssertEqual(marked, "\tあ|う\n\tえ")
        pressDelete()
        XCTAssertEqual(marked, "\t|う\n\tえ")
        type("お")
        XCTAssertEqual(marked, "\tお|う\n\tえ")
        press(2, "d", .option)
        XCTAssertEqual(marked, "\tお|\n\tえ")
        // 階層の違う行にまたがる選択を消す
        setText("あいう\n\t\tかきく\n終")
        view.setSelectedRange(NSRange(location: 1, length: 6))
        pressDelete()
        XCTAssertEqual(marked, "あ|きく\n終")
    }

    // MARK: 動かす

    func testMoves() {
        setText(sample.replacingOccurrences(of: "\tA2", with: "\tA|2"))
        view.moveTopicUp(nil)
        XCTAssertEqual(marked, "A\n\tA|2\n\tA1\n\t\tA1a\nB\n\tB1\nC")
        view.moveTopicDown(nil)
        XCTAssertEqual(marked, "A\n\tA1\n\t\tA1a\n\tA|2\nB\n\tB1\nC")
        view.moveTopicRight(nil)
        XCTAssertEqual(marked, "A\n\tA1\n\t\tA1a\n\t\tA|2\nB\n\tB1\nC")
        spin()
        undo()
        XCTAssertEqual(view.string, sample)
    }

    func testMoveLeftLeavesYoungerSistersWithTheirMother() {
        setText("A\n\t|A1\n\t\tA1a\n\tA2\nB")
        view.moveTopicLeft(nil)
        XCTAssertEqual(marked, "A\n\tA2\n|A1\n\tA1a\nB")
    }

    func testImpossibleMovesDoNothing() {
        for (text, action) in [("|A\nB", #selector(EmacsTextView.moveTopicUp(_:))),
                               ("|A\nB", #selector(EmacsTextView.moveTopicRight(_:))),
                               ("|A\nB", #selector(EmacsTextView.moveTopicLeft(_:))),
                               ("A\n|B\n", #selector(EmacsTextView.moveTopicDown(_:))),
                               ("A\n\t|B\n\t\tC\nD", #selector(EmacsTextView.moveTopicRight(_:)))] {
            setText(text)
            view.perform(action, with: nil)
            XCTAssertEqual(marked, text)
        }
    }

    func testMovingSeveralSelectedTopics() {
        setText("A\nB\n\tB1\nC\nD")
        view.setSelectedRange(NSRange(location: 2, length: 7)) // B から C まで
        pressTab()
        XCTAssertEqual(view.string, "A\n\tB\n\t\tB1\n\tC\nD")
        pressShiftTab()
        XCTAssertEqual(view.string, "A\nB\n\tB1\nC\nD")
    }

    func testFoldsFollowMovesUndoAndRedo() {
        setText(sample)
        foldLine("B")
        view.moveTopicUp(nil)
        spin()
        XCTAssertEqual(view.string, "B\n\tB1\nA\n\tA1\n\t\tA1a\n\tA2\nC")
        XCTAssertEqual(outline.folds, [0])
        undo()
        XCTAssertEqual(view.string, sample)
        XCTAssertEqual(outline.folds, [(sample as NSString).range(of: "B").location])
        view.undoManager?.redo()
        spin()
        XCTAssertEqual(view.string, "B\n\tB1\nA\n\tA1\n\t\tA1a\n\tA2\nC")
        XCTAssertEqual(outline.folds, [0])
    }

    func testSort() {
        setText("|A\n\tcherry\n\t\t1\n\tapple 10\n\tapple 9\nB")
        view.sortDaughters(nil)
        XCTAssertEqual(view.string, "A\n\tapple 9\n\tapple 10\n\tcherry\n\t\t1\nB")
        setText("C\n\tc\nA\nB\n")
        view.selectAll(nil)
        view.sortDaughters(nil)
        XCTAssertEqual(view.string, "A\nB\nC\n\tc\n")
    }

    // MARK: たたむ

    func testFoldingHidesLinesWithoutChangingText() {
        setText(sample)
        XCTAssertEqual(visibleLineCount, 7)
        foldLine("A")
        XCTAssertEqual(visibleLineCount, 4)
        XCTAssertEqual(view.string, sample)
        XCTAssertFalse(document.isDocumentEdited && view.undoManager?.canUndo == true)
        view.collapseAllTopics(nil)
        XCTAssertEqual(visibleLineCount, 3)
        view.expandAllTopics(nil)
        XCTAssertEqual(visibleLineCount, 7)
    }

    func testFoldingTheLastTopicLeavesNoBlankLine() {
        setText("A\n\tb\n\tc")
        foldLine("A")
        XCTAssertEqual(visibleLineCount, 1)
    }

    func testCaretSkipsHiddenTopicsAndTabs() {
        setText(sample)
        foldLine("A")
        press(14, "e", .control)
        XCTAssertEqual(view.point, 1)
        press(3, "f", .control)
        XCTAssertEqual(view.point, (sample as NSString).range(of: "B").location)
        press(11, "b", .control)
        XCTAssertEqual(view.point, 1)
        press(45, "n", .control)
        press(45, "n", .control)
        XCTAssertEqual((view.string as NSString).substring(from: view.point).prefix(2), "B1")
        press(11, "b", .control)
        XCTAssertEqual(view.point, (sample as NSString).range(of: "B").location + 1)
    }

    func testCaretMovesWithRegionOverFold() {
        setText(sample)
        foldLine("A")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        press(49, " ", .control)
        press(45, "n", .control)
        XCTAssertEqual(view.point, (sample as NSString).range(of: "B").location)
    }

    func testTypingBeforeFoldKeepsIt() {
        setText("x\nA\n\tb\nC")
        foldLine("A")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        type("yy")
        XCTAssertEqual(outline.folds, [4])
        view.setSelectedRange(NSRange(location: 5, length: 0))
        type("z")
        XCTAssertEqual(view.string, "yyx\nAz\n\tb\nC")
        XCTAssertEqual(visibleLineCount, 3)
    }

    func testKillingAFoldedFamilyDoesNotFoldTheNextTopic() {
        setText("A\n\ta\nB\n\tb\nC")
        foldLine("A")
        pressC(3, "f")
        press(13, "w", .control)
        XCTAssertEqual(view.string, "B\n\tb\nC")
        XCTAssertEqual(outline.folds, [])
        // 別の階層に貼ると、その深さになる
        view.setSelectedRange(NSRange(location: 4, length: 0))
        press(16, "y", .control)
        XCTAssertEqual(view.string, "B\n\tb\n\tA\n\t\ta\nC")
    }

    func testPastingAtStartAndIntoEmptyTopic() {
        setText("A\n\t|B")
        _ = view.outlinePaste("X\n\tY\n")
        XCTAssertEqual(marked, "A\n\tX\n\t\tY\n\t|B")
        setText("A\n\t|")
        _ = view.outlinePaste("\t\tX\n\t\t\tY\n")
        XCTAssertEqual(marked, "A\n\tX\n\t\tY|")
    }

    func testWordKillDoesNotTouchHiddenText() {
        setText("A\n\ta\nB")
        foldLine("A")
        press(14, "e", .control)
        press(2, "d", .option)
        XCTAssertEqual(view.string, "A\n\ta\nB")
        view.setSelectedRange(NSRange(location: 5, length: 0))
        press(51, "\u{7F}", .option)
        XCTAssertEqual(view.string, "A\n\ta\nB")
    }

    func testSearchAndExternalEditsOpenFolds() {
        setText(sample)
        view.collapseAllTopics(nil)
        view.movePoint(to: (sample as NSString).range(of: "A1a").location)
        XCTAssertEqual(outline.folds, [(sample as NSString).range(of: "B").location])
        view.collapseAllTopics(nil)
        XCTAssertTrue(controller.bufferReplace((sample as NSString).range(of: "B1"), with: "新", selectAfter: false))
        spin()
        XCTAssertFalse(outline.isFolded(4))
        XCTAssertTrue(outline.isFolded(0))
    }

    // MARK: マウス

    private func click(_ index: Int, count: Int) {
        let rect = outline.markerRect(index)!
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
            eventNumber: 0, clickCount: count, pressure: 1)!
        XCTAssertTrue(view.handleMarkerMouseDown(event))
    }

    func testDoubleClickOnTriangleTogglesFold() {
        setText(sample)
        click(0, count: 2)
        XCTAssertEqual(visibleLineCount, 4)
        click(0, count: 2)
        XCTAssertEqual(visibleLineCount, 7)
    }

    func testDropPositions() {
        setText(sample)
        _ = visibleLineCount
        // A2（3行目）を B1 の下へ。左右の位置で深さが変わる
        let b1 = outline.lineRect(5)!
        func drop(_ depth: CGFloat) -> OutlineState.Drop? {
            outline.drop(at: NSPoint(x: outline.markerRect(0)!.minX + outline.indentWidth * (depth + 0.5), y: b1.maxY - 2), moving: 3..<4)
        }
        XCTAssertEqual(drop(0)?.depth, 0)
        XCTAssertEqual(drop(1)?.depth, 1)
        XCTAssertEqual(drop(9)?.depth, 2)
        XCTAssertEqual(drop(1)?.target, 6)
        view.moveTopics(3..<4, to: drop(1)!)
        XCTAssertEqual(view.string, "A\n\tA1\n\t\tA1a\nB\n\tB1\n\tA2\nC")
    }

    func testDraggingATriangleMovesTheFamily() {
        setText(sample)
        _ = visibleLineCount
        let from = outline.markerRect(1)!, to = outline.markerRect(5)!
        func event(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let end = NSPoint(x: to.midX, y: to.maxY - 2)
        NSApp.postEvent(event(.leftMouseDragged, end), atStart: false)
        NSApp.postEvent(event(.leftMouseUp, end), atStart: false)
        XCTAssertTrue(view.handleMarkerMouseDown(event(.leftMouseDown, NSPoint(x: from.midX, y: from.midY))))
        XCTAssertEqual(view.string, "A\n\tA2\nB\n\tB1\n\tA1\n\t\tA1a\nC")
        XCTAssertNil(outline.dropIndicator)
        spin()
        undo()
        XCTAssertEqual(view.string, sample)
    }

    func testMenuShortcutsDoNotCollide() {
        let saved = NSApp.mainMenu
        defer { NSApp.mainMenu = saved }
        AppDelegate().applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        var seen: [String: String] = [:]
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu { walk(submenu) }
                guard !item.keyEquivalent.isEmpty else { continue }
                let key = "\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)"
                XCTAssertNil(seen[key], "\(item.title) と \(seen[key] ?? "")")
                seen[key] = item.title
            }
        }
        walk(NSApp.mainMenu!)
        XCTAssertTrue(seen.values.contains("上へ移動"))
    }

    // MARK: モードと保存

    func testCommandsAreOffOutsideTheMode() {
        setText("A|\n\tB")
        controller.toggleOutlineMode()
        XCTAssertFalse(view.isOutlining)
        view.moveTopicRight(nil)
        pressC(2, "d")
        XCTAssertEqual(view.string, "A\n\tB")
        pressTab()
        XCTAssertEqual(view.string, "A\t\n\tB")
        let item = NSMenuItem(title: "", action: #selector(EmacsTextView.moveTopicUp(_:)), keyEquivalent: "")
        XCTAssertFalse(view.validateUserInterfaceItem(item))
        XCTAssertNil(view.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil))
        pressC(31, "o")
        XCTAssertTrue(view.isOutlining)
        XCTAssertTrue(view.validateUserInterfaceItem(item))
    }

    func testLinePrefixGoesAfterTabs() {
        setText("A\n\tB")
        view.selectAll(nil)
        view.insertAtLineStarts("1. ")
        XCTAssertEqual(view.string, "1. A\n\t2. B")
    }

    func testModeAndFoldsAreSavedBesideTheText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("outline-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        setText(sample)
        foldLine("B")
        try document.writeSafely(to: url, ofType: "public.plain-text", for: .saveToOperation)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), sample)

        func open() throws -> (Document, EditorWindowController) {
            let opened = Document()
            try opened.read(from: url, ofType: "public.plain-text")
            opened.makeWindowControllers()
            return (opened, opened.windowControllers.first as! EditorWindowController)
        }
        var (reopened, window) = try open()
        XCTAssertTrue(window.textView.isOutlining)
        XCTAssertTrue(window.textView.outline!.isFolded(4))
        reopened.close()

        // ほかのアプリで書き換えられたら、モードだけを引き継ぐ
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n\tC1".utf8))
        try handle.close()
        (reopened, window) = try open()
        XCTAssertTrue(window.textView.isOutlining)
        XCTAssertEqual(window.textView.outline!.folds, [])
        // モードを終えて保存すると印も消える
        window.toggleOutlineMode()
        try reopened.writeSafely(to: url, ofType: "public.plain-text", for: .saveOperation)
        XCTAssertNil(OutlineRecord.read(from: url))
        reopened.close()
    }

    /// でたらめな操作を続けても、取り消しですべて元に戻り、見出しの文字は失われない。
    func testRandomMovesKeepEveryTopicAndUndo() {
        setText(sample)
        var seed: UInt64 = 42
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % n
        }
        let topics = sample.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\t", with: "") }.sorted()
        for _ in 0..<150 {
            view.setSelectedRange(NSRange(location: random((view.string as NSString).length + 1), length: 0))
            switch random(6) {
            case 0: view.moveTopicUp(nil)
            case 1: view.moveTopicDown(nil)
            case 2: view.moveTopicLeft(nil)
            case 3: view.moveTopicRight(nil)
            case 4: view.toggleTopicFold(nil)
            default: view.sortDaughters(nil)
            }
            spin()
            XCTAssertEqual(view.string.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\t", with: "") }.sorted(), topics)
            XCTAssertEqual(outline.lines, Outline.parse(view.string))
            XCTAssertNil(outline.hiddenRange(containing: view.point))
        }
        while view.undoManager?.canUndo == true { view.undoManager?.undo() }
        XCTAssertEqual(view.string, sample)
    }
}
