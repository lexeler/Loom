import AppKit
import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class JumpGapTests: XCTestCase {
    func testAJumpLeavesNoEmptyPlace() throws {
        let source = """
        ScrollView {
            List(spacing: 8) {
                for i in range(1000) key i {
                    VStack(spacing: 4, alignment: .leading) {
                        Text("Row \\(i)").font(size: 13)
                        if i < 14 { for j in range(8) { Text("Line \\(j)").font(size: 40) } }
                    }.padding(8).fillWidth().background("#c0e0ff")
                }
            }
        }.background("#ff0000")
        """
        let view = LoomView(document: try LoomCompiler.compile(source, trust: .app), frame: NSRect(x: 0, y: 0, width: 300, height: 900), trust: .app)
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll(), "expected a scroll view")
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first, "expected a lazy list")
        var gaps: [Int] = []
        for k in 0..<200 {
            view.scroll(scroll, toOffset: scroll.maxScrollOffset * CGFloat(k * 7919 % 1000) / 1000, animated: false)
            let shown = min(scroll.scrollOffset.y + 900, scroll.contentSize.height)
            let drawn = (list.lazyRows ?? []).compactMap { $0?.layoutChildren.first?.frame.maxY }.max() ?? 0
            if shown - drawn > 10 { gaps.append(Int(shown - drawn)) }
        }
        XCTAssertEqual(gaps, [])
    }
}
