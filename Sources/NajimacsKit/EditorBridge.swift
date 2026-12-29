import Foundation

// ターミナルの Claude Code から、エディタで編集中の文書（未保存の変更を含む）を読み書きさせる仕組み。
//
//   Claude Code ──(標準入出力)── Najimacs --mcp-bridge ──(Unixドメインソケット)── エディタのウインドウ
//
// ウインドウごとに MCP サーバー（EditorBridgeServer）を立て、Claude Code には Najimacs 自身を
// 「--mcp-bridge <ソケット>」で起動させて中継させる（MCPBridge）。やり取りは1行1件の JSON-RPC。

/// ツールから見たエディタ。メインスレッドで使う。
@MainActor
public protocol EditorBuffer: AnyObject {
    var bufferText: String { get }
    var bufferSelection: NSRange { get }
    var bufferFileURL: URL? { get }
    var bufferDisplayName: String { get }
    var bufferHasUnsavedChanges: Bool { get }
    /// 取り消せる形で置き換える。置き換えられなければ false。
    func bufferReplace(_ range: NSRange, with text: String, selectAfter: Bool) -> Bool
    /// 保存する。失敗したらその理由。
    func bufferSave() -> String?
}

public struct EditorToolResult: Equatable {
    public var text: String
    public var isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

/// Claude Code に渡すツール。
public enum EditorTools {
    /// 1回に返す本文の上限（文字数）。超える分は offset を指定して読んでもらう。
    public static let readLimit = 100_000

    public static var definitions: [[String: Any]] {
        func schema(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
            ["type": "object", "properties": properties, "required": required]
        }
        return [
            ["name": "get_editor_state",
             "description": "Najimacs で編集中の文書の状態を返す。ファイルの場所（未保存の新規文書ならなし）、未保存の変更の有無、行数、カーソルの行と桁、選択範囲（行番号と文字列）。ユーザーが「ここ」「選択したところ」「この文書」と言ったら、まずこれで確かめる。",
             "inputSchema": schema([:])],
            ["name": "read_document",
             "description": "Najimacs で編集中の文書の本文を、行番号付きで返す（「行番号<TAB>本文」の形。行番号とタブは本文ではない）。保存していない変更も含む、エディタに今ある内容。ディスク上のファイルは古いことがあるので、文書を読むときは Read ではなくこれを使う。",
             "inputSchema": schema([
                "offset": ["type": "integer", "description": "読み始める行（1から）。省略すると1行目から"],
                "limit": ["type": "integer", "description": "読む行数。省略すると最後まで"],
             ])],
            ["name": "edit_document",
             "description": "Najimacs で編集中の文書の一部を置き換える。old_string は文書の中にそのままある文字列（行番号は含めない）で、文書の中に1か所だけあること。すべて置き換えるときは replace_all を true にする。変更はエディタにすぐ反映され、ユーザーは取り消せる。",
             "inputSchema": schema([
                "old_string": ["type": "string", "description": "置き換える文字列"],
                "new_string": ["type": "string", "description": "置き換え後の文字列"],
                "replace_all": ["type": "boolean", "description": "見つかったすべてを置き換えるか。省略時は false"],
             ], required: ["old_string", "new_string"])],
            ["name": "insert_text",
             "description": "Najimacs で編集中の文書に文字列を挿入する。position が cursor ならカーソル位置、selection なら選択範囲を置き換え（選択がなければカーソル位置）、start なら先頭、end なら末尾。",
             "inputSchema": schema([
                "text": ["type": "string", "description": "挿入する文字列"],
                "position": ["type": "string", "enum": ["cursor", "selection", "start", "end"],
                             "description": "挿入する場所。省略時は cursor"],
             ], required: ["text"])],
            ["name": "replace_document",
             "description": "Najimacs で編集中の文書の本文全体を置き換える。変わったところだけがエディタで書き換わり、ユーザーは取り消せる。一部だけを直すときは edit_document を使う。",
             "inputSchema": schema([
                "text": ["type": "string", "description": "新しい本文全体"],
             ], required: ["text"])],
            ["name": "save_document",
             "description": "Najimacs で編集中の文書を保存する。ユーザーに保存を頼まれたときだけ使う。新規文書（ファイルがない）は保存できない。",
             "inputSchema": schema([:])],
        ]
    }

