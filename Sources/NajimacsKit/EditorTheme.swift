import AppKit

/// 配色。色は "#RRGGBB" で持ち、そのまま保存できるようにしている。
public struct EditorTheme: Codable, Equatable {
    public var background: String
    public var text: String
    public var caret: String
    public var selection: String
    public var currentLine: String
    public var heading: String
    public var link: String
    public var code: String
    public var quote: String

    public var isDark: Bool {
        guard let color = NSColor(hex: background) else { return false }
        return 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent < 0.5
    }

    static let light = EditorTheme(
        background: "#FFFFFF", text: "#1F2328", caret: "#0969DA", selection: "#B6D7FF", currentLine: "#F2F5F9",
        heading: "#0550AE", link: "#0969DA", code: "#953800", quote: "#6E7781")
    static let dark = EditorTheme(
        background: "#1E1F24", text: "#DFE1E6", caret: "#5CC8FF", selection: "#2F4F7F", currentLine: "#2A2C33",
        heading: "#6CB6FF", link: "#5CC8FF", code: "#F0A868", quote: "#8B919E")
    static let solarizedDark = EditorTheme(
        background: "#002B36", text: "#93A1A1", caret: "#D33682", selection: "#0F4A5A", currentLine: "#073642",
        heading: "#268BD2", link: "#2AA198", code: "#B58900", quote: "#657B83")
    static let midnight = EditorTheme(
        background: "#0D1021", text: "#D6DBF5", caret: "#FF5FA2", selection: "#2C3263", currentLine: "#171B36",
        heading: "#8F8BFF", link: "#4FD6E8", code: "#FFB86B", quote: "#7D84AD")
    static let sepia = EditorTheme(
        background: "#F6EFDF", text: "#433422", caret: "#A5482A", selection: "#E5D3AE", currentLine: "#EEE4CE",
        heading: "#8A4B14", link: "#2F6F73", code: "#9A3B26", quote: "#857259")
}

/// ターミナルを出しているときの、本文とターミナルそれぞれの色合い。
/// 入力先（フォーカスのある側）を少し明るく見せる。
public enum PaneShade: Equatable {
    /// ターミナルを出していない。テーマの色のまま
    case plain
    /// 入力先になっている側
    case focused
    /// 入力先でない側
    case unfocused

    /// 本文とターミナルの色合い。ターミナルを出していなければ本文はテーマの色のまま。
    public static func panes(terminalVisible: Bool, terminalFocused: Bool) -> (editor: PaneShade, terminal: PaneShade) {
        guard terminalVisible else { return (.plain, .plain) }
        return terminalFocused ? (.unfocused, .focused) : (.focused, .unfocused)
    }
}

extension EditorTheme {
    /// 暗いテーマでは入力先を白へ 8% 寄せて明るくする。明るいテーマ（白はそれ以上明るくできない）では、
    /// 入力先でない側を黒へ 5% 寄せて暗くする。どちらも、入力先のほうが明るく見える。
    public func shaded(_ hex: String, _ shade: PaneShade) -> NSColor? {
        guard let color = NSColor(hex: hex) else { return nil }
        switch (shade, isDark) {
        case (.focused, true): return color.blended(withFraction: 0.08, of: .white)
        case (.unfocused, false): return color.blended(withFraction: 0.05, of: .black)
        default: return color
        }
    }
}

public enum ThemeChoice: String, CaseIterable {
    case system, light, dark, solarizedDark, midnight, sepia, custom

    public var label: String {
        switch self {
        case .system: return "システムに合わせる"
        case .light: return "ライト"
        case .dark: return "ダーク"
        case .solarizedDark: return "Solarized Dark"
        case .midnight: return "ミッドナイト"
        case .sepia: return "セピア"
        case .custom: return "カスタム"
        }
    }

    func theme(isSystemDark: Bool, custom: EditorTheme) -> EditorTheme {
        switch self {
        case .system: return isSystemDark ? .dark : .light
        case .light: return .light
        case .dark: return .dark
        case .solarizedDark: return .solarizedDark
        case .midnight: return .midnight
        case .sepia: return .sepia
        case .custom: return custom
        }
    }
}

extension EditorSettings {
    private static let themeChoiceKey = "themeChoice"
    private static let customThemeKey = "customTheme"
    private static let currentLineKey = "highlightsCurrentLine"
    static let themeDidChange = Notification.Name("NajimacsThemeDidChange")

    static var themeChoice: ThemeChoice {
        get {
            UserDefaults.standard.string(forKey: themeChoiceKey).flatMap(ThemeChoice.init) ?? .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: themeChoiceKey)
            NotificationCenter.default.post(name: themeDidChange, object: nil)
        }
    }

    static var customTheme: EditorTheme {
        get {
            UserDefaults.standard.data(forKey: customThemeKey)
                .flatMap { try? JSONDecoder().decode(EditorTheme.self, from: $0) } ?? .light
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: customThemeKey)
        }
    }

    static var highlightsCurrentLine: Bool {
        get { UserDefaults.standard.object(forKey: currentLineKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: currentLineKey)
            NotificationCenter.default.post(name: themeDidChange, object: nil)
        }
    }

    static func theme(for appearance: NSAppearance) -> EditorTheme {
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return themeChoice.theme(isSystemDark: isDark, custom: customTheme)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }

    var hexString: String {
        guard let color = usingColorSpace(.sRGB) else { return "#000000" }
        func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(color.redComponent),
                      channel(color.greenComponent), channel(color.blueComponent))
    }
}
