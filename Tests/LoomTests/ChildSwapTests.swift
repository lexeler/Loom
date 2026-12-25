import LoomCompiler
@testable import LoomCore
import XCTest

final class ChildSwapTests: XCTestCase {
    private func swap(_ name: String, animation: Double = 0, rightToLeft: Bool = false, interruptsFlip: Bool = false) throws -> LoomChildSwap {
        try XCTUnwrap(LoomChildSwap(name, animation: animation, rightToLeft: rightToLeft, interruptsFlip: interruptsFlip, at: 1))
    }

    func testAContainerPushesFromTheSideOfTheReadingDirection() throws {
        XCTAssertEqual([try swap("pushFromLeft").move, try swap("pushFromLeft", rightToLeft: true).move], [.push(from: .left), .push(from: .right)])
        XCTAssertEqual([try swap("pushFromRight").move, try swap("pushFromRight", rightToLeft: true).move], [.push(from: .right), .push(from: .left)])
        XCTAssertEqual([try swap("moveInFromTop").move, try swap("moveInFromTop", rightToLeft: true).move], [.moveIn(from: .bottom), .moveIn(from: .bottom)])
        XCTAssertEqual([try swap("fade").move, try swap("flipOrFade", rightToLeft: true).move], [.fade, .fade])
    }

    func testAContainerSwapsInTheTimeOfItsView() throws {
        func transition(_ name: String, _ animation: Double) -> LoomContentTransition { .container(name, animation: animation, rightToLeft: false) }
        XCTAssertEqual([transition("fade", 0).duration, transition("fade", 0.4).duration, transition("flipOrFade", 0.4).duration], [0.18, 0.4, 0.2])
        XCTAssertEqual([transition("fade", 0).easesOut, transition("fadeWithDefaultTiming", 0).easesOut], [true, false])
        let fade = try swap("fade", animation: 0.4)
        XCTAssertEqual(fade.progress(at: 1.1), transition("fade", 0.4).progress(at: 0.1), accuracy: 1e-9)
        XCTAssertEqual([fade.isRunning(at: 1.39), fade.isRunning(at: 1.41)], [true, false])
    }

    func testAPushMovesBothPicturesAndAPageMovesInOverTheOldOne() {
        typealias Pose = LoomSwapMove.Pose
        let size = CGSize(width: 40, height: 20.5), sides: [(edge: LoomSwapMove.Edge, x: Double, y: Double, way: Double)] = [(.left, -1, 0, 40), (.right, 1, 0, 40), (.top, 0, -1, 20.5), (.bottom, 0, 1, 20.5)]
        for (edge, x, y, way) in sides {
            for (progress, old, new) in [(0, 1, 0), (0.25, 1, 0.5), (0.5, 1, 1), (0.75, 0.5, 1), (1, 0, 1)] as [(Double, Double, Double)] {
                let push = LoomSwapMove.push(from: edge).poses(at: progress, across: size), over = LoomSwapMove.moveIn(from: edge).poses(at: progress, across: size)
                let gone = (way * progress).rounded(), left = way - gone
                XCTAssertEqual(push.old, Pose(x: -gone * x, y: -gone * y, opacity: old), "\(edge) \(progress)")
                XCTAssertEqual(push.new, Pose(x: left * x, y: left * y, opacity: new), "\(edge) \(progress)")
                XCTAssertEqual(over.old, Pose(x: 0, y: 0, opacity: old), "\(edge) \(progress)")
                XCTAssertEqual(over.new, push.new, "\(edge) \(progress)")
            }
        }
        for progress in [0, 0.25, 1] {
            let fade = LoomSwapMove.fade.poses(at: progress, across: size)
            XCTAssertEqual([fade.old, fade.new], [Pose(x: 0, y: 0, opacity: 1 - progress), Pose(x: 0, y: 0, opacity: progress)])
        }
    }

    func testACardTurnsTheOldSideAwayAndTheNewOneIn() throws {
        let flip = try swap("flip")
        XCTAssertEqual(flip.card(at: 1), LoomChildSwap.Card(showsOld: true, degrees: 0, scale: 1, shade: 0))
        let cards = stride(from: 1.0, to: 1.4, by: 0.01).compactMap(flip.card)
        XCTAssertTrue(cards.allSatisfy { abs($0.degrees) <= 90 && $0.showsOld == ($0.degrees >= 0) })
        XCTAssertEqual(cards.map(\.showsOld), cards.map(\.showsOld).sorted { $0 && !$1 })
        XCTAssertEqual(cards.map(\.scale).min() ?? 0, LoomCardFlipCurve.minimumScale, accuracy: 0.01)
        XCTAssertTrue(flip.isRunning(at: 1.39))
        XCTAssertFalse(flip.isRunning(at: 1.41))
    }

    func testAFlipOrFadeFadesWhileTheCardTurns() throws {
        XCTAssertTrue(try swap("flipOrFade").flips)
        let second = try swap("flipOrFade", animation: 0.5, interruptsFlip: true)
        XCTAssertFalse(second.flips)
        XCTAssertFalse(second.isRunning(at: 1.21))
        XCTAssertTrue(try swap("flip", interruptsFlip: true).flips)
    }

    func testOnlyContainersThatNameATransitionAreFollowed() throws {
        XCTAssertNil(LoomChildSwap("", animation: 0, rightToLeft: false, interruptsFlip: false, at: 1))
        let document = try LoomCompiler.compile("VStack { ZStack { Rect() }.contentTransition(\"fade\") Text(\"a\").contentTransition(\"fade\") ScrollView { Rect() }.contentTransition(\"fade\") }")
        XCTAssertEqual(zip(document.nodes, document.containerTransitionNodes).filter { $0.1 }.map { $0.0.kind }, [.zstack])
        XCTAssertEqual(try LoomCompiler.compile("VStack { Text(\"a\").contentTransition(\"fade\") }").containerTransitionNodes, [])
    }
}
