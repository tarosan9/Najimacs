/// SKK の入力の状態遷移。画面にもキーイベントにも依存しないので、独立した入力方式（IM）でもそのまま使える。
///
/// 使う側は、キーを `handle` に渡し、返ってきた `commit` を本文に入れ、`marked` を変換中の文字として見せる。
public final class SKKEngine {
    public enum Key: Equatable {
        /// 印字できる ASCII（空白を含む）。Shift を押していれば大文字。
        case character(Character)
        case enter, backspace, tab
        /// C-g
        case cancel
        /// C-j
        case kakutei
    }

    public enum Mode: String {
        case hiragana = "かな", katakana = "カナ", latin = "英数", wide = "全英"
    }

    public struct Output: Equatable {
        /// false なら、`commit` を入れたあとで、キーを本来の働きに回す。
        public var handled: Bool
        public var commit: String
    }

    public struct Choice: Equatable {
        public let label: String
        public let word: String
    }

    /// ▽ の間に打ったもの。かなはいつもひらがなで持ち、見せるときにカタカナにする。
    private struct Reading {
        var text = ""
        /// 送りがなの最初の子音（「おくR」の r）
        var okuriKey: Character?
        var okuriKana = ""
        /// 「;」を打ち、次の字から送りがなが始まる
        var okuriNext = false

        /// 辞書を引く見出し
        var key: String { text + (okuriKey.map(String.init) ?? "") }
    }

    private struct Selection {
        var reading: Reading
        /// 実際に引けた見出し。「うc」がなく「うt」で引けたときなど、打ったものと違うことがある。
        var key: String
        var words: [String]
        var index = 0
    }

    private enum Phase {
        case direct
        case reading(Reading)
        case selecting(Selection)
    }

    /// 辞書にない言葉を登録しているところ。登録中にさらに登録もできる。
    private struct Registration {
        var reading: Reading
        var previous: Phase
        var text = ""
    }

    /// 1つずつ見せる候補の数。これより後ろは一覧にして、字を打って選ぶ。
    static let inlineCount = 4
    static let labels = ["a", "s", "d", "f", "j", "k", "l"]

    public private(set) var mode: Mode = .hiragana
    private var romaji = RomajiKana()
    private var phase: Phase = .direct
    private var registrations: [Registration] = []
    private var output = ""
    private var completion: (words: [String], index: Int)?

    private let user: SKKUserDictionary
    private let system: () -> [SKKDictionarySource]

    /// `system` は候補を引くたびに呼ぶ。辞書を読み込み終えるまで待たせてもよい。
    public init(user: SKKUserDictionary, mode: Mode = .hiragana, system: @escaping () -> [SKKDictionarySource]) {
        self.user = user
        self.mode = mode
        self.system = system
    }

    // MARK: 見せるもの

    public var isComposing: Bool { !marked.isEmpty }
    public var isRegistering: Bool { !registrations.isEmpty }

    /// 変換中の文字。
    public var marked: String {
        registrations.map { registration in
            let reading = registration.reading
            let okuri = reading.okuriKana.isEmpty ? "" : "*" + reading.okuriKana
            return "【登録 \(reading.text)\(okuri)】\(registration.text)"
        }.joined() + phaseText
    }

    private var phaseText: String {
        switch phase {
        case .direct:
            return romaji.pending
        case .reading(let reading):
            let okuri = reading.okuriKey != nil || reading.okuriNext ? "*" + shown(reading.okuriKana) : ""
            return "▽" + shown(reading.text) + okuri + romaji.pending
        case .selecting(let selection):
            return "▼" + selection.words[selection.index] + shown(selection.reading.okuriKana)
        }
    }

    /// 一覧で選ぶところまで進んでいれば、いま選べる候補。
    public var choices: [Choice] {
        guard case .selecting(let selection) = phase, selection.index >= Self.inlineCount else { return [] }
        return zip(Self.labels, selection.words[selection.index...]).map { Choice(label: $0, word: $1) }
    }

