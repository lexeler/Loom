#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class ObservedWindowReleaseTests: XCTestCase {
    private func releasesItsWindow(_ fill: (LoomViewWindow) throws -> AnyObject?, file: StaticString = #filePath, line: UInt = #line) rethrows {
        weak var gone: LoomViewWindow?
        try autoreleasepool {
            let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
            gone = window
            let owner = try fill(window)
            withExtendedLifetime(owner) { XCTAssertNotNil(gone, file: file, line: line) }
        }
        XCTAssertNil(gone, "the window stays in memory", file: file, line: line)
    }

    private func view(_ source: String) throws -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField])
        context.makeNativeControl = { _, _ in nil }
        return LoomView(document: try LoomCompiler.compile(source), context: context, frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
    }

    func testAViewThatReportsItsAreaDoesNotKeepItsWindow() throws {
        try releasesItsWindow { window in
            let view = try view("Rect()"), parent = LoomHostView(frame: window.root.bounds)
            view.onVisibleRectChange = { _ in }
            parent.addSubview(view)
            window.root.addSubview(parent)
            return nil
        }
    }

    func testAViewThatFollowsTheFocusDoesNotKeepItsWindow() throws {
        try releasesItsWindow { window in
            let view = try view("state name = \"\"\nVStack { Text(focusedField); TextField(text: $name).id(\"name\") }")
            window.root.addSubview(view)
            view.updateNow()
            XCTAssertNotNil(view.controlFocus)
            return nil
        }
    }

    func testASearchFieldDoesNotKeepItsWindow() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        try releasesItsWindow { window in
            let field = LoomSearchField(frame: CGRect(x: 0, y: 0, width: 200, height: 30),
                                        style: .init(background: .clear, searchImage: image, clearImage: image, placeholder: "Search", textColor: .clear, placeholderColor: .clear))
            window.root.addSubview(field.makeLoomPresentation(document: try LoomCompiler.compile("Media(\"search.editor\").fillWidth().fillHeight()")))
            window.root.subviews.forEach { ($0 as? LoomView)?.updateNow() }
            XCTAssertTrue(field.window === window)
            return field
        }
    }

    func testAnObserverHearsOnlyItsObject() {
        let name = Notification.Name("ObservedWindowReleaseTests"), first = NSObject(), second = NSObject()
        var heard = 0, any = 0
        let tokens = [NotificationCenter.default.observe(name, of: first) { heard += 1 }, NotificationCenter.default.observe(name, of: nil) { any += 1 }]
        defer { tokens.forEach(NotificationCenter.default.removeObserver) }
        NotificationCenter.default.post(name: name, object: first)
        NotificationCenter.default.post(name: name, object: second)
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(heard, 1)
        XCTAssertEqual(any, 3)
    }
}
#endif
