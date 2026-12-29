import Foundation

// Claude Code（claude コマンド）をターミナルペインで動かすための、UIに依存しない部分。
// ・claude コマンドの場所と、起動するときの環境
// ・編集中の文書を Claude Code から読み書きさせる MCP サーバーへの接続設定と、起動スクリプト

/// 標準出力を受け取った分だけ行に切り分ける。UTF-8の途中で切れても、改行が来るまで待つので壊れない。
public struct LineSplitter {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<newline]
            pending = Data(pending[pending.index(after: newline)...])
            if let text = String(data: line, encoding: .utf8), !text.isEmpty { lines.append(text) }
        }
        return lines
    }

    /// 最後に改行のない行が残っていれば返す。
    public mutating func flush() -> String? {
        defer { pending = Data() }
        guard !pending.isEmpty, let text = String(data: pending, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }
}

/// claude コマンドの場所と、起動するときの環境。
/// Finderから起動したアプリはシェルのPATHを引き継がないので、よくある場所とログインシェルのPATHから探す。
public enum ClaudeExecutable {
    /// 場所を明示したいときに使う設定（defaults write で指定する）。
    static let pathKey = "claudePath"

    public static func candidates(home: String) -> [String] {
        ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
         "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude",
         "\(home)/.bun/bin/claude", "\(home)/.volta/bin/claude"]
    }

    /// 設定、よくある場所、PATHの順に探す。
    public static func locate(configured: String?, home: String, searchPath: String?,
                              isExecutable: (String) -> Bool) -> String? {
        if let configured, !configured.isEmpty {
            return isExecutable(configured) ? configured : nil
        }
        let fromPath = (searchPath ?? "").split(separator: ":").map { "\($0)/claude" }
        return (candidates(home: home) + fromPath).first(where: isExecutable)
    }

    /// ログインシェルのPATH。nvm などで入れた claude を見つけるため。一度だけ調べて覚える。
    static let loginShellPath: String? = {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-c", "printf '%s' \"$PATH\""]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning, Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard let path = String(data: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline).last.map(String.init), !path.isEmpty else { return nil }
        return path
    }()

    /// claude の場所。見つからなければ nil。ログインシェルを起動することがあるので、メインスレッドで呼ばない。
    public static func find() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let configured = UserDefaults.standard.string(forKey: pathKey)
        let isExecutable = { FileManager.default.isExecutableFile(atPath: $0) }
        return locate(configured: configured, home: home, searchPath: nil, isExecutable: isExecutable)
            ?? locate(configured: configured, home: home, searchPath: loginShellPath, isExecutable: isExecutable)
    }

    /// claude を起動するときの環境変数。
    static func environment(executable: String?,
                            inherited: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = inherited
        // Claude Code の中（ターミナルなど）から起動したNajimacsは、そのセッション用の一時的な認証情報などを
        // 引き継いでいる。そのまま渡すと「Invalid API key」になるので、本人のログインで動くよう取り除く
        if inherited["CLAUDECODE"] != nil || inherited["CLAUDE_CODE_SESSION_ID"] != nil {
            for key in inherited.keys where key == "CLAUDECODE" || key.hasPrefix("CLAUDE_") || key.hasPrefix("ANTHROPIC_") {
                environment.removeValue(forKey: key)
            }
        }
        var path = loginShellPath ?? environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if let executable {
            let directory = (executable as NSString).deletingLastPathComponent
            if !path.split(separator: ":").contains(Substring(directory)) { path = directory + ":" + path }
        }
        environment["PATH"] = path
        return environment
    }
}

/// 古い本文を新しい本文にするための、最小の置き換え（前後の共通部分を除いた範囲）。
/// 全体を差し替えるとカーソルやスクロール位置が飛ぶので、変わったところだけを置き換える。
public enum TextDiff {
    public static func minimalReplacement(from old: String, to new: String) -> (range: NSRange, replacement: String)? {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        guard a != b else { return nil }
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        // サロゲートペアの途中で切らない
        func splitsPair(_ units: [UInt16], at index: Int) -> Bool {
            index > 0 && index < units.count && UTF16.isTrailSurrogate(units[index])
        }
        while prefix > 0, splitsPair(a, at: prefix) || splitsPair(b, at: prefix) { prefix -= 1 }
        while suffix > 0, splitsPair(a, at: a.count - suffix) || splitsPair(b, at: b.count - suffix) { suffix -= 1 }
        let range = NSRange(location: prefix, length: a.count - prefix - suffix)
        let replacement = (new as NSString).substring(with: NSRange(location: prefix, length: b.count - prefix - suffix))
        return (range, replacement)
    }
}

