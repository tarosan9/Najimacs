import AppKit

/// 「開く」や、新しい文書の「保存」を始めるフォルダ。
enum StartFolder {
    /// 選んだフォルダがあればそれ、なければ前回使ったフォルダ。消えているものは飛ばし、どちらもなければ nil。
    static func resolve(chosen: URL?, last: URL?) -> URL? {
        [chosen, last].compactMap { $0 }.first(where: exists)
    }

    static var current: URL? { resolve(chosen: EditorSettings.startFolder, last: EditorSettings.lastFolder) }

    /// ファイルを開いたり保存したりしたときに、そのフォルダを覚える。
    static func remember(_ file: URL?) {
        guard let file, file.isFileURL else { return }
        EditorSettings.lastFolder = file.deletingLastPathComponent()
    }

    static func exists(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// メニューに出す、ホームを ~ にした場所。
    static func label(_ folder: URL) -> String { (folder.path as NSString).abbreviatingWithTildeInPath }
}

/// 「開く」のパネルを StartFolder から始める。最初に作ったものが NSDocumentController.shared になる。
final class DocumentController: NSDocumentController {
    override func beginOpenPanel(_ openPanel: NSOpenPanel, forTypes inTypes: [String]?,
                                 completionHandler: @escaping (Int) -> Void) {
        if let folder = StartFolder.current { openPanel.directoryURL = folder }
        super.beginOpenPanel(openPanel, forTypes: inTypes, completionHandler: completionHandler)
    }
}
