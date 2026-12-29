import XCTest
@testable import NajimacsKit

/// メモリの中だけの設定。UserDefaults(suiteName:) は、消しても空のファイルが ~/Library/Preferences に残る。
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// 以前の名前（Plainmacs）で保存した設定とアウトラインの状態を引き継ぐこと。
final class LegacyNameTests: XCTestCase {
    func testDefaultsAreCopiedOnce() {
        let defaults = MemoryDefaults()
        defaults.set("sepia", forKey: "themeChoice")
        LegacyName.migrateDefaults(from: ["fontName": "Osaka-Mono", "fontSize": 18, "themeChoice": "custom", "claudeAccess": "research"], to: defaults)
        XCTAssertEqual(defaults.object(forKey: "fontName") as? String, "Osaka-Mono")
        XCTAssertEqual(defaults.object(forKey: "fontSize") as? Int, 18)
        XCTAssertEqual(defaults.object(forKey: "themeChoice") as? String, "sepia")
        XCTAssertNil(defaults.object(forKey: "claudeAccess"))
        // 二度目は写さない（消した設定が戻らない）
        defaults.removeObject(forKey: "fontName")
        LegacyName.migrateDefaults(from: ["fontName": "Osaka-Mono"], to: defaults)
        XCTAssertNil(defaults.object(forKey: "fontName"))
    }

    func testOutlineRecordIsReadFromTheOldAttribute() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("najimacs-test-\(UUID().uuidString).txt")
        try "本文".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        func hasOldAttribute() -> Bool { getxattr(url.path, LegacyName.outlineAttribute, nil, 0, 0, 0) >= 0 }
        func writeOld(_ record: OutlineRecord) throws {
            let data = try JSONEncoder().encode(record)
            XCTAssertEqual(data.withUnsafeBytes { setxattr(url.path, LegacyName.outlineAttribute, $0.baseAddress, data.count, 0, 0) }, 0)
        }
        let old = OutlineRecord(folded: [1, 3], digest: "a")
        try writeOld(old)
        XCTAssertEqual(OutlineRecord.read(from: url), old)
        // 書くと新しい名前に移る
        let new = OutlineRecord(folded: [2], digest: "b")
        OutlineRecord.write(new, to: url)
        XCTAssertEqual(OutlineRecord.read(from: url), new)
        XCTAssertFalse(hasOldAttribute())
        // モードを切って保存したら、以前の印も残さない
        try writeOld(old)
        OutlineRecord.write(nil, to: url)
        XCTAssertNil(OutlineRecord.read(from: url))
    }
}