    @MainActor
    public static func call(_ name: String, arguments: [String: Any], on buffer: EditorBuffer) -> EditorToolResult {
        switch name {
        case "get_editor_state": return state(of: buffer)
        case "read_document": return read(buffer, offset: arguments["offset"] as? Int, limit: arguments["limit"] as? Int)
        case "edit_document":
            guard let old = arguments["old_string"] as? String, let new = arguments["new_string"] as? String else {
                return EditorToolResult("old_string と new_string を指定してください。", isError: true)
            }
            let replaceAll = arguments["replace_all"] as? Bool ?? false
            switch edit(buffer.bufferText, old: old, new: new, replaceAll: replaceAll) {
            case .failure(let error): return EditorToolResult(error.message, isError: true)
            case .success(let edit):
                return apply(edit.change, to: buffer, summary: edit.count == 1 ? "1か所を置き換えました" : "\(edit.count)か所を置き換えました")
            }
        case "insert_text":
            guard let text = arguments["text"] as? String else {
                return EditorToolResult("text を指定してください。", isError: true)
            }
            let length = (buffer.bufferText as NSString).length
            let selection = buffer.bufferSelection
            let range: NSRange
            switch arguments["position"] as? String ?? "cursor" {
            case "cursor": range = NSRange(location: min(NSMaxRange(selection), length), length: 0)
            case "selection": range = NSMaxRange(selection) <= length ? selection : NSRange(location: length, length: 0)
            case "start": range = NSRange(location: 0, length: 0)
            case "end": range = NSRange(location: length, length: 0)
            case let other: return EditorToolResult("position「\(other)」は使えません。cursor、selection、start、end のどれかです。", isError: true)
            }
            return apply(TextChange(range: range, replacement: text), to: buffer, summary: "挿入しました")
        case "replace_document":
            guard let text = arguments["text"] as? String else {
                return EditorToolResult("text を指定してください。", isError: true)
            }
            guard let change = TextDiff.minimalReplacement(from: buffer.bufferText, to: text) else {
                return EditorToolResult("本文は同じなので、変更しませんでした。")
            }
            return apply(TextChange(range: change.range, replacement: change.replacement), to: buffer, summary: "本文を置き換えました")
        case "save_document":
            guard buffer.bufferFileURL != nil else {
                return EditorToolResult("まだファイルのない新規文書なので保存できません。ユーザーにエディタで保存（⌘S）してもらってください。", isError: true)
            }
            if let error = buffer.bufferSave() { return EditorToolResult("保存できませんでした: \(error)", isError: true) }
            return EditorToolResult("保存しました。")
        default:
            return EditorToolResult("ツール「\(name)」はありません。", isError: true)
        }
    }

    // MARK: 状態と読み込み

    @MainActor
    static func state(of buffer: EditorBuffer) -> EditorToolResult {
        let text = buffer.bufferText as NSString
        let selection = buffer.bufferSelection
        let cursor = position(of: min(NSMaxRange(selection), text.length), in: text)
        var lines = [
            "名前: \(buffer.bufferDisplayName)",
            "ファイル: \(buffer.bufferFileURL?.path ?? "なし（まだ保存していない新規文書）")",
            "未保存の変更: \(buffer.bufferHasUnsavedChanges ? "あり（ディスク上のファイルとは内容が違う）" : "なし")",
            "全体: \(lineCount(text))行、\((buffer.bufferText).count)文字",
            "カーソル: \(cursor.line)行目 \(cursor.column)文字目",
        ]
        if selection.length > 0, NSMaxRange(selection) <= text.length {
            let first = position(of: selection.location, in: text).line
            let last = position(of: max(selection.location, NSMaxRange(selection) - 1), in: text).line
            var selected = text.substring(with: selection)
            if selected.count > readLimit { selected = String(selected.prefix(readLimit)) + "\n（長すぎるため、ここから先は省略しました）" }
            lines.append("選択範囲: \(first)〜\(last)行目（\(selected.count)文字）")
            lines.append("<selection>\n\(selected)\n</selection>")
        } else {
            lines.append("選択範囲: なし")
        }
        return EditorToolResult(lines.joined(separator: "\n"))
    }

    @MainActor
    static func read(_ buffer: EditorBuffer, offset: Int?, limit: Int?) -> EditorToolResult {
        EditorToolResult(numberedLines(buffer.bufferText, offset: offset, limit: limit))
    }

    /// 本文を「行番号<TAB>本文」の形にする。長すぎるときは途中で止め、続きの読み方を添える。
    public static func numberedLines(_ text: String, offset: Int? = nil, limit: Int? = nil) -> String {
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast() }
        if text.isEmpty { return "（文書は空です）" }
        let start = max(1, offset ?? 1)
        guard start <= lines.count else { return "（文書は\(lines.count)行です。\(start)行目はありません）" }
        let end = limit.map { min(lines.count, start + max(1, $0) - 1) } ?? lines.count
        var output = ""
        var used = 0
        for number in start...end {
            let line = "\(String(repeating: " ", count: max(0, 6 - String(number).count)))\(number)\t\(lines[number - 1])\n"
            if used + line.count > readLimit, number > start {
                output += "（長いので、ここで止めました。続きは offset=\(number) で読んでください。全体は\(lines.count)行です）\n"
                return output
            }
            output += line
            used += line.count
        }
        if end < lines.count { output += "（全体は\(lines.count)行です。続きは offset=\(end + 1) で読めます）\n" }
        return output
    }

