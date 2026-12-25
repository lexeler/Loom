@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SelectorFlushTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120)

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["items": .list((0..<200).map { .record(["id": .int($0)]) })])
        screen.clock.uptime = { 0 }
        draw(screen)
        return screen
    }

    private func draw(_ screen: Screen) { screen.frame(size, scale: 1, time: 0) }

    private func click(_ screen: Screen) {
        let point = CGPoint(x: 100, y: 10)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
    }

    private func marks(_ screen: Screen) -> [String] {
        var shown: [String] = []
        screen.runtime.root.forEachDescendant { if $0.style.id.hasPrefix("mark"), !$0.style.hidden { shown.append($0.style.id) } }
        return shown
    }

    func testTabInTheSameFrameAsAClickMarksOneRow() throws {
        let screen = try open("""
        state items = []
        state active = -1
        VStack(spacing: 0) {
            Rect().frame(height: 20).fillWidth().focusable(false).onTap { active = 7 }
            ScrollView {
                List {
                    for it in items key it.id {
                        HStack {
                            TextField("Name").id("field\\(it.id)").onFocus { if focused { active = it.id } }
                            Text("Editing").id("mark\\(it.id)").hidden(active != it.id)
                        }.frame(height: 30)
                    }
                }
            }.frame(height: 100)
        }
        """)
        click(screen)
        XCTAssertEqual(screen.runtime.value(of: "active"), .int(7))
        screen.key("tab", modifiers: 0)
        draw(screen)
        XCTAssertEqual(screen.runtime.value(of: "active"), .int(0))
        XCTAssertEqual(marks(screen), ["mark0"])
    }
}
