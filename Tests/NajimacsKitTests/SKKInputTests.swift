import AppKit
import XCTest
import SKKCore
@testable import NajimacsKit

/// 実物のウインドウにキーイベントを送り、SKK が本文と検索欄で働くことを確かめる。
@MainActor
final class SKKInputTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var folder: URL!
    private var view: EmacsTextView { controller.textView }
    private var window: NSWindow { controller.window! }

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kou = (1...12).map { "候\($0)" }.joined(separator: "/")
        try Data(";; okuri-ari entries.\nおくr /送/\n;; okuri-nasi entries.\nかんじ /漢字/感じ/\nこう /\(kou)/\n".utf8)
            .write(to: folder.appendingPathComponent("SKK-JISYO.test"))
        SKKLibrary.shared = SKKLibrary(folder: folder)
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
        window.orderBack(nil)
        window.makeFirstResponder(view)
        press("C-x", "C-j")
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: "skkEnabled")
        window.orderOut(nil)
        document.close()
        try? FileManager.default.removeItem(at: folder)
    }

    private static let codes: [String: UInt16] = ["RET": 36, "TAB": 48, "DEL": 51, "ESC": 53, "left": 123, "SPC": 49]
    private static let characters = ["RET": "\r", "TAB": "\t", "DEL": "\u{7F}", "ESC": "\u{1B}", "left": "\u{F702}", "SPC": " "]

    private func press(_ names: String...) {
        for name in names {
            var key = name
            var flags: NSEvent.ModifierFlags = []
            if key.hasPrefix("C-") { flags = .control; key.removeFirst(2) }
            let characters = Self.characters[key] ?? key
            // 200 は特別なキーと重ならない、実在しないキーコード
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                keyCode: Self.codes[key] ?? 200)!
            let responder = window.firstResponder!
            if !(flags.contains(.control) && responder.performKeyEquivalent(with: event)) { responder.keyDown(with: event) }
            RunLoop.current.run(until: Date())
        }
    }

    private func type(_ text: String) {
        for c in text { press(c == "\n" ? "RET" : c == " " ? "SPC" : String(c)) }
    }

    func testTypingIntoTheDocument() {
        XCTAssertTrue(EditorSettings.skkEnabled)
        type("kyouha")
        XCTAssertEqual(view.string, "きょうは")
        type("Kanji")
        XCTAssertEqual(view.string, "きょうは▽かんじ")
        XCTAssertTrue(view.hasMarkedText())
        type(" ")
        XCTAssertEqual(view.string, "きょうは▼漢字")
        type("\n")
        XCTAssertEqual(view.string, "きょうは漢字")
        XCTAssertFalse(view.hasMarkedText())
        type("\n")
        XCTAssertEqual(view.string, "きょうは漢字\n")
        type("OkuRu.")
        XCTAssertEqual(view.string, "きょうは漢字\n送る。")
    }

    func testCancelAndDeleteLeaveNothingBehind() {
        type("a")
        type("Ka")
        press("C-g", "DEL")
        XCTAssertEqual(view.string, "")
        XCTAssertFalse(view.hasMarkedText())
        type("k")
        press("DEL")
        XCTAssertEqual(view.string, "")
        XCTAssertFalse(view.hasMarkedText())
    }

    func testEmacsKeysConfirmFirst() {
        type("Kanji ")
        press("C-a")
        XCTAssertEqual(view.string, "漢字")
        XCTAssertEqual(view.point, 0)
        press("C-e")
        type("Kanji")
        press("left")
        XCTAssertEqual(view.string, "漢字かんじ")
        XCTAssertEqual(view.point, 4)
    }

    func testUndoRemovesConvertedText() {
        type("Kanji \n")
        press("C-/")
        XCTAssertFalse(view.string.contains("▽") || view.string.contains("▼"), view.string)
        XCTAssertEqual(view.string, "")
    }

    func testSwitchingOffConfirms() {
        type("Kanji")
        press("C-x", "C-j")
        XCTAssertFalse(EditorSettings.skkEnabled)
        XCTAssertEqual(view.string, "かんじ")
        type("abc")
        XCTAssertEqual(view.string, "かんじabc")
        press("C-j")
        XCTAssertEqual(view.string, "かんじabc\n", "オフの間の C-j は改行")
    }

    func testLosingFocusAndUnmarkConfirm() {
        type("Kanji")
        window.makeFirstResponder(nil)
        XCTAssertEqual(view.string, "かんじ")
        window.makeFirstResponder(view)
        type("Kanji ")
        view.unmarkText()
        XCTAssertEqual(view.string, "かんじ漢字")
        XCTAssertFalse(view.hasMarkedText())
        type("a")
        XCTAssertEqual(view.string, "かんじ漢字あ")
    }

    func testAutosaveWhileConvertingLeavesNoMarks() throws {
        type("aKanji")
        XCTAssertEqual(String(decoding: try document.data(ofType: "public.plain-text"), as: UTF8.self), "あ")
        XCTAssertEqual(view.string, "あ▽かんじ", "変換は続けられる")
        type(" \n")
        XCTAssertEqual(String(decoding: try document.data(ofType: "public.plain-text"), as: UTF8.self), "あ漢字")
    }

    func testSearchField() {
        view.string = "感じ、漢字"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        press("C-s")
        XCTAssertTrue(window.firstResponder is IsearchField)
        type("Kanji ")
        XCTAssertEqual(view.point, 0, "確定するまで探さない")
        type("\n")
        XCTAssertEqual(view.point, 5)
        type("\n")
        XCTAssertTrue(window.firstResponder === view)
    }

    func testModeLineShowsMode() {
        controller.updateModeLine()
        XCTAssertEqual(view.skk.modeLabel, "SKK:かな")
        type("q")
        XCTAssertEqual(view.skk.modeLabel, "SKK:カナ")
        type("l")
        XCTAssertEqual(view.skk.modeLabel, "SKK:英数")
        press("C-j")
        XCTAssertEqual(view.skk.modeLabel, "SKK:かな")
    }

    func testCandidatePanelKeepsFocus() {
        type("Kou     ")
        XCTAssertEqual(window.childWindows?.count, 1)
        XCTAssertTrue(window.firstResponder === view)
        type("s")
        XCTAssertEqual(view.string, "候6")
        XCTAssertEqual(window.childWindows?.count ?? 0, 0)
    }
}
