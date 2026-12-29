import XCTest
@testable import SKKCore

private struct FakeDictionary: SKKDictionarySource {
    var ari: [String: [String]] = [:]
    var nasi: [String: [String]] = [:]
    func candidates(for key: String, okuri: Bool) -> [String] { (okuri ? ari : nasi)[key] ?? [] }
}

final class SKKEngineTests: XCTestCase {
    private var user = SKKUserDictionary(url: nil)
    private var engine: SKKEngine!
    private var text = ""

    override func setUp() {
        text = ""
        user = SKKUserDictionary(url: nil)
        let system = FakeDictionary(
            ari: ["おくr": ["送", "贈"], "かt": ["買", "勝"], "よn": ["読"], "うt": ["打"], "かんj": ["感"], "おもu": ["思"]],
            nasi: ["かんじ": ["漢字", "感じ"], "こう": (1...20).map { "候\($0)" }, "めい": ["名"], "な": ["名"]])
        engine = SKKEngine(user: user) { [system] }
    }

    /// 印字できる字はそのまま。\n は Return、\u{8} は後退、\t は TAB、\u{7} は C-g、\u{A0} は C-j。
    @discardableResult
    private func type(_ keys: String) -> Bool {
        var handled = true
        for c in keys {
            let key: SKKEngine.Key = switch c {
            case "\n": .enter
            case "\u{8}": .backspace
            case "\t": .tab
            case "\u{7}": .cancel
            case "\u{A0}": .kakutei
            default: .character(c)
            }
            let output = engine.handle(key)
            text += output.commit
            handled = output.handled
        }
        return handled
    }

    private func result(_ keys: String) -> String {
        text = ""
        type(keys)
        return text + "|" + engine.marked
    }

    func testKana() {
        XCTAssertEqual(result("kyouhagakkoudeshinbunwoyomu."), "きょうはがっこうでしんぶんをよむ。|")
        XCTAssertEqual(result("konnnitiha"), "こんにちは|")
        XCTAssertEqual(result("kon'ya zlxtu2"), "こんや →っ2|")
        XCTAssertEqual(result("k"), "|k")
        XCTAssertEqual(result("\u{8}"), "|")
        XCTAssertEqual(result("n "), "ん |")
    }

    func testIdleSpecialKeysArePassedOn() {
        XCTAssertFalse(type("\n"))
        XCTAssertFalse(type("\u{8}"))
        XCTAssertFalse(type("\u{7}"))
        XCTAssertFalse(type("\t"))
        // 打ちかけの n は「ん」にしてから改行に回す
        XCTAssertFalse(type("n\n"))
        XCTAssertEqual(text, "ん")
    }

    func testConversion() {
        XCTAssertEqual(result("Kanji"), "|▽かんじ")
        XCTAssertEqual(result(" "), "|▼漢字")
        XCTAssertEqual(result(" "), "|▼感じ")
        XCTAssertEqual(result("x"), "|▼漢字")
        XCTAssertEqual(result("wo"), "漢字を|")
        XCTAssertEqual(result("Kanji \n"), "漢字|")
        XCTAssertTrue(type("Kanji \n"), "確定の Return では改行しない")
        XCTAssertEqual(result("Kanji\n"), "かんじ|")
        XCTAssertEqual(result("Kanji \u{7}"), "|▽かんじ")
        XCTAssertEqual(result("\u{7}"), "|")
    }

    func testOkuri() {
        XCTAssertEqual(result("OkuRu"), "|▼送る")
        XCTAssertEqual(result(" \n"), "贈る|")
        XCTAssertEqual(result("KaTta\n"), "買った|")
        XCTAssertEqual(result("YoNda\n"), "読んだ|")
        XCTAssertEqual(result("OmoU\n"), "思う|")
        XCTAssertEqual(result("UChi\n"), "打ち|", "uchi でも「うt」で引く")
        XCTAssertEqual(result("KanJiru"), "感じる|")
    }

    /// Shift が早すぎたり遅すぎたりしても、同じ結果になる。
    func testForgivesShiftTiming() {
        XCTAssertEqual(result("KAnji \n"), "漢字|")
        XCTAssertEqual(result("kAnji \n"), "漢字|")
        XCTAssertEqual(result("okurU\u{7}\u{7}"), "おく|")
        XCTAssertEqual(result("OkurU\n"), "送る|")
        XCTAssertEqual(result("OKuRu\n").hasSuffix("|"), false, "「お*く」とみなすので登録になる")
    }