    /// 一覧の後ろに残っている候補の数。
    public var remainingChoices: Int {
        guard case .selecting(let selection) = phase else { return 0 }
        return max(0, selection.words.count - selection.index - Self.labels.count)
    }

    private func shown(_ kana: String) -> String {
        mode == .katakana ? RomajiKana.katakana(kana) : kana
    }

    // MARK: キー

    public func handle(_ key: Key) -> Output {
        if key != .tab { completion = nil }
        output = ""
        let handled: Bool
        switch key {
        case .character(let c): handled = type(c)
        case .enter: handled = enter()
        case .kakutei: handled = kakutei()
        case .backspace: handled = backspace()
        case .cancel: handled = cancel()
        case .tab: handled = complete()
        }
        return Output(handled: handled, commit: output)
    }

    /// 変換中のものを、見えているとおりに確定する。カーソルを動かすときや、ほかの場所へ移るときに使う。
    public func finish() -> String {
        output = ""
        confirm()
        while let registration = registrations.popLast() {
            // 登録はせず、打ったものだけを残す
            let text = registration.text.isEmpty ? shown(registration.reading.text) : registration.text
            emit(text + shown(registration.reading.okuriKana))
        }
        completion = nil
        return output
    }

    private func emit(_ text: String) {
        if registrations.isEmpty {
            output += text
        } else {
            registrations[registrations.count - 1].text += text
        }
    }

    /// 打ちかけのもの、▽、▼ を確定する。
    private func confirm() {
        switch phase {
        case .direct:
            emit(shown(romaji.flush()))
        case .reading(var reading):
            flushRomaji(into: &reading)
            phase = .direct
            emit(shown(reading.text + reading.okuriKana))
        case .selecting(let selection):
            choose(selection, at: selection.index)
        }
    }

    private func choose(_ selection: Selection, at index: Int) {
        let word = selection.words[index]
        user.learn(word, for: selection.key, okuri: selection.reading.okuriKey != nil)
        phase = .direct
        emit(word + shown(selection.reading.okuriKana))
    }

    private func type(_ c: Character) -> Bool {
        if case .selecting(let selection) = phase {
            select(c, selection)
            return true
        }
        switch mode {
        case .latin where !isReading: emit(String(c))
        case .wide where !isReading: emit(RomajiKana.wide(c))
        default:
            if case .reading(let reading) = phase {
                extend(reading, with: c)
            } else {
                typeKana(c)
            }
        }
        return true
    }

    private var isReading: Bool {
        if case .reading = phase { return true }
        return false
    }

    private static func isUppercase(_ c: Character) -> Bool { ("A"..."Z").contains(c) }
    private static func lowercase(_ c: Character) -> Character { Character(c.lowercased()) }

    /// ▽ でも ▼ でもないときの、かなの入力。
    private func typeKana(_ c: Character) {
        // 「zl」（→）のように、打ちかけのローマ字の続きになるならそちらを優先する
        if romaji.pending.isEmpty || !romaji.accepts(c) {
            switch c {
            case "l", "L", "q":
                emit(shown(romaji.flush()))
                mode = c == "l" ? .latin : c == "L" ? .wide : mode == .hiragana ? .katakana : .hiragana
                return
            case ";", "Q":
                emit(shown(romaji.flush()))
                phase = .reading(Reading())
                return
            case " ":
                emit(shown(romaji.flush()) + " ")
                return
            default: break
            }
        }
        if Self.isUppercase(c) {
            let lower = Self.lowercase(c)
            // Shift が1字遅れた「kAnji」も「Kanji」とみなす
            if !romaji.accepts(lower) { emit(shown(romaji.flush())) }
            var reading = Reading()
            reading.text = romaji.feed(lower)
            phase = .reading(reading)
            return
        }
        emit(shown(romaji.feed(c)))
    }

