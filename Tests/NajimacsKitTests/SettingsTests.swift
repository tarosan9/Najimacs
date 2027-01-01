import AppKit
import XCTest
@testable import NajimacsKit

/// 設定ウインドウ、「新規ファイル」の設定、新規ウインドウと新規タブ。
@MainActor
final class SettingsTests: XCTestCase {
    private static let keys = ["newFileEncoding", "newFileLineEnding", "newFileShowsTabBar", "terminalPosition",
                               "wrapsLines", "autoIndent", "showsLineNumbers", "startFolder", "editorWindowFrame",
                               "opensFilesInTabs", "lastFolder"]
    private var saved: [String: Any?] = [:]
    private var documents: [Document] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        EditorSettings.rememberedTabBar.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        for key in Self.keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        documents.forEach { $0.close() }
        documents = []
        for key in Self.keys { UserDefaults.standard.set(saved[key] ?? nil, forKey: key) }
    }

    private func makeDocument() -> (Document, EditorWindowController) {
        let document = Document()
        document.makeWindowControllers()
        documents.append(document)
        return (document, document.windowControllers.first as! EditorWindowController)
    }

    private func settle() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)) }

    private func tabBarIsVisible(_ controller: EditorWindowController) -> Bool {
        controller.window!.tabGroup?.isTabBarVisible ?? false
    }

    /// 設定ウインドウの画面の部品。
    private func controls<T: NSView>(_ type: T.Type, in pane: NSViewController) -> [T] {
        func all(_ view: NSView) -> [T] { ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(pane.view)
    }

    // MARK: 新規ファイル

    func testNewFileFormatAppliesOnlyToNewDocuments() throws {
        let (old, _) = makeDocument()
        XCTAssertEqual(old.format, TextFormat())
        EditorSettings.newFileFormat = TextFormat(encoding: .shiftJIS, lineEnding: .crlf)
        XCTAssertEqual(old.format, TextFormat(), "開いている文書は変えない")
        let (new, controller) = makeDocument()
        XCTAssertEqual(new.format, TextFormat(encoding: .shiftJIS, lineEnding: .crlf))
        controller.textView.insertText("あ\nい", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(try new.data(ofType: "public.plain-text"), Data([0x82, 0xA0, 0x0D, 0x0A, 0x82, 0xA2]))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try "かな\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try Document(contentsOf: file, ofType: "public.plain-text").format, TextFormat(), "既存のファイルは判定した形式のまま")
        XCTAssertEqual(Document.makeTutorial().format, TextFormat())
    }

    func testNewWindowIsSeparateAndNewTabJoins() {
        let (first, firstController) = makeDocument()
        first.showNew(asTab: false)
        settle()
        XCTAssertFalse(tabBarIsVisible(firstController))
        let (second, secondController) = makeDocument()
        second.showNew(asTab: false)
        settle()
        XCTAssertLessThanOrEqual(secondController.window!.tabbedWindows?.count ?? 1, 1)
        let (third, thirdController) = makeDocument()
        third.showNew(asTab: true, beside: firstController.window)
        settle()
        XCTAssertEqual(firstController.window!.tabbedWindows?.count, 2)
        XCTAssertTrue(firstController.window!.tabbedWindows!.contains(thirdController.window!))
        XCTAssertTrue(tabBarIsVisible(thirdController))
        XCTAssertTrue(thirdController.window!.isVisible)
        XCTAssertEqual(thirdController.window!.frame, thirdController.window!.tabGroup!.selectedWindow!.frame)
        XCTAssertTrue(thirdController.window!.tabGroup!.selectedWindow === thirdController.window, "新しいタブが前に出る")
    }

    func testNewTabWithoutAnyWindowShowsTheTabBar() {
        let (document, controller) = makeDocument()
        document.showNew(asTab: true)
        settle()
        XCTAssertTrue(tabBarIsVisible(controller))
    }

    func testTabBarSettingAppliesOnlyToNewFiles() throws {
        EditorSettings.newFileShowsTabBar = true
        let (document, controller) = makeDocument()
        document.showWindows()
        settle()
        XCTAssertTrue(tabBarIsVisible(controller), "起動時の新しい文書")
        let (window, windowController) = makeDocument()
        window.showNew(asTab: false)
        settle()
        XCTAssertTrue(tabBarIsVisible(windowController), "新規ウインドウ")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let opened = try Document(contentsOf: file, ofType: "public.plain-text")
        opened.makeWindowControllers()
        documents.append(opened)
        opened.showWindows()
        settle()
        XCTAssertFalse(tabBarIsVisible(opened.windowControllers.first as! EditorWindowController), "開いたファイル")

        EditorSettings.newFileShowsTabBar = false
        let (plain, plainController) = makeDocument()
        plain.showNew(asTab: false)
        settle()
        XCTAssertFalse(tabBarIsVisible(plainController), "オフに戻したあと")
    }

    func testFilesOpenInTabsOnlyWhenTheSettingIsOn() throws {
        func open() throws -> (Document, NSWindow) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-\(UUID().uuidString).txt")
            try "x".write(to: file, atomically: true, encoding: .utf8)
            addTeardownBlock { try? FileManager.default.removeItem(at: file) }
            let document = try Document(contentsOf: file, ofType: "public.plain-text")
            document.makeWindowControllers()
            documents.append(document)
            document.showWindows()
            settle()
            return (document, try XCTUnwrap(document.windowControllers.first?.window))
        }
        func tabs(_ window: NSWindow) -> Int { window.tabbedWindows?.count ?? 1 }

        XCTAssertFalse(EditorSettings.opensFilesInTabs)
        let (firstDocument, first) = try open()
        let (secondDocument, second) = try open()
        XCTAssertEqual([tabs(first), tabs(second)], [1, 1], "オフなら別のウインドウ")

        EditorSettings.opensFilesInTabs = true
        second.makeKeyAndOrderFront(nil)
        settle()
        // テストのアプリは前面にないので、macOS は頼んだとおりの順に並べないことがある。実際に手前にあるほうを基準にする
        let front = try XCTUnwrap(NSApp.orderedWindows.first { $0 === first || $0 === second })
        let (backDocument, back) = front === first ? (secondDocument, second) : (firstDocument, first)
        let (_, third) = try open()
        XCTAssertEqual(tabs(back), 1)
        XCTAssertEqual(front.tabbedWindows, [front, third], "手前のウインドウに足す")
        XCTAssertTrue(third.tabGroup?.selectedWindow === third, "開いたファイルが前に出る")
        // 開いているファイルをもう一度開いても、ウインドウは動かさない
        backDocument.showWindows()
        settle()
        XCTAssertEqual(tabs(back), 1)

        // 新しい文書は、この設定では変わらない
        let (new, controller) = makeDocument()
        new.showNew(asTab: false)
        settle()
        XCTAssertEqual(tabs(controller.window!), 1)
    }

    func testFirstFileOpensInItsOwnWindow() throws {
        EditorSettings.opensFilesInTabs = true
        let (document, controller) = makeDocument()
        document.fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-none.txt")
        document.showWindows()
        settle()
        XCTAssertTrue(controller.window!.isVisible)
        XCTAssertEqual(controller.window!.tabbedWindows?.count ?? 1, 1)
    }

    func testGeneralPaneHasTheTabSetting() throws {
        let pane = GeneralSettingsPane()
        let box = try XCTUnwrap(controls(NSButton.self, in: pane).first { $0.title == "ファイルをタブで開く" })
        XCTAssertEqual(box.state, .off)
        box.performClick(nil)
        XCTAssertTrue(EditorSettings.opensFilesInTabs)
        XCTAssertEqual(box.state, .on)
    }

    /// 「表示」メニューでタブバーを出していた人は、設定を決めるまでそのまま出る。
    func testTabBarFollowsTheMenuUntilTheSettingIsChosen() {
        XCTAssertFalse(EditorSettings.newFileShowsTabBar)
        let (first, firstController) = makeDocument()
        first.showNew(asTab: false)
        settle()
        firstController.window!.toggleTabBar(nil)
        settle()
        XCTAssertTrue(EditorSettings.newFileShowsTabBar)
        EditorSettings.newFileShowsTabBar = false
        let (second, secondController) = makeDocument()
        second.showNew(asTab: false)
        settle()
        XCTAssertFalse(tabBarIsVisible(secondController))
        XCTAssertFalse(EditorSettings.rememberedTabBar.isEmpty, "既存のファイルの分は残す")
    }

    // MARK: メニューは今のウインドウだけ、設定は全部

    func testMenuChangesOnlyThisWindowAndSettingsChangeAll() {
        let (_, a) = makeDocument()
        let (_, b) = makeDocument()
        a.toggleLineNumbers(nil)
        a.toggleLineWrapping(nil)
        a.toggleAutoIndent(nil)
        XCTAssertEqual([a.showsLineNumbers, a.wrapsLines, a.textView.autoIndents], [true, false, false])
        XCTAssertEqual([b.showsLineNumbers, b.wrapsLines, b.textView.autoIndents], [false, true, true])
        XCTAssertEqual([EditorSettings.showsLineNumbers, EditorSettings.wrapsLines, EditorSettings.autoIndent], [false, true, true])
        XCTAssertFalse(a.textView.textContainer!.widthTracksTextView)
        EditorSettings.showsLineNumbers = false
        EditorSettings.wrapsLines = false
        EditorSettings.autoIndent = false
        for controller in [a, b] {
            XCTAssertEqual([controller.showsLineNumbers, controller.wrapsLines, controller.textView.autoIndents], [false, false, false])
            XCTAssertTrue(controller.lineNumberView.isHidden)
            XCTAssertFalse(controller.textView.textContainer!.widthTracksTextView)
        }
    }

    // MARK: 設定ウインドウ

    func testControlsReadAndWriteTheSettings() {
        let newFile = NewFileSettingsPane()
        let popups = controls(NSPopUpButton.self, in: newFile)
        XCTAssertEqual(popups.map(\.titleOfSelectedItem), ["UTF-8", "LF"])
        for (popup, title) in zip(popups, ["EUC-JP", "CRLF"]) {
            popup.selectItem(withTitle: title)
            popup.sendAction(popup.action, to: popup.target)
        }
        XCTAssertEqual(EditorSettings.newFileFormat, TextFormat(encoding: .eucJP, lineEnding: .crlf))
        controls(NSButton.self, in: newFile).first { !($0 is NSPopUpButton) }!.performClick(nil)
        XCTAssertTrue(EditorSettings.newFileShowsTabBar)

        let terminal = controls(NSPopUpButton.self, in: TerminalSettingsPane())
        XCTAssertEqual(terminal[0].titleOfSelectedItem, "下")
        let editing = EditingSettingsPane()
        let boxes = controls(NSButton.self, in: editing)
        XCTAssertEqual(boxes[0].state, .on)
        boxes[0].performClick(nil)
        XCTAssertFalse(EditorSettings.wrapsLines)
        // ほかで変えても追いかける
        EditorSettings.wrapsLines = true
        settle()
        XCTAssertEqual(boxes[0].state, .on)
    }

    func testMenuHasSettingsAndNewItemsAndKeepsTheOldOnes() throws {
        let main = AppDelegate().makeMainMenu()
        func menu(_ title: String) throws -> NSMenu { try XCTUnwrap(main.item(withTitle: title)?.submenu) }
        XCTAssertEqual(try menu("Najimacs").item(withTitle: "設定…")?.keyEquivalent, ",")
        XCTAssertEqual(try menu("ファイル").items.prefix(2).map(\.title), ["新規ウインドウ", "新規タブ"])
        for (title, items) in ["ファイル": ["開く・保存を始めるフォルダ"], "編集": ["Apple Intelligenceの作文ツールを使う"],
                               "フォーマット": ["保存する文字コード", "改行コード", "ウインドウの幅で折り返す", "改行時にインデントを引き継ぐ"],
                               "表示": ["行番号を表示", "ターミナルの位置", "プレビューで外部の画像を読み込む"]] {
            for item in items { XCTAssertNotNil(try menu(title).item(withTitle: item), item) }
        }
        // 同じキーを2つの項目に割り当てていない
        func keys(_ menu: NSMenu) -> [String] {
            menu.items.flatMap { item in
                (item.keyEquivalent.isEmpty ? [] : ["\(item.keyEquivalent)-\(item.keyEquivalentModifierMask.rawValue)"])
                    + (item.submenu.map(keys) ?? [])
            }
        }
        let all = keys(main)
        XCTAssertEqual(all.count, Set(all).count, "\(all.filter { key in all.filter { $0 == key }.count > 1 })")
    }

    func testSettingsWindowShowsEveryPane() throws {
        let controller = SettingsWindowController.shared
        controller.present()
        defer { controller.close() }
        XCTAssertEqual(controller.tabs.tabViewItems.map(\.label), ["一般", "新規ファイル", "外観", "編集", "ターミナル"])
        for (index, item) in controller.tabs.tabViewItems.enumerated() {
            controller.tabs.selectedTabViewItemIndex = index
            settle()
            let view = item.viewController!.view
            XCTAssertEqual(controller.window!.title, item.label)
            XCTAssertLessThanOrEqual(view.fittingSize.height, view.bounds.height + 1, item.label)
            XCTAssertLessThanOrEqual(view.fittingSize.width, view.bounds.width + 1, item.label)
            if let path = ProcessInfo.processInfo.environment["NAJIMACS_SNAPSHOT"] {
                let frameView = controller.window!.contentView!.superview!
                let image = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds)!
                frameView.cacheDisplay(in: frameView.bounds, to: image)
                try image.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("settings-\(index).png"))
            }
        }
    }
}
