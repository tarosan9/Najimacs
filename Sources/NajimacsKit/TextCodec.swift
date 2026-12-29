import Foundation

public enum LineEnding: String, CaseIterable {
    case lf, crlf, cr

    public var characters: String {
        switch self {
        case .lf: return "\n"
        case .crlf: return "\r\n"
        case .cr: return "\r"
        }
    }

    public var label: String { rawValue.uppercased() }
}

public enum TextEncoding: String, CaseIterable {
    case utf8, utf8BOM, utf16LE, utf16BE, shiftJIS, eucJP, iso2022JP, latin1

    public var label: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 (BOM付き)"
        case .utf16LE: return "UTF-16 LE"
        case .utf16BE: return "UTF-16 BE"
        case .shiftJIS: return "Shift_JIS"
        case .eucJP: return "EUC-JP"
        case .iso2022JP: return "ISO-2022-JP"
        case .latin1: return "ISO Latin 1"
        }
    }

    var foundationEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: return .utf8
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        // Windows由来のファイルが多いので機種依存文字を含むCP932として扱う
        case .shiftJIS:
            let cp932 = CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cp932))
        case .eucJP: return .japaneseEUC
        case .iso2022JP: return .iso2022JP
        case .latin1: return .isoLatin1
        }
    }

    var byteOrderMark: [UInt8] {
        switch self {
        case .utf8BOM: return [0xEF, 0xBB, 0xBF]
        case .utf16LE: return [0xFF, 0xFE]
        case .utf16BE: return [0xFE, 0xFF]
        default: return []
        }
    }
}

public struct TextFormat: Equatable {
    public var encoding: TextEncoding = .utf8
    public var lineEnding: LineEnding = .lf

    public init(encoding: TextEncoding = .utf8, lineEnding: LineEnding = .lf) {
        self.encoding = encoding
        self.lineEnding = lineEnding
    }
}

public enum TextCodec {
    /// 文字コードと改行を判定して、改行をLFにそろえた本文を返す。
    public static func decode(_ data: Data) -> (text: String, format: TextFormat) {
        let encoding = detectEncoding(data)
        return decode(data, as: encoding)!
    }

    /// 指定の文字コードで解釈する。解釈できなければnil。
    public static func decode(_ data: Data, as encoding: TextEncoding) -> (text: String, format: TextFormat)? {
        var body = data
        if !encoding.byteOrderMark.isEmpty, data.starts(with: encoding.byteOrderMark) {
            body = data.dropFirst(encoding.byteOrderMark.count)
        }
        guard let raw = String(data: body, encoding: encoding.foundationEncoding) else { return nil }
        let lineEnding = detectLineEnding(raw)
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
        return (text, TextFormat(encoding: encoding, lineEnding: lineEnding))
    }

    /// 指定の形式で書き出す。表現できない文字があればnil。
    public static func encode(_ text: String, format: TextFormat) -> Data? {
        var output = text
        if format.lineEnding != .lf {
            output = text.replacingOccurrences(of: "\n", with: format.lineEnding.characters, options: .literal)
        }
        guard let body = output.data(using: format.encoding.foundationEncoding, allowLossyConversion: false) else {
            return nil
        }
        return Data(format.encoding.byteOrderMark) + body
    }

    static func detectEncoding(_ data: Data) -> TextEncoding {
        if data.starts(with: TextEncoding.utf8BOM.byteOrderMark) { return .utf8BOM }
        if data.starts(with: TextEncoding.utf16LE.byteOrderMark) { return .utf16LE }
        if data.starts(with: TextEncoding.utf16BE.byteOrderMark) { return .utf16BE }

        if data.allSatisfy({ $0 < 0x80 }), containsJISEscape(data) { return .iso2022JP }
        if String(data: data, encoding: .utf8) != nil { return .utf8 }

        let shiftJIS = String(data: data, encoding: TextEncoding.shiftJIS.foundationEncoding)
        let eucJP = String(data: data, encoding: TextEncoding.eucJP.foundationEncoding)
        switch (shiftJIS, eucJP) {
        case let (sjis?, euc?): return japaneseScore(euc) > japaneseScore(sjis) ? .eucJP : .shiftJIS
        case (_?, nil): return .shiftJIS
        case (nil, _?): return .eucJP
        case (nil, nil): return .latin1
        }
    }

    private static func containsJISEscape(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 3 else { return false }
        return (0..<(bytes.count - 2)).contains { i in
            bytes[i] == 0x1B && bytes[i + 1] == 0x24 && (bytes[i + 2] == 0x42 || bytes[i + 2] == 0x40)
        }
    }

    /// 誤判定した本文は半角カナや外字領域に化けるので、かな・漢字の多い解釈を採る。
    private static func japaneseScore(_ text: String) -> Int {
        var score = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: score += 2
            case 0x4E00...0x9FFF: score += 1
            case 0xFF61...0xFF9F, 0xE000...0xF8FF: score -= 2
            default: break
            }
        }
        return score
    }

    private static func detectLineEnding(_ text: String) -> LineEnding {
        var lf = 0, crlf = 0, cr = 0
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x0A {
                if previous == 0x0D {
                    crlf += 1
                    cr -= 1
                } else {
                    lf += 1
                }
            } else if byte == 0x0D {
                cr += 1
            }
            previous = byte
        }
        if crlf > lf && crlf >= cr { return .crlf }
        if cr > lf { return .cr }
        return .lf
    }
}
