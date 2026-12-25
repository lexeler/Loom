@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class TransitionSideTests: XCTestCase {
    private struct Drawn: Equatable {
        let name: String
        let alpha: Double
        let rect: CGRect
    }

    private final class Stage {
        let painter: Painter
        let session: LoomLayoutSession
        private let size = CGSize(width: 100, height: 100)
        private var drawn: [Drawn] = []
        private(set) var soft: [String] = []
        private(set) var wake: Double?

        init(_ body: String, on: Bool = true, trust: LoomTrust = .app) throws {
            let document = try LoomCompiler.compile("state on = \(on)\nstate more = false\nZStack(alignment: .topLeading) {\n\(body)\n}.fillWidth().fillHeight()")
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            painter = Painter(type: type, images: images, document: document)
            session = LoomLayoutSession(document: document, measurer: type, trust: trust, visibleRowsOnly: true)
            session.flushed = { [transitions = painter.transitions] in transitions.flushed($0, animation: $1) }
            painter.follow(session)
        }

        func paint(_ time: Double) {
            let root = session.layout(in: size)
            painter.time = time
            wake = painter.paint(root, size: size, background: Ink(1, 1, 1))
        }

        @discardableResult
        func draw(_ time: Double, on: Bool? = nil, more: Bool? = nil) -> [Drawn] {
            if let on { session.runtime.set("on", .bool(on)) }
            if let more { session.runtime.set("more", .bool(more)) }
            (drawn, soft) = ([], [])
            painter.art = { [unowned self] name, canvas, rect in
                drawn.append(Drawn(name: name, alpha: (canvas.alpha * 1000).rounded() / 1000, rect: canvas.t.bounds(rect)))
                if painter.blurDepth > 0 { soft.append(name) }
                return true
            }
            defer { painter.art = nil }
            paint(time)
            return drawn
        }

        func names(_ time: Double, on: Bool? = nil, more: Bool? = nil) -> [String] { draw(time, on: on, more: more).map(\.name) }

        func find(_ id: String) -> Element? {
            var found: Element?
            session.layout(in: size).forEachDescendant { if $0.style.id == id { found = $0 } }
            return found
        }

        func blur(_ e: Element, over own: Double = 0) -> Double? { painter.transitions.pose(e)?.blur.over(own) }
    }

    private static var drawing: (() -> Void)?

    private func picture(_ stage: Stage, at time: Double) throws -> Data {
        Self.drawing = { stage.paint(time) }
        defer { Self.drawing = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, 100, 100, 1, { _, _, _, _ in TransitionSideTests.drawing?() },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    private func image(_ name: String, _ modifiers: String = "") -> String { "Image(\"\(name)\").frame(width: 40, height: 40).id(\"\(name)\")\(modifiers)" }

    private func box(_ transition: String, _ modifiers: String = "", on: Bool = false, trust: LoomTrust = .app) throws -> Stage {
        try Stage("if on { \(image("a", "\(modifiers).transition(\"\(transition)\")")) }", on: on, trust: trust)
    }

    private func enter(_ stage: Stage, at time: Double) throws -> Element {
        stage.draw(time - 1)
        stage.draw(time, on: true)
        return try XCTUnwrap(stage.find("a"))
    }

    private func leave(_ stage: Stage, at time: Double) throws -> Element {
        stage.draw(time - 1)
        let e = try XCTUnwrap(stage.find("a"))
        stage.draw(time, on: false)
        return e
    }

    private let full = CGRect(x: 0, y: 0, width: 40, height: 40)

    func testASideWithOnlyABlurPlays() throws {
        let stage = try box("+blur8|+blur8")
        let e = try enter(stage, at: 1)
        XCTAssertEqual(stage.blur(e), 8)
        XCTAssertEqual(stage.draw(1.1), [Drawn(name: "a", alpha: 1, rect: full)])
        XCTAssertEqual(stage.soft, ["a"])
        XCTAssertEqual(try XCTUnwrap(stage.blur(e)), 4, accuracy: 0.01)
        XCTAssertEqual(stage.draw(1.25), [Drawn(name: "a", alpha: 1, rect: full)])
        XCTAssertEqual(stage.soft, [])
        XCTAssertNil(stage.wake)
        _ = try leave(stage, at: 3)
        XCTAssertEqual(stage.blur(e), 0)
        XCTAssertEqual(stage.draw(3.1), [Drawn(name: "a", alpha: 0.5, rect: full)])
        XCTAssertEqual(try XCTUnwrap(stage.blur(e)), 4, accuracy: 0.01)
        XCTAssertEqual(stage.draw(3.25), [])
        XCTAssertNil(stage.wake)
    }

    func testTheBlurTakesTheTimeAndTheCurveOfItsSide() throws {
        let stage = try box("fade/1/linear+blur8|fade/2/linear+blur6")
        let e = try enter(stage, at: 1)
        for (time, blur) in [(1.25, 6.0), (1.75, 2)] {
            stage.draw(time)
            XCTAssertEqual(try XCTUnwrap(stage.blur(e)), blur, accuracy: 1e-9)
        }
        _ = try leave(stage, at: 5)
        for (time, blur) in [(5.5, 1.5), (6.5, 4.5)] {
            stage.draw(time)
            XCTAssertEqual(try XCTUnwrap(stage.blur(e)), blur, accuracy: 1e-9)
        }
    }

    func testABlurWithItsOwnDurationSlowsDownAndEndsByItself() throws {
        let stage = try box("fade/1/linear+blur8/0.5|fade/1/linear+blur8/0.5")
        let half = LoomCurve(kind: .timing("easeOut"), duration: 0.5, delay: 0).progress(at: 0.25)
        XCTAssertGreaterThan(half, 0.6)
        let e = try enter(stage, at: 1)
        stage.draw(1.25)
        XCTAssertEqual(try XCTUnwrap(stage.blur(e)), 8 * (1 - half), accuracy: 1e-9)
        XCTAssertEqual(stage.soft, ["a"])
        XCTAssertEqual(stage.draw(1.5).map(\.alpha), [0.5])
        XCTAssertEqual(stage.blur(e), 0)
        XCTAssertEqual(stage.soft, [])
        _ = try leave(stage, at: 4)
        stage.draw(4.25)
        XCTAssertEqual(try XCTUnwrap(stage.blur(e)), 8 * half, accuracy: 1e-9)
        XCTAssertEqual(stage.draw(4.75).map(\.alpha), [0.25])
        XCTAssertEqual(stage.blur(e), 8)
        XCTAssertEqual(stage.draw(5), [])
        XCTAssertNil(stage.wake)
    }

    func testAViewGoesWhenItsFadeEndsWhateverItsBlurTakes() throws {
        let stage = try box("|fade/0.2/linear+blur8/5", on: true)
        let e = try leave(stage, at: 2)
        XCTAssertEqual(stage.draw(2.1).map(\.alpha), [0.5])
        XCTAssertGreaterThan(try XCTUnwrap(stage.blur(e)), 0)
        XCTAssertEqual(stage.draw(2.25), [])
        XCTAssertNil(stage.wake)
    }

    func testAViewRemovedWhileItEntersBlursOnFromWhereItIs() throws {
        let stage = try box("fade/1/linear+blur8|fade/1/linear+blur16")
        let e = try enter(stage, at: 1)
        stage.draw(1.5, on: false)
        XCTAssertEqual(stage.blur(e), 4)
        XCTAssertEqual(stage.draw(2).map(\.alpha), [0.25])
        XCTAssertEqual(stage.blur(e), 10)
        XCTAssertEqual(stage.draw(2.5), [])
    }

    func testAViewWithABlurOfItsOwnEntersToItAndLeavesFromIt() throws {
        let stage = try box("fade/1/linear+blur8|fade/1/linear+blur8", ".blur(4)")
        let e = try enter(stage, at: 1)
        XCTAssertEqual(stage.blur(e, over: 4), 8)
        stage.draw(1.5)
        XCTAssertEqual(stage.blur(e, over: 4), 6)
        XCTAssertEqual(stage.draw(2).map(\.alpha), [1])
        XCTAssertEqual(stage.soft, ["a"])
        _ = try leave(stage, at: 4)
        XCTAssertEqual(stage.blur(e, over: 4), 4)
        stage.draw(4.5)
        XCTAssertEqual(stage.blur(e, over: 4), 6)
    }

    func testABlurredSideShowsThePictureOfAStillBlur() throws {
        func rect(_ modifiers: String, on: Bool = true) throws -> Stage {
            try Stage("if on { Rect().fill(\"#ff0000\").frame(width: 40, height: 40).padding(leading: 30, top: 30)\(modifiers).id(\"a\") }", on: on)
        }
        let soft = try picture(rect(".blur(4).opacity(0.5)"), at: 0)
        XCTAssertNotEqual(soft, try picture(rect(".opacity(0.5)"), at: 0))
        let side = "fade/1/linear+blur8|fade/1/linear+blur8"
        let entering = try rect(".transition(\"\(side)\")", on: false), leaving = try rect(".transition(\"\(side)\")")
        _ = try enter(entering, at: 1)
        XCTAssertEqual(try picture(entering, at: 1.5), soft)
        _ = try leave(leaving, at: 1)
        XCTAssertEqual(try picture(leaving, at: 1.5), soft)
    }

    func testALiftedViewShowsThePictureOfAStillViewOverItsBlock() throws {
        func rect(_ color: String, _ side: Int, _ modifiers: String = "") -> String { "Rect().fill(\"\(color)\").frame(width: \(side), height: \(side))\(modifiers)" }
        let place = ".padding(leading: 30, top: 30)"
        let moving = try Stage("""
        if on {
            ZStack(alignment: .topLeading) {
                \(rect("#ff0000", 40, place + ".transition(\"|fade/1/linear+blur8+lift\")"))
                \(rect("#00ff00", 60))
            }.transition("|fade/1/linear").id("a")
        }
        \(rect("#0000ff", 50))
        """)
        let still = try Stage("""
        ZStack(alignment: .topLeading) { \(rect("#00ff00", 60)) }.opacity(0.5)
        \(rect("#0000ff", 50))
        \(rect("#ff0000", 40, place + ".blur(4).opacity(0.5)"))
        """)
        _ = try leave(moving, at: 1)
        XCTAssertEqual(try picture(moving, at: 1.5), try picture(still, at: 0))
    }

    func testASlideBlursOnlyOnItsWayIn() throws {
        let stage = try box("slideLeft/1/linear+blur8|slideLeft/1/linear+blur8")
        let e = try enter(stage, at: 1)
        XCTAssertEqual(stage.blur(e), 8)
        _ = try leave(stage, at: 3)
        XCTAssertEqual(stage.draw(3.5), [Drawn(name: "a", alpha: 1, rect: CGRect(x: -20, y: 0, width: 40, height: 40))])
        XCTAssertEqual(stage.blur(e), 0)
        XCTAssertEqual(stage.soft, [])
    }

    func testABlurNeverPassesTheLimitOfItsDocumentAndStillEnds() throws {
        for (trust, limit) in [(LoomTrust.untrusted, 30.0), (.app, 200)] {
            for (radius, shown) in [("1e300", limit), ("inf", limit), ("29", 29), ("nan", 0), ("-5", 0), ("", 0)] {
                let stage = try box("fade+blur\(radius)|fade+blur\(radius)", trust: trust)
                let e = try enter(stage, at: 1)
                XCTAssertEqual(stage.blur(e), shown, radius)
                stage.draw(1.3)
                XCTAssertNil(stage.wake, radius)
                _ = try leave(stage, at: 3)
                stage.draw(3.19)
                XCTAssertEqual(try XCTUnwrap(stage.blur(e)), shown, accuracy: 0.05 * limit, radius)
                XCTAssertEqual(stage.draw(3.3), [], radius)
                XCTAssertNil(stage.wake, radius)
            }
        }
        for duration in ["inf", "1e300", "nan", "-1", "0"] {
            let stage = try box("fade+blur8/\(duration)|fade+blur8/\(duration)")
            let e = try enter(stage, at: 1)
            for time in [1.1, 2, 100] {
                stage.draw(time)
                XCTAssertLessThanOrEqual(stage.blur(e) ?? 0, 8, duration)
            }
            stage.draw(200, on: false)
            XCTAssertEqual(stage.draw(200.1).map(\.name), ["a"], duration)
            XCTAssertLessThanOrEqual(try XCTUnwrap(stage.blur(e)), 8, duration)
            XCTAssertEqual(stage.draw(200.3), [], duration)
            XCTAssertNil(stage.wake, duration)
        }
    }

    func testOnlyARunningBlurIsDrawnApart() throws {
        for transition in ["fade|fade", "bounce+below|slideLeft+below", "none+blur8|fade", "fade+blur0|fade+blur0"] {
            let stage = try box(transition)
            _ = try enter(stage, at: 1)
            for time in [1, 1.1, 1.5] {
                stage.draw(time)
                XCTAssertEqual(stage.soft, [], transition)
            }
            XCTAssertTrue(stage.painter.transitions.isEmpty)
            stage.draw(3, on: false)
            stage.draw(3.1)
            XCTAssertEqual(stage.soft, [], transition)
        }
    }

    func testReduceMotionPlaysBlurAndOrderAsTheMacDoes() throws {
        let stage = try Stage("\(image("row_1"))\nif on { \(image("row_2", ".transition(\"|fade/1/linear+blur8+below\")")) }")
        stage.painter.reducesMotion = true
        stage.draw(0)
        let e = try XCTUnwrap(stage.find("row_2"))
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5), ["row_2", "row_1"])
        XCTAssertEqual(stage.blur(e), 4)
    }

    func testAViewThatSinksLeavesUnderTheFirstSiblingOfItsKind() throws {
        func names(_ transition: String, kind: String = "row") throws -> [String] {
            let stage = try Stage("""
            \(image("other_1"))
            \(image("\(kind)_1"))
            \(image("\(kind)_2"))
            if on { \(image("row_3", ".transition(\"\(transition)\")")) }
            \(image("\(kind)_4"))
            """)
            XCTAssertEqual(stage.names(0), ["other_1", "\(kind)_1", "\(kind)_2", "row_3", "\(kind)_4"])
            stage.draw(1, on: false)
            return stage.names(1.5)
        }
        for name in ["fade", "shrink", "slideLeft", "none", ""] {
            XCTAssertEqual(try names("|\(name)/1/linear+below"), ["other_1", "row_3", "row_1", "row_2", "row_4"], name)
        }
        XCTAssertEqual(try names("|fade/1/linear"), ["other_1", "row_1", "row_2", "row_3", "row_4"])
        XCTAssertEqual(try names("fade/1/linear+below|fade/1/linear"), ["other_1", "row_1", "row_2", "row_3", "row_4"])
        XCTAssertEqual(try names("|fade/1/linear+below", kind: "tile"), ["other_1", "tile_1", "tile_2", "row_3", "tile_4"])
        XCTAssertEqual(try names("|none+below"), ["other_1", "row_1", "row_2", "row_4"])
    }

    func testAViewThatSinksKeepsItsDepth() throws {
        let stage = try Stage("""
        \(image("row_1", ".zIndex(-1)"))
        \(image("row_2"))
        if on { \(image("row_3", ".transition(\"|fade/1/linear+below\")")) }
        if on { \(image("row_4", ".zIndex(1).transition(\"|fade/1/linear+below\")")) }
        \(image("row_5", ".zIndex(1)"))
        """)
        XCTAssertEqual(stage.names(0), ["row_1", "row_2", "row_3", "row_4", "row_5"])
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5), ["row_1", "row_3", "row_2", "row_4", "row_5"])
    }

    func testAViewThatSinksKeepsItsDepthWhateverTheDepthOfItsSibling() throws {
        for (sibling, order) in [(".zIndex(-1)", ["row_1", "row_2", "other"]), (".zIndex(1)", ["row_2", "other", "row_1"]), (".hidden(true)", ["other", "row_2"])] {
            let stage = try Stage("\(image("row_1", sibling))\n\(image("other"))\nif on { \(image("row_2", ".transition(\"|fade/1/linear+below\")")) }")
            stage.draw(0)
            stage.draw(1, on: false)
            XCTAssertEqual(stage.names(1.5), order, sibling)
        }
    }

    func testAViewThatComesBackCoversTheOneThatSinks() throws {
        let stage = try Stage("""
        \(image("row_1"))
        if on { \(image("row_2", ".transition(\"fade/1/linear+blur8|fade/1/linear+blur8+below\")")) }
        """)
        stage.draw(0)
        let old = try XCTUnwrap(stage.find("row_2"))
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5, on: true), ["row_2", "row_1"])
        let new = try XCTUnwrap(stage.find("row_2"))
        XCTAssertFalse(new === old)
        XCTAssertEqual(stage.draw(1.75).map(\.alpha), [0.25, 1, 0.25])
        XCTAssertEqual([stage.blur(old), stage.blur(new)], [6, 6])
        stage.draw(1.8, on: false)
        XCTAssertEqual(stage.draw(1.9).map(\.alpha), [0.1, 0.27, 1])
        XCTAssertEqual(stage.names(2.9), ["row_1"])
        XCTAssertNil(stage.wake)
    }

    func testAViewReplacedUnderTheSameNameSinksUnderTheNewOne() throws {
        let side = ".transition(\"fade/1/linear|fade/1/linear+below\")"
        let stage = try Stage("if on { \(image("title_a", side)) } else { \(image("title_b", side)) }")
        stage.draw(0)
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5), ["title_a", "title_b"])
        stage.draw(1.6, on: true)
        let three = stage.draw(1.7)
        XCTAssertEqual(three.map(\.name), ["title_b", "title_a", "title_a"])
        XCTAssertEqual(three.map(\.alpha), [0.54, 0.1, 0.3])
        XCTAssertEqual(stage.names(3), ["title_a"])
    }

    func testAViewStaysUnderTheSiblingItSankBelowWhenThatOneLeavesToo() throws {
        let stage = try Stage("""
        \(image("low"))
        if !more { \(image("row_1", ".transition(\"|fade/1/linear\")")) }
        \(image("row_2"))
        if on { \(image("row_3", ".transition(\"|fade/1/linear+below\")")) }
        \(image("top"))
        """)
        stage.draw(0)
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.2, more: true), ["low", "row_3", "row_1", "row_2", "top"])
        XCTAssertEqual(stage.names(1.5), ["low", "row_3", "row_1", "row_2", "top"])
        XCTAssertEqual(stage.names(2.1), ["low", "row_1", "row_2", "top"])
        XCTAssertEqual(stage.names(2.3), ["low", "row_2", "top"])
    }

    func testViewsThatSinkTogetherKeepTheirOrder() throws {
        let stage = try Stage("""
        \(image("row_1"))
        if on {
            \(image("row_2", ".transition(\"|fade/1/linear+below\")"))
            \(image("row_3", ".transition(\"|fade/1/linear\")"))
            \(image("row_4", ".transition(\"|fade/1/linear+below\")"))
        }
        """)
        stage.draw(0)
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5), ["row_2", "row_4", "row_1", "row_3"])
    }

    private func block(_ own: String, exit: String = "|fade/0.2/linear", _ modifiers: String = "", around: String = "") throws -> Stage {
        try Stage("""
        if on {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { \(image("text", ".transition(\"|\(own)\")")) }.padding(leading: 10, top: 20)
                \(image("photo"))
            }\(modifiers).transition("\(exit)").id("block")
        }
        \(image("next"))
        \(around)
        """)
    }

    func testALiftedViewPlaysItsOwnExitInPlaceOverTheRest() throws {
        let stage = try block("fade/1/linear+blur8+lift")
        let before = stage.draw(0), e = try XCTUnwrap(stage.find("text")), block = try XCTUnwrap(stage.find("block"))
        XCTAssertEqual(before.map(\.name), ["text", "photo", "next"])
        stage.draw(1, on: false)
        XCTAssertEqual(stage.draw(1.1), [before[1], before[2], Drawn(name: "text", alpha: 0.9, rect: before[0].rect)])
        XCTAssertEqual(try XCTUnwrap(stage.painter.transitions.pose(block)).opacity, 0.5, accuracy: 1e-9)
        XCTAssertEqual(stage.soft, ["text"])
        XCTAssertEqual(stage.draw(1.5), [Drawn(name: "next", alpha: 1, rect: full), Drawn(name: "text", alpha: 0.5, rect: before[0].rect)])
        XCTAssertEqual(stage.blur(e), 4)
        XCTAssertEqual(stage.names(2), ["next"])
        XCTAssertNil(stage.wake)
    }

    func testALiftedViewIsNotDrawnAgainWithTheBlockItLeft() throws {
        let stage = try block("fade/0.2/linear+blur8+lift", exit: "|fade/1/linear")
        stage.draw(0)
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.1), ["photo", "next", "text"])
        XCTAssertEqual(stage.names(1.5), ["photo", "next"])
        XCTAssertEqual(stage.names(2), ["next"])
        XCTAssertNil(stage.wake)
    }

    func testAViewStaysInItsBlockWithoutABlurOrWhenTheBlockGoesAtOnce() throws {
        for own in ["fade/1/linear+lift", "fade/1/linear+blur8", ""] {
            let stage = try block(own)
            stage.draw(0)
            stage.draw(1, on: false)
            XCTAssertEqual(stage.draw(1.1).map(\.name), ["text", "photo", "next"], own)
            XCTAssertEqual(stage.names(1.5), ["next"], own)
        }
        let stage = try block("fade/1/linear+blur8+lift", exit: "|none")
        stage.draw(0)
        XCTAssertEqual(stage.names(1, on: false), ["next"])
        XCTAssertNil(stage.wake)
    }

    func testALiftedViewKeepsItsMiddleDepthAndBlock() throws {
        let stage = try block("fade/1/linear+blur8+lift", ".scale(0.5)", around: image("raised", ".zIndex(1)"))
        let before = stage.draw(0)
        XCTAssertEqual(before[0].rect.width, 20)
        weak var held = stage.find("block")
        stage.draw(1, on: false)
        let after = stage.draw(1.5)
        XCTAssertEqual(after.map(\.name), ["next", "text", "raised"])
        XCTAssertEqual(after[1].rect.width, 40)
        XCTAssertEqual(after[1].rect.midX, before[0].rect.midX, accuracy: 0.01)
        XCTAssertEqual(after[1].rect.midY, before[0].rect.midY, accuracy: 0.01)
        XCTAssertNotNil(held)
        stage.draw(2.1)
        XCTAssertNil(held)
    }

    func testALiftedViewIsUnderTheBlockItLeftWhenThatOneIsHigher() throws {
        for (raised, names) in [("", ["next", "text", "photo"]), (image("raised", ".zIndex(1)"), ["next", "text", "photo", "raised"])] {
            let stage = try block("fade/1/linear+blur8+lift", ".zIndex(1)", around: raised)
            XCTAssertEqual(stage.names(0), names)
            stage.draw(1, on: false)
            let drawn = stage.draw(1.1)
            XCTAssertEqual(drawn.map(\.name), names)
            XCTAssertEqual(drawn[1].alpha, 0.9)
        }
    }

    func testAGroupStaysInItsBlock() throws {
        let stage = try Stage("""
        if on {
            ZStack(alignment: .topLeading) {
                Group { \(image("text")) }.transition("|fade/1/linear+blur8+lift")
                \(image("photo"))
            }.transition("|fade/0.2/linear")
        }
        """)
        XCTAssertEqual(stage.names(0), ["text", "photo"])
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.1), ["text", "photo"])
        XCTAssertEqual(stage.names(1.5), [])
    }

    func testAViewIsLiftedWhenItsBlockChangedJustBeforeItGoes() throws {
        let blocks = (0..<20).map {
            """
            ZStack {
                ZStack {
                    \(image("text_\($0)", ".transition(\"|fade/1/linear+blur8+lift\")"))
                    if !more { \(image("photo")) }
                }
            }.transition("|fade/0.2/linear")
            """
        }
        let stage = try Stage("if on {\n\(blocks.joined(separator: "\n"))\n}")
        stage.draw(0)
        stage.session.runtime.set("more", .bool(true))
        XCTAssertNotNil(stage.find("text_0"))
        stage.draw(1, on: false)
        XCTAssertEqual(stage.names(1.5), (0..<20).map { "text_\($0)" })
    }

    func testAHiddenPartOfABlockIsNotLifted() throws {
        let stage = try Stage("""
        if on {
            ZStack(alignment: .topLeading) {
                ZStack { \(image("text", ".transition(\"|fade/1/linear+blur8+lift\")")) }.hidden(more)
                \(image("photo"))
            }.transition("|fade/1/linear")
        }
        """)
        XCTAssertEqual(stage.names(0), ["text", "photo"])
        XCTAssertEqual(stage.names(1, more: true), ["photo"])
        stage.draw(2, on: false)
        XCTAssertEqual(stage.names(2.5), ["photo"])
    }
}
