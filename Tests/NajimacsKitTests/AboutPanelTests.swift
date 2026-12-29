import AppKit
import XCTest
@testable import NajimacsKit

@MainActor
final class AboutPanelTests: XCTestCase {
    private func links(_ text: NSAttributedString) -> [String] {
        var result: [String] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let url = value as? URL { result.append(url.absoluteString) }
        }
        return result
    }

    func testLinksAppearOnlyWhenTheyAreSet() throws {
        _ = NSApplication.shared
        XCTAssertEqual(links(AboutPanel.credits(repository: nil, article: nil)), [])
        let text = AboutPanel.credits(repository: URL(string: "https://example.com/r"), article: URL(string: "https://example.com/n"))
        XCTAssertEqual(links(text), ["https://example.com/r/issues", "https://example.com/n"])
        let delegate = AppDelegate()
        let menu = try XCTUnwrap(delegate.makeMainMenu().item(at: 0)?.submenu)
        XCTAssertNotNil(menu.item(withTitle: "Najimacsについて")?.target)
    }
}
