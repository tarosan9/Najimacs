import AppKit
import NajimacsKit

// ターミナルの Claude Code が、編集中の文書とやり取りするために起動するときは、
// ウインドウを出さずに標準入出力とウインドウの間を中継するだけにする
if let socketPath = MCPBridge.socketPath(from: CommandLine.arguments) {
    exit(MCPBridge.run(socketPath: socketPath))
}

LegacyName.migrateDefaults()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
