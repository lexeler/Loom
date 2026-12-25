#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class AccessibilityRowTests: XCTestCase {
    private static let source = """
    state shown = true
    ScrollView {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if shown { Rect().frame(width: 100, height: 30).id("row") }
                    Rect().frame(width: 100, height: 400).id("other")
                }
            }.frame(width: 100, height: 50).id("inner")
            Rect().frame(width: 100, height: 400)
        }
    }.frame(width: 100, height: 100).id("outer")
    """

    private let window = LoomViewWindow(size: CGSize(width: 100, height: 100))

    private func view(_ source: String = source, trust: LoomTrust = .app) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: trust)
        view.usesAccessibilityRowProxy = { ["row", "late"].contains($0.style.id) }
        window.root.addSubview(view)
        return view
    }

    func testAnActionShowsItsRowInEveryScrollUnlessAPartOfItIsVisible() throws {
        let view = try view(), row = try XCTUnwrap(view.element(id: "row")), other = try XCTUnwrap(view.element(id: "other"))
        let inner = try XCTUnwrap(view.element(id: "inner")), outer = try XCTUnwrap(view.element(id: "outer"))
        func offsets(after action: () -> Bool) -> [CGFloat]? { action() ? [outer.scrollOffset.y, inner.scrollOffset.y] : nil }
        view.scroll(inner, by: 10)
        XCTAssertEqual(offsets { view.prepareAccessibilityRowAction(row) }, [0, 10])
        view.scroll(inner, by: 110)
        view.scroll(outer, by: 140)
        XCTAssertEqual(offsets { view.prepareAccessibilityRowAction(other) }, [140, 120])
        XCTAssertEqual(offsets { view.prepareAccessibilityRowAction(row) }, [0, 0])
        view.isHidden = true
        XCTAssertNil(offsets { view.prepareAccessibilityRowAction(row) })
        view.isHidden = false
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertNil(offsets { view.prepareAccessibilityRowAction(row) })
    }

    func testOnlyARowTheHostIncludesIsBuiltAndOnlyADesignatedOneIsLeftOut() throws {
        let source = "ScrollView { List(spacing: 0) { for i in range(60) key i { Rect().frame(width: 100, height: 30).id(i == 50 ? \"late\" : \"row-\" + i) } } }.frame(width: 100, height: 100)"
        let model = NSObject()
        var policy: (id: String, includes: Bool, model: AnyObject?) = ("late", true, model)
        let view = try view(source)
        XCTAssertNil(view.element(id: "late"))
        XCTAssertNil(view.accessibilityRow)
        view.accessibilityRowProxyPolicy = { policy }
        for (includes, held) in [(false, model as AnyObject?), (true, nil)] {
            (policy.includes, policy.model) = (includes, held)
            XCTAssertNil(view.accessibilityRow)
            XCTAssertNil(view.element(id: "late"))
        }
        (policy.includes, policy.model) = (true, model)
        let built = try XCTUnwrap(view.accessibilityRow), row = try XCTUnwrap(view.element(id: "late")), first = try XCTUnwrap(view.element(id: "row-0"))
        XCTAssertTrue(sequence(first: row, next: \.parent).contains { $0 === built })
        XCTAssertTrue(view.accessibilityRow === row)
        XCTAssertFalse(view.leavesOutAccessibilityRow()(row))
        policy.includes = false
        XCTAssertTrue(view.leavesOutAccessibilityRow()(row))
        XCTAssertFalse(view.leavesOutAccessibilityRow()(first))
        policy.id = "row-0"
        XCTAssertFalse(view.leavesOutAccessibilityRow()(first))
        view.trust = .untrusted
        policy = ("late", false, model)
        XCTAssertFalse(view.leavesOutAccessibilityRow()(row))
        policy.includes = true
        XCTAssertNil(view.accessibilityRow)
    }
}
#endif
