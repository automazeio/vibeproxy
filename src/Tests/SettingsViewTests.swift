import SwiftUI
import XCTest
@testable import CLIProxyMenuBar

final class SettingsViewTests: XCTestCase {
    // Kept for the whole run: ServerManager.deinit stops the backend, which this layout test must not trigger.
    private static let serverManager = ServerManager()

    @MainActor
    func testCollapsedProvidersScrollAboveFooterInShortWindow() throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: SettingsView(serverManager: Self.serverManager))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 740),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        window.setContentSize(NSSize(width: 480, height: 420))
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.height, 420)

        let form = try XCTUnwrap(scrollView(in: host))
        let document = try XCTUnwrap(form.documentView)
        let deadline = Date().addingTimeInterval(2)
        while document.bounds.height <= form.contentSize.height && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertGreaterThan(document.bounds.height, form.contentSize.height)
        let viewport = host.convert(form.bounds, from: form)
        XCTAssertGreaterThanOrEqual(viewport.minY, host.bounds.minY)
        XCTAssertLessThan(viewport.maxY, host.bounds.maxY)

        XCTAssertTrue(form.hasVerticalScroller)
        document.scroll(NSPoint(x: 0, y: document.bounds.maxY - form.documentVisibleRect.height))
        XCTAssertEqual(form.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)
    }

    @MainActor
    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }
}
