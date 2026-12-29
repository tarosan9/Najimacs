import AppKit

public enum EditorCommand {
    case forwardChar, backwardChar, nextLine, previousLine
    case beginningOfLine, endOfLine, forwardWord, backwardWord
    case beginningOfBuffer, endOfBuffer, scrollUp, scrollDown, recenter
    case setMark, exchangePointAndMark, markWholeBuffer
    case killRegion, copyRegion, killLine, killWord, backwardKillWord, yank, yankPop
    case deleteChar, deleteBackwardChar, undo, quit
    case isearchForward, isearchBackward
    case upcaseWord, downcaseWord, capitalizeWord, transposeChars, openLine, newline
    case findFile, saveBuffer, writeFile, killBuffer, saveBuffersKillEmacs
    case renumberList, indentLinesWithTab, insertLinePrefix
    case terminal, skkMode
    case outlineMode, newDaughter, newAunt, toggleFold, expandAll, collapseAll
    case moveTopicUp, moveTopicDown, moveTopicLeft, moveTopicRight, joinTopic, sortDaughters, selectFamily
}

/// Emacs表記のキー1打。Option = Meta、ESCの後の1打もMeta扱い。
public struct KeyStroke: Equatable {
    public var key: String
    public var ctrl: Bool
    public var meta: Bool

    public init(key: String, ctrl: Bool = false, meta: Bool = false) {
        self.key = key
        self.ctrl = ctrl
        self.meta = meta
    }

    public var name: String { (ctrl ? "C-" : "") + (meta ? "M-" : "") + key }

    public init?(event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.contains(.command) else { return nil }
        ctrl = flags.contains(.control)
        meta = flags.contains(.option)
        if let special = KeyStroke.specialKeys[event.keyCode] {
            key = special
            return
        }
        guard var characters = event.charactersIgnoringModifiers, !characters.isEmpty else { return nil }
        // かな入力のキー配列でも C-s などが効くよう、物理キーから英字を求める
        if (ctrl || meta), !characters.unicodeScalars.allSatisfy(\.isASCII),
           let letter = KeyStroke.letterKeys[event.keyCode] {
            characters = letter
        }
        key = (ctrl || meta) ? characters.lowercased() : characters
    }

    private static let specialKeys: [UInt16: String] = [
        36: "RET", 76: "RET", 48: "TAB", 49: "SPC", 51: "DEL", 53: "ESC",
        123: "left", 124: "right", 125: "down", 126: "up",
    ]

    private static let letterKeys: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
        11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u",
        34: "i", 35: "p", 37: "l", 38: "j", 40: "k", 45: "n", 46: "m",
    ]
}

public enum Keymap {
    public enum Lookup: Equatable {
        case command(EditorCommand)
        case prefix
        case undefined
    }

    static let prefixes: Set<String> = ["C-x", "C-c"]

    static let bindings: [String: EditorCommand] = [
        "C-f": .forwardChar, "right": .forwardChar,
        "C-b": .backwardChar, "left": .backwardChar,
        "C-n": .nextLine, "down": .nextLine,
        "C-p": .previousLine, "up": .previousLine,
        "C-a": .beginningOfLine,
        "C-e": .endOfLine,
        "M-f": .forwardWord,
        "M-b": .backwardWord,
        "M-<": .beginningOfBuffer,
        "M->": .endOfBuffer,
        "C-v": .scrollUp,
        "M-v": .scrollDown,
        "C-l": .recenter,

        "C-SPC": .setMark, "C-@": .setMark, "C-x SPC": .setMark,
        "C-x C-x": .exchangePointAndMark,
        "C-x h": .markWholeBuffer,
        "C-w": .killRegion,
        "M-w": .copyRegion,
        "C-k": .killLine,
        "M-d": .killWord,
        "M-DEL": .backwardKillWord,
        "C-y": .yank,
        "M-y": .yankPop,

        "C-d": .deleteChar,
        "C-h": .deleteBackwardChar,
        "C-/": .undo, "C-_": .undo, "C-x u": .undo,
        "C-g": .quit,

        "C-s": .isearchForward,
        "C-r": .isearchBackward,

        "M-u": .upcaseWord,
        "M-l": .downcaseWord,
        "M-c": .capitalizeWord,
        "C-t": .transposeChars,
        "C-o": .openLine,
        "C-j": .newline,

        "C-x C-f": .findFile,
        "C-x C-s": .saveBuffer,
        "C-x C-w": .writeFile,
        "C-x k": .killBuffer,
        "C-x C-c": .saveBuffersKillEmacs,
        "C-x C-j": .skkMode,

        // C-c と英字はEmacsでユーザー用に空けてある組み合わせ
        "C-c n": .renumberList,
        "C-c TAB": .indentLinesWithTab,
        "C-c i": .insertLinePrefix,
        "C-c t": .terminal,

        // アウトラインモード
        "C-c o": .outlineMode,
        "C-c d": .newDaughter,
        "C-c a": .newAunt,
        "C-c e": .toggleFold,
        "C-c +": .expandAll,
        "C-c -": .collapseAll,
        "C-c up": .moveTopicUp,
        "C-c down": .moveTopicDown,
        "C-c left": .moveTopicLeft,
        "C-c right": .moveTopicRight,
        "C-c j": .joinTopic,
        "C-c s": .sortDaughters,
        "C-c f": .selectFamily,
    ]

    public static func lookup(_ sequence: [String]) -> Lookup {
        let name = sequence.joined(separator: " ")
        if prefixes.contains(name) { return .prefix }
        if let command = bindings[name] { return .command(command) }
        return .undefined
    }
}