    static func lineCount(_ text: NSString) -> Int {
        guard text.length > 0 else { return 0 }
        var count = 1
        var index = 0
        while true {
            let found = text.range(of: "\n", options: .literal, range: NSRange(location: index, length: text.length - index))
            guard found.location != NSNotFound else { break }
            if NSMaxRange(found) < text.length { count += 1 }
            index = NSMaxRange(found)
        }
        return count
    }

    /// 位置の行と桁（どちらも1から）。
    public static func position(of location: Int, in text: NSString) -> (line: Int, column: Int) {
        var line = 1
        var lineStart = 0
        let end = min(location, text.length)
        while lineStart < end {
            let found = text.range(of: "\n", options: .literal, range: NSRange(location: lineStart, length: end - lineStart))
            guard found.location != NSNotFound else { break }
            line += 1
            lineStart = NSMaxRange(found)
        }
        let column = (text.substring(with: NSRange(location: lineStart, length: end - lineStart))).count + 1
        return (line, column)
    }

    // MARK: 書き換え

    public struct TextChange: Equatable {
        public var range: NSRange
        public var replacement: String
    }

    public struct EditError: Error, Equatable {
        public var message: String
    }

    /// old を new に置き換えるための変更。見つからない、または複数あって replaceAll でなければ失敗。
    public static func edit(_ text: String, old: String, new: String, replaceAll: Bool)
        -> Result<(change: TextChange, count: Int), EditError> {
        guard !old.isEmpty else { return .failure(EditError(message: "old_string が空です。挿入には insert_text を使ってください。")) }
        guard old != new else { return .failure(EditError(message: "old_string と new_string が同じです。")) }
        let source = text as NSString
        var ranges: [NSRange] = []
        var searchStart = 0
        while searchStart <= source.length {
            let found = source.range(of: old, options: .literal,
                                     range: NSRange(location: searchStart, length: source.length - searchStart))
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            searchStart = NSMaxRange(found)
        }
        if ranges.isEmpty {
            return .failure(EditError(message: "old_string が文書の中に見つかりません。read_document で今の本文を読み直し、行番号を含めずに、文字どおりに指定してください。"))
        }
        if ranges.count == 1 {
            return .success((TextChange(range: ranges[0], replacement: new), 1))
        }
        guard replaceAll else {
            let lines = ranges.prefix(10).map { String(position(of: $0.location, in: source).line) }.joined(separator: "、")
            return .failure(EditError(message: "old_string が\(ranges.count)か所にあります（\(lines)行目）。前後の文字を含めて1か所に決まるようにするか、すべて置き換えるなら replace_all を true にしてください。"))
        }
        let replaced = source.replacingOccurrences(of: old, with: new, options: .literal,
                                                   range: NSRange(location: 0, length: source.length))
        guard let change = TextDiff.minimalReplacement(from: text, to: replaced) else {
            return .failure(EditError(message: "変更はありませんでした。"))
        }
        return .success((TextChange(range: change.range, replacement: change.replacement), ranges.count))
    }

    @MainActor
    static func apply(_ change: TextChange, to buffer: EditorBuffer, summary: String) -> EditorToolResult {
        guard buffer.bufferReplace(change.range, with: change.replacement, selectAfter: false) else {
            return EditorToolResult("エディタが書き換えを受け付けませんでした（日本語の変換中など）。少し待ってからやり直してください。", isError: true)
        }
        let text = buffer.bufferText as NSString
        let first = position(of: change.range.location, in: text).line
        let endLocation = change.range.location + (change.replacement as NSString).length
        let last = position(of: max(change.range.location, endLocation - (endLocation > change.range.location ? 1 : 0)), in: text).line
        let where_ = first == last ? "\(first)行目" : "\(first)〜\(last)行目"
        return EditorToolResult("\(summary)（\(where_)）。ユーザーはエディタで C-/ を押すと取り消せます。保存はしていません。")
    }
}

/// MCP（JSON-RPC 2.0、1行1件）の受け答え。ツールの実行は perform に任せる。
public final class EditorMCPHandler {
    public static let serverVersion = "1.0"
    private let perform: (String, [String: Any]) -> EditorToolResult

