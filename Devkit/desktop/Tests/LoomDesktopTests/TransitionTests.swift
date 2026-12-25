@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class TransitionTests: XCTestCase {
    private struct Drawn: Equatable {
        let name: String
        let alpha: Double
        let rect: CGRect
    }

    private final class Stage {
        let painter: Painter
        let session: LoomLayoutSession
        var size = CGSize(width: 200, height: 200)
        private var drawn: [Drawn] = []
        private(set) var wake: Double?

        init(_ source: String) throws {
            let document = try LoomCompiler.compile(source)
            let palette = try Palette(file: nil, name: "Day"), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: palette, images: images)
            painter = Painter(type: type, images: images, document: document)
            session = LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true)
            session.flushed = { [transitions = painter.transitions] in transitions.flushed($0, animation: $1) }
            painter.follow(session)
            painter.art = { [unowned self] name, canvas, rect in
                drawn.append(Drawn(name: name, alpha: (canvas.alpha * 1000).rounded() / 1000, rect: canvas.t.bounds(rect)))
                return true
            }
        }

        @discardableResult
        func draw(_ time: Double, on: Bool? = nil, animated: Double = 0) -> [Drawn] {
            if animated > 0 { session.runtime.animateNextFlush(animated) }
            if let on { session.runtime.set("on", .bool(on)) }
            let root = session.layout(in: size)
            painter.time = time
            drawn = []
            wake = painter.paint(root, size: size, background: Ink(1, 1, 1))
            return drawn
        }
    }

    private func box(_ modifiers: String, on: Bool = false) throws -> Stage {
        try Stage("state on = \(on)\nZStack(alignment: .topLeading) { if on { Image(\"a\").frame(width: 40, height: 40)\(modifiers) } }.fillWidth().fillHeight()")
    }

    private let fades = ".transition(\"fade/1/linear|fade/1/linear\")"
    private let full = CGRect(x: 0, y: 0, width: 40, height: 40)

    func testAViewFadesInAndOutAndThenAsksForNoFrame() throws {
        let stage = try box(fades)
        stage.draw(0)
        XCTAssertNil(stage.wake)
        stage.draw(1, on: true)
        XCTAssertNotNil(stage.wake)
        XCTAssertEqual(stage.draw(1.5).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(2.1).map(\.alpha), [1])
        XCTAssertNil(stage.wake)
        XCTAssertEqual(stage.draw(3, on: false).map(\.alpha), [1])
        XCTAssertNotNil(stage.wake)
        XCTAssertEqual(stage.draw(3.25), [Drawn(name: "a", alpha: 0.75, rect: full)])
        XCTAssertEqual(stage.draw(4), [])
        XCTAssertNil(stage.wake)
    }

    func testGrowAndShrinkScaleAroundTheMiddle() throws {
        let stage = try box(".transition(\"grow@0.5/1/linear|shrink@0.5/1/linear\")")
        stage.draw(0)
        stage.draw(1, on: true)
        XCTAssertEqual(stage.draw(1.5), [Drawn(name: "a", alpha: 0.5, rect: CGRect(x: 5, y: 5, width: 30, height: 30))])
        XCTAssertEqual(stage.draw(2), [Drawn(name: "a", alpha: 1, rect: full)])
        stage.draw(3, on: false)
        XCTAssertEqual(stage.draw(3.5), [Drawn(name: "a", alpha: 0.5, rect: CGRect(x: 5, y: 5, width: 30, height: 30))])
        XCTAssertEqual(stage.draw(4), [])
        XCTAssertNil(stage.wake)
    }

    func testTheFirstDocumentAndAResizeShowViewsAtOnce() throws {
        let shown = try box(fades, on: true)
        XCTAssertEqual(shown.draw(0).map(\.alpha), [1])
        XCTAssertNil(shown.wake)
        let resized = try box(fades)
        resized.draw(0)
        resized.size = CGSize(width: 300, height: 200)
        XCTAssertEqual(resized.draw(1, on: true).map(\.alpha), [1])
        XCTAssertNil(resized.wake)
    }

    func testAViewRemovedWhileItEntersLeavesFromWhereItIs() throws {
        let stage = try box(fades)
        stage.draw(0)
        stage.draw(1, on: true)
        XCTAssertEqual(stage.draw(1.5, on: false).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(2).map(\.alpha), [0.25])
        XCTAssertEqual(stage.draw(2.5), [])
        XCTAssertNil(stage.wake)
    }

    func testAViewThatReturnsEntersWhileTheOldOneLeaves() throws {
        let stage = try box(fades, on: true)
        stage.draw(0)
        stage.draw(1, on: false)
        XCTAssertEqual(stage.draw(1.5, on: true).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(1.75).map(\.alpha), [0.25, 0.25])
        XCTAssertEqual(stage.draw(2.6).map(\.alpha), [1])
        XCTAssertNil(stage.wake)
    }

    func testALeavingViewKeepsItsPlaceAndOrderOutsideTheLayout() throws {
        let stage = try Stage("""
        state on = true
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Image("a").frame(width: 40, height: 40)
                if on { Image("b").frame(width: 40, height: 40).transition("|fade/1/linear") }
                Image("c").frame(width: 40, height: 40)
            }
        }.fillWidth().fillHeight()
        """)
        let before = stage.draw(0)
        stage.draw(1, on: false)
        let during = stage.draw(1.5)
        XCTAssertEqual(during.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(during.map(\.rect), [before[0].rect, before[1].rect, before[1].rect])
        XCTAssertEqual(stage.draw(2).map(\.name), ["a", "c"])
    }

    func testOnlyTheRootOfARemovedBranchPlaysItsExit() throws {
        let branch = """
        VStack(spacing: 0) {
            Image("a").frame(width: 40, height: 40)
            Image("b").frame(width: 40, height: 40).transition("|fade/1/linear")
        }
        """
        for (exit, names) in [(".transition(\"|fade/1/linear\")", ["a", "b"]), ("", [])] {
            let stage = try Stage("state on = true\nZStack { if on { \(branch)\(exit) } }.fillWidth().fillHeight()")
            stage.draw(0)
            stage.draw(1, on: false)
            XCTAssertEqual(stage.draw(1.5).map(\.name), names, exit)
        }
    }

    func testReduceMotionPlaysTransitionsAsTheMacDoes() throws {
        let stage = try box(fades)
        stage.painter.reducesMotion = true
        stage.draw(0)
        stage.draw(1, on: true)
        XCTAssertEqual(stage.draw(1.5).map(\.alpha), [0.5])
    }

    private typealias Moment = (transition: String, after: Double, alpha: Double, scale: Double, x: Double, y: Double)

    private func check(_ drawn: [Drawn], _ moment: Moment, line: UInt = #line) {
        guard drawn.count == 1, let view = drawn.first else { return XCTFail("\(moment.transition): \(drawn)", line: line) }
        let size = 40 * moment.scale, x = moment.x + 20 - size / 2, y = moment.y + 20 - size / 2
        for (shown, expected) in [(view.alpha, moment.alpha), (Double(view.rect.minX), x), (Double(view.rect.minY), y), (Double(view.rect.width), size), (Double(view.rect.height), size)] {
            XCTAssertEqual(shown, expected, accuracy: 0.002, "\(moment.transition): \(view)", line: line)
        }
    }

    func testEveryKindEntersOnItsOwnCurve() throws {
        let moments: [Moment] = [
            ("springGrow/1", 0.5, 0.5, 1.02177, 0, 0),
            ("bounce", 0.1, 0.6846, 0.1 + 0.9 * 1.061044, 0, 0),
            ("softGrow/1", 0.1, 0.6846, 0.30901, 0, 0),
            ("pop", 0.1, 0.5, 0.6 + 0.4 * 0.305946, 0, 0),
            ("pop", 0.5, 1, 1.01591, 0, 0),
            ("fade/1/spring", 0.25, 0.665, 1, 0, 0),
            ("slide", 0.125, 0.5, 1, 0, 12 * 0.315357),
            ("slideLeading", 0.1, 0.6846, 1, -40 * 0.315357, 0),
            ("slideLeft/1/linear", 0.25, 1, 1, -30, 0),
            ("slideRight/1/linear", 0.25, 1, 1, 30, 0),
            ("slideTop@100/1/spring", 0.25, 1, 1, 0, -100 * 0.334985),
            ("slideBottomFade@100/1/linear", 0.25, 0.25, 1, 0, 75),
            ("slideLeftFade/1/spring", 0.5, 0.6846, 1, -40 * 0.057962, 0),
            ("fade/1/linear+x10+y-20", 0.25, 0.25, 1, 7.5, -15),
            ("slideLeft/1/linear+x10", 0.5, 1, 1, -15, 0),
        ]
        for moment in moments {
            let stage = try box(".transition(\"\(moment.transition)|\")")
            stage.draw(0)
            stage.draw(1, on: true)
            XCTAssertNotNil(stage.wake, moment.transition)
            check(stage.draw(1 + moment.after), moment)
            XCTAssertEqual(stage.draw(2.1), [Drawn(name: "a", alpha: 1, rect: full)], moment.transition)
            XCTAssertNil(stage.wake, moment.transition)
        }
    }

    func testEveryKindLeavesOnItsOwnCurve() throws {
        let moments: [Moment] = [
            ("springShrink/1", 0.5, 0.5, 1 - 0.8 * 1.027215, 0, 0),
            ("softShrink/1", 0.1, 0.3154, 1 - 0.9 * 0.23223, 0, 0),
            ("fade/1/spring", 0.25, 0.335, 1, 0, 0),
            ("slideRight/1/linear", 0.25, 1, 1, 10, 0),
            ("slideTop@100/1/spring", 0.25, 1, 1, 0, -66.50153),
            ("slideBottomFade@100/1/linear", 0.25, 0.75, 1, 0, 25),
            ("shrink@0.5/1/linear+x20", 0.5, 0.5, 0.75, 10, 0),
        ]
        for moment in moments {
            let stage = try box(".transition(\"|\(moment.transition)\")", on: true)
            stage.draw(0)
            XCTAssertEqual(stage.draw(1, on: false), [Drawn(name: "a", alpha: 1, rect: full)], moment.transition)
            check(stage.draw(1 + moment.after), moment)
            XCTAssertEqual(stage.draw(2), [], moment.transition)
            XCTAssertNil(stage.wake, moment.transition)
        }
    }

    func testALeadingSlideComesFromTheRightInARightToLeftView() throws {
        let stage = try box(".transition(.slideLeading)")
        stage.session.engine.rightToLeft = true
        stage.draw(0)
        stage.draw(1, on: true)
        check(stage.draw(1.1), ("slideLeading", 0.1, 0.6846, 1, 160 + 40 * 0.315357, 0))
        XCTAssertEqual(stage.draw(1.3).map(\.rect.minX), [160])
    }

    func testAViewRemovedWhileItMovesLeavesFromItsScaleAndPlace() throws {
        let stage = try box(".transition(\"grow@0.5/1/linear+x20|shrink@0.25/1/linear+y40\")")
        stage.draw(0)
        stage.draw(1, on: true)
        check(stage.draw(1.5, on: false), ("removed", 0, 0.5, 0.75, 10, 0))
        check(stage.draw(1.75), ("leaving", 0.25, 0.375, 0.625, 5, 10))
        check(stage.draw(2.25), ("leaving", 0.75, 0.125, 0.375, 0, 30))
        XCTAssertEqual(stage.draw(2.5), [])
        XCTAssertNil(stage.wake)
    }

    func testAnExitEndsBeforeTheEntranceItInterrupts() throws {
        let stage = try box(".transition(\"pop|slideRight/0.2/linear\")")
        stage.draw(0)
        stage.draw(1, on: true)
        stage.draw(1.1, on: false)
        XCTAssertEqual(stage.draw(1.2).count, 1)
        XCTAssertEqual(stage.draw(1.31), [])
        XCTAssertNil(stage.wake)
    }

    func testAViewWithOnlyOneSidePlaysTheOtherInAnAnimatedUpdate() throws {
        let stage = try box(".transition(\"|slideLeft/1/linear\")")
        stage.draw(0)
        stage.draw(1, on: true, animated: 1)
        check(stage.draw(1.5), ("enters", 0.5, 0.6846, 1, 0, 0))
        let popped = try box(".transition(.pop)", on: true)
        popped.draw(0)
        popped.draw(1, on: false, animated: 1)
        check(popped.draw(1.25), ("leaves", 0.25, 0.75, 1, 0, 0))
        XCTAssertEqual(popped.draw(2), [])
    }

    func testABlurredOrSunkenSideAppearsAndGoesAtOnce() throws {
        for transition in ["bounce+blur6|shrink+blur6", "slideLeft+below|slideLeft+below", "none"] {
            let stage = try box(".transition(\"\(transition)\")")
            stage.draw(0)
            XCTAssertEqual(stage.draw(1, on: true, animated: 1), [Drawn(name: "a", alpha: 1, rect: full)], transition)
            XCTAssertNil(stage.wake, transition)
            XCTAssertEqual(stage.draw(2, on: false, animated: 1), [], transition)
            XCTAssertNil(stage.wake, transition)
        }
    }

    func testExtremeSidesStillEnd() throws {
        for side in ["slideLeft@inf", "slideTopFade@nan", "slideRight@-5", "fade+x1e300+y-1e300", "grow@1e300", "springGrow@-1e300", "softShrink@1e300", "bounce/0", "slideLeft/-1/spring"] {
            let stage = try box(".transition(\"\(side)|\(side)\")")
            stage.draw(0)
            for step in 0..<4 { stage.draw(1 + Double(step) / 10, on: true) }
            XCTAssertEqual(stage.draw(3), [Drawn(name: "a", alpha: 1, rect: full)], side)
            XCTAssertNil(stage.wake, side)
            for step in 0..<4 { stage.draw(4 + Double(step) / 10, on: false) }
            XCTAssertEqual(stage.draw(6), [], side)
            XCTAssertNil(stage.wake, side)
        }
    }

    func testAFadeWithoutSidesLeavesOnlyWithAnAnimatedUpdate() throws {
        let stage = try box(".transition(\"fade\")")
        stage.draw(0)
        stage.draw(1, on: true)
        XCTAssertEqual(stage.draw(1.1).map(\.alpha), [0.5])
        stage.draw(2)
        XCTAssertEqual(stage.draw(3, on: false), [])
        stage.draw(4, on: true)
        stage.draw(5)
        XCTAssertEqual(stage.draw(6, on: false, animated: 1).map(\.alpha), [1])
        XCTAssertEqual(stage.draw(6.5).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(7), [])
    }

    func testAFadeWithItsOwnAnimationLeavesWithoutAnAnimatedUpdate() throws {
        let stage = try box(".transition(\"fade\").animation(duration: 1, curve: \"linear\")")
        stage.draw(0)
        stage.draw(1, on: true)
        XCTAssertEqual(stage.draw(1.5).map(\.alpha), [0.5])
        stage.draw(3)
        XCTAssertEqual(stage.draw(4, on: false).map(\.alpha), [1])
        XCTAssertEqual(stage.draw(4.5).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(5), [])
    }

    func testAContentTransitionContainerTakesNoExit() throws {
        let stage = try Stage("state on = true\nZStack { if on { Image(\"a\").frame(width: 40, height: 40).transition(\"|fade/1/linear\") } }.contentTransition(\"fade\").fillWidth().fillHeight()")
        stage.draw(0)
        XCTAssertEqual(stage.draw(1, on: false), [])
        XCTAssertNil(stage.wake)
    }

    private let column = """
    state on = true
    state level = 0
    VStack(alignment: .leading, spacing: 0) {
        Image("a").frame(width: 40, height: 40).zIndex(level)
        if on { Image("b").frame(width: 40, height: 40).transition("|fade/1/linear") }
        Image("c").frame(width: 40, height: 40)
    }.fillWidth().fillHeight()
    """

    func testALeavingViewStaysInPlaceWhileItsSiblingsSlide() throws {
        let stage = try Stage(column), before = stage.draw(0)
        stage.draw(1, on: false, animated: 1)
        let during = stage.draw(1.5), end = stage.draw(3)
        XCTAssertEqual(end.map(\.name), ["a", "c"])
        guard during.map(\.name) == ["a", "b", "c"], end.count == 2 else { return XCTFail("\(during)") }
        XCTAssertEqual(during[1], Drawn(name: "b", alpha: 0.5, rect: before[1].rect))
        XCTAssertGreaterThan(during[2].rect.minY, end[1].rect.minY)
        XCTAssertLessThan(during[2].rect.minY, before[2].rect.minY)
    }

    func testALeavingViewKeepsItsOrderAmongRaisedSiblings() throws {
        let stage = try Stage(column.replacingOccurrences(of: "level = 0", with: "level = 2"))
        XCTAssertEqual(stage.draw(0).map(\.name), ["b", "c", "a"])
        stage.draw(1, on: false)
        XCTAssertEqual(stage.draw(1.5).map(\.name), ["b", "c", "a"])
    }

    func testNothingIsArrangedWhileNothingLeaves() throws {
        let stage = try Stage(column), transitions = stage.painter.transitions
        func arranged() -> Int {
            var count = 0
            stage.session.runtime.root.forEachDescendant { count += transitions.leaving(before: $0).count }
            return count
        }
        stage.draw(0)
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertEqual(arranged(), 0)
        stage.draw(1, on: false)
        XCTAssertFalse(transitions.isEmpty)
        XCTAssertEqual(arranged(), 1)
        stage.draw(3)
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertEqual(arranged(), 0)
    }

    func testAnUpdateWithStructuralAnimationFadesAViewOut() throws {
        let stage = try box(".transition(\"fade\")", on: true)
        stage.session.structuralAnimation = 1
        stage.draw(0)
        XCTAssertEqual(stage.draw(1, on: false).map(\.alpha), [1])
        XCTAssertEqual(stage.draw(1.5).map(\.alpha), [0.5])
        XCTAssertEqual(stage.draw(2), [])
    }

    func testAnAnimatedUpdateFadesAPlainViewInAndOut() throws {
        let stage = try box("")
        stage.draw(0)
        XCTAssertEqual(stage.draw(1, on: true, animated: 1), [])
        XCTAssertNotNil(stage.wake)
        check(stage.draw(1.5), ("enters", 0.5, 0.6846, 1, 0, 0))
        XCTAssertEqual(stage.draw(2.1), [Drawn(name: "a", alpha: 1, rect: full)])
        XCTAssertNil(stage.wake)
        XCTAssertEqual(stage.draw(3, on: false, animated: 1), [Drawn(name: "a", alpha: 1, rect: full)])
        XCTAssertNotNil(stage.wake)
        check(stage.draw(3.25), ("leaves", 0.25, 0.75, 1, 0, 0))
        XCTAssertEqual(stage.draw(4), [])
        XCTAssertNil(stage.wake)
    }

    func testAPlainViewComesAndGoesAtOnceInAnUpdateThatDoesNotAnimate() throws {
        let stage = try box("")
        stage.draw(0)
        XCTAssertEqual(stage.draw(1, on: true), [Drawn(name: "a", alpha: 1, rect: full)])
        XCTAssertNil(stage.wake)
        XCTAssertEqual(stage.draw(2, on: false), [])
        XCTAssertNil(stage.wake)
    }

    func testAPlainViewComesAndGoesAtOnceInAResizeAndInAQuietUpdate() throws {
        for isQuiet in [false, true] {
            let stage = try box("")
            stage.draw(0)
            for (time, on) in [(1.0, true), (2.0, false)] {
                if isQuiet { stage.painter.transitions.quiet = true } else { stage.size.width += 100 }
                XCTAssertEqual(stage.draw(time, on: on, animated: 1).map(\.alpha), on ? [1] : [])
                XCTAssertNil(stage.wake)
            }
        }
    }

    func testAPlainViewTakesTheDurationOfTheScreenOrOfTheApp() throws {
        for asksForOne in [false, true] {
            let stage = try box("")
            stage.draw(0)
            if asksForOne { stage.session.nextCurve = LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0) } else { stage.session.structuralAnimation = 0.2 }
            stage.draw(1, on: true)
            check(stage.draw(1.1), ("enters", 0.1, 0.6846, 1, 0, 0))
            XCTAssertEqual(stage.draw(1.3), [Drawn(name: "a", alpha: 1, rect: full)])
            XCTAssertNil(stage.wake)
        }
    }

    func testNoneOnAParentWithoutALayerStopsTheFadeOfItsNewViews() throws {
        for (parent, alpha) in [("VStack { VIEW }", 1), ("VStack { ZStack { VIEW } }", 1), ("VStack { ZStack { VIEW }.background(\"#ff0000\") }", 0.685)] {
            let view = "if on { Image(\"a\").frame(width: 40, height: 40) }"
            let stage = try Stage("state on = false\n\(parent.replacingOccurrences(of: "VIEW", with: view)).transition(\"none\")")
            stage.draw(0)
            stage.draw(1, on: true, animated: 1)
            XCTAssertEqual(stage.draw(1.5).map(\.alpha), [alpha], parent)
            stage.draw(3, on: false, animated: 1)
            XCTAssertEqual(stage.draw(3.5).map(\.alpha), [0.5], parent)
        }
    }

    func testANewBranchFadesEachViewWithALayerAndLeavesAsOne() throws {
        for (background, card) in [("", nil), (".background(\"#ff0000\")", 0.685)] as [(String, Double?)] {
            let stage = try Stage("""
            state on = false
            ZStack {
                if on {
                    VStack(spacing: 0) {
                        Image("a").frame(width: 40, height: 40)
                        Image("b").frame(width: 40, height: 40).transition("fade/1/linear")
                    }\(background)
                }
            }.fillWidth().fillHeight()
            """)
            stage.draw(0)
            stage.draw(1, on: true, animated: 1)
            let branch = try XCTUnwrap(stage.session.runtime.root.layoutChildren.first), views = [branch] + branch.children
            func opacities(_ time: Double, _ names: [String]) -> [Double?] {
                XCTAssertEqual(stage.draw(time).map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, names, background)
                return views.map { stage.painter.transitions.pose($0).map { ($0.opacity * 1000).rounded() / 1000 } }
            }
            XCTAssertEqual(opacities(1.5, ["a", "b"]), [card, 0.685, 0.5], background)
            XCTAssertEqual(opacities(2.1, ["a", "b"]), [nil, nil, nil], background)
            stage.draw(3, on: false, animated: 1)
            XCTAssertEqual(opacities(3.5, ["a", "b"]), [0.5, nil, nil], background)
            XCTAssertEqual(opacities(4, []), [nil, nil, nil], background)
        }
    }

    func testRowsThatComeAndGoFadeInTheirPlaces() throws {
        for (level, before, during) in [(0, ["a", "b", "c", "d", "f"], ["a", "e", "b", "c", "d", "f"]), (2, ["b", "c", "d", "f", "a"], ["e", "b", "c", "d", "f", "a"])] {
            let stage = try Stage("""
            state rows = ["a", "b", "c", "d"]
            VStack(alignment: .leading, spacing: 0) {
                for row in rows key row { Image(row).frame(width: 40, height: 40).zIndex(row == "a" ? \(level) : 0) }
                Image("f").frame(width: 40, height: 40)
            }.fillWidth().fillHeight()
            """)
            let old = stage.draw(0)
            XCTAssertEqual(old.map(\.name), before)
            stage.session.runtime.animateNextFlush(1)
            stage.session.runtime.set("rows", .list(["a", "e", "d"].map { .string($0) }))
            stage.draw(1)
            let drawn = stage.draw(1.5), alphas = ["b": 0.5, "c": 0.5, "e": 0.685]
            XCTAssertEqual(drawn.map(\.name), during)
            XCTAssertEqual(drawn.map(\.alpha), during.map { alphas[$0] ?? 1 })
            for name in ["b", "c"] { XCTAssertEqual(drawn.first { $0.name == name }?.rect, old.first { $0.name == name }?.rect) }
            XCTAssertEqual(stage.draw(2.1).map(\.name), during.filter { $0 != "b" && $0 != "c" })
        }
    }

    func testViewsAtTheTopOfADocumentFadeOutInTheirPlaces() throws {
        for (modifiers, rows) in [("", false), (fades, false), ("", true), (fades, true)] {
            let stage = try Stage(rows ? """
            state on = true
            for row in on ? ["a", "b"] : ["b"] key row { Image(row).frame(width: row == "a" ? 40 : 60, height: 40)\(modifiers) }
            """ : "state on = true\nif on { Image(\"a\").frame(width: 40, height: 40)\(modifiers) }")
            let old = stage.draw(0)
            XCTAssertEqual(old.map(\.name), rows ? ["a", "b"] : ["a"])
            stage.draw(1, on: false, animated: 1)
            XCTAssertEqual(stage.draw(1.5), old.map { Drawn(name: $0.name, alpha: $0.name == "a" ? 0.5 : 1, rect: $0.rect) })
            XCTAssertEqual(stage.draw(2.1), old.filter { $0.name == "b" })
            XCTAssertNil(stage.wake)
        }
    }

    func testAShownViewWhoseFlagsWereClearedDoesNotEnterAgain() throws {
        for modifiers in ["", fades] {
            let stage = try Stage("state on = false\nZStack(alignment: .topLeading) { Image(\"a\").frame(width: 40, height: 40).cornerRadius(on ? 4 : 0)\(modifiers) }.fillWidth().fillHeight()")
            XCTAssertEqual(stage.draw(0), [Drawn(name: "a", alpha: 1, rect: full)])
            stage.session.runtime.clearDirty(try XCTUnwrap(stage.session.runtime.root.children.first))
            XCTAssertEqual(stage.draw(1, on: true, animated: 1), [Drawn(name: "a", alpha: 1, rect: full)])
            XCTAssertTrue(stage.painter.transitions.isEmpty)
        }
    }

    func testTwoUpdatesBeforeAFrameFadeOutOnlyWhatWasDrawn() throws {
        let stage = try Stage("""
        state rows = ["a", "b", "c"]
        VStack(spacing: 0) { for row in rows key row { Image(row).frame(width: 40, height: 40) } }
        """)
        stage.draw(0)
        for names in [["a", "d", "c"], ["c"]] {
            stage.session.runtime.animateNextFlush(1)
            stage.session.runtime.set("rows", .list(names.map { .string($0) }))
            _ = stage.session.layout(in: stage.size)
        }
        stage.draw(1)
        let drawn = stage.draw(1.5)
        XCTAssertEqual(drawn.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(drawn.map(\.alpha), [0.5, 0.5, 1])
    }

    func testRowsOfALazyListShowAtOnce() throws {
        let stage = try Stage("""
        state rows = \(Array(0..<60))
        ScrollView { List(spacing: 0) { for row in rows key row { Image("\\(row)").frame(width: 40, height: 40) } } }.fillWidth().fillHeight()
        """)
        stage.session.structuralAnimation = 1
        XCTAssertEqual(stage.draw(0).first?.name, "0")
        let list = try XCTUnwrap(stage.session.runtime.lazyForEaches.first?.verticalListPlace?.scroll)
        list.scrollOffset.y = 800
        XCTAssertEqual(stage.draw(1).map(\.alpha).filter { $0 != 1 }, [])
        XCTAssertTrue(stage.painter.transitions.isEmpty)
        stage.session.runtime.set("rows", .list([.int(99)] + (22..<60).map { .int($0) }))
        list.scrollOffset.y = 0
        stage.draw(2)
        XCTAssertTrue(stage.painter.transitions.isEmpty)
        XCTAssertEqual(stage.draw(4).first?.name, "99")
    }

    func testOnlyTheShownAlternativeFadesOut() throws {
        for (width, other, before, during) in [(100, 60, ["a"], ["a", "b"]), (400, 60, ["c"], ["c", "b"]), (400, 300, ["b"], ["b"])] {
            let stage = try Stage("""
            state on = true
            ZStack(alignment: .topLeading) {
                ViewThatFits {
                    if on { Image("a").frame(width: \(width), height: 40) }
                    if on { Image("c").frame(width: \(other), height: 40) }
                    Image("b").frame(width: 40, height: 40)
                }
            }.fillWidth().fillHeight()
            """)
            XCTAssertEqual(stage.draw(0).map(\.name), before)
            stage.draw(1, on: false, animated: 1)
            XCTAssertEqual(stage.draw(1.5).map(\.name), during)
        }
    }

    func testAHiddenViewAsksForNoFrame() throws {
        for view in ["Image(\"a\").hidden(true)", "VStack { Image(\"a\") }.hidden(true)"] {
            let stage = try Stage("state on = false\nZStack { if on { \(view) } }.fillWidth().fillHeight()")
            stage.draw(0)
            for (time, on) in [(1.0, true), (2.0, false)] {
                XCTAssertEqual(stage.draw(time, on: on, animated: 1), [], view)
                XCTAssertNil(stage.wake, view)
            }
        }
    }

    func testAFixtureShowsItsLastStateAtOnce() throws {
        let stage = try box(fades)
        stage.painter.isFixture = true
        stage.draw(0)
        XCTAssertEqual(stage.draw(1, on: true).map(\.alpha), [1])
        XCTAssertEqual(stage.draw(2, on: false), [])
        XCTAssertNil(stage.wake)
    }

    func testAClickGoesThroughALeavingView() throws {
        for exit in ["fade/1/linear", "slideRight/1/linear"] {
            let screen = try Screen(document: LoomCompiler.compile("""
            state on = true
            ZStack {
                Rect().frame(width: 200, height: 100).onTap { emit("under") }
                if on { Rect().frame(width: 200, height: 100).onTap { emit("over") }.transition("|\(exit)") }
            }
            """), title: "", size: CGSize(width: 200, height: 100), state: [:])
            var events: [String] = []
            screen.emitted = { name, _ in
                events.append(name)
                return true
            }
            screen.clock.uptime = { 0 }
            func click(_ time: Double) {
                screen.frame(CGSize(width: 200, height: 100), scale: 1, time: time)
                screen.down(CGPoint(x: 100, y: 50), button: 0, clicks: 1, modifiers: 0)
                screen.up(CGPoint(x: 100, y: 50), button: 0, clicks: 1, modifiers: 0)
            }
            click(0)
            screen.change(0) { $0.set("on", .bool(false)) }
            click(1)
            XCTAssertEqual(events, ["over", "under"], exit)
        }
    }
}
