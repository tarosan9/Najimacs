import AppKit
import XCTest
@testable import NajimacsKit

/// ターミナルの Claude Code との連携。claude コマンドは起動せず、設定の中身、ツール、MCP の受け答え、エディタへの反映を確かめる。
final class ClaudeExecutableTests: XCTestCase {
    func testLineSplitterWaitsForSplitUTF8() {
        var splitter = LineSplitter()
        let bytes = Array("あい\nう".utf8)
        XCTAssertEqual(splitter.append(Data(bytes[0..<2])), [])  // 「あ」の途中
        XCTAssertEqual(splitter.append(Data(bytes[2...])), ["あい"])
        XCTAssertEqual(splitter.flush(), "う")
        XCTAssertNil(splitter.flush())
    }

    func testLocateExecutable() {
        let home = "/Users/me"
        XCTAssertEqual(ClaudeExecutable.locate(configured: nil, home: home, searchPath: nil,
                                               isExecutable: { $0 == "/opt/homebrew/bin/claude" }),
                       "/opt/homebrew/bin/claude")
        XCTAssertEqual(ClaudeExecutable.locate(configured: nil, home: home, searchPath: "/x/bin:/y/bin",
                                               isExecutable: { $0 == "/y/bin/claude" }), "/y/bin/claude")
        XCTAssertNil(ClaudeExecutable.locate(configured: "/nope/claude", home: home, searchPath: nil,
                                             isExecutable: { $0 == "\(home)/.local/bin/claude" }))
        XCTAssertNil(ClaudeExecutable.locate(configured: nil, home: home, searchPath: nil, isExecutable: { _ in false }))
    }

    func testEnvironmentDropsInheritedSessionCredentials() {
        let inherited = ["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "x", "ANTHROPIC_API_KEY": "tmp",
                         "ANTHROPIC_BASE_URL": "http://localhost", "HOME": "/Users/me", "PATH": "/usr/bin"]
        let environment = ClaudeExecutable.environment(executable: "/opt/claude/bin/claude", inherited: inherited)
        XCTAssertNil(environment["CLAUDECODE"])
        XCTAssertNil(environment["CLAUDE_CODE_SESSION_ID"])
        XCTAssertNil(environment["ANTHROPIC_API_KEY"])
        XCTAssertNil(environment["ANTHROPIC_BASE_URL"])
        XCTAssertEqual(environment["HOME"], "/Users/me")
        XCTAssertTrue(environment["PATH"]!.split(separator: ":").contains("/opt/claude/bin"))

        // 普通に起動したときは、本人が設定したAPIキーなどをそのまま渡す
        let own = ClaudeExecutable.environment(executable: "/opt/claude/bin/claude",
                                               inherited: ["ANTHROPIC_API_KEY": "mine", "PATH": "/usr/bin"])
        XCTAssertEqual(own["ANTHROPIC_API_KEY"], "mine")
    }
}

final class ClaudeTerminalSetupTests: XCTestCase {
    private func setup(shell: String = "/bin/zsh", claude: String? = "/Users/me/.local/bin/claude") -> ClaudeTerminalSetup {
        ClaudeTerminalSetup(directory: URL(fileURLWithPath: "/tmp/najimacs-abc"), claudePath: claude,
                            appExecutable: "/Applications/Najimacs.app/Contents/MacOS/Najimacs",
                            shell: shell, home: URL(fileURLWithPath: "/Users/me"))
    }

    func testMCPConfigLaunchesTheNajimacsBridge() throws {
        let data = Data(setup().mcpConfig.utf8)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let server = (object["mcpServers"] as! [String: Any])["najimacs"] as! [String: Any]
        XCTAssertEqual(server["type"] as? String, "stdio")
        XCTAssertEqual(server["command"] as? String, "/Applications/Najimacs.app/Contents/MacOS/Najimacs")
        XCTAssertEqual(server["args"] as? [String], ["--mcp-bridge", "/tmp/najimacs-abc/editor.sock"])
        XCTAssertEqual(MCPBridge.socketPath(from: ["Najimacs", "--mcp-bridge", "/tmp/x.sock"]), "/tmp/x.sock")
        XCTAssertNil(MCPBridge.socketPath(from: ["Najimacs"]))
        XCTAssertNil(MCPBridge.socketPath(from: ["Najimacs", "-NSDocumentRevisionsDebugMode", "YES"]))
    }

