import AppKit
import XCTest
import SKKCore
@testable import NajimacsKit

/// 実物のウインドウにキーイベントを送り、SKK が本文、検索欄、ターミナルで働くことを確かめる。
@MainActor
final class SKKInputTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var folder: URL!
    private var sent: [UInt8] = []
    private var view: EmacsTextView { controller.textView }
    private var window: NSWindow { controller.window! }

    override func setUp() async throws {
        _ = NSApplication.shared
        // 試す Mac で AquaSKK などを選んでいても、C-j の結果が変わらないようにする
        SKKInput.selectedInputSource = { _ in "com.apple.keylayout.ABC" }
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
            // 実物では、ウインドウに届く前のイベントをターミナルが先に見る
            if let terminal = responder as? ClaudeTerminalView, terminal.handleKeyDown(event) { continue }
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

    func testExternalSKKReceivesControlJ() {
        press("C-x", "C-j")
        XCTAssertFalse(EditorSettings.skkEnabled)
        let (source, send) = (SKKInput.selectedInputSource, SKKInput.sendToInputSource)
        defer { (SKKInput.selectedInputSource, SKKInput.sendToInputSource) = (source, send) }
        var received: [NSView] = []
        SKKInput.sendToInputSource = { view, _ in received.append(view) }

        SKKInput.selectedInputSource = { _ in "jp.sourceforge.inputmethod.aquaskk.Ascii" }
        press("C-j")
        XCTAssertEqual(received, [view])
        XCTAssertEqual(view.string, "", "改行しない")
        press("C-x", "C-j")
        XCTAssertTrue(EditorSettings.skkEnabled, "C-x に続く C-j は渡さない")
        press("C-x", "C-j")
        press("C-o")
        XCTAssertEqual(view.string, "\n", "ほかのキーは Najimacs が使う")

        press("C-s", "C-j")
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.last is IsearchField, "検索欄でも渡し、検索を終えない")
        XCTAssertTrue(window.firstResponder is IsearchField)
        press("C-g")

        SKKInput.selectedInputSource = { _ in "com.apple.keylayout.ABC" }
        press("C-j")
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(view.string, "\n\n", "SKK でなければ改行")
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

    // MARK: ターミナル

    /// ターミナルを開き、送ったバイト列を集める。
    private func openTerminal() throws -> ClaudeTerminalView {
        ClaudeTerminalPane.startsProcesses = false
        addTeardownBlock { @MainActor in ClaudeTerminalPane.startsProcesses = true }
        controller.focusClaudeTerminal()
        let terminal = try XCTUnwrap(controller.terminalPane?.terminalView as? ClaudeTerminalView)
        XCTAssertTrue(controller.terminalPane!.hasFocus)
        terminal.onSend = { [weak self] in self?.sent += $0 }
        return terminal
    }

    private var sentText: String { String(decoding: sent, as: UTF8.self) }

    func testTerminalStartsInLatinAndConvertsAfterCJ() throws {
        let terminal = try openTerminal()
        let label = controller.terminalPane!.skkLabel
        XCTAssertEqual(label.stringValue, "SKK:英数")
        type("claude\n")
        XCTAssertEqual(sentText, "claude\r")
        sent = []
        press("C-j")
        XCTAssertEqual(label.stringValue, "SKK:かな")
        XCTAssertEqual(sentText, "", "C-j はプログラムに送らない")
        type("kyouhaKanji")
        XCTAssertEqual(sentText, "きょうは", "変換中のものは送らない")
        XCTAssertEqual(terminal.markedTextLabel?.stringValue, "▽かんじ")
        type(" \n")
        XCTAssertEqual(sentText, "きょうは漢字", "確定の Return は送らない")
        XCTAssertNil(terminal.markedTextLabel)
        type("\n")
        XCTAssertEqual(sentText, "きょうは漢字\r")
        XCTAssertEqual(view.string, "", "本文には入らない")
    }

    func testExternalSKKReceivesControlJInTerminal() throws {
        press("C-x", "C-j")
        let terminal = try openTerminal()
        let (source, send) = (SKKInput.selectedInputSource, SKKInput.sendToInputSource)
        defer { (SKKInput.selectedInputSource, SKKInput.sendToInputSource) = (source, send) }
        var received: [NSView] = []
        SKKInput.sendToInputSource = { view, _ in received.append(view) }
        SKKInput.selectedInputSource = { _ in "net.mtgto.inputmethod.macSKK.ascii" }
        press("C-j")
        XCTAssertEqual(received, [terminal])
        XCTAssertEqual(sentText, "", "プログラムに送らない")
        SKKInput.selectedInputSource = { _ in "com.apple.keylayout.ABC" }
        press("C-j")
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(sentText, "\n")
    }

    func testTerminalKeysReachTheProgramUnlessConverting() throws {
        let terminal = try openTerminal()
        press("C-j")
        press("ESC", "DEL", "TAB", "C-g", "C-c")
        XCTAssertEqual(sent, [0x1B, 0x7F, 0x09, 0x07, 0x03])
        sent = []
        type("Kanji")
        press("DEL", "ESC")
        XCTAssertEqual(sent, [], "変換中の Delete と ESC は変換だけに働く")
        XCTAssertFalse(terminal.hasMarkedText())
        type("Kanji ")
        press("C-a")
        XCTAssertEqual(sentText, "漢字\u{01}", "ほかのキーは確定してから送る")
    }

    func testTerminalConfirmsWhenLeavingOrSwitchingOff() throws {
        let terminal = try openTerminal()
        press("C-j")
        type("Kanji ")
        window.makeFirstResponder(view)
        XCTAssertEqual(sentText, "漢字")
        XCTAssertFalse(terminal.hasMarkedText())
        controller.focusClaudeTerminal()
        sent = []
        type("Kanji")
        controller.toggleSKK()
        XCTAssertEqual(sentText, "かんじ")
        XCTAssertEqual(controller.terminalPane!.skkLabel.stringValue, "")
        press("C-j")
        XCTAssertEqual(sentText, "かんじ\n", "オフの間の C-j はそのまま送る")
    }

    func testStartingInTheTerminalBeginsInJapanese() throws {
        controller.toggleSKK()
        _ = try openTerminal()
        type("a")
        controller.toggleSKK()
        XCTAssertEqual(controller.terminalPane!.skkLabel.stringValue, "SKK:かな")
        type("a")
        XCTAssertEqual(sentText, "aあ")
    }

    func testTerminalCandidatePanelAndCaret() throws {
        let terminal = try openTerminal()
        press("C-j")
        type("Kou     ")
        XCTAssertEqual(window.childWindows?.count, 1)
        type("s")
        XCTAssertEqual(sentText, "候6")
        XCTAssertEqual(window.childWindows?.count ?? 0, 0)
        // 確定した字が表示されてカーソルが動くと、変換中の文字も付いていく
        type("k")
        func x() -> CGFloat { terminal.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil).minX }
        let before = x()
        terminal.dataReceived(slice: Array("候6".utf8)[...])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertGreaterThan(x(), before)
    }

    /// 実物と同じ経路（アプリのイベント → ターミナル → プログラム → 画面）で日本語が届く。
    func testTypedJapaneseIsShownByARealProgram() throws {
        let terminal = try openTerminal()
        terminal.startProcess(executable: "/bin/cat", args: [], environment: ["LANG=ja_JP.UTF-8"])
        defer { terminal.terminate() }
        func post(_ characters: String, code: UInt16 = 200, flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            NSApp.postEvent(event, atStart: false)
            while let next = NSApp.nextEvent(matching: .keyDown, until: Date(timeIntervalSinceNow: 0.02), inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
            }
        }
        post("j", flags: .control)
        for c in "kyouhaKanji" { post(String(c)) }
        post(" ", code: 49)
        post("\r", code: 36)
        let deadline = Date(timeIntervalSinceNow: 5)
        func screen() -> String { terminal.getTerminal().getLine(row: 0)?.translateToString(trimRight: true).replacingOccurrences(of: "\0", with: "") ?? "" }
        while screen() != "きょうは漢字", Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertEqual(screen(), "きょうは漢字")
    }
}