    func testStickyShift() {
        XCTAssertEqual(result(";kanji \n"), "漢字|")
        XCTAssertEqual(result(";oku;ru\n"), "送る|")
        XCTAssertEqual(result(";;"), "；|")
        XCTAssertEqual(result(";ka;tta\n"), "買った|")
    }

    func testLearnsLastChoice() {
        XCTAssertEqual(result("Kanji  \n"), "感じ|")
        XCTAssertEqual(result("Kanji \n"), "感じ|")
        XCTAssertEqual(result("OkuRu \n"), "贈る|")
        XCTAssertEqual(result("OkuRu\n"), "贈る|")
    }

    func testChoiceList() {
        type("Kou    ")
        XCTAssertEqual(engine.marked, "▼候4")
        XCTAssertTrue(engine.choices.isEmpty)
        type(" ")
        XCTAssertEqual(engine.choices.map(\.word), (5...11).map { "候\($0)" })
        XCTAssertEqual(engine.choices.map(\.label), ["a", "s", "d", "f", "j", "k", "l"])
        XCTAssertEqual(engine.remainingChoices, 9)
        type(" ")
        XCTAssertEqual(engine.choices.first?.word, "候12")
        type("e")
        XCTAssertEqual(engine.choices.first?.word, "候12", "候補にない字では確定しない")
        type("x")
        XCTAssertEqual(engine.choices.first?.word, "候5")
        XCTAssertEqual(result("d"), "候7|")
        XCTAssertTrue(engine.choices.isEmpty)
        type("Kou     ")
        XCTAssertEqual(engine.choices.count, 7)
        type("xx")
        XCTAssertEqual(engine.marked, "▼候2", "使った候7が先頭に来ている")
    }

    func testRegistration() {
        XCTAssertEqual(result("Naji "), "|【登録 なじ】")
        XCTAssertEqual(result("Na \nji"), "|【登録 なじ】名じ")
        XCTAssertEqual(result("\u{8}"), "|【登録 なじ】名")
        XCTAssertEqual(result("\n"), "名|")
        XCTAssertEqual(result("Naji \n"), "名|", "次からは辞書にある")
        XCTAssertEqual(result("HasiRu"), "|【登録 はし*る】")
        XCTAssertEqual(result("lrun\n"), "runる|")
        XCTAssertEqual(user.candidates(for: "はしr", okuri: true), ["run"])
    }

    func testCancellingRegistrationGoesBack() {
        XCTAssertEqual(result("Naji \u{7}"), "|▽なじ")
        XCTAssertEqual(result("\u{7}"), "|")
        XCTAssertEqual(result("Mei  "), "|【登録 めい】")
        XCTAssertEqual(result("\n"), "|▼名")
        type("\u{7}\u{7}")
        XCTAssertEqual(result("Aa Ii "), "|【登録 ああ】【登録 いい】", "登録の中でさらに登録できる")
        XCTAssertEqual(result("a\n"), "|【登録 ああ】あ")
        XCTAssertEqual(result("\n"), "あ|")
    }

    func testForget() {
        user.learn("間違い", for: "かんじ", okuri: false)
        XCTAssertEqual(result("Kanji "), "|▼間違い")
        XCTAssertEqual(result("X"), "|▽かんじ")
        XCTAssertEqual(result(" "), "|▼漢字")
    }

    func testModes() {
        XCTAssertEqual(result("qkanaqkana"), "カナかな|")
        XCTAssertEqual(result("Kanaq"), "カナ|")
        XCTAssertEqual(result("lHello; q/\u{A0}ka"), "Hello; q/か|")
        XCTAssertEqual(result("LAb 1\u{A0}"), "Ａｂ　１|")
        XCTAssertEqual(result("ka/n/z/"), "か/ん/・|", "「/」では変換を始めず、そのまま入れる")
        XCTAssertEqual(result("Kanji /"), "漢字/|")
        XCTAssertEqual(result("qKanji"), "|▽カンジ")
        XCTAssertEqual(result(" \n"), "漢字|")
    }

    func testBackspaceInReading() {
        XCTAssertEqual(result("Kanj\u{8}"), "|▽かん")
        XCTAssertEqual(result("\u{8}\u{8}"), "|▽")
        XCTAssertEqual(result("\u{8}"), "|")
        XCTAssertEqual(result("OkuR"), "|▽おく*r")
        XCTAssertEqual(result("\u{8}"), "|▽おく")
        XCTAssertEqual(result("Ru\n"), "送る|")
    }