    /// ▽ の続き。
    private func extend(_ original: Reading, with c: Character) {
        var reading = original
        if romaji.pending.isEmpty || !romaji.accepts(c) {
            switch c {
            case " ":
                convert(reading)
                return
            case "q":
                flushRomaji(into: &reading)
                phase = .direct
                let kana = reading.text + reading.okuriKana
                emit(mode == .katakana ? kana : RomajiKana.katakana(kana))
                return
            case "l":
                confirm()
                mode = .latin
                return
            case ";":
                if reading.text.isEmpty, romaji.pending.isEmpty {
                    phase = .direct
                    emit("；")
                } else if reading.okuriKey == nil {
                    flushRomaji(into: &reading)
                    reading.okuriNext = !reading.text.isEmpty
                    phase = .reading(reading)
                }
                return
            default: break
            }
        }

        let lower = Self.lowercase(c)
        let startsOkuri = reading.okuriKey == nil && lower.isLetter
            && (reading.okuriNext || (Self.isUppercase(c) && !reading.text.isEmpty))
        // 見出しの1字めで Shift を離しそびれた「KAnji」は、送りがなとみなさない（text が空なので下へ進む）
        if startsOkuri {
            if !romaji.pending.isEmpty, romaji.accepts(lower) {
                // Shift が1字遅れた「okurI」も「okuRi」とみなす
                reading.okuriKey = romaji.pending.first
            } else {
                reading.text += romaji.flush()
                reading.okuriKey = lower
            }
            reading.okuriNext = false
        }
        let kana = romaji.feed(lower)
        if reading.okuriKey != nil { reading.okuriKana += kana } else { reading.text += kana }
        if reading.okuriKey != nil, romaji.pending.isEmpty, !reading.okuriKana.isEmpty {
            convert(reading)
        } else {
            phase = .reading(reading)
        }
    }

    private func flushRomaji(into reading: inout Reading) {
        let kana = romaji.flush()
        if reading.okuriKey != nil { reading.okuriKana += kana } else { reading.text += kana }
        if reading.okuriKana.isEmpty { reading.okuriKey = nil }
        reading.okuriNext = false
    }

    // MARK: 変換

    private func convert(_ original: Reading) {
        var reading = original
        flushRomaji(into: &reading)
        guard !reading.text.isEmpty else {
            phase = .direct
            return
        }
        for key in Self.lookupKeys(reading) {
            let words = lookUp(key, okuri: reading.okuriKey != nil)
            if !words.isEmpty {
                phase = .selecting(Selection(reading: reading, key: key, words: words))
                return
            }
        }
        register(reading, previous: .reading(reading))
    }

    private func lookUp(_ key: String, okuri: Bool) -> [String] {
        var words = user.candidates(for: key, okuri: okuri)
        for dictionary in system() {
            for word in dictionary.candidates(for: key, okuri: okuri) where !words.contains(word) { words.append(word) }
        }
        return words
    }

    /// 「打ち」は uti でも uchi でも引けるよう、同じ行の別の綴りも試す。
    private static func lookupKeys(_ reading: Reading) -> [String] {
        guard let okuri = reading.okuriKey else { return [reading.text] }
        let others: [Character: Character] = ["c": "t", "j": "z", "z": "j", "f": "h"]
        return [reading.key] + (others[okuri].map { [reading.text + String($0)] } ?? [])
    }

    private func register(_ reading: Reading, previous: Phase) {
        registrations.append(Registration(reading: reading, previous: previous))
        phase = .direct
    }

