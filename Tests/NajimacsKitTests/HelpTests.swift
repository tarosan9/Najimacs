import AppKit
import XCTest
@testable import NajimacsKit

@MainActor
final class HelpTests: XCTestCase {
    override func setUp() async throws { _ = NSApplication.shared }

    /// 文章に出てくる「C-x C-s」「M-f」のようなキー。
    private func keys(in text: String) -> Set<String> {
        let stroke = #"(?:[CM]-(?:SPC|DEL|[!-~]))"#
        let after = #"(?:C-[a-z]|SPC|TAB|up|down|left|right|[a-z+\-](?![A-Za-z]))"#
        let regex = try! NSRegularExpression(pattern: "(?:C-[xc] \(after))|\(stroke)")
        let ns = text as NSString
        return Set(regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) })
    }

    func testEveryKeyInTheHelpWorks() {
        for (name, text) in [("操作方法", HelpText.guide), ("チュートリアル", HelpText.tutorial)] {
            let found = keys(in: text)
            XCTAssertGreaterThan(found.count, 20, name)
            for key in found {
                XCTAssertNotEqual(Keymap.lookup(key.components(separatedBy: " ")), .undefined, "\(name)の \(key)")
            }
        }
    }

    /// キーを足したら、操作方法にも書く。
    func testGuideCoversEveryBinding() {
        let arrows: Set<String> = ["left", "right", "up", "down"]
        let missing = Set(Keymap.bindings.keys).subtracting(arrows).subtracting(keys(in: HelpText.guide))
        XCTAssertEqual(missing, [])
    }

    func testGuideRendersAsTables() {
        let html = MarkdownRenderer.html(HelpText.guide)
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("<code>M-&lt;</code>"))
    }

    func testTutorialNeverCountsAsUnsaved() {
        let document = Document.makeTutorial()
        document.makeWindowControllers()
        defer { document.close() }
        let view = (document.windowControllers.first as! EditorWindowController).textView
        XCTAssertEqual(document.displayName, "チュートリアル")
        XCTAssertEqual(view.string, HelpText.tutorial)
        view.insertText("練習", replacementRange: NSRange(location: 0, length: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(view.string.hasPrefix("練習"))
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertFalse(document.hasUnautosavedChanges)
        view.undoManager?.undo()
        XCTAssertEqual(view.string, HelpText.tutorial)
    }

    func testSavedTutorialBecomesAnOrdinaryDocument() {
        let document = Document.makeTutorial()
        defer { document.close() }
        document.fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("tutorial.txt")
        XCTAssertFalse(document.isTutorial)
        document.updateChangeCount(.changeDone)
        XCTAssertTrue(document.isDocumentEdited)
    }
}