    public init(perform: @escaping (String, [String: Any]) -> EditorToolResult) {
        self.perform = perform
    }

    /// 1行の要求に対する応答の1行。通知など、応答のいらないものは nil。
    public func response(to line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(),
                                "error": ["code": -32700, "message": "Parse error"]])
        }
        guard let id = message["id"], !(id is NSNull) else { return nil }
        let method = message["method"] as? String ?? ""
        let params = message["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            result = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": ClaudeTerminalSetup.serverName, "version": Self.serverVersion],
                "instructions": "Najimacs で編集中の文書（未保存の変更を含む）を読み書きするツール。文書を読むときは read_document、書き換えるときは edit_document などを使い、ファイルを直接書き換えない。",
            ]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": EditorTools.definitions]
        case "tools/call":
            guard let name = params["name"] as? String else {
                return Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "name がありません"]])
            }
            let outcome = perform(name, params["arguments"] as? [String: Any] ?? [:])
            result = ["content": [["type": "text", "text": outcome.text]], "isError": outcome.isError]
        default:
            return Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
        return Self.encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// ウインドウごとの MCP サーバー。Unixドメインソケットで中継（MCPBridge）からの接続を受ける。
public final class EditorBridgeServer {
    public let socketPath: String
    private let handler: EditorMCPHandler
    private let queue = DispatchQueue(label: "Najimacs.EditorBridgeServer")
    private var listenSource: DispatchSourceRead?
    private var clientSources: [Int32: DispatchSourceRead] = [:]

    /// perform はメインスレッドで呼ばれる。
    public init(socketPath: String, perform: @escaping @MainActor (String, [String: Any]) -> EditorToolResult) {
        self.socketPath = socketPath
        handler = EditorMCPHandler { name, arguments in
            DispatchQueue.main.sync { MainActor.assumeIsolated { perform(name, arguments) } }
        }
    }

    deinit { stop() }

    public func start() throws {
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        TerminalProcess.closeOnExec(fd)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else {
            close(fd)
            throw POSIXError(.ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(socketPath, 0o600) == 0, listen(fd, 4) == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClient(listening: fd) }
        source.setCancelHandler { close(fd) }
        listenSource = source
        source.resume()
    }

    public func stop() {
        let sources = queue.sync { () -> [DispatchSourceRead] in
            let all = Array(clientSources.values) + [listenSource].compactMap { $0 }
            clientSources = [:]
            listenSource = nil
            return all
        }
        sources.forEach { $0.cancel() }
        unlink(socketPath)
    }

    private func acceptClient(listening fd: Int32) {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        TerminalProcess.closeOnExec(client)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var splitter = LineSplitter()
        let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
        source.setEventHandler { [weak self, weak source] in
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else {
                source?.cancel()
                self?.clientSources.removeValue(forKey: client)
                return
            }
            for line in splitter.append(Data(buffer[0..<count])) {
                guard let self, let response = self.handler.response(to: line) else { continue }
                Self.writeAll(client, response + "\n")
            }
        }
        source.setCancelHandler { close(client) }
        clientSources[client] = source
        source.resume()
    }

    static func writeAll(_ fd: Int32, _ text: String) {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR { continue }
                return
            }
            offset += written
        }
    }
}

/// `Najimacs --mcp-bridge <ソケット>` で起動されたときの中継。標準入出力とソケットをつなぐだけ。
public enum MCPBridge {
    public static let argument = "--mcp-bridge"

    /// コマンドライン引数が中継の起動ならソケットの場所。
    public static func socketPath(from arguments: [String]) -> String? {
        guard arguments.count >= 3, arguments[1] == argument else { return nil }
        return arguments[2]
    }

    /// 中継する。終わったときの終了コードを返す。
    public static func run(socketPath: String) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return 1 }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return 1 }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            FileHandle.standardError.write(Data("Najimacs のウインドウにつながりません（\(socketPath)）。ウインドウを閉じた可能性があります。\n".utf8))
            return 1
        }
        // Claude Code からの要求をウインドウへ。標準入力が閉じたら（Claude Code が終わったら）終わる
        Thread.detachNewThread {
            pump(from: STDIN_FILENO, to: fd)
            exit(0)
        }
        // ウインドウからの応答を Claude Code へ。ウインドウが閉じたら終わる
        pump(from: fd, to: STDOUT_FILENO)
        return 0
    }

    private static func pump(from source: Int32, to destination: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(source, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            var offset = 0
            while offset < count {
                let written = buffer[offset..<count].withUnsafeBufferPointer { write(destination, $0.baseAddress, $0.count) }
                if written < 0 {
                    if errno == EINTR { continue }
                    return
                }
                offset += written
            }
        }
    }
}
