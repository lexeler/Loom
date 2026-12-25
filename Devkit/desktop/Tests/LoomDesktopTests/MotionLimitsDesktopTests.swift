@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

/// The limits of motion are the ones of the Mac (10 s and 100 repeats for an untrusted document), through `LoomMotionLimits`.
final class MotionLimitsDesktopTests: XCTestCase {
    private final class Stage {
        let painter: Painter
        let session: LoomLayoutSession

        init(_ source: String, limits: LoomMotionLimits) throws {
            let document = try LoomCompiler.compile(source)
            let palette = try Palette(file: nil, name: "Day"), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: palette, images: images)
            painter = Painter(type: type, images: images, document: document)
            session = LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true)
            painter.follow(session)
            painter.animations.limits = limits
        }

        @discardableResult
        func paint(_ time: Double, _ changes: [String: Value] = [:]) throws -> (look: Shown, wake: Double?) {
            for (name, value) in changes { session.runtime.set(name, value) }
            let root = session.layout(in: CGSize(width: 200, height: 200))
            painter.time = time
            let wake = painter.paint(root, size: CGSize(width: 200, height: 200), background: Ink(1, 1, 1))
            func find(_ e: Element) -> Element? { e.style.id == "box" ? e : e.children.lazy.compactMap(find).first }
            return (painter.shown(try XCTUnwrap(find(session.runtime.root))).look, wake)
        }
    }

    private func box(_ modifiers: String, limits: LoomMotionLimits, state: String = "state on = false") throws -> Stage {
        try Stage("\(state)\nZStack(alignment: .topLeading) { Rect().fill(\"#ff0000\").frame(width: 40, height: 40)\(modifiers).id(\"box\") }.fillWidth().fillHeight()", limits: limits)
    }

    func testAnUntrustedTimelineOfSixtySecondsEndsAtTenSeconds() throws {
        let timeline = ".offset(x: 5).keyframes(x: [0, 100], duration: 60, curve: \"linear\")"
        let limited = try box(timeline, limits: .untrusted), free = try box(timeline, limits: .trusted)
        try limited.paint(0)
        try free.paint(0)
        XCTAssertEqual(try limited.paint(5).look.turn.x, 50, accuracy: 0.5, "half of ten seconds")
        XCTAssertEqual(try free.paint(5).look.turn.x, 100.0 / 12, accuracy: 0.5, "a twelfth of sixty seconds")
        XCTAssertEqual(try limited.paint(11).look.turn.x, 5, accuracy: 0.01, "over: the view shows its own value again")
        XCTAssertNil(try limited.paint(12).wake)
        XCTAssertNotNil(try free.paint(12).wake)
    }

    func testAnUntrustedTimelineStopsAfterAHundredRepeats() throws {
        let timeline = ".keyframes(opacity: [1, 0.5], duration: 1, curve: \"linear\", repeat: 1000)"
        let limited = try box(timeline, limits: .untrusted), free = try box(timeline, limits: .trusted)
        try limited.paint(0)
        try free.paint(0)
        XCTAssertNotNil(try limited.paint(99.5).wake)
        XCTAssertNil(try limited.paint(101).wake)
        XCTAssertNotNil(try free.paint(101).wake)
    }

    func testAnimationOfAThousandSecondsRunsTenSecondsForAnUntrustedDocument() throws {
        let modifiers = ".offset(x: on ? 100 : 0).animation(1000)"
        let limited = try box(modifiers, limits: .untrusted), free = try box(modifiers, limits: .trusted)
        try limited.paint(0)
        try free.paint(0)
        try limited.paint(1, ["on": .bool(true)])
        try free.paint(1, ["on": .bool(true)])
        XCTAssertEqual(try limited.paint(12).look.turn.x, 100, accuracy: 0.01)
        XCTAssertLessThan(try free.paint(12).look.turn.x, 50)
    }

    func testASpringPlaysUntilItHasSettledLikeOnTheMac() {
        let curve = LoomCurve.spring(response: 0.5, bounce: 0)
        let pace = Pace(curve, from: 0)
        XCTAssertGreaterThan(curve.playingDuration, curve.duration)
        XCTAssertFalse(pace.isOver(at: curve.duration + 0.01))
        XCTAssertGreaterThan(pace.progress(at: curve.duration - 0.001), 0.99)
        XCTAssertLessThan(pace.progress(at: curve.duration - 0.001), 1)
        XCTAssertTrue(pace.isOver(at: curve.playingDuration))
        XCTAssertEqual(pace.progress(at: curve.playingDuration + 0.1), 1)
        let timing = Pace(LoomCurve(kind: .timing("linear"), duration: 1, delay: 0), from: 0)
        XCTAssertTrue(timing.isOver(at: 1))
        XCTAssertEqual(timing.progress(at: 0.5), 0.5, accuracy: 1e-9)
    }

    func testASpringOfAnUntrustedDocumentStopsAtTenSeconds() {
        let long = LoomCurve.spring(response: 1, bounce: 0.95)
        let pace = Pace(LoomMotionLimits.untrusted.limited(long), from: 0)
        XCTAssertFalse(pace.isOver(at: 9.9))
        XCTAssertTrue(pace.isOver(at: 10))
        XCTAssertEqual(pace.progress(at: 11), 1)
        XCTAssertFalse(Pace(long, from: 0).isOver(at: 10), "a trusted document plays it to the end")
    }

    func testTheScreenSetsTheLimitsOfItsTrust() throws {
        let size = CGSize(width: 100, height: 100)
        for (trust, limits) in [(LoomTrust.untrusted, LoomMotionLimits.untrusted), (.user, .trusted), (.app, .trusted)] {
            let screen = try Screen(document: LoomCompiler.compile("Text(\"a\")", trust: trust), title: "", size: size, state: [:], trust: trust)
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(screen.painter.animations.limits, limits, "\(trust)")
        }
    }
}
