import Foundation

/// 見出し語から候補を引くもの。送りありの見出しは「おくr」のように、送りの最初の子音まで含む。
public protocol SKKDictionarySource {
    func candidates(for key: String, okuri: Bool) -> [String]
}

/// SKK 辞書（SKK-JISYO.L など）。EUC-JP と UTF-8 を読める。
/// 候補の列は引いたときに読み解くので、大きな辞書でも読み込みは見出しの分だけで済む。
public struct SKKDictionary: SKKDictionarySource {
    private var bytes: [UInt8]
    private var okuriAri: [String: Range<Int>] = [:]
    private var okuriNasi: [String: Range<Int>] = [:]

    public var count: Int { okuriAri.count + okuriNasi.count }

    public init(data: Data) {
        bytes = Array(SKKDictionary.decode(data).utf8)
        forEachEntry { key, okuri, range in
            if okuri { okuriAri[key] = range } else { okuriNasi[key] = range }
        }
    }

    public func candidates(for key: String, okuri: Bool) -> [String] {
        guard let range = okuri ? okuriAri[key] : okuriNasi[key] else { return [] }
        return SKKDictionary.parseCandidates(String(decoding: bytes[range], as: UTF8.self))
    }

    /// 見出しと候補の列を、ファイルの順に渡す。
    private func forEachEntry(_ body: (String, Bool, Range<Int>) -> Void) {
        let newline = UInt8(ascii: "\n"), space = UInt8(ascii: " "), semicolon = UInt8(ascii: ";")
        var okuri = false
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: newline) ?? bytes.count
            defer { start = end + 1 }
            guard end > start else { continue }
            if bytes[start] == semicolon {
                let comment = String(decoding: bytes[start..<end], as: UTF8.self)
                if comment.hasPrefix(";; okuri-ari entries") { okuri = true }
                if comment.hasPrefix(";; okuri-nasi entries") { okuri = false }
                continue
            }
            guard let split = bytes[start..<end].firstIndex(of: space), split > start else { continue }
            body(String(decoding: bytes[start..<split], as: UTF8.self), okuri, (split + 1)..<end)
        }
    }

    /// ファイルの順の見出しと候補。利用者辞書の読み込みに使う。
    func entries() -> [(key: String, okuri: Bool, words: [String])] {
        var result: [(key: String, okuri: Bool, words: [String])] = []
        forEachEntry { key, okuri, range in
            result.append((key, okuri, SKKDictionary.parseCandidates(String(decoding: bytes[range], as: UTF8.self))))
        }
        return result
    }

    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .japaneseEUC) { return text }
        // 読めない字のある行だけを捨てる
        return data.split(separator: 0x0A).compactMap { String(data: Data($0), encoding: .japaneseEUC) }
            .joined(separator: "\n")
    }

    /// 「/送/贈;おくりもの/[り/送/]/」を ["送", "贈"] にする。注釈と、送りごとのまとまりは使わない。
    static func parseCandidates(_ text: String) -> [String] {
        var result: [String] = []
        var inBlock = false
        for field in text.split(separator: "/") {
            if field.hasPrefix("[") { inBlock = true; continue }
            if field == "]" { inBlock = false; continue }
            if inBlock { continue }
            let word = field.prefix { $0 != ";" }
            guard !word.isEmpty, let plain = unescape(String(word)), !result.contains(plain) else { continue }
            result.append(plain)
        }
        return result
    }

    /// 「/」や「;」を含む候補は (concat "\057") の形で書いてある。ほかの Lisp の式は使えないので捨てる。
    private static func unescape(_ word: String) -> String? {
        // 「(笑)」のような、ただの括弧はそのまま使う
        guard word.hasPrefix("("), word.hasSuffix(")"),
              word.contains("\"") || word.contains(" ") || word.hasPrefix("(skk-") else { return word }
        guard word.hasPrefix("(concat \""), word.hasSuffix("\")") else { return nil }
        let body = Array(word.dropFirst("(concat \"".count).dropLast(2))
        var result = ""
        var index = 0
        while index < body.count {
            if body[index] == "\\", index + 3 < body.count,
               let code = UInt8(String(body[(index + 1)...(index + 3)]), radix: 8) {
                result.append(Character(Unicode.Scalar(code)))
                index += 4
            } else if body[index] == "\\", index + 1 < body.count {
                result.append(body[index + 1])
                index += 2
            } else {
                result.append(body[index])
                index += 1
            }
        }
        return result
    }

    static func escape(_ word: String) -> String {
        guard word.contains(where: { "/;\n\r".contains($0) }) else { return word }
        var body = ""
        for c in word {
            switch c {
            case "/": body += "\\057"
            case ";": body += "\\073"
            case "\n": body += "\\012"
            case "\r": body += "\\015"
            case "\"", "\\": body += "\\" + String(c)
            default: body.append(c)
            }
        }
        return "(concat \"\(body)\")"
    }
}

