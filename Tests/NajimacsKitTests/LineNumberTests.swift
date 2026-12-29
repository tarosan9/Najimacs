import AppKit
import XCTest
@testable import NajimacsKit

@MainActor
final class LineNumberTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var saved = false
    private var savedWraps = true
    private var view: EmacsTextView { controller.textView }
    private var ruler: LineNumberView { controller.lineNumberView }

    override func setUp() async throws {
        _ = NSApplication.shared
        saved = EditorSettings.showsLineNumbers
        savedWraps = EditorSettings.wrapsLines
        EditorSettings.wrapsLines = true
        EditorSettings.showsLineNumbers = true
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        controller.window?.setContentSize(NSSize(width: 600, height: 400))
        controller.window?.orderBack(nil)
    }

    override func tearDown() async throws {
        document.close()
        EditorSettings.showsLineNumbers = saved
        EditorSettings.wrapsLines = savedWraps
    }

    private func setText(_ text: String, point: Int = 0) {
        view.string = text
        view.setSelectedRange(NSRange(location: point, length: 0))
        settle()
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        view.layoutManager?.ensureLayout(for: view.textContainer!)
    }

    private func layOut() { controller.window?.contentView?.layoutSubtreeIfNeeded() }

    private var numbers: [Int] { ruler.labels(in: view.bounds).map(\.number) }

    func testLineIndexFindsTheLineOfEachPosition() {
        let index = LineIndex("ab\n\n漢字\n")
        XCTAssertEqual(index.starts, [0, 3, 4, 7])
        XCTAssertEqual([0, 2, 3, 4, 6, 7].map(index.line(at:)), [0, 0, 1, 2, 2, 3])
        XCTAssertEqual(LineIndex("").starts, [0])
        // 読み取りの区切りをまたいでも数え落とさない
        XCTAssertEqual(LineIndex(String(repeating: "a\n", count: 70_000)).count, 70_001)
    }

    func testEveryLineIsNumberedIncludingEmptyOnes() {
        setText("a\n\nb\n", point: 2)
        XCTAssertEqual(numbers, [1, 2, 3, 4])
        XCTAssertEqual(ruler.labels(in: view.bounds).filter(\.isCurrent).map(\.number), [2])
        setText("")
        XCTAssertEqual(numbers, [1])
    }

    func testWrappedLineIsNumberedOnce() {
        setText(String(repeating: "長い行", count: 100) + "\nb")
        let labels = ruler.labels(in: view.bounds)
        XCTAssertEqual(labels.map(\.number), [1, 2])
        XCTAssertGreaterThan(labels[1].baseline - labels[0].baseline, EditorSettings.font.pointSize * 3)
    }

    func testNumbersFollowEditing() {
        setText("a\nb", point: 1)
        view.insertText("\n", replacementRange: view.selectedRange())
        settle()
        XCTAssertEqual(numbers, [1, 2, 3])
        view.undoManager?.undo()
        settle()
        XCTAssertEqual(numbers, [1, 2])
    }

    func testFoldedTopicsAreSkipped() {
        setText("a\n\tb\n\tc\nd")
        controller.toggleOutlineMode()
        view.toggleTopicFold(nil)
        settle()
        XCTAssertEqual(numbers, [1, 4])
        controller.toggleOutlineMode()
        settle()
        XCTAssertEqual(numbers, [1, 2, 3, 4])
    }

    func testTogglingChangesTheTextWidthInEveryWindow() {
        setText("a")
        XCTAssertFalse(ruler.isHidden)
        let width = ruler.width
        let narrow = view.frame.width
        controller.toggleLineNumbers(nil)
        layOut()
        XCTAssertTrue(ruler.isHidden)
        XCTAssertEqual(ruler.width, 0)
        XCTAssertEqual(view.frame.width - narrow, width, accuracy: 1)
        controller.toggleLineNumbers(nil)
        layOut()
        XCTAssertEqual(view.frame.width, narrow, accuracy: 1)
    }

    func testEmptyLinesAreEvenlySpaced() {
        setText("a\n\n\nb")
        let baselines = ruler.labels(in: view.bounds).map(\.baseline)
        XCTAssertEqual(baselines[1] - baselines[0], baselines[2] - baselines[1], accuracy: 1)
        XCTAssertEqual(baselines[2] - baselines[1], baselines[3] - baselines[2], accuracy: 1)
    }

    func testPreviewSplitsTheWindowInHalf() {
        controller.toggleMarkdownPreview(nil)
        settle()
        layOut()
        XCTAssertEqual(view.enclosingScrollView!.frame.width, 300 - ruler.width, accuracy: 2)
    }

    func testRulerWidensForManyLines() {
        setText("a")
        let width = ruler.width
        setText(String(repeating: "\n", count: 12_000))
        XCTAssertGreaterThan(ruler.width, width)
        layOut()
        XCTAssertEqual(view.frame.width, view.enclosingScrollView!.contentSize.width, accuracy: 1)
    }
}
