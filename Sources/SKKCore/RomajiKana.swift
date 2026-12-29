/// ローマ字をひらがなにする。打ちかけのローマ字は `pending` に残る。
public struct RomajiKana {
    public private(set) var pending = ""

    public init() {}

    /// 続けて `c` を打つと、かなになるか、かなの途中になるか。
    func accepts(_ c: Character) -> Bool {
        let next = pending + String(c)
        return RomajiKana.table[next] != nil || RomajiKana.prefixes.contains(next)
    }

    /// 1字打つ。できあがったひらがなを返す。表にない字は、そのまま返す。
    mutating func feed(_ c: Character) -> String {
        let next = pending + String(c)
        if let kana = RomajiKana.table[next] {
            pending = ""
            return kana
        }
        if RomajiKana.prefixes.contains(next) {
            pending = next
            return ""
        }
        guard !pending.isEmpty else { return String(c) }
        if pending == "n" {
            pending = ""
            return "ん" + feed(c)
        }
        if pending == String(c), c.isLetter {
            return "っ" // 次の子音は pending に残っている
        }
        // かなにならない打ち損じは捨て、新しい字から始める
        pending = ""
        return feed(c)
    }

    /// 打ちかけを終わらせる。n だけは「ん」になり、ほかは捨てる。
    mutating func flush() -> String {
        defer { pending = "" }
        return pending == "n" ? "ん" : ""
    }

    mutating func clear() { pending = "" }
    mutating func deleteLast() { pending.removeLast() }

    /// ひらがなをカタカナに。
    public static func katakana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            (0x3041...0x3096).contains($0.value) ? Unicode.Scalar($0.value + 0x60)! : $0
        }))
    }

    /// 半角の英数字と記号を全角に。
    static func wide(_ c: Character) -> String {
        guard let value = c.asciiValue else { return String(c) }
        if value == 0x20 { return "\u{3000}" }
        guard (0x21...0x7E).contains(value) else { return String(c) }
        return String(Character(Unicode.Scalar(UInt32(value) + 0xFEE0)!))
    }

    static let table: [String: String] = {
        var table: [String: String] = [
            "nn": "ん", "n'": "ん",
            "-": "ー", ",": "、", ".": "。", "[": "「", "]": "」", "?": "？", "!": "！", ":": "：",
            "z/": "・", "z.": "…", "z,": "‥", "z-": "〜", "z[": "『", "z]": "』",
            "zh": "←", "zj": "↓", "zk": "↑", "zl": "→",
            "xtu": "っ", "xtsu": "っ", "xwa": "ゎ", "xka": "ヵ", "xke": "ヶ",
            "wha": "うぁ", "whi": "うぃ", "whe": "うぇ", "who": "うぉ", "wi": "うぃ", "we": "うぇ",
            "wa": "わ", "wo": "を", "wu": "う",
            "xya": "ゃ", "xyu": "ゅ", "xyo": "ょ",
            "ya": "や", "yu": "ゆ", "yo": "よ", "ye": "いぇ",
            "shi": "し", "chi": "ち", "tsu": "つ", "fu": "ふ", "ji": "じ",
            "tsa": "つぁ", "tsi": "つぃ", "tse": "つぇ", "tso": "つぉ",
            "fa": "ふぁ", "fi": "ふぃ", "fe": "ふぇ", "fo": "ふぉ", "fyu": "ふゅ",
            "va": "ゔぁ", "vi": "ゔぃ", "vu": "ゔ", "ve": "ゔぇ", "vo": "ゔぉ",
            "thi": "てぃ", "thu": "てゅ", "dhi": "でぃ", "dhu": "でゅ", "twu": "とぅ", "dwu": "どぅ",
        ]
        let vowels = ["a", "i", "u", "e", "o"]
        func row(_ consonant: String, _ kana: String) {
            for (vowel, kana) in zip(vowels, kana) { table[consonant + vowel] = String(kana) }
        }
        row("", "あいうえお"); row("x", "ぁぃぅぇぉ")
        row("k", "かきくけこ"); row("g", "がぎぐげご"); row("s", "さしすせそ"); row("z", "ざじずぜぞ")
        row("t", "たちつてと"); row("d", "だぢづでど"); row("n", "なにぬねの"); row("h", "はひふへほ")
        row("b", "ばびぶべぼ"); row("p", "ぱぴぷぺぽ"); row("m", "まみむめも"); row("r", "らりるれろ")
        // 拗音。「sh」「ch」「j」の行はイ段が拗音にならないので、上の表の値を残す
        for (consonant, kana) in ["ky": "き", "gy": "ぎ", "sy": "し", "sh": "し", "zy": "じ", "jy": "じ", "j": "じ",
                                  "ty": "ち", "ch": "ち", "cy": "ち", "dy": "ぢ", "ny": "に", "hy": "ひ",
                                  "by": "び", "py": "ぴ", "my": "み", "ry": "り"] {
            for (vowel, small) in zip(vowels, "ゃぃゅぇょ") where table[consonant + vowel] == nil {
                table[consonant + vowel] = kana + String(small)
            }
        }
        return table
    }()

    static let prefixes: Set<String> = {
        var result: Set<String> = []
        for key in table.keys where key.count > 1 {
            for length in 1..<key.count { result.insert(String(key.prefix(length))) }
        }
        return result
    }()
}