/// ターミナルペインで打つ `claude` を、編集中の文書と連携させるための準備。
/// ウインドウごとに一時フォルダを1つ作り、次のものを置く。
/// ・編集中の文書を読み書きする MCP サーバー（エディタ）への接続口（Unixドメインソケット）と接続設定
/// ・Claude への指示（--append-system-prompt に渡す）
/// ・`claude` の代わりに呼ばれるスクリプト（上の2つを付けて本物の claude を起動する）
/// ・zsh の設定（本人の設定を読んでから、上のスクリプトを PATH の先頭に置く）
public struct ClaudeTerminalSetup {
    public static let serverName = "najimacs"
    /// 確認なしで使わせるツール（読むだけのもの）。書き換えは Claude Code が毎回確認する。
    public static let readOnlyTools = ["get_editor_state", "read_document"]
    /// 連携の引数を付けずにそのまま渡す、claude のサブコマンド。
    static let passThroughCommands = ["mcp", "config", "update", "upgrade", "doctor", "install", "setup-token",
                                      "migrate-installer", "plugin", "-v", "--version", "-h", "--help"]

    public var directory: URL
    /// 本物の claude の場所。見つからなければ nil（スクリプトが PATH から探す）。
    public var claudePath: String?
    /// MCP の中継に使う、Najimacs 自身の実行ファイル。
    public var appExecutable: String
    public var shell: String
    public var home: URL

    public init(directory: URL, claudePath: String?, appExecutable: String, shell: String,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = directory
        self.claudePath = claudePath
        self.appExecutable = appExecutable
        self.shell = shell
        self.home = home
    }

    public var socketPath: String { directory.appendingPathComponent("editor.sock").path }
    public var binDirectory: URL { directory.appendingPathComponent("bin") }
    public var zshDirectory: URL { directory.appendingPathComponent("zsh") }
    var configURL: URL { directory.appendingPathComponent("mcp.json") }
    var promptURL: URL { directory.appendingPathComponent("prompt.txt") }
    public var usesZsh: Bool { (shell as NSString).lastPathComponent == "zsh" }

    /// Unixドメインソケットのパスの上限（sun_path は104バイト）。
    public static let socketPathLimit = 103

