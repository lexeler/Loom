import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class MatchedExitTests: XCTestCase {
    private func make(blockTransition: String) throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            if big {
                Rect().fill(.blue).frame(width: 80, height: 80).matchedGeometry("m").animation(duration: 0.3).id("new")
            } else {
                ZStack(alignment: .topLeading) {
                    Rect().fill(.red).frame(width: 40, height: 40).matchedGeometry("m").animation(duration: 0.3).id("old")
                }.frame(width: 100, height: 100)\(blockTransition).id("block")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    func testMatchedSourcesInsideARetiringBlockAreHiddenWhenTheirCopyTakesOver() throws {
        for transition in [#".transition("fade/0.5|fade/0.5")"#, #".transition(.fade).animation(duration: 0.5)"#] {
            let view = try make(blockTransition: transition)
            let old = try XCTUnwrap(view.element(id: "old")?.renderObject as? LoomLayer)
            view.runtime.set("big", .bool(true))
            view.updateNow()
            XCTAssertNotNil(view.element(id: "new")?.renderObject, transition)
            XCTAssertTrue(old.isHidden, transition)
        }
    }

    func testMatchedSourcesOfAPlainRemovalStayUntouchedWithoutAnimation() throws {
        let view = try make(blockTransition: "")
        let old = try XCTUnwrap(view.element(id: "old")?.renderObject as? LoomLayer)
        view.runtime.set("big", .bool(true))
        view.updateNow()
        XCTAssertFalse(old.isHidden)
    }

    func testAMatchedViewWithACornerAnchorStartsAtTheOldFrame() throws {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            Rect().fill(.green).frame(width: 100, height: 100)
            if big {
                Rect().fill(.blue).frame(width: 80, height: 80).anchor(.topLeading).matchedGeometry("m").animation(duration: 0.3).id("new")
            } else {
                Rect().fill(.red).frame(width: 40, height: 40).matchedGeometry("m").animation(duration: 0.3).id("old")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        view.runtime.set("big", .bool(true))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "new")?.renderObject as? LoomLayer)
        let move = try XCTUnwrap(layer.animation(forKey: "loom.matched.position") as? CABasicAnimation)
        let from = try XCTUnwrap((move.fromValue as? NSValue)?.pointValue)
        XCTAssertEqual(from.x, layer.position.x, accuracy: 0.5)
        XCTAssertEqual(from.y, layer.position.y, accuracy: 0.5)
    }

    private func makeUnstyled() throws -> LoomView {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            if big {
                Rect().fill(.blue).frame(width: 80, height: 80).matchedGeometry("m").id("new")
            } else {
                Rect().fill(.red).frame(width: 40, height: 40).matchedGeometry("m").id("old")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    func testAMatchedMoveWithoutAStyleCurveUsesDefaultTimingAtTheStyleDuration() throws {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            if big {
                Rect().fill(.blue).frame(width: 80, height: 80).matchedGeometry("m").animation(0.3).id("new")
            } else {
                Rect().fill(.red).frame(width: 40, height: 40).matchedGeometry("m").animation(0.3).id("old")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        view.runtime.set("big", .bool(true))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "new")?.renderObject as? LoomLayer)
        let move = try XCTUnwrap(layer.animation(forKey: "loom.matched.position") as? CABasicAnimation)
        XCTAssertFalse(move is CASpringAnimation)
        XCTAssertEqual(move.duration, 0.3, accuracy: 0.001)
        XCTAssertEqual(move.timingFunction, CAMediaTimingFunction(name: .default))
    }

    func testAMatchedMoveTakesTheUpdateCurveThenEaseOut() throws {
        let spring = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0.5), duration: 0.5, delay: 0)
        let springView = try makeUnstyled()
        springView.runtime.animateNextFlush(0.5, curve: spring)
        springView.runtime.set("big", .bool(true))
        springView.updateNow()
        let springLayer = try XCTUnwrap(springView.element(id: "new")?.renderObject as? LoomLayer)
        let springMove = try XCTUnwrap(springLayer.animation(forKey: "loom.matched.position"))
        XCTAssertTrue(springMove is CASpringAnimation)
        XCTAssertEqual(springMove.duration, 0.5, accuracy: 0.001)

        let easedView = try makeUnstyled()
        easedView.runtime.animateNextFlush(0.4)
        easedView.runtime.set("big", .bool(true))
        easedView.updateNow()
        let easedLayer = try XCTUnwrap(easedView.element(id: "new")?.renderObject as? LoomLayer)
        let easedMove = try XCTUnwrap(easedLayer.animation(forKey: "loom.matched.position") as? CABasicAnimation)
        XCTAssertFalse(easedMove is CASpringAnimation)
        XCTAssertEqual(easedMove.duration, 0.4, accuracy: 0.001)
        XCTAssertEqual(easedMove.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func testAMatchedCircleStaysRoundWhileItGrows() throws {
        let view = LoomView(document: try Document(data: LoomCompiler.compile("""
        state big = false
        ZStack(alignment: .topLeading) {
            if big {
                Circle().fill(.red).frame(width: 80, height: 80).matchedGeometry("m").animation(duration: 0.3).id("new")
            } else {
                Circle().fill(.red).frame(width: 20, height: 20).matchedGeometry("m").animation(duration: 0.3).id("old")
            }
        }
        """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.structuralAnimation = 0
        view.updateNow()
        view.runtime.set("big", .bool(true))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "new")?.renderObject as? LoomLayer)
        let motions = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
        let size = try XCTUnwrap(motions.first { $0.keyPath == "bounds.size" })
        let corners = try XCTUnwrap(motions.first { $0.keyPath == "cornerRadius" }, "the corners start from the small circle")
        XCTAssertEqual((corners.fromValue as? NSNumber)?.doubleValue, 10)
        XCTAssertEqual(layer.cornerRadius, 40)
        XCTAssertEqual(corners.duration, size.duration)
        XCTAssertEqual(corners.timingFunction, size.timingFunction)
    }

    func testAMatchedCardBringsItsCornersAndShadowAlong() throws {
        for (fill, corners) in [("fill(.red)", "cornerRadius(4)"), ("gradient(colors: [\"red\", \"blue\"])", "cornerRadius(4)"), ("fill(.red)", "cornerRadius(4).cornerRadius(bottomLeading: 2)")] {
            let view = LoomView(document: try Document(data: LoomCompiler.compile("""
            state big = false
            ZStack(alignment: .topLeading) {
                if big {
                    Rect().\(fill).cornerRadius(20).shadow(6).frame(width: 140, height: 80).matchedGeometry("m").animation(duration: 0.3).id("new")
                } else {
                    Rect().\(fill).\(corners).shadow(6).frame(width: 40, height: 30).matchedGeometry("m").animation(duration: 0.3).id("old")
                }
            }
            """).encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 300))
            view.structuralAnimation = 0
            view.updateNow()
            view.runtime.set("big", .bool(true))
            view.updateNow()
            let card = try XCTUnwrap(view.element(id: "new")?.renderObject as? LoomLayer)
            for layer in [card] + (card.sublayers ?? []) {
                let corners = try XCTUnwrap(layer.animation(forKey: "loom.matched.cornerRadius") as? CABasicAnimation, fill)
                XCTAssertEqual((corners.fromValue as? NSNumber)?.doubleValue, 4, fill)
                XCTAssertEqual(layer.cornerRadius, 20, fill)
            }
            let shadow = try XCTUnwrap(card.animation(forKey: "shadowPath") as? CABasicAnimation, fill)
            XCTAssertEqual((shadow.fromValue as! CGPath).boundingBoxOfPath, CGRect(x: 0, y: 0, width: 40, height: 30), fill)
        }
    }
}