/// 使った候補と登録した単語を覚える、利用者の辞書。ふつうの SKK 辞書の形（UTF-8）で保存する。
public final class SKKUserDictionary: SKKDictionarySource {
    private struct Table {
        var words: [String: [String]] = [:]
        /// 最近使った順の見出し
        var order: [String] = []
    }

    private let url: URL?
    private var ari = Table()
    private var nasi = Table()
    /// 保存に失敗したときに呼ぶ。
    public var saveDidFail: ((Error) -> Void)?

    /// url が nil なら、ファイルに保存しない。
    public init(url: URL?) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url) else { return }
        for entry in SKKDictionary(data: data).entries() where !entry.words.isEmpty {
            edit(okuri: entry.okuri) {
                if $0.words.updateValue(entry.words, forKey: entry.key) == nil { $0.order.append(entry.key) }
            }
        }
    }

    public func candidates(for key: String, okuri: Bool) -> [String] {
        (okuri ? ari : nasi).words[key] ?? []
    }

    /// `prefix` で始まる見出しを、最近使った順に返す。
    func completions(of prefix: String) -> [String] {
        nasi.order.filter { $0.hasPrefix(prefix) && $0 != prefix }
    }

    /// 使った候補を先頭に置く。
    public func learn(_ word: String, for key: String, okuri: Bool) {
        // 空白や改行を含む見出しは、辞書の1行として書けない
        guard !word.isEmpty, !key.isEmpty, !key.hasPrefix(";"), !key.contains(where: \.isWhitespace) else { return }
        edit(okuri: okuri) {
            $0.words[key] = [word] + ($0.words[key] ?? []).filter { $0 != word }
            if $0.order.first != key {
                $0.order.removeAll { $0 == key }
                $0.order.insert(key, at: 0)
            }
        }
        save()
    }

    /// 間違えて覚えた候補を消す。
    func forget(_ word: String, for key: String, okuri: Bool) {
        guard candidates(for: key, okuri: okuri).contains(word) else { return }
        edit(okuri: okuri) {
            $0.words[key]?.removeAll { $0 == word }
            if $0.words[key]?.isEmpty == true {
                $0.words[key] = nil
                $0.order.removeAll { $0 == key }
            }
        }
        save()
    }

    private func edit(okuri: Bool, _ change: (inout Table) -> Void) {
        if okuri { change(&ari) } else { change(&nasi) }
    }

    private func save() {
        guard let url else { return }
        func lines(_ table: Table) -> String {
            table.order.map { key in
                "\(key) /" + (table.words[key] ?? []).map { SKKDictionary.escape($0) + "/" }.joined() + "\n"
            }.joined()
        }
        let text = ";; -*- coding: utf-8 -*-\n;; okuri-ari entries.\n" + lines(ari)
            + ";; okuri-nasi entries.\n" + lines(nasi)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
            // 打った言葉が入るので、本人だけが読めるようにする
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            saveDidFail?(error)
        }
    }
}
