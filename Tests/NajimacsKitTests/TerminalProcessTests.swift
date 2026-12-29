import AppKit
import XCTest
import SwiftTerm
@testable import NajimacsKit

/// ウインドウを閉じたあとに、ターミナルのプログラムが動き続けないこと。
@MainActor
final class TerminalProcessTests: XCTestCase {
    private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    private func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return true
    }

    /// 対話中の zsh の中で command を前面で動かし、シェルと前面のプログラムのプロセスIDを返す。
    private func start(_ command: String) throws -> (view: ClaudeTerminalView, shell: pid_t, program: pid_t) {
        _ = NSApplication.shared
        let view = ClaudeTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.startProcess(executable: "/bin/zsh", args: ["-f", "-i"],
                          environment: ["PATH=/usr/bin:/bin", "TERM=xterm-256color"], execName: nil, currentDirectory: "/tmp")
        let shell = view.process.shellPid
        let terminal = view.process.childfd
        XCTAssertGreaterThan(shell, 1)
        view.send(txt: command + "\n")
        var program: pid_t = -1
        let started = wait(5) {
            program = tcgetpgrp(terminal)
            return program > 1 && program != shell
        }
        XCTAssertTrue(started)
        // trap を設定し終えるのを待つ
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (view, shell, program)
    }

    /// 対話中の zsh は SIGTERM を無視するので、terminate() だけではどちらも残っていた。
    func testHangUpEndsShellAndForegroundProgram() throws {
        let (view, shell, program) = try start("/bin/sleep 60")
        TerminalProcess.hangUp(shell: shell, terminal: view.process.childfd)
        view.terminate()
        XCTAssertTrue(wait(5) { !isAlive(shell) && !isAlive(program) })
    }

    func testHangUpForcesProgramsThatIgnoreIt() throws {
        let (view, shell, program) = try start("/bin/sh -c 'trap \"\" HUP TERM; while :; do /bin/sleep 1; done'")
        TerminalProcess.hangUp(shell: shell, terminal: view.process.childfd, grace: 0.5)
        view.terminate()
        XCTAssertTrue(wait(5) { !isAlive(shell) && !isAlive(program) })
    }

    /// シェルが先に終わっても、前面のプログラムが片づけを終えるまで待つ。
    func testHangUpLeavesTimeToCleanUp() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let (view, shell, program) = try start(
            "/bin/sh -c 'trap \"/bin/sleep 0.6; /usr/bin/touch \(marker.path); exit\" HUP; while :; do /bin/sleep 0.1; done'")
        TerminalProcess.hangUp(shell: shell, terminal: view.process.childfd, grace: 3)
        view.terminate()
        XCTAssertTrue(wait(5) { !isAlive(shell) && !isAlive(program) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testHangUpIgnoresInvalidProcessIDs() {
        // 0 や -1 をそのまま kill に渡すと、テスト自身を含むほかのプロセスに合図が届く
        TerminalProcess.hangUp(shell: 0, terminal: -1)
        TerminalProcess.hangUp(shell: -1, terminal: -1)
    }

    func testCloseOnExec() {
        let fd = open("/dev/null", O_RDONLY)
        defer { close(fd) }
        XCTAssertEqual(fcntl(fd, F_GETFD) & FD_CLOEXEC, 0)
        TerminalProcess.closeOnExec(fd)
        XCTAssertEqual(fcntl(fd, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
    }

    /// ペインを実際に開くとプロンプトで止まり、`claude` と打つと連携用のスクリプト経由で起動し、閉じると終わる。
    func testPaneWaitsAtThePromptAndClosingEndsClaude() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = folder.appendingPathComponent("claude")
        let pidFile = folder.appendingPathComponent("pid")
        try "PROMPT='ready> '\n".write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho \"$1\" > '\(folder.path)/argument'\npwd -P > '\(folder.path)/cwd'\necho $$ > '\(pidFile.path)'\nexec /bin/sleep 60\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        // 本人の zsh の設定は読ませない
        let environment = ProcessInfo.processInfo.environment
        let saved = ["ZDOTDIR": environment["ZDOTDIR"], "SHELL": environment["SHELL"]]
        setenv("ZDOTDIR", folder.path, 1)
        setenv("SHELL", "/bin/zsh", 1)
        let savedPath = UserDefaults.standard.string(forKey: ClaudeExecutable.pathKey)
        UserDefaults.standard.set(fake.path, forKey: ClaudeExecutable.pathKey)
        defer {
            for (key, value) in saved { if let value { setenv(key, value, 1) } else { unsetenv(key) } }
            UserDefaults.standard.set(savedPath, forKey: ClaudeExecutable.pathKey)
            try? FileManager.default.removeItem(at: folder)
        }

        let pane = ClaudeTerminalPane { _, _ in EditorToolResult("") }
        pane.startIfNeeded(workingDirectory: folder)
        func screen() -> String {
            guard let terminal = pane.terminalView?.getTerminal() else { return "" }
            return (0..<terminal.rows).map { terminal.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }.joined(separator: "\n")
        }
        XCTAssertTrue(wait(15) { screen().contains("ready>") })
        // 打つまでは Claude Code を起動しない
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pidFile.path))
        pane.terminalView?.send(txt: "claude\n")
        var claude: pid_t = 0
        XCTAssertTrue(wait(15) {
            claude = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            return claude > 1
        })
        let shell = try XCTUnwrap(pane.terminalView).process.shellPid
        XCTAssertTrue(claude > 1 && isAlive(claude) && isAlive(shell))
        // 文書と連携する引数が付いている
        let argument = try String(contentsOf: folder.appendingPathComponent("argument"), encoding: .utf8)
        XCTAssertEqual(argument, "--allowedTools\n")
        // 指定したフォルダで起動している
        let cwd = try String(contentsOf: folder.appendingPathComponent("cwd"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual((cwd as NSString).lastPathComponent, folder.lastPathComponent)
        pane.stop()
        XCTAssertTrue(wait(5) { !isAlive(shell) && !isAlive(claude) })
    }

    /// claude の場所を探している間にウインドウを閉じても、あとから起動しない。
    func testStopForgetsTheTerminal() {
        _ = NSApplication.shared
        ClaudeTerminalPane.startsProcesses = false
        defer { ClaudeTerminalPane.startsProcesses = true }
        let pane = ClaudeTerminalPane { _, _ in EditorToolResult("") }
        pane.startIfNeeded(workingDirectory: nil)
        XCTAssertNotNil(pane.terminalView)
        pane.stop()
        XCTAssertNil(pane.terminalView)
        XCTAssertFalse(pane.isRunning)
    }

    /// SwiftTerm 1.20 以前は、細工された出力でアプリごと落ちた（GHSA-9jmh-5x69-6m2p、GHSA-45h2-xwcc-qjvw）。
    func testHostileOutputDoesNotCrash() {
        _ = NSApplication.shared
        let view = ClaudeTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.feed(byteArray: ([0x1B, 0x50, 0x24, 0x71, 0xFF, 0x1B, 0x5C] as [UInt8])[...])
        view.feed(text: "\u{1B}Pq#0~~\u{1B}\\")
        view.feed(text: "\u{1B}[2J\u{1B}[H無事")
        XCTAssertEqual(view.getTerminal().getLine(row: 0)?.translateToString(trimRight: true).hasPrefix("無"), true)
    }
}