    /// claude に渡す MCP の設定。Claude Code が Najimacs を「--mcp-bridge」で起動し、標準入出力をソケットへ中継させる。
    public var mcpConfig: String {
        let object: [String: Any] = ["mcpServers": [Self.serverName: [
            "type": "stdio", "command": appExecutable, "args": ["--mcp-bridge", socketPath],
        ]]]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public static func toolName(_ name: String) -> String { "mcp__\(serverName)__\(name)" }

    public var allowedTools: String { Self.readOnlyTools.map(Self.toolName).joined(separator: ",") }

    public var systemPrompt: String {
        let t = Self.toolName
        return [
            "あなたはテキストエディタ「Najimacs」のウインドウの下にあるターミナルで動いています。ユーザーはこのエディタで、プログラムではなくエッセイなどの文章を書いています。書き手の相談相手・編集者として振る舞ってください。",
            "ユーザーが「この文書」「このファイル」「ここ」「選択したところ」と言ったときは、エディタで開いている文書のことです。まず \(t("get_editor_state")) で、ファイルの場所、カーソルの位置、選択範囲を確かめてください。",
            "エディタの文書には、まだ保存していない変更があることがあります。文書の内容は Read ツールやコマンドではなく、必ず \(t("read_document")) で読んでください。",
            "文書を書き換えるときは、Edit や Write ツールでファイルを書き換えず、\(t("edit_document"))（一部の置き換え）、\(t("insert_text"))（カーソル位置や選択範囲への挿入）、\(t("replace_document"))（全体の置き換え）を使ってください。書き換えはエディタにすぐ反映され、ユーザーは C-/ で取り消せます。保存はユーザーに任せ、頼まれたときだけ \(t("save_document")) を使ってください。",
            "本文の書き換えを頼まれたときだけ書き換えてください。意見や案を求められたときは、文書を変えずに返答で示してください。書き手の文体、語り口、主張を尊重し、頼まれていない大幅な書き直しはしないでください。校正や推敲では、どこをなぜ直したかを短く添えてください。",
            "調べものを頼まれたら、出典（ページの題名とURL）を添えてください。文書に取り込む文章では、Markdownの装飾は控えめにしてください。",
        ].joined(separator: "\n")
    }

    /// `claude` の代わりに呼ばれるスクリプト。
    public var wrapperScript: String {
        let q = Self.shellQuoted
        return """
        #!/bin/sh
        # Najimacs のターミナルペイン用。編集中の文書と連携させて Claude Code を起動する。
        real=\(q(claudePath ?? ""))
        if [ -z "$real" ] || [ ! -x "$real" ]; then
          real=""
          set -f; old_ifs=$IFS; IFS=:
          for dir in $PATH; do
            [ "$dir" = \(q(binDirectory.path)) ] && continue
            if [ -x "$dir/claude" ]; then real="$dir/claude"; break; fi
          done
          IFS=$old_ifs; set +f
        fi
        if [ -z "$real" ]; then
          echo "claude コマンドが見つかりません。Claude Code をインストールしてください（https://claude.com/claude-code）。" >&2
          echo "別の場所にある場合は、次を実行して場所を指定できます: defaults write local.najimacs.Najimacs claudePath /path/to/claude" >&2
          exit 127
        fi
        case "${1:-}" in
          \(Self.passThroughCommands.joined(separator: "|"))) exec "$real" "$@" ;;
        esac
        exec "$real" --allowedTools \(q(allowedTools)) --mcp-config \(q(configURL.path)) --append-system-prompt "$(cat \(q(promptURL.path)))" "$@"

        """
    }

    /// zsh の設定。ZDOTDIR をこのフォルダに向けて起動し、本人の設定（~/.zshenv など）を順に読み込む。
    public var zshFiles: [String: String] {
        [
            ".zshenv": """
            # Najimacs のターミナルペイン用。本人の設定を読み込んでから、Claude Code との連携を足す
            NAJIMACS_ZDOTDIR="$ZDOTDIR"
            ZDOTDIR="${NAJIMACS_USER_ZDOTDIR:-$HOME}"
            [[ -r "$ZDOTDIR/.zshenv" ]] && builtin source "$ZDOTDIR/.zshenv"
            NAJIMACS_USER_ZDOTDIR="$ZDOTDIR"
            ZDOTDIR="$NAJIMACS_ZDOTDIR"

            """,
            ".zprofile": """
            ZDOTDIR="$NAJIMACS_USER_ZDOTDIR"
            [[ -r "$ZDOTDIR/.zprofile" ]] && builtin source "$ZDOTDIR/.zprofile"
            ZDOTDIR="$NAJIMACS_ZDOTDIR"

            """,
            ".zshrc": """
            # /etc/zshrc が履歴の置き場をこのフォルダにしていたら、本人のものに戻す
            [[ "$HISTFILE" == "$NAJIMACS_ZDOTDIR"/* ]] && HISTFILE="$NAJIMACS_USER_ZDOTDIR/.zsh_history"
            ZDOTDIR="$NAJIMACS_USER_ZDOTDIR"
            [[ -r "$ZDOTDIR/.zshrc" ]] && builtin source "$ZDOTDIR/.zshrc"
            unset NAJIMACS_ZDOTDIR
            # ここで打つ claude も、編集中の文書と連携させる
            path=("$NAJIMACS_BIN" ${path:#$NAJIMACS_BIN})

            """,
        ]
    }

    /// 一時フォルダに設定とスクリプトを書き出す。フォルダは本人だけが読み書きできるようにする。
    public func write() throws {
        let manager = FileManager.default
        guard socketPath.utf8.count <= Self.socketPathLimit else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        for folder in [directory, binDirectory, zshDirectory] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        try mcpConfig.write(to: configURL, atomically: true, encoding: .utf8)
        try systemPrompt.write(to: promptURL, atomically: true, encoding: .utf8)
        let wrapper = binDirectory.appendingPathComponent("claude")
        try wrapperScript.write(to: wrapper, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: wrapper.path)
        for (name, content) in zshFiles {
            try content.write(to: zshDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    /// ターミナルで起動するもの。本人のログインシェルをプロンプトで待たせ、Claude Code は本人が `claude` と打って起動する。
    /// zsh には設定を差し込む。ほかのシェルでは PATH に入れるだけなので、本人の設定が PATH を変えると、
    /// `claude` が文書と連携しないことがある（"$NAJIMACS_BIN/claude" なら必ず連携する）。
    public func launch(inherited: [String: String]) -> (executable: String, arguments: [String], environment: [String: String]) {
        var environment = ClaudeExecutable.environment(executable: claudePath, inherited: inherited)
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment.removeValue(forKey: "TERM_PROGRAM")
        environment.removeValue(forKey: "TERM_PROGRAM_VERSION")
        // Finderから起動したアプリには LANG がなく、日本語が文字化けする
        if (environment["LANG"] ?? "").isEmpty, (environment["LC_ALL"] ?? "").isEmpty {
            environment["LANG"] = Locale.preferredLanguages.first?.hasPrefix("ja") == true ? "ja_JP.UTF-8" : "en_US.UTF-8"
        }
        environment["NAJIMACS_BIN"] = binDirectory.path
        if usesZsh {
            environment["NAJIMACS_USER_ZDOTDIR"] = inherited["ZDOTDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? home.path
            environment["ZDOTDIR"] = zshDirectory.path
            return (shell, ["-l"], environment)
        }
        environment["PATH"] = binDirectory.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        return (shell, ["-l"], environment)
    }

    /// 本人のログインシェル。
    public static func userShell(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let shell = environment["SHELL"], !shell.isEmpty { return shell }
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if !path.isEmpty { return path }
        }
        return "/bin/zsh"
    }

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
