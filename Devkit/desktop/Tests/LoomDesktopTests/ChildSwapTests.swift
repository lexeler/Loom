@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class ChildSwapTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120)

    override func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func open(_ transition: String, modifiers: String = "", old: String = "Rect().fill(.accent)", new: String = "Rect().fill(.card)", beside: String = "") throws -> Screen {
        let source = """
        state page = 0
        ZStack {
            ZStack { \(beside) if page == 0 { \(old).frame(width: 80, height: 40).id("old") } else { \(new).frame(width: 80, height: 40).id("new") } }.contentTransition(\"\(transition)\")\(modifiers).id("host")
        }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func turn(_ screen: Screen, to page: Int, at time: Double) {
        screen.runtime.set("page", .int(page))
        screen.frame(size, scale: 1, time: time)
    }

    private func children(_ screen: Screen) throws -> SwappedChildren {
        try XCTUnwrap((XCTUnwrap(screen.element(withId: "host")).renderObject as? Look)?.children)
    }

    func testTheOldChildrenStayUntilTheSwapEnds() throws {
        let screen = try open("fade"), first = try XCTUnwrap(screen.element(withId: "old"))
        XCTAssertNil(try children(screen).swap)
        turn(screen, to: 1, at: 1)
        let swapped = try children(screen)
        XCTAssertTrue(swapped.old.contains { $0.element === first && $0.isGone })
        XCTAssertNotNil(screen.painter.wake)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertNotNil(swapped.swap)
        screen.frame(size, scale: 1, time: 1.2)
        XCTAssertNil(swapped.swap)
        XCTAssertTrue(swapped.old.isEmpty)
        XCTAssertNil(screen.painter.wake)
    }

    func testAChildThatOnlyAppearsOrChangesDoesNotSwap() throws {
        let screen = try open("pushFromRight", old: "Spacer()")
        let swapped = try children(screen)
        screen.runtime.invalidateAllLayout()
        screen.frame(size, scale: 1, time: 1)
        XCTAssertNil(swapped.swap)
    }

    func testASwapStartsOnlyFromChildrenOfTheFrameBefore() throws {
        let screen = try open("fade")
        turn(screen, to: 1, at: 1)
        turn(screen, to: 0, at: 1.05)
        let swapped = try children(screen)
        XCTAssertEqual(swapped.old.map { $0.element.style.id }, ["new"])
        XCTAssertEqual(try XCTUnwrap(swapped.swap).isRunning(at: 1.22), true)
        XCTAssertEqual(try XCTUnwrap(swapped.swap).isRunning(at: 1.24), false)
    }

    func testAPushedContainerTakesItsWholeViewAlong() throws {
        let pages = ##"ZStack { if on { Rect().fill("#ff3b30").frame(width: 30, height: 20) } else { Rect().fill("#3478f6").frame(width: 40, height: 10) } }.frame(width: 40, height: 20)"##
        for modifiers in ["", ".clip()", ##".background("#c8e6c9").cornerRadius(6).border("#2e7d32", 2)"##, ##".shadow(color: "#000000", radius: 6, x: 0, y: 3, opacity: 0.6)"##, ".opacity(0.5)", ".rotation(20)", ".glass().cornerRadius(8)"] {
            for (name, progress) in [("pushFromLeft", 0.25), ("pushFromRight", 0.75), ("moveInFromTop", 0.25)] {
                let transition = LoomContentTransition.container(name, animation: 0, rightToLeft: false)
                try SwapPicture.assertMoves("\(pages)\(modifiers).contentTransition(\"\(name)\")", transition, by: CGSize(width: 40, height: 20), at: progress)
            }
        }
    }

    func testAPushedPageLeavesFromItsOldPlaceInARowThatGrows() throws {
        for name in ["pushFromLeft", "moveInFromTop"] {
            let page = "ZStack { if on { Rect().fill(\"#ff3b30\") } else { Rect().fill(\"#3478f6\") } }.frame(width: 40, height: 20).contentTransition(\"\(name)\")"
            let row = "HStack(spacing: 0) { \(page) Rect().fill(\"#ffffff00\").frame(width: on ? 50 : 10, height: 10) }"
            try SwapPicture.assertMoves(row, .container(name, animation: 0, rightToLeft: false), by: CGSize(width: 40, height: 20), at: 0.75)
        }
    }

    func testAPushTravelsTheWidthOfThatMoment() throws {
        let transition = LoomContentTransition.container("pushFromRight", animation: 0.4, rightToLeft: false), square = ".frame(width: 20, height: 20)"
        let page = "ZStack(alignment: .leading) { if on { Rect().fill(\"#ff3b30\")\(square) } else { Rect().fill(\"#3478f6\")\(square) } }.frame(width: on ? 80 : 40, height: 20)"
        try SwapPicture.assertMoves("HStack(spacing: 0) { \(page).contentTransition(\"pushFromRight\").animation(\"linear\", duration: 0.4) Spacer() }", transition, by: CGSize(width: 50, height: 20), at: transition.progress(at: 0.1))
    }

    func testAFadedContainerMixesBothPictures() throws {
        for (name, old, new, modifiers) in [
            ("fade", "#3478f6", "#ff3b30", ""), ("fadeWithDefaultTiming", "#3478f680", "#ff3b3080", ##".padding(10).background("#c8e6c9").cornerRadius(10).clip()"##),
            ("fade", "#3478f6", "#ff3b30", ##".opacity(0.5).shadow(color: "#000000", radius: 6, x: 0, y: 3, opacity: 0.6)"##),
        ] {
            let pages = "if on { Rect().fill(\"\(new)\").frame(width: 60, height: 40) } else { Rect().fill(\"\(old)\").frame(width: 40, height: 50) }"
            try SwapPicture.assertMixes("ZStack { Rect().fill(\"#c8e6c9\").frame(width: 80, height: 30); \(pages) }\(modifiers).contentTransition(\"\(name)\")", .container(name, animation: 0, rightToLeft: false))
        }
    }

    func testAnEmptyNameSwapsAtOnce() throws {
        let screen = try open("")
        turn(screen, to: 1, at: 1)
        XCTAssertNil(try children(screen).swap)
        XCTAssertTrue(try children(screen).old.isEmpty)
    }

    func testAnOldFieldIsNotKept() throws {
        let screen = try open("fade", old: "TextField(\"Name\")")
        turn(screen, to: 1, at: 1)
        XCTAssertNotNil(try children(screen).swap)
        XCTAssertTrue(try children(screen).old.isEmpty)
    }

    func testAChildThatStaysIsPushedWithTheOldPageFromItsOldPlace() throws {
        let screen = try open("pushFromRight", beside: "Rect().fill(.red).frame(width: 10, height: 10).id(\"stays\")")
        turn(screen, to: 1, at: 1)
        XCTAssertEqual(try children(screen).old.map(\.isGone), [false, true])
    }

    func testAMovingChildLeavesWithTheOldPageFromItsOldPlace() throws {
        for (stays, turns) in [(".animation(duration: 1)", "page = 1"), ("", "withAnimation(1) { page = 1 }")] {
            for transition in ["pushFromRight", "moveInFromTop", "flip"] {
                let screen = try Screen(document: LoomCompiler.compile("""
                state page = 0
                on turn() { \(turns) }
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        Image("stays").frame(width: 10, height: 10).margin(leading: page == 0 ? 10 : 50)\(stays)
                        if page == 0 { Rect().frame(width: 80, height: 40) }
                    }.frame(width: 100, height: 100).contentTransition("\(transition)").animation(duration: 1)
                }.fillWidth().fillHeight()
                """), title: "", size: size, state: [:])
                var drawn: [CGFloat] = []
                screen.painter.art = { _, canvas, rect in
                    drawn.append(canvas.t.bounds(rect).minX)
                    return true
                }
                screen.frame(size, scale: 1, time: 0)
                _ = screen.runtime.handle("turn", [])
                drawn = []
                screen.frame(size, scale: 1, time: 1)
                XCTAssertEqual(transition == "pushFromRight" ? drawn.last : drawn.first, 10, transition + stays)
                guard transition == "moveInFromTop" else { continue }
                drawn = []
                screen.frame(size, scale: 1, time: 1.5)
                XCTAssertEqual(drawn.first, 10, stays)
            }
        }
    }

    func testAViewOnTheNewPageFliesFromItsMatchOnTheOldPage() throws {
        for transition in ["fade", "pushFromRight", "moveInFromTop"] {
            let screen = try Screen(document: LoomCompiler.compile("""
            state page = 0
            on turn() { page += 1 }
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if page == 0 { VStack { Image("old").frame(width: 10, height: 10).matchedGeometry("dot") } }
                    else { Rect().frame(width: 100, height: 10); if page == 1 { VStack { Image("new").frame(width: 10, height: 10).matchedGeometry("dot").animation("linear", duration: 1) }.margin(leading: 60) } }
                    if page < 2 { Image("stays").frame(width: 10, height: 10).matchedGeometry("side") }
                }.frame(width: 100, height: 40).contentTransition("\(transition)")
                if page == 2 { for name in ["dot", "side"] key name { Image(name).frame(width: 10, height: 10).matchedGeometry(name).animation("linear", duration: 1) } }
            }.fillWidth().fillHeight()
            """), title: "", size: size, state: [:])
            var drawn: [String: CGFloat] = [:]
            screen.painter.art = { name, canvas, rect in
                drawn[name] = canvas.t.bounds(rect).minX
                return true
            }
            func paint(at time: Double) {
                drawn = [:]
                screen.frame(size, scale: 1, time: time)
            }
            paint(at: 0)
            _ = screen.runtime.handle("turn", [])
            paint(at: 1)
            XCTAssertEqual(drawn["old"], 0, transition)
            paint(at: 1.01)
            XCTAssertNotNil(drawn["old"], transition)
            paint(at: 1.17)
            XCTAssertEqual(try XCTUnwrap(drawn["new"]), 10.2, accuracy: 1.5, transition)
            _ = screen.runtime.handle("turn", [])
            paint(at: 1.17)
            paint(at: 1.67)
            XCTAssertEqual(try XCTUnwrap(drawn["dot"]), 5.1, accuracy: 1, transition)
            XCTAssertEqual(try XCTUnwrap(drawn["side"]), 0, accuracy: 1, transition)
        }
    }

    func testAFlippingCardIsDrawnWithDepth() throws {
        guard loom_glass_supported() else { return }
        let screen = try open("flip", old: "Image(\"old\")", new: "Image(\"new\")")
        var deep = false
        screen.painter.art = { _, canvas, _ in
            deep = canvas.frame != nil
            return true
        }
        turn(screen, to: 1, at: 1)
        XCTAssertFalse(deep)
        for step in 1...3 {
            deep = false
            screen.frame(size, scale: 1, time: 1 + Double(step) * 0.05)
            XCTAssertTrue(deep, "\(step)")
        }
    }

    func testAClickReachesTheNewChildDuringTheSwap() throws {
        let screen = try open("pushFromRight")
        turn(screen, to: 1, at: 1)
        let hit = screen.hit(CGPoint(x: 100, y: 60)) { !$0.style.id.isEmpty }
        XCTAssertEqual(hit?.element.style.id, "new")
    }

    func testASwapInACalmFrameStartsFromTheOldPicture() throws {
        func shot(_ transition: String, _ steps: Options.Step...) throws -> Data {
            let source = """
            state page = 0
            on turn() { page = 1 }
            ZStack {
                ZStack { if page == 0 { Rect().fill("#ff0000").frame(width: 80, height: 40) } else { Rect().fill("#0000ff").frame(width: 80, height: 40) } }
                    .contentTransition("\(transition)").animation(duration: 10)
            }
            """
            let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            Desktop.draw = { screen.frame(self.size, scale: $0, time: Desktop.ahead) }
            defer {
                Desktop.draw = nil
                try? FileManager.default.removeItem(at: file)
            }
            var options = try Options(["swap.loom", "--shot", file.path])
            options.steps = steps
            XCTAssertTrue(try Desktop.run(screen, options))
            return try Data(contentsOf: file)
        }
        let turn = Options.Step.handle("turn", []), old = try shot(""), new = try shot("", turn)
        XCTAssertNotEqual(old, new)
        for transition in ["fade", "pushFromRight", "moveInFromTop"] {
            let start = try shot(transition, turn), half = try shot(transition, turn, .wait(5))
            XCTAssertEqual(start, old, transition)
            XCTAssertEqual(Set([start, half, new]).count, 3, transition)
            XCTAssertEqual(try shot(transition, turn, .wait(11)), new, transition)
        }
    }
}
