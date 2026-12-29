import AppKit
import XCTest
@testable import NajimacsKit

/// Apple Intelligenceの作文ツールの設定。Apple Intelligenceが使えないMacでも通る範囲を確かめる。
@MainActor
final class WritingToolsTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var saved = true

    override func setUp() async throws {
        _ = NSApplication.shared
        saved = EditorSettings.writingToolsEnabled
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
    }

    override func tearDown() async throws {
        EditorSettings.writingToolsEnabled = saved
        document.close()
    }

    func testWritingToolsFollowTheSettingAndReturnPlainTextOnly() throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("macOS 15以降の機能") }
        let view = controller.textView
        EditorSettings.writingToolsEnabled = true
        XCTAssertEqual(view.writingToolsBehavior, .complete)
        XCTAssertEqual(view.allowedWritingToolsResultOptions, [.plainText])

        controller.toggleWritingTools(nil)
        XCTAssertFalse(EditorSettings.writingToolsEnabled)
        XCTAssertEqual(view.writingToolsBehavior, .none)

        controller.toggleWritingTools(nil)
        XCTAssertEqual(view.writingToolsBehavior, .complete)
    }

    func testMarkdownCodeIsIgnoredByWritingTools() throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("macOS 15以降の機能") }
        let text = "Fix `teh code` here.\n\n```\nlet x = teh\n```\nend"
        controller.textView.string = text
        let whole = NSRange(location: 0, length: (text as NSString).length)
        let view = controller.textView

        // プレーンテキストでは何も除外しない
        XCTAssertEqual(controller.textView(view, writingToolsIgnoredRangesInEnclosingRange: whole), [])

        document.markdownOverride = true
        let ignored = controller.textView(view, writingToolsIgnoredRangesInEnclosingRange: whole)
            .map { (text as NSString).substring(with: $0.rangeValue) }
        XCTAssertTrue(ignored.contains { $0.contains("teh code") })
        XCTAssertTrue(ignored.contains { $0.contains("let x = teh") })
        XCTAssertFalse(ignored.contains { $0.contains("Fix") || $0.contains("end") })
    }

    func testIgnoredRangesAreClippedToTheEnclosingRange() {
        let text = "ab `code` cd" as NSString
        let ranges = EditorWindowController.codeRanges(in: text, within: NSRange(location: 5, length: 7))
        XCTAssertEqual(ranges.map { text.substring(with: $0) }, ["ode`"])
        XCTAssertEqual(EditorWindowController.codeRanges(in: text, within: NSRange(location: 0, length: 2)), [])
    }
}