    func testWrapperAddsTheIntegrationOnlyToSessions() {
        let script = setup().wrapperScript
        XCTAssertTrue(script.hasPrefix("#!/bin/sh\n"))
        XCTAssertTrue(script.contains("real='/Users/me/.local/bin/claude'"))
        // 読むだけのツールは確認なしで、書き換えは Claude Code が確認する
        XCTAssertTrue(script.contains("--allowedTools 'mcp__najimacs__get_editor_state,mcp__najimacs__read_document'"))
        XCTAssertFalse(script.contains("edit_document"))
        XCTAssertTrue(script.contains("--mcp-config '/tmp/najimacs-abc/mcp.json'"))
        // 本人が渡した引数（--continue や最初の指示）は最後に付ける。--append-system-prompt は値を1つだけ取る
        XCTAssertTrue(script.contains(#"--append-system-prompt "$(cat '/tmp/najimacs-abc/prompt.txt')" "$@""#))
        XCTAssertTrue(script.contains("mcp|config|update"))
    }

    func testShellQuoting() {
        XCTAssertEqual(ClaudeTerminalSetup.shellQuoted("it's"), #"'it'\''s'"#)
    }

    func testSystemPromptPointsToTheEditorTools() {
        let prompt = setup().systemPrompt
        for tool in ["get_editor_state", "read_document", "edit_document", "insert_text", "replace_document"] {
            XCTAssertTrue(prompt.contains("mcp__najimacs__\(tool)"), tool)
        }
        XCTAssertTrue(prompt.contains("保存していない変更"))
    }

    func testZshLaunchReadsTheUsersSettings() {
        let command = setup().launch(inherited: ["PATH": "/usr/bin", "HOME": "/Users/me", "TERM_PROGRAM": "Apple_Terminal",
                                                 "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "x"])
        XCTAssertEqual(command.executable, "/bin/zsh")
        XCTAssertEqual(command.arguments, ["-l"])
        let environment = command.environment
        XCTAssertEqual(environment["ZDOTDIR"], "/tmp/najimacs-abc/zsh")
        XCTAssertEqual(environment["NAJIMACS_USER_ZDOTDIR"], "/Users/me")
        XCTAssertEqual(environment["NAJIMACS_BIN"], "/tmp/najimacs-abc/bin")
        XCTAssertEqual(environment["TERM"], "xterm-256color")
        XCTAssertNil(environment["TERM_PROGRAM"])
        XCTAssertNil(environment["CLAUDECODE"])
        XCTAssertNotNil(environment["LANG"])
        let files = setup().zshFiles
        XCTAssertTrue(files[".zshenv"]!.contains(#"source "$ZDOTDIR/.zshenv""#))
        XCTAssertTrue(files[".zprofile"]!.contains(#"source "$ZDOTDIR/.zprofile""#))
        let zshrc = files[".zshrc"]!
        XCTAssertTrue(zshrc.contains(#"source "$ZDOTDIR/.zshrc""#))
        // 本人の設定の後で PATH の先頭に置くので、あとで打つ claude も連携する
        XCTAssertLessThan(zshrc.range(of: ".zshrc\"")!.lowerBound, zshrc.range(of: "path=(")!.lowerBound)
        // Claude Code は本人が起動する
        XCTAssertFalse(zshrc.contains("\nclaude"))
    }

    func testOtherShellsStartAtThePrompt() {
        let command = setup(shell: "/opt/homebrew/bin/fish").launch(inherited: ["PATH": "/usr/bin"])
        XCTAssertEqual(command.executable, "/opt/homebrew/bin/fish")
        XCTAssertEqual(command.arguments, ["-l"])
        XCTAssertTrue(command.environment["PATH"]!.hasPrefix("/tmp/najimacs-abc/bin:"))
        XCTAssertNil(command.environment["ZDOTDIR"])
    }

    func testWriteCreatesPrivateFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-" + String(UUID().uuidString.prefix(6)))
        defer { try? FileManager.default.removeItem(at: directory) }
        let setup = ClaudeTerminalSetup(directory: directory, claudePath: nil, appExecutable: "/x/Najimacs", shell: "/bin/zsh")
        try setup.write()
        let manager = FileManager.default
        let wrapper = directory.appendingPathComponent("bin/claude").path
        XCTAssertTrue(manager.isExecutableFile(atPath: wrapper))
        XCTAssertEqual((try manager.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertTrue(manager.fileExists(atPath: directory.appendingPathComponent("zsh/.zshrc").path))
        XCTAssertTrue(manager.fileExists(atPath: directory.appendingPathComponent("mcp.json").path))
    }

    /// 書き出したスクリプトを実際に sh で動かし、本物の claude に渡る引数を確かめる。
    func testWrapperPassesArgumentsToTheRealClaude() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-" + String(UUID().uuidString.prefix(6)))
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fake = directory.appendingPathComponent("fake-claude")
        try "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let setup = ClaudeTerminalSetup(directory: directory.appendingPathComponent("s"), claudePath: fake.path,
                                        appExecutable: "/x/Najimacs", shell: "/bin/zsh")
        try setup.write()

        func run(_ arguments: [String]) throws -> [String] {
            let process = Process()
            process.executableURL = setup.binDirectory.appendingPathComponent("claude")
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return output.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
        }
        let session = try run(["--continue"])
        XCTAssertEqual(session.first, "--allowedTools")
        XCTAssertEqual(session.last, "--continue")
        XCTAssertTrue(session.contains("--append-system-prompt"))
        XCTAssertTrue(session.contains(setup.systemPrompt.components(separatedBy: "\n").first!) ||
                      session.contains { $0.hasPrefix("あなたはテキストエディタ") })
        XCTAssertEqual(try run(["mcp", "list"]), ["mcp", "list"])
    }
}

/// ツールの中身（エディタなしで確かめられる部分）。
final class EditorToolsTests: XCTestCase {
    func testNumberedLines() {
        XCTAssertEqual(EditorTools.numberedLines("一\n二\n"), "     1\t一\n     2\t二\n")
        XCTAssertEqual(EditorTools.numberedLines("一\n二\n三", offset: 2, limit: 1),
                       "     2\t二\n（全体は3行です。続きは offset=3 で読めます）\n")
        XCTAssertEqual(EditorTools.numberedLines(""), "（文書は空です）")
        XCTAssertTrue(EditorTools.numberedLines("一", offset: 5).contains("5行目はありません"))
    }

    func testLongDocumentIsReadInParts() {
        let line = String(repeating: "あ", count: 1000)
        let text = Array(repeating: line, count: 300).joined(separator: "\n")
        let first = EditorTools.numberedLines(text)
        XCTAssertLessThan(first.count, EditorTools.readLimit + 200)
        XCTAssertTrue(first.contains("続きは offset="))
    }

    func testEditFindsExactlyOnePlace() throws {
        let text = "春はあけぼの。\n夏は夜。\n秋は夕暮れ。\n"
        let edit = try EditorTools.edit(text, old: "夏は夜", new: "夏は夜がよい", replaceAll: false).get()
        XCTAssertEqual(edit.count, 1)
        XCTAssertEqual((text as NSString).replacingCharacters(in: edit.change.range, with: edit.change.replacement),
                       "春はあけぼの。\n夏は夜がよい。\n秋は夕暮れ。\n")

        guard case .failure(let missing) = EditorTools.edit(text, old: "冬", new: "x", replaceAll: false) else {
            return XCTFail("見つからないはず")
        }
        XCTAssertTrue(missing.message.contains("見つかりません"))
        guard case .failure(let many) = EditorTools.edit(text, old: "は", new: "わ", replaceAll: false) else {
            return XCTFail("複数あるはず")
        }
        XCTAssertTrue(many.message.contains("3か所"))
        XCTAssertTrue(many.message.contains("1、2、3行目"))

        let all = try EditorTools.edit(text, old: "は", new: "わ", replaceAll: true).get()
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual((text as NSString).replacingCharacters(in: all.change.range, with: all.change.replacement),
                       "春わあけぼの。\n夏わ夜。\n秋わ夕暮れ。\n")
        guard case .failure = EditorTools.edit(text, old: "", new: "x", replaceAll: false) else { return XCTFail() }
    }

    func testPosition() {
        let text = "ab\nあい😀う\n" as NSString
        XCTAssertEqual(EditorTools.position(of: 0, in: text).line, 1)
        let u = text.range(of: "う").location
        XCTAssertEqual(EditorTools.position(of: u, in: text).line, 2)
        XCTAssertEqual(EditorTools.position(of: u, in: text).column, 4)
    }
}

/// MCP の受け答え。
final class EditorMCPHandlerTests: XCTestCase {
    private func object(_ line: String?) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(XCTUnwrap(line).utf8)) as! [String: Any]
    }

    func testHandshakeAndToolList() throws {
        let handler = EditorMCPHandler { _, _ in EditorToolResult("") }
        let initialize = try object(handler.response(to:
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2"}}}"#))
        XCTAssertEqual(initialize["id"] as? Int, 0)
        let result = initialize["result"] as! [String: Any]
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil((result["capabilities"] as! [String: Any])["tools"])
        XCTAssertNil(handler.response(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))

        let list = try object(handler.response(to: #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#))
        XCTAssertEqual(list["id"] as? String, "a")
        let tools = (list["result"] as! [String: Any])["tools"] as! [[String: Any]]
        XCTAssertEqual(tools.compactMap { $0["name"] as? String },
                       ["get_editor_state", "read_document", "edit_document", "insert_text", "replace_document", "save_document"])
        for tool in tools { XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object") }

        let unknown = try object(handler.response(to: #"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
        XCTAssertEqual((unknown["error"] as? [String: Any])?["code"] as? Int, -32601)
        let broken = try object(handler.response(to: "not json"))
        XCTAssertEqual((broken["error"] as? [String: Any])?["code"] as? Int, -32700)
    }

    func testToolCallIsPassedToTheEditor() throws {
        var called: (String, [String: Any])?
        let handler = EditorMCPHandler { name, arguments in
            called = (name, arguments)
            return EditorToolResult("できました", isError: false)
        }
        let response = try object(handler.response(to:
            #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"insert_text","arguments":{"text":"こんにちは"}}}"#))
        XCTAssertEqual(called?.0, "insert_text")
        XCTAssertEqual(called?.1["text"] as? String, "こんにちは")
        let result = response["result"] as! [String: Any]
        XCTAssertEqual(result["isError"] as? Bool, false)
        XCTAssertEqual(((result["content"] as! [[String: Any]]).first)?["text"] as? String, "できました")
    }
}

/// ソケットごしに、本物のエディタのウインドウとやり取りする。
@MainActor
final class EditorBridgeTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var directory: URL!

    override func setUp() async throws {
        _ = NSApplication.shared
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-" + String(UUID().uuidString.prefix(6)))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("essay.txt")
        try "一行目\n二行目\n三行目\n".write(to: url, atomically: true, encoding: .utf8)
        document = try Document(contentsOf: url, ofType: "public.plain-text")
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
    }

    override func tearDown() async throws {
        controller.terminalPane?.stop()
        document.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testToolsSeeUnsavedTextAndEditsAreUndoable() {
        let view = controller.textView
        // ディスクにはない、エディタの中だけの内容
        view.textStorage!.replaceCharacters(in: NSRange(location: (view.string as NSString).length, length: 0),
                                            with: "四行目（未保存）")

        let read = controller.performEditorTool("read_document", arguments: [:])
        XCTAssertTrue(read.text.contains("     4\t四行目（未保存）"))

        let second = (view.string as NSString).range(of: "二行目")
        view.setSelectedRange(second)
        let state = controller.performEditorTool("get_editor_state", arguments: [:])
        XCTAssertTrue(state.text.contains("essay.txt"))
        XCTAssertTrue(state.text.contains("選択範囲: 2〜2行目"))
        XCTAssertTrue(state.text.contains("<selection>\n二行目\n</selection>"))

        let before = view.string
        let edit = controller.performEditorTool("edit_document", arguments: ["old_string": "三行目", "new_string": "書き換えた三行目"])
        XCTAssertFalse(edit.isError, edit.text)
        XCTAssertEqual(view.string, "一行目\n二行目\n書き換えた三行目\n四行目（未保存）")
        // 書き換えた箇所より前の選択範囲はそのまま残る
        XCTAssertEqual(view.selectedRange(), second)
        document.undoManager?.undo()
        XCTAssertEqual(view.string, before)

        // 取り消しは選択範囲を取り消した箇所に移すので、選び直す
        view.setSelectedRange(second)
        let insert = controller.performEditorTool("insert_text", arguments: ["text": "2行目", "position": "selection"])
        XCTAssertFalse(insert.isError, insert.text)
        XCTAssertTrue(view.string.hasPrefix("一行目\n2行目\n"))
        document.undoManager?.undo()
        XCTAssertEqual(view.string, before)

        let whole = controller.performEditorTool("replace_document", arguments: ["text": "全部ちがう"])
        XCTAssertFalse(whole.isError)
        XCTAssertEqual(view.string, "全部ちがう")
        document.undoManager?.undo()
        XCTAssertEqual(view.string, before)

        let bad = controller.performEditorTool("insert_text", arguments: ["text": "x", "position": "middle"])
        XCTAssertTrue(bad.isError)
    }

    func testCursorMovesWithEditsBeforeIt() {
        let view = controller.textView
        let third = (view.string as NSString).range(of: "三行目").location
        view.setSelectedRange(NSRange(location: third, length: 0))
        _ = controller.performEditorTool("edit_document", arguments: ["old_string": "一行目", "new_string": "最初の一行目"])
        XCTAssertEqual(view.selectedRange().location, (view.string as NSString).range(of: "三行目").location)
    }

    /// Najimacs --mcp-bridge と同じく、ソケットにつないで JSON-RPC を送る。
    func testServerAnswersOverTheSocket() async throws {
        let socketPath = directory.appendingPathComponent("e.sock").path
        let server = EditorBridgeServer(socketPath: socketPath) { [weak controller] name, arguments in
            controller?.performEditorTool(name, arguments: arguments) ?? EditorToolResult("", isError: true)
        }
        try server.start()
        defer { server.stop() }

        let response: String = try await Task.detached {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(socketPath.utf8)
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                raw.copyBytes(from: bytes)
                raw[bytes.count] = 0
            }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard connected == 0 else { throw POSIXError(.ECONNREFUSED) }
            defer { close(fd) }
            let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"edit_document","arguments":{"old_string":"二行目","new_string":"ソケット"}}}"# + "\n"
            _ = request.withCString { write(fd, $0, strlen($0)) }
            var splitter = LineSplitter()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &buffer, buffer.count)
                guard count > 0 else { throw POSIXError(.EIO) }
                if let line = splitter.append(Data(buffer[0..<count])).first { return line }
            }
        }.value
        XCTAssertTrue(response.contains(#""isError":false"#), response)
        XCTAssertEqual(controller.textView.string, "一行目\nソケット\n三行目\n")
    }

    func testExternalEditIsLoadedAsAnUndoableChange() throws {
        let view = controller.textView
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try "一行目\n書き換えた二行目\n三行目\n".write(to: document.fileURL!, atomically: true, encoding: .utf8)
        XCTAssertTrue(document.fileChangedOnDisk())
        XCTAssertTrue(document.reloadAfterExternalEdit())
        XCTAssertEqual(view.string, "一行目\n書き換えた二行目\n三行目\n")
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertFalse(document.reloadAfterExternalEdit())
        document.undoManager?.undo()
        XCTAssertEqual(view.string, "一行目\n二行目\n三行目\n")
    }
}

final class TextDiffTests: XCTestCase {
    func testMinimalReplacement() {
        let change = TextDiff.minimalReplacement(from: "春はあけぼの。", to: "春は曙。")!
        XCTAssertEqual(change.range, NSRange(location: 2, length: 4))
        XCTAssertEqual(change.replacement, "曙")
        XCTAssertNil(TextDiff.minimalReplacement(from: "同じ", to: "同じ"))
    }

    func testDoesNotSplitSurrogatePairs() {
        let old = "a😀b", new = "a😁b"
        let change = TextDiff.minimalReplacement(from: old, to: new)!
        let result = (old as NSString).replacingCharacters(in: change.range, with: change.replacement)
        XCTAssertEqual(result, new)
        XCTAssertEqual(change.replacement, "😁")
    }

    func testInsertionAndDeletion() {
        for (old, new) in [("abc", "abXc"), ("abXc", "abc"), ("", "new"), ("old", ""), ("aaa", "aaaa")] {
            let change = TextDiff.minimalReplacement(from: old, to: new)!
            XCTAssertEqual((old as NSString).replacingCharacters(in: change.range, with: change.replacement), new)
        }
    }
}


final class PaneShadeTests: XCTestCase {
    func testDarkThemeBrightensTheFocusedSide() {
        let theme = EditorTheme.dark
        let plain = NSColor(hex: theme.background)!
        XCTAssertGreaterThan(theme.shaded(theme.background, .focused)!.brightness, plain.brightness)
        XCTAssertEqual(theme.shaded(theme.background, .unfocused)!.hexString, theme.background)
        XCTAssertEqual(theme.shaded(theme.background, .plain)!.hexString, theme.background)
    }

    func testLightThemeDarkensTheUnfocusedSide() {
        let theme = EditorTheme.light
        let plain = NSColor(hex: theme.background)!
        XCTAssertEqual(theme.shaded(theme.background, .focused)!.hexString, theme.background)
        XCTAssertLessThan(theme.shaded(theme.background, .unfocused)!.brightness, plain.brightness)
        XCTAssertEqual(theme.shaded(theme.background, .plain)!.hexString, theme.background)
    }

    func testPanes() {
        XCTAssertTrue(PaneShade.panes(terminalVisible: false, terminalFocused: true) == (.plain, .plain))
        XCTAssertTrue(PaneShade.panes(terminalVisible: true, terminalFocused: false) == (.focused, .unfocused))
        XCTAssertTrue(PaneShade.panes(terminalVisible: true, terminalFocused: true) == (.unfocused, .focused))
    }
}

private extension NSColor {
    var brightness: CGFloat {
        let color = usingColorSpace(.sRGB)!
        return 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
    }
}

@MainActor
final class PaneFocusTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var savedChoice: ThemeChoice!

    override func setUp() async throws {
        _ = NSApplication.shared
        ClaudeTerminalPane.startsProcesses = false
        savedChoice = EditorSettings.themeChoice
        EditorSettings.themeChoice = .dark
        document = Document()
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
    }

    override func tearDown() async throws {
        controller.terminalPane?.stop()
        document.close()
        EditorSettings.themeChoice = savedChoice
        ClaudeTerminalPane.startsProcesses = true
    }

    func testFocusedSideIsBrighter() throws {
        let theme = EditorTheme.dark
        let plain = theme.background
        let brighter = theme.shaded(theme.background, .focused)!.hexString
        XCTAssertNotEqual(brighter, plain)
        // ターミナルを出していなければテーマの色のまま
        XCTAssertEqual(controller.textView.backgroundColor.hexString, plain)

        controller.focusClaudeTerminal()
        let terminal = try XCTUnwrap(controller.terminalPane?.terminalView)
        XCTAssertTrue(controller.terminalPane!.hasFocus)
        XCTAssertEqual(terminal.nativeBackgroundColor.hexString, brighter)
        XCTAssertEqual(controller.textView.backgroundColor.hexString, plain)

        // クリックなどで入力先が本文に移っても変わる（firstResponder を見ている）
        controller.window!.makeFirstResponder(controller.textView)
        XCTAssertEqual(controller.textView.backgroundColor.hexString, brighter)
        XCTAssertEqual(terminal.nativeBackgroundColor.hexString, plain)

        controller.switchEditorAndTerminal(nil)
        XCTAssertEqual(terminal.nativeBackgroundColor.hexString, brighter)

        controller.hideClaudeTerminal()
        XCTAssertEqual(controller.textView.backgroundColor.hexString, plain)
    }
}

/// 開いたばかりのターミナルに、Claude Code の最初の画面が収まる行数があるか。
@MainActor
final class TerminalSizeTests: XCTestCase {
    func testOpeningHeightLeavesRoomForClaudeCode() {
        let big = NSFont.monospacedSystemFont(ofSize: 17, weight: .regular)
        let needed = ClaudeTerminalPane.height(forRows: ClaudeTerminalPane.minimumRows, font: big)
        // 4割では足りないときは、必要な高さまで広げる
        XCTAssertGreaterThan(needed, 576 * 0.4)
        XCTAssertEqual(EditorWindowController.terminalHeight(in: 576, font: big), needed)
        // 小さいフォントなら4割のまま
        let small = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)
        XCTAssertEqual(EditorWindowController.terminalHeight(in: 900, font: small), 360)
        // 本文にも少しは残す
        XCTAssertEqual(EditorWindowController.terminalHeight(in: 300, font: big), 180)
    }

    func testTerminalHasEnoughRowsWithALargeFont() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let savedName = defaults.object(forKey: "fontName"), savedSize = defaults.object(forKey: "fontSize")
        defaults.set("Menlo-Regular", forKey: "fontName")
        defaults.set(18.0, forKey: "fontSize")
        ClaudeTerminalPane.startsProcesses = false
        let document = Document()
        defer {
            document.close()
            ClaudeTerminalPane.startsProcesses = true
            defaults.set(savedName, forKey: "fontName")
            defaults.set(savedSize, forKey: "fontSize")
        }
        document.makeWindowControllers()
        let controller = try XCTUnwrap(document.windowControllers.first as? EditorWindowController)
        controller.window!.setContentSize(NSSize(width: 760, height: 620))
        controller.focusClaudeTerminal()
        controller.window!.layoutIfNeeded()
        let terminal = try XCTUnwrap(controller.terminalPane?.terminalView)
        XCTAssertGreaterThanOrEqual(terminal.getTerminal().rows, ClaudeTerminalPane.minimumRows)
        // 端末の行がすべて見えている
        XCTAssertLessThanOrEqual(terminal.getOptimalFrameSize().height, terminal.visibleRect.height)
        controller.terminalPane?.stop()
    }
}

/// ターミナルのフォント。日本語が半角のちょうど2倍の幅のフォントを選び、日本語の後ろに隙間を空けない。
final class TerminalFontTests: XCTestCase {
    func testSystemMonospaceLeavesGapsAfterJapanese() {
        XCTAssertFalse(ClaudeTerminalPane.hasEvenJapaneseWidth(.monospacedSystemFont(ofSize: 17, weight: .regular)))
        XCTAssertFalse(ClaudeTerminalPane.hasEvenJapaneseWidth(NSFont(name: "Menlo-Regular", size: 17)!))
        // 等幅でないフォントも使わない
        XCTAssertFalse(ClaudeTerminalPane.hasEvenJapaneseWidth(NSFont(name: "HiraginoSans-W3", size: 17)!))
    }

    func testOsakaMonoIsEvenWidth() throws {
        let osaka = try XCTUnwrap(NSFont(name: "Osaka-Mono", size: 17))
        XCTAssertTrue(ClaudeTerminalPane.hasEvenJapaneseWidth(osaka))
    }

    func testTerminalFontPrefersTheEditorFontThenOsakaMono() throws {
        let osaka = try XCTUnwrap(NSFont(name: "Osaka-Mono", size: 18))
        // 本文が Osaka−等幅なら同じフォントを1pt小さく
        let fromEditor = ClaudeTerminalPane.terminalFont(editorFont: osaka, size: 17)
        XCTAssertEqual(fromEditor.fontName, "Osaka-Mono")
        XCTAssertEqual(fromEditor.pointSize, 17)
        // SwiftTerm はマスの幅を「W」という名前のグリフの幅で決める。半角の幅（8.5pt）になること
        XCTAssertEqual(fromEditor.advancement(forGlyph: fromEditor.glyph(withName: "W")).width, 8.5, accuracy: 0.01)
        // 本文が SF Mono なら、日本語がきれいに並ぶ Osaka−等幅にする
        let fromSystem = ClaudeTerminalPane.terminalFont(editorFont: .monospacedSystemFont(ofSize: 14, weight: .regular), size: 13)
        XCTAssertEqual(fromSystem.fontName, "Osaka-Mono")
        XCTAssertEqual(fromSystem.pointSize, 13)
    }
}

/// ターミナルへ移っても、本文の選択範囲が見えたままになっていること。
@MainActor
final class KeptSelectionTests: XCTestCase {
    private var document: Document!
    private var controller: EditorWindowController!
    private var directory: URL!

    override func setUp() async throws {
        _ = NSApplication.shared
        ClaudeTerminalPane.startsProcesses = false
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pm-" + String(UUID().uuidString.prefix(6)))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("essay.txt")
        try "一行目\n二行目\n三行目\n".write(to: url, atomically: true, encoding: .utf8)
        document = try Document(contentsOf: url, ofType: "public.plain-text")
        document.makeWindowControllers()
        controller = document.windowControllers.first as? EditorWindowController
    }

    override func tearDown() async throws {
        controller.terminalPane?.stop()
        document.close()
        ClaudeTerminalPane.startsProcesses = true
        try? FileManager.default.removeItem(at: directory)
    }

    private func highlight(at location: Int) -> NSColor? {
        controller.textView.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: location, effectiveRange: nil) as? NSColor
    }

    func testSelectionStaysVisibleWhileTheTerminalHasFocus() throws {
        let view = controller.textView
        let second = (view.string as NSString).range(of: "二行目")
        view.setSelectedRange(second)
        XCTAssertTrue(view.inactiveSelectionRanges.isEmpty, "本文が入力先の間は AppKit の選択表示のまま")
        // AppKit の薄い灰色の代わりにテーマの選択の色で塗るレイアウト
        XCTAssertTrue(view.layoutManager is EditorLayoutManager)

        controller.focusClaudeTerminal()
        XCTAssertTrue(controller.terminalPane!.hasFocus)
        XCTAssertEqual(view.inactiveSelectionRanges, [second])
        XCTAssertNotNil(highlight(at: second.location))
        XCTAssertNil(highlight(at: 0))
        // 選択範囲そのものは変わらず、Claude Code にも同じ範囲が見える
        XCTAssertEqual(view.selectedRange(), second)
        XCTAssertTrue(controller.performEditorTool("get_editor_state", arguments: [:]).text.contains("<selection>\n二行目\n</selection>"))

        // Claude Code が前の行を書き換えても、色は選択範囲についていく
        _ = controller.performEditorTool("edit_document", arguments: ["old_string": "一行目", "new_string": "最初の一行目"])
        let moved = (view.string as NSString).range(of: "二行目")
        XCTAssertEqual(view.selectedRange(), moved)
        XCTAssertEqual(view.inactiveSelectionRanges, [moved])
        XCTAssertNil(highlight(at: second.location), "ずれた古い範囲に色が残らない")
        XCTAssertNotNil(highlight(at: moved.location))
        // 本文の属性は変えていない（保存や取り消しに影響しない）
        XCTAssertNil(view.textStorage?.attribute(.backgroundColor, at: moved.location, effectiveRange: nil))

        // 本文に戻ると、ふだんの選択表示に戻る
        controller.window!.makeFirstResponder(view)
        XCTAssertTrue(view.inactiveSelectionRanges.isEmpty)
        XCTAssertNil(highlight(at: moved.location))
    }

    func testNothingIsHighlightedWithoutASelection() {
        controller.textView.setSelectedRange(NSRange(location: 2, length: 0))
        controller.focusClaudeTerminal()
        XCTAssertTrue(controller.textView.inactiveSelectionRanges.isEmpty)
    }
}
