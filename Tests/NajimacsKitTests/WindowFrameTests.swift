import AppKit
import XCTest
@testable import NajimacsKit

@MainActor
final class WindowFrameTests: XCTestCase {
    private var documents: [Document] = []
    private var savedFrame: String?

    override func setUp() async throws {
        _ = NSApplication.shared
        savedFrame = EditorSettings.windowFrame
    }

    override func tearDown() async throws {
        documents.forEach { $0.close() }
        EditorSettings.windowFrame = savedFrame
    }

    private func openWindow() -> NSWindow {
        let document = Document()
        documents.append(document)
        document.makeWindowControllers()
        let window = document.windowControllers.first!.window!
        window.orderFront(nil)
        return window
    }

    private var visible: NSRect { NSScreen.main!.visibleFrame }

    func testNewWindowReopensWhereTheLastOneWas() {
        let frame = NSRect(x: visible.minX + 120, y: visible.minY + 90, width: 640, height: 480)
        let first = openWindow()
        first.setFrame(frame, display: false)
        documents.removeLast().close()

        let second = openWindow()
        XCTAssertEqual(second.frame, frame)
    }

    func testWithoutSavedFrameTheWindowIsNotAtTheCorner() {
        EditorSettings.windowFrame = nil
        let window = openWindow()
        XCTAssertGreaterThan(window.frame.minX, visible.minX)
        XCTAssertGreaterThan(window.frame.minY, visible.minY)
    }

    func testSecondWindowIsOffsetFromTheFirst() {
        let frame = NSRect(x: visible.minX + 100, y: visible.minY + 100, width: 600, height: 400)
        let first = openWindow()
        first.setFrame(frame, display: false)
        let second = openWindow()
        XCTAssertNotEqual(second.frame.origin, first.frame.origin)
        XCTAssertEqual(second.frame.size, frame.size)
    }

    func testOffscreenFrameIsPulledBackOnScreen() {
        EditorSettings.windowFrame = NSWindow(contentRect: NSRect(x: 50_000, y: 50_000, width: 600, height: 400),
                                              styleMask: [.titled], backing: .buffered, defer: true).frameDescriptor
        let window = openWindow()
        XCTAssertTrue(NSScreen.screens.contains { $0.visibleFrame.contains(window.frame) })
    }
}
