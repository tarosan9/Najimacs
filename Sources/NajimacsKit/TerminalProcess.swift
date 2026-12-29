import Darwin
import Foundation

/// ターミナルで起動したシェルと、その中で動いているプログラム（Claude Code など）の後始末。
///
/// SwiftTerm の `terminate()` はシェルに SIGTERM を送るだけで、対話中の zsh はこれを無視する。端末（pty）の
/// 親側も、読み込みを待ったまま閉じられずに残る。そのため、ウインドウを閉じても Claude Code が動き続け、
/// 外部との接続も残っていた。端末を閉じたときと同じ SIGHUP を送り、それでも終わらなければ強制的に終わらせる。
enum TerminalProcess {
    /// 新しく起動するプログラムに、この記述子を引き継がせない。
    /// 引き継ぐと、別のウインドウのターミナルが端末や接続口を握ったままになる。
    static func closeOnExec(_ fd: Int32) {
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    /// シェルと、端末の前面で動いているプログラムを終わらせ、シェルの終了を回収する。
    /// 合図はすぐに送り、終わるのを待つのはメインスレッドの外で行う。
    /// - Parameters:
    ///   - shell: シェルのプロセスID。端末のセッションの先頭でもある
    ///   - terminal: 端末の親側の記述子
    ///   - grace: 強制的に終わらせるまでの秒数
    static func hangUp(shell: pid_t, terminal: Int32, grace: TimeInterval = 2) {
        // 0 や負の値は、kill ではほかのプロセス全体を指すので決して渡さない
        guard shell > 1 else { return }
        let foreground = terminal >= 0 ? tcgetpgrp(terminal) : -1
        signal(group: foreground, session: shell, SIGHUP)
        kill(shell, SIGHUP)
        DispatchQueue.global(qos: .utility).async {
            let deadline = Date().addingTimeInterval(grace)
            let exited = reap(shell, within: grace)
            // シェルが先に終わっても、前面のプログラムには片づけの時間を残す。それでも残っていれば強制的に終わらせる
            while isRunning(group: foreground, session: shell), Date() < deadline { usleep(50_000) }
            signal(group: foreground, session: shell, SIGKILL)
            guard !exited else { return }
            kill(shell, SIGKILL)
            _ = reap(shell, within: 5)
        }
    }

    /// プロセスグループに合図を送る。番号が使い回されて別のものになっていないよう、同じセッションのときだけ送る。
    private static func signal(group: pid_t, session: pid_t, _ number: Int32) {
        guard isRunning(group: group, session: session) else { return }
        killpg(group, number)
    }

    private static func isRunning(group: pid_t, session: pid_t) -> Bool {
        group > 1 && getsid(group) == session
    }

    /// 終了を回収する。すでに回収されていても true。
    private static func reap(_ pid: pid_t, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            var status: Int32 = 0
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid || (result < 0 && errno == ECHILD) { return true }
            guard Date() < deadline else { return false }
            usleep(50_000)
        }
    }
}
