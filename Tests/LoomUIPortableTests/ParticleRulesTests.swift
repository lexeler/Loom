import Foundation
import LoomCompiler
@testable import LoomCore
import XCTest

final class ParticleRulesTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func color(_ ref: ColorRef?) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        guard case let .rgba(value)? = ref else { return (1, 1, 1, 1) }
        return (Double(value >> 24 & 0xff) / 255, Double(value >> 16 & 0xff) / 255, Double(value >> 8 & 0xff) / 255, Double(value & 0xff) / 255)
    }

    private func frame(_ time: Double, _ red: Double, _ blue: Double, _ alpha: Double) -> LoomParticleColorKeyframe {
        LoomParticleColorKeyframe(time: time, red: red, green: 0, blue: blue, alpha: alpha)
    }

    func testACellTakesWhatItLeavesOutFromTheParticlesAroundIt() {
        let shared: Value = ["birthRate": .int(30), "direction": .int(90), "image": "star", "cells": .list([["birthRate": .int(5)], ["image": "", "size": .int(3)]])]
        let cells = LoomParticles.cells(shared).map { LoomParticleCell($0, defaults: shared, image: "dot") }
        XCTAssertEqual(cells.map(\.birthRate), [5, 30])
        XCTAssertEqual(cells.map(\.size), [8, 3])
        XCTAssertEqual(cells.map(\.image), ["star", ""])
        XCTAssertEqual(cells[0].direction, .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(cells[1].lifetime, 2)
    }

    func testParticlesWithoutCellsAreOneCellWithTheirOwnImage() {
        for value: Value in [.null, ["cells": .list([])]] {
            XCTAssertEqual(LoomParticles.cells(value), [value])
            let cell = LoomParticleCell(value, defaults: value, image: "dot")
            XCTAssertEqual(cell.image, "dot")
            XCTAssertEqual(cell.direction, -.pi / 2, accuracy: 1e-12)
            XCTAssertEqual(cell.velocity, 40)
        }
    }

    func testPlacementAndCellNumbersKeepTheSurfaceCoordinateLimit() {
        let limit = LoomRuntimeLimits.coordinate
        for large in [Double.greatestFiniteMagnitude, .infinity] {
            let shared: Value = ["x": .double(-large), "y": .double(.nan), "width": .double(large), "size": .double(large)]
            let cell = LoomParticleCell(["birthRate": .double(large), "velocity": .double(-large), "direction": .double(large),
                                         "lifetime": .double(.nan), "size": .double(.nan)], defaults: shared, image: "")
            XCTAssertEqual(cell.size, limit)
            XCTAssertEqual(cell.birthRate, limit)
            XCTAssertEqual(cell.velocity, -limit)
            XCTAssertEqual(cell.direction, limit * .pi / 180)
            XCTAssertEqual(cell.lifetime, 2)
            let area = LoomParticles.area(shared, in: CGSize(width: 200, height: 100))
            XCTAssertEqual(area.center, CGPoint(x: -200 * limit, y: 50))
            XCTAssertEqual(area.size, CGSize(width: 200 * limit, height: 100))
        }
    }

    func testDurationRequiresAPositiveFiniteNumber() {
        XCTAssertNil(LoomParticles.duration(["duration": .double(.nan)]))
        XCTAssertNil(LoomParticles.duration(["duration": .double(-.infinity)]))
        XCTAssertNil(LoomParticles.duration(["duration": .double(.infinity)]))
        XCTAssertNil(LoomParticles.duration(["duration": .int(0)]))
        XCTAssertEqual(LoomParticles.duration(["duration": .double(0.5)]), 0.5)
    }

    func testMovingOrPausingParticlesDoesNotChangeWhatTheyAre() {
        let still: Value = ["birthRate": .int(4)]
        XCTAssertEqual(LoomParticles.unplaced(["birthRate": .int(4), "playing": .bool(false), "x": .int(1), "y": .int(1), "width": .int(0), "height": .int(0)]), still)
        XCTAssertNotEqual(LoomParticles.unplaced(["birthRate": .int(4), "shape": "line"]), still)
        XCTAssertTrue(LoomParticles.isPlaying(still))
        XCTAssertFalse(LoomParticles.isPlaying(["playing": .bool(false)]))
    }

    func testTheRatesShrinkTogetherWhenTooManyParticlesWouldLive() {
        let cells = [LoomParticleCell(["birthRate": .int(100), "lifetime": .int(2)], image: ""), LoomParticleCell(["birthRate": .int(50), "lifetime": .int(4)], image: "")]
        let rate = LoomParticles.rateScale(cells, limit: Float(100)) { $0.lifetime }
        XCTAssertEqual(rate, 0.25)
        XCTAssertEqual(LoomParticles.rateScale(cells, limit: 400.0) { $0.lifetime }, 1)
        XCTAssertEqual(LoomParticles.rateScale(cells, limit: 100) { $0.lifetime }, 0.25)
        XCTAssertEqual(LoomParticles.rateScale(cells, limit: 30) { _ in 0.5 }, 0.4, accuracy: 1e-12)
        XCTAssertEqual(LoomParticles.rateScale(cells, limit: 1) { _ in 0 }, 1 / 1.5, accuracy: 1e-12)
    }

    func testALifeAndItsRangeStayWithinTheLongestLife() {
        var cell = LoomParticleCell(["lifetime": .double(1.5), "lifetimeRange": .int(4)], image: "")
        cell.boundLife(to: 2)
        XCTAssertEqual(cell.lifetime, 1.5)
        XCTAssertEqual(cell.lifetimeRange, 0.5)
        cell = LoomParticleCell(["lifetime": .int(6), "lifetimeRange": .int(-1)], image: "")
        cell.boundLife(to: 2)
        XCTAssertEqual(cell.lifetime, 2)
        XCTAssertEqual(cell.lifetimeRange, 0)
    }

    func testColourKeysSpreadEvenlyUnlessEachHasATime() {
        func times(_ value: Value) -> [Double] { LoomParticles.keyframes(value, color: color).map(\.time) }
        let three: Value = .list(["#ff0000", "#00ff00", "#0000ff"])
        XCTAssertEqual(times(["colors": three]), [0, 0.5, 1])
        XCTAssertEqual(times(["colors": three, "times": .list([.int(0), .int(1)])]), [0, 0.5, 1])
        XCTAssertEqual(times(["colors": three, "times": .list([.double(0.6), .double(0.2), .int(3)])]), [0.6, 0.6, 1])
        XCTAssertEqual(times(["colors": three, "times": .list([.int(-1), .double(.nan), .double(0.4)])]), [0, 0, 0.4])
        XCTAssertEqual(times(["colors": .list(["#ff0000"])]), [0])
        XCTAssertEqual(times(["colors": .list(Array(repeating: "#ff0000", count: 65))]), [])
        XCTAssertEqual(times(["colors": .list([])]), [])
    }

    func testAClearKeyTakesTheColourOfTheNearestVisibleKey() {
        let clear: Value = "#00000000"
        let frames = LoomParticles.keyframes(["colors": .list([clear, "#ff0000", clear, "#0000ff", clear])], color: color)
        XCTAssertEqual(frames.map(\.alpha), [0, 1, 0, 1, 0])
        XCTAssertEqual(frames.map(\.red), [1, 1, 1, 0, 0])
        XCTAssertEqual(frames.map(\.blue), [0, 0, 0, 1, 1])
        XCTAssertEqual(LoomParticles.keyframes(["colors": .list([clear, clear])], color: color).map(\.red), [0, 0])
    }

    func testAStraightFadeStartsAtTheMostOpaqueKey() throws {
        let peak = try XCTUnwrap(LoomParticles.fade([frame(0, 1, 0, 0), frame(0.5, 1, 0, 0.6), frame(1, 0, 0, 0)], lifetime: 2))
        XCTAssertEqual(peak.start.time, 0.5)
        XCTAssertEqual(try XCTUnwrap(peak.speed).alpha, -0.6, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(peak.speed).red, -1, accuracy: 1e-12)
        let rising = try XCTUnwrap(LoomParticles.fade([frame(0, 0, 0, 0), frame(1, 0, 1, 1)], lifetime: 4))
        XCTAssertEqual(rising.start.time, 0)
        XCTAssertEqual(try XCTUnwrap(rising.speed).blue, 0.25, accuracy: 1e-12)
        XCTAssertNil(try XCTUnwrap(LoomParticles.fade([frame(0, 1, 0, 1)], lifetime: 2)).speed)
        XCTAssertNil(LoomParticles.fade([], lifetime: 2))
    }

    func testOnlyAParticlesViewCanAskForSpriteKit() throws {
        func usesSpriteKit(_ view: String) throws -> Bool {
            let session = LoomLayoutSession(document: try LoomCompiler.compile("ZStack { \(view).frame(width: 10, height: 10) }"), measurer: Measurer())
            _ = session.layout(in: CGSize(width: 100, height: 100))
            func find(_ e: Element) -> Element? { e.style.particles != .null || e.kind == .particles ? e : e.children.lazy.compactMap(find).first }
            return LoomParticles.usesSpriteKit(try XCTUnwrap(find(session.runtime.root)))
        }
        XCTAssertTrue(try usesSpriteKit("Particles(engine: \"spritekit\")"))
        XCTAssertTrue(try usesSpriteKit("Particles(\"fire.sks\")"))
        XCTAssertFalse(try usesSpriteKit("Particles(birthRate: 4)"))
        XCTAssertFalse(try usesSpriteKit("Rect().particles(engine: \"spritekit\")"))
    }
}
