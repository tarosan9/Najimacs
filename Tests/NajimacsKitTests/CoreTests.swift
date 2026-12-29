import XCTest
@testable import NajimacsKit

final class IncrementalSearchTests: XCTestCase {
    private func search(_ text: String, origin: Int = 0, forward: Bool = true) -> IncrementalSearch {
        IncrementalSearch(text: text as NSString, origin: origin, forward: forward)
    }

    func testExtendingNeedleStaysOnMatch() {
        let s = search("foo fob fox")
        s.setNeedle("f")
        XCTAssertEqual(s.state.match, NSRange(location: 0, length: 1))
        s.setNeedle("fo")
        XCTAssertEqual(s.state.match, NSRange(location: 0, length: 2))
        s.setNeedle("fox")
        XCTAssertEqual(s.state.match, NSRange(location: 8, length: 3))
        XCTAssertEqual(s.cursor, 11)
    }

    func testRepeatFailThenWrap() {
        let s = search("ab ab", origin: 1)
        s.setNeedle("ab")
        XCTAssertEqual(s.state.match?.location, 3)
        s.repeatSearch(forward: true)
        XCTAssertTrue(s.state.failing)
        XCTAssertEqual(s.prompt, "Failing I-search:")
        s.repeatSearch(forward: true)
        XCTAssertFalse(s.state.failing)
        XCTAssertEqual(s.state.match?.location, 0)
        XCTAssertEqual(s.prompt, "Wrapped I-search:")
    }

    func testBackward() {
        let s = search("one two one", origin: 11, forward: false)
        s.setNeedle("o")
        XCTAssertEqual(s.state.match?.location, 8)
        XCTAssertEqual(s.cursor, 8)
        s.setNeedle("on")
        XCTAssertEqual(s.state.match?.location, 8)
        s.repeatSearch(forward: false)
        XCTAssertEqual(s.state.match?.location, 0)
        XCTAssertEqual(s.prompt, "I-search backward:")
    }

    func testUndoStepAndAbort() {
        let s = search("abc abd")
        s.setNeedle("ab")
        s.repeatSearch(forward: true)
        XCTAssertEqual(s.state.match?.location, 4)
        s.undoStep()
        XCTAssertEqual(s.state.match?.location, 0)

        s.setNeedle("abz")
        XCTAssertTrue(s.state.failing)
        XCTAssertEqual(s.abort(), .stillSearching)
        XCTAssertEqual(s.state.needle, "ab")
        XCTAssertEqual(s.abort(), .aborted)
    }

    func testSmartCase() {
        let s = search("Apple apple")
        s.setNeedle("apple")
        XCTAssertEqual(s.state.match?.location, 0)
        let exact = search("apple Apple")
        exact.setNeedle("Apple")
        XCTAssertEqual(exact.state.match?.location, 6)
    }

    func testJapaneseAndRecallLastNeedle() {
        let s = search("吾輩は猫である。名前はまだ無い。")
        s.setNeedle("名前")
        XCTAssertEqual(s.state.match, NSRange(location: 8, length: 2))

        IncrementalSearch.lastNeedle = "猫"
        let again = search("吾輩は猫である")
        again.repeatSearch(forward: true)
        XCTAssertEqual(again.state.needle, "猫")
        XCTAssertEqual(again.state.match?.location, 3)
    }

    func testMatchesForHighlighting() {
        let s = search("aXaXa")
        s.setNeedle("a")
        XCTAssertEqual(s.matches(in: NSRange(location: 1, length: 4)).map(\.location), [2, 4])
    }
}

final class KillRingTests: XCTestCase {
    func testAppendPrependAndRotate() {
        var ring = KillRing()
        ring.kill("a")
        ring.kill("b", mode: .append)
        ring.kill("0", mode: .prepend)
        XCTAssertEqual(ring.current, "0ab")
        ring.kill("new")
        XCTAssertEqual(ring.rotate(), "0ab")
        XCTAssertEqual(ring.rotate(), "new")
    }
}

final class TextCodecTests: XCTestCase {
    private let japanese = "吾輩は猫である。名前はまだ無い。\n"

    func testDetectsJapaneseEncodings() {
        for encoding in [TextEncoding.utf8, .utf8BOM, .utf16LE, .utf16BE, .shiftJIS, .eucJP, .iso2022JP] {
            let data = TextCodec.encode(japanese, format: TextFormat(encoding: encoding))!
            let decoded = TextCodec.decode(data)
            XCTAssertEqual(decoded.format.encoding, encoding, encoding.label)
            XCTAssertEqual(decoded.text, japanese, encoding.label)
        }
    }

    func testLineEndingsRoundTrip() {
        for lineEnding in LineEnding.allCases {
            let format = TextFormat(lineEnding: lineEnding)
            let data = TextCodec.encode("a\nb\nc", format: format)!
            let decoded = TextCodec.decode(data)
            XCTAssertEqual(decoded.text, "a\nb\nc")
            XCTAssertEqual(decoded.format.lineEnding, lineEnding)
        }
    }

    func testUnrepresentableCharacterReturnsNil() {
        XCTAssertNil(TextCodec.encode("😀", format: TextFormat(encoding: .shiftJIS)))
    }

    func testBinaryGarbageStillOpens() {
        XCTAssertFalse(TextCodec.decode(Data([0xFF, 0x00, 0x80, 0x81, 0xFD])).text.isEmpty)
    }
}