    /// ▼ の間に字を打ったとき。
    private func select(_ c: Character, _ original: Selection) {
        var selection = original
        let listing = selection.index >= Self.inlineCount
        switch c {
        case " ":
            let next = selection.index + (listing ? Self.labels.count : 1)
            if next < selection.words.count {
                selection.index = next
                phase = .selecting(selection)
            } else {
                register(selection.reading, previous: phase)
            }
        case "x":
            if selection.index == 0 {
                backToReading(selection)
            } else {
                selection.index -= selection.index > Self.inlineCount ? Self.labels.count : 1
                phase = .selecting(selection)
            }
        case "X":
            user.forget(selection.words[selection.index], for: selection.key, okuri: selection.reading.okuriKey != nil)
            backToReading(selection)
        default:
            if listing {
                // 一覧では、打ち損じで確定してしまわないよう、候補の字のほかは無視する
                if let label = Self.labels.firstIndex(of: String(c)), selection.index + label < selection.words.count {
                    choose(selection, at: selection.index + label)
                }
            } else {
                choose(selection, at: selection.index)
                _ = type(c)
            }
        }
    }

    /// ▼ から ▽ に戻る。送りがなは見出しの続きにして、打ち直せるようにする。
    private func backToReading(_ selection: Selection) {
        var reading = Reading()
        reading.text = selection.reading.text + selection.reading.okuriKana
        phase = .reading(reading)
    }

    // MARK: 特別なキー

    private var isIdle: Bool {
        if case .direct = phase { return romaji.pending.isEmpty }
        return false
    }

    /// Return は、変換中なら確定だけをする（Mac の日本語入力と同じ）。
    private func enter() -> Bool {
        if case .direct = phase {
            emit(shown(romaji.flush()))
            guard isRegistering else { return false }
            finishRegistration()
            return true
        }
        confirm()
        return true
    }

    private func kakutei() -> Bool {
        if isIdle, mode == .hiragana || mode == .katakana, isRegistering {
            finishRegistration()
            return true
        }
        confirm()
        if mode == .latin || mode == .wide { mode = .hiragana }
        return true
    }

    private func finishRegistration() {
        guard let registration = registrations.popLast() else { return }
        guard !registration.text.isEmpty else {
            phase = registration.previous
            return
        }
        let reading = registration.reading
        user.learn(registration.text, for: reading.key, okuri: reading.okuriKey != nil)
        emit(registration.text + shown(reading.okuriKana))
    }

    private func cancel() -> Bool {
        switch phase {
        case .selecting(let selection):
            backToReading(selection)
        case .reading:
            romaji.clear()
            phase = .direct
        case .direct:
            if !romaji.pending.isEmpty {
                romaji.clear()
            } else if let registration = registrations.popLast() {
                phase = registration.previous
            } else {
                return false
            }
        }
        return true
    }

    private func backspace() -> Bool {
        switch phase {
        case .selecting(let selection):
            backToReading(selection)
        case .reading(var reading):
            if !romaji.pending.isEmpty {
                romaji.deleteLast()
            } else if !reading.okuriKana.isEmpty {
                reading.okuriKana.removeLast()
            } else if reading.okuriNext {
                reading.okuriNext = false
            } else if reading.text.isEmpty {
                phase = .direct
                return true
            } else {
                reading.text.removeLast()
            }
            if romaji.pending.isEmpty, reading.okuriKana.isEmpty { reading.okuriKey = nil }
            phase = .reading(reading)
        case .direct:
            if !romaji.pending.isEmpty {
                romaji.deleteLast()
            } else if isRegistering {
                let last = registrations.count - 1
                if !registrations[last].text.isEmpty { registrations[last].text.removeLast() }
            } else {
                return false
            }
        }
        return true
    }

    /// ▽ で TAB: 前に使った見出しで補う。続けて押すと次の見出しに替える。
    private func complete() -> Bool {
        guard case .reading(var reading) = phase, reading.okuriKey == nil else { return isComposing }
        if let current = completion {
            completion = (current.words, (current.index + 1) % current.words.count)
        } else {
            flushRomaji(into: &reading)
            phase = .reading(reading)
            let words = user.completions(of: reading.text)
            guard !words.isEmpty else { return true }
            completion = (words, 0)
        }
        if let completion {
            reading.text = completion.words[completion.index]
            phase = .reading(reading)
        }
        return true
    }
}
