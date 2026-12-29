import Foundation

/// 以前の名前（Plainmacs）で保存したものの引き継ぎ。
public enum LegacyName {
    static let defaultsDomain = "local.plainmacs.Plainmacs"
    static let outlineAttribute = "local.plainmacs.outline"
    private static let migratedKey = "migratedFromPlainmacs"

    /// 引き継ぐ設定。システムが書き込んだもの（パネルの大きさなど）は引き継がない。
    static let keys = ["fontName", "fontSize", "wrapsLines", "autoIndent", "editorWindowFrame", "previewLoadsRemoteImages",
                       "writingToolsEnabled", "themeChoice", "customTheme", "highlightsCurrentLine", "claudePath"]

    /// アプリの起動時に main.swift から呼ぶ。AppDelegate から呼ぶと、テストの設定にまで本人の設定が写ってしまう。
    public static func migrateDefaults() {
        migrateDefaults(from: UserDefaults.standard.persistentDomain(forName: defaultsDomain), to: .standard)
    }

    /// 初めて起動したときに一度だけ、以前の設定を写す。すでにある設定は変えず、以前の設定も消さない。
    static func migrateDefaults(from old: [String: Any]?, to defaults: UserDefaults) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = old?[key] { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: migratedKey)
    }
}
