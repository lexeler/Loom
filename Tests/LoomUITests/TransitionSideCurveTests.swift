import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TransitionSideCurveTests: XCTestCase {
    private func make(_ transition: String, animation: String = ".animation(duration: 0.25, curve: \"easeOut\")") throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state shown = false
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).fill(.red)
            if shown {
                Rect().frame(width: 40, height: 40).fill(.blue).transition("\(transition)")\(animation).id("overlay")
            }
        }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.trust = .app
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    private func appear(_ view: LoomView) throws -> CABasicAnimation {
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "overlay")?.renderObject as? LoomLayer)
        return try XCTUnwrap(layer.animation(forKey: "appear") as? CABasicAnimation)
    }

    private func retire(_ view: LoomView, _ key: String = "retire") throws -> CABasicAnimation {
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "overlay")?.renderObject as? LoomLayer)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        return try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation)
    }

    func testASideWithoutACurveKeepsTheOwnersTimingAndTheDefaultForItsDuration() throws {
        let view = try make("fade|fade")
        let out = try retire(view)
        XCTAssertEqual(out.duration, 0.25)
        XCTAssertEqual(out.timingFunction, CAMediaTimingFunction(name: .easeOut))
        let timed = try make("fade|fade/0.4")
        let timedOut = try retire(timed)
        XCTAssertEqual(timedOut.duration, 0.4)
        XCTAssertEqual(timedOut.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
    }

    func testTheExitSideTakesItsOwnCurve() throws {
        let view = try make("fade/0.25/easeOut|fade/0.4/easeIn")
        let out = try retire(view)
        XCTAssertFalse(out is CASpringAnimation)
        XCTAssertEqual(out.duration, 0.4)
        XCTAssertEqual(out.timingFunction, CAMediaTimingFunction(name: .easeIn))
        XCTAssertEqual(out.toValue as? Float, 0)
    }

    func testTheExitSideSpringPlaysTheOverdampedSpringInTheSideDuration() throws {
        let view = try make("fade/0.25/easeOut|fade/0.25/spring")
        let out = try retire(view)
        let spring = try XCTUnwrap(out as? CASpringAnimation)
        XCTAssertEqual(spring.mass, 3)
        XCTAssertEqual(spring.stiffness, 1000)
        XCTAssertEqual(spring.damping, 500)
        XCTAssertEqual(spring.duration, 0.5)
        XCTAssertEqual(Double(spring.speed), 2, accuracy: 0.001)
        XCTAssertEqual(spring.keyPath, "opacity")
        XCTAssertEqual(spring.toValue as? Float, 0)
    }

    func testTheAppearSideTakesItsOwnCurveBeforeTheViewsAnimation() throws {
        let view = try make("fade/0.3/linear|fade/0.25/spring")
        let a = try appear(view)
        XCTAssertFalse(a is CASpringAnimation)
        XCTAssertEqual(a.duration, 0.3)
        XCTAssertEqual(a.timingFunction, CAMediaTimingFunction(name: .linear))
        XCTAssertEqual(a.fromValue as? Float, 0)
    }

    func testTheAppearSideKeepsTheViewsCurveWithoutItsOwn() throws {
        let view = try make("fade|fade/0.25/spring")
        let a = try appear(view)
        XCTAssertEqual(a.duration, 0.25)
        XCTAssertEqual(a.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func testASideWithoutACurveKeepsTheViewsCubicBezier() throws {
        let view = try make("fade|fade", animation: ".animation(duration: 0.25, curve: cubicBezier(0.5, 0, 0.25, 1))")
        let out = try retire(view)
        let timing = try XCTUnwrap(out.timingFunction)
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &first)
        timing.getControlPoint(at: 2, values: &second)
        XCTAssertEqual(first, [0.5, 0])
        XCTAssertEqual(second, [0.25, 1])
    }

    private func scales(_ transition: String, _ modifiers: String, rightToLeft: Bool = false) throws -> (enter: CABasicAnimation, exit: CABasicAnimation?, layer: LoomLayer) {
        let view = try make(transition, animation: modifiers)
        if rightToLeft { view.userInterfaceLayoutDirection = .rightToLeft }
        let enter = try appear(view)
        let layer = try XCTUnwrap(view.element(id: "overlay")?.renderObject as? LoomLayer)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        return (enter, layer.animation(forKey: "retireScale") as? CABasicAnimation, layer)
    }

    func testAMirroredIconStaysUprightWhileItGrowsAndShrinks() throws {
        for transition in ["grow|shrink", "springGrow|springShrink", "softGrow|softShrink", "bounce|shrink", "pop|shrink"] {
            let (enter, exit, layer) = try scales(transition, ".flipsForRightToLeft().animation(duration: 0.25)", rightToLeft: true)
            XCTAssertEqual(layer.transform.m11, -1)
            for (value, name) in [(enter.fromValue, "enter"), (enter.toValue, "enter end"), (exit?.fromValue, "exit"), (exit?.toValue, "exit end")] {
                let shown = CALayer()
                shown.transform = layer.transform
                shown.setValue(try XCTUnwrap(value), forKeyPath: "transform.scale")
                XCTAssertLessThan(shown.transform.m11, 0, "\(transition) \(name) stays mirrored")
                XCTAssertGreaterThan(shown.transform.m22, 0, "\(transition) \(name) stays upright")
            }
        }
    }

    func testAScaledViewGrowsToItsOwnScaleAndShrinksFromIt() throws {
        let (enter, exit, _) = try scales("grow@0.2|shrink@0.2", ".scale(0.5).animation(duration: 0.25)")
        XCTAssertEqual(try XCTUnwrap(enter.fromValue as? CGFloat), 0.1, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(enter.toValue as? CGFloat), 0.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(exit?.fromValue as? CGFloat), 0.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(exit?.toValue as? CGFloat), 0.1, accuracy: 1e-6)
    }

    func testAViewThatLeavesWhileItGrowsShrinksFromTheSizeOnScreen() throws {
        let view = try make("grow/8/linear|shrink/8/linear")
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        CATransaction.flush()
        _ = try appear(view)
        let layer = try XCTUnwrap(view.element(id: "overlay")?.renderObject as? LoomLayer)
        CATransaction.flush()
        XCTAssertLessThan(try XCTUnwrap(layer.presentation()).transform.m11, 0.5)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        let exit = try XCTUnwrap(layer.animation(forKey: "retireScale") as? CABasicAnimation)
        XCTAssertLessThan(try XCTUnwrap(exit.fromValue as? CGFloat), 0.5, "the exit starts at the size on screen")
    }

    func testTheSharedSpringsPlayAsCoreAnimationDoes() throws {
        for (exit, scale) in [("springShrink@0.5/0.4", 0.5), ("softShrink/0.4", 0.1), ("shrink/0.4/linear", 0.2)] {
            let a = try retire(make("fade|\(exit)"), "retireScale")
            let track = try XCTUnwrap(LoomEntranceTrack.leaving(XCTUnwrap(LoomTransition("|\(exit)").exit), duration: 0.4).last)
            XCTAssertEqual(a.duration / Double(a.speed), track.motion.curve(side: .named("linear")).duration, accuracy: 1e-6, exit)
            XCTAssertEqual(a.toValue as? Double ?? 0, scale, accuracy: 1e-9, exit)
            XCTAssertFalse(a.isRemovedOnCompletion, exit)
            guard let spring = a as? CASpringAnimation, case let .spring(mass, stiffness, damping, length) = track.motion.curve(side: .named("linear")).kind else { continue }
            XCTAssertEqual([spring.mass, spring.stiffness, spring.damping], [mass, stiffness, damping], exit)
            XCTAssertEqual(spring.duration, length, accuracy: 1e-6, exit)
        }
    }
}
