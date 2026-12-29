import Foundation

/// Emacsのisearchの状態遷移。入力1回ごとに状態を積み、DELで1つ前へ戻る。
public final class IncrementalSearch {
    public struct State: Equatable {
        public var needle = ""
        public var match: NSRange?
        public var forward: Bool
        public var failing = false
        public var wrapped = false
    }

    public enum AbortResult { case stillSearching, aborted }

    /// C-s C-s で呼び戻す前回の検索語。
    public static var lastNeedle = ""

    public let origin: Int
    public private(set) var state: State
    private var history: [State] = []
    private let text: NSString

    public init(text: NSString, origin: Int, forward: Bool) {
        self.text = text
        self.origin = origin
        state = State(forward: forward)
    }

    public var cursor: Int {
        guard let match = state.match else { return origin }
        return state.forward ? match.upperBound : match.location
    }

    public var prompt: String {
        var words: [String] = []
        if state.failing { words.append("Failing") }
        if state.wrapped { words.append(isOverwrapped ? "Overwrapped" : "Wrapped") }
        words.append(state.forward ? "I-search:" : "I-search backward:")
        return words.joined(separator: " ")
    }

    private var isOverwrapped: Bool {
        guard state.wrapped, let match = state.match else { return false }
        return state.forward ? match.location >= origin : match.upperBound <= origin
    }

    public func setNeedle(_ needle: String) {
        guard needle != state.needle else { return }
        history.append(state)
        state.needle = needle
        guard !needle.isEmpty else {
            state.match = nil
            state.failing = false
            return
        }
        apply(search(extending: true))
    }

    public func repeatSearch(forward: Bool) {
        history.append(state)
        state.forward = forward
        if state.needle.isEmpty {
            guard !IncrementalSearch.lastNeedle.isEmpty else {
                history.removeLast()
                return
            }
            state.needle = IncrementalSearch.lastNeedle
            apply(search(extending: true))
        } else if state.failing {
            state.wrapped = true
            apply(find(in: NSRange(location: 0, length: text.length)))
        } else {
            apply(search(extending: false))
        }
    }

    /// DEL: 直前の操作を取り消す。戻す先がなければfalse。
    @discardableResult
    public func undoStep() -> Bool {
        guard let previous = history.popLast() else { return false }
        state = previous
        return true
    }

    /// C-g: 失敗中なら一致している所まで戻り、そうでなければ中止する。
    public func abort() -> AbortResult {
        guard state.failing else { return .aborted }
        while state.failing, undoStep() {}
        return .stillSearching
    }

    /// 画面の強調表示用に、rangeと重なる一致をすべて返す。
    public func matches(in range: NSRange) -> [NSRange] {
        guard !state.needle.isEmpty else { return [] }
        var found: [NSRange] = []
        var location = range.location
        let end = min(range.upperBound, text.length)
        while location < end {
            let match = text.range(of: state.needle, options: searchOptions,
                                   range: NSRange(location: location, length: end - location))
            guard match.location != NSNotFound, match.length > 0 else { break }
            found.append(match)
            location = match.upperBound
        }
        return found
    }

    private var searchOptions: NSString.CompareOptions {
        // case-fold-search + search-upper-case: 大文字を含むときだけ区別する
        let hasUppercase = state.needle.contains { $0.isUppercase }
        var options: NSString.CompareOptions = hasUppercase ? [] : .caseInsensitive
        if !state.forward { options.insert(.backwards) }
        return options
    }

    private func search(extending: Bool) -> NSRange? {
        let position = cursor
        if state.forward {
            // 語を伸ばすときは今の一致の先頭から探し直し、同じ場所に留まる
            let start = extending ? (state.match?.location ?? position) : position
            return find(in: NSRange(location: start, length: text.length - start))
        }
        let end = extending
            ? min(text.length, (state.match?.location ?? position) + (state.needle as NSString).length)
            : (state.match?.location ?? position)
        return find(in: NSRange(location: 0, length: end))
    }

    private func find(in range: NSRange) -> NSRange? {
        let match = text.range(of: state.needle, options: searchOptions, range: range)
        return match.location == NSNotFound ? nil : match
    }

    private func apply(_ match: NSRange?) {
        if let match {
            state.match = match
            state.failing = false
        } else {
            state.failing = true
        }
    }
}
