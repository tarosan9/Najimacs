import AppKit
import XCTest
@testable import NajimacsKit

@MainActor
final class StartFolderTests: XCTestCase {
    private var root: URL!
    private var saved: (URL?, URL?)

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-test-\(UUID().uuidString)", isDirectory: true)
        for name in ["a", "b"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        saved = (EditorSettings.startFolder, EditorSettings.lastFolder)
        EditorSettings.startFolder = nil
        EditorSettings.lastFolder = nil
    }

    override func tearDown() async throws {
        (EditorSettings.startFolder, EditorSettings.lastFolder) = saved
        try? FileManager.default.removeItem(at: root)
    }

    private func folder(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: true) }

    func testChosenFolderComesFirstAndMissingOnesAreSkipped() {
        XCTAssertNil(StartFolder.current)
        EditorSettings.lastFolder = folder("a")
        XCTAssertEqual(StartFolder.current?.path, folder("a").path)
        EditorSettings.startFolder = folder("b")
        XCTAssertEqual(StartFolder.current?.path, folder("b").path)
        EditorSettings.startFolder = folder("gone")
        XCTAssertEqual(StartFolder.current?.path, folder("a").path)
        EditorSettings.lastFolder = folder("gone")
        XCTAssertNil(StartFolder.current)
    }

    func testOpeningAndSavingRememberTheFolder() throws {
        let file = folder("a").appendingPathComponent("x.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let document = try Document(contentsOf: file, ofType: "public.plain-text")
        document.makeWindowControllers()
        defer { document.close() }
        XCTAssertEqual(EditorSettings.lastFolder?.path, folder("a").path)
        let copy = folder("b").appendingPathComponent("y.txt")
        try document.writeSafely(to: copy, ofType: "public.plain-text", for: .autosaveElsewhereOperation)
        XCTAssertEqual(EditorSettings.lastFolder?.path, folder("a").path, "下書きの自動保存先は覚えない")
        try document.writeSafely(to: copy, ofType: "public.plain-text", for: .saveAsOperation)
        XCTAssertEqual(EditorSettings.lastFolder?.path, folder("b").path)
    }

    func testMenuShowsTheSetting() throws {
        let delegate = AppDelegate()
        let file = try XCTUnwrap(delegate.makeMainMenu().item(withTitle: "ファイル")?.submenu)
        let menu = try XCTUnwrap(file.item(withTitle: "開く・保存を始めるフォルダ")?.submenu)
        menu.items.forEach { _ = delegate.validateMenuItem($0) }
        XCTAssertEqual(menu.items.map(\.state), [.on, .off])
        EditorSettings.startFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("writing")
        menu.items.forEach { _ = delegate.validateMenuItem($0) }
        XCTAssertEqual(menu.items.map(\.state), [.off, .on])
        XCTAssertEqual(menu.items[1].title, "いつも「~/writing」（変更…）")
        NSApp.sendAction(try XCTUnwrap(menu.items[0].action), to: menu.items[0].target, from: nil)
        XCTAssertNil(EditorSettings.startFolder)
    }

    /// 実物のパネルを出して、始まるフォルダを確かめる。
    func testPanelsStartInTheFolder() throws {
        func wait(_ condition: () -> Bool) {
            let limit = Date().addingTimeInterval(8)
            while !condition(), Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        EditorSettings.startFolder = folder("b")
        let document = Document()
        document.makeWindowControllers()
        let window = try XCTUnwrap(document.windowControllers.first?.window)
        window.orderBack(nil)
        document.save(nil)
        wait { window.attachedSheet != nil }
        let save = try XCTUnwrap(window.attachedSheet as? NSSavePanel)
        XCTAssertEqual(save.directoryURL?.resolvingSymlinksInPath().path, folder("b").resolvingSymlinksInPath().path)
        save.cancel(nil)
        wait { window.attachedSheet == nil }
        window.orderOut(nil)
        document.close()

        let open = NSOpenPanel()
        var isDone = false
        DocumentController().beginOpenPanel(open, forTypes: nil) { _ in isDone = true }
        wait { open.isVisible }
        XCTAssertEqual(open.directoryURL?.resolvingSymlinksInPath().path, folder("b").resolvingSymlinksInPath().path)
        open.cancel(nil)
        wait { isDone }
        XCTAssertTrue(isDone)
    }
}