    func testCompletionFromUsedWords() {
        type("Kanji \n")
        type("Kou \n")
        XCTAssertEqual(result("Ka\t"), "|▽かんじ")
        XCTAssertEqual(result("\u{7}K\t"), "|▽こう")
        XCTAssertEqual(result("\t"), "|▽かんじ")
        XCTAssertEqual(result(" \n"), "漢字|")
        XCTAssertEqual(result("Zzz\t\u{7}"), "|", "補えなくても、タブは入らない")
    }

    func testFinishKeepsWhatIsSeen() {
        func finished(_ keys: String) -> String {
            text = ""
            type(keys)
            text += engine.finish()
            XCTAssertFalse(engine.isComposing)
            return text
        }
        XCTAssertEqual(finished("Kanji"), "かんじ")
        XCTAssertEqual(finished("Kanji "), "漢字")
        XCTAssertEqual(finished("OkuR"), "おく")
        XCTAssertEqual(finished("Naji "), "なじ")
        XCTAssertEqual(finished("Naji Na \n"), "名")
        XCTAssertEqual(finished("n"), "ん")
    }

    /// でたらめに打っても落ちず、確定すれば必ず元の状態に戻る。
    func testRandomKeysNeverBreak() {
        let keys = Array("aiueokstnhmyrwgzdbpKSTNAIUEO xXqlLQ/;;  \n\u{8}\u{8}\t\u{7}\u{A0}.-1")
        var random = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let sequence = String((0..<60).map { _ in keys.randomElement(using: &random)! })
            type(sequence)
            _ = engine.finish()
            XCTAssertFalse(engine.isComposing, sequence.debugDescription)
        }
    }
}

final class SKKDictionaryTests: XCTestCase {
    private let source = """
    ;; -*- coding: euc-jp -*-
    ;; okuri-ari entries.
    おくr /送/贈;おくりもの/[り/送/]/
    ;; okuri-nasi entries.
    かんじ /漢字;文字/感じ/漢字/
    すらっしゅ /(concat "\\057")/スラッシュ/
    きょう /(skk-current-date)/今日/
    かお /(笑)/顔/

    """

    func testParsesBothEncodings() throws {
        for encoding in [String.Encoding.utf8, .japaneseEUC] {
            let dictionary = SKKDictionary(data: try XCTUnwrap(source.data(using: encoding)))
            XCTAssertEqual(dictionary.count, 5)
            XCTAssertEqual(dictionary.candidates(for: "おくr", okuri: true), ["送", "贈"])
            XCTAssertEqual(dictionary.candidates(for: "おくr", okuri: false), [])
            XCTAssertEqual(dictionary.candidates(for: "かんじ", okuri: false), ["漢字", "感じ"])
            XCTAssertEqual(dictionary.candidates(for: "すらっしゅ", okuri: false), ["/", "スラッシュ"])
            XCTAssertEqual(dictionary.candidates(for: "きょう", okuri: false), ["今日"])
            XCTAssertEqual(dictionary.candidates(for: "かお", okuri: false), ["(笑)", "顔"])
        }
    }

    func testBrokenLineDoesNotLoseTheRest() {
        var data = "あ /亜/\n".data(using: .japaneseEUC)!
        data.append(contentsOf: [0xA4, 0x0A])
        data.append("い /胃/\n".data(using: .japaneseEUC)!)
        let dictionary = SKKDictionary(data: data)
        XCTAssertEqual(dictionary.candidates(for: "あ", okuri: false), ["亜"])
        XCTAssertEqual(dictionary.candidates(for: "い", okuri: false), ["胃"])
    }

    func testUserDictionaryRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("user.txt")
        let user = SKKUserDictionary(url: url)
        user.learn("漢字", for: "かんじ", okuri: false)
        user.learn("感じ", for: "かんじ", okuri: false)
        user.learn("送", for: "おくr", okuri: true)
        user.learn("a/b;\"c\\", for: "きごう", okuri: false)
        let reread = SKKUserDictionary(url: url)
        XCTAssertEqual(reread.candidates(for: "かんじ", okuri: false), ["感じ", "漢字"])
        XCTAssertEqual(reread.candidates(for: "おくr", okuri: true), ["送"])
        XCTAssertEqual(reread.candidates(for: "きごう", okuri: false), ["a/b;\"c\\"])
        XCTAssertEqual(reread.completions(of: ""), ["きごう", "かんじ"])
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }
}
