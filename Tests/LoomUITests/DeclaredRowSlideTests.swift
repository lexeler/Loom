import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class DeclaredRowSlideTests: XCTestCase {
    private static let source = """
    state rows = []
    state selecting = false
    ScrollView(anchor: .bottom) {
        List(spacing: 0) {
            for row in rows key row.id {
                HStack(spacing: 0) {
                    Rect().fill(.accent).frame(width: selecting ? 44 : 0, height: 22)
                    Rect().fill(.accent).frame(width: 120, height: row.height).animation(.snappy).id("part-\\(row.id)")
                    Spacer()
                }.fillWidth()
            }
        }
    }.grow().id("thread")
    """

    private static let count = 80

    private struct Place {
        let layer: LoomLayer
        let position: CGPoint
    }

    @MainActor private func thread() throws -> LoomView {
        let rows: [Value] = (0..<DeclaredRowSlideTests.count).map { i in
            let height = i % 5 == 0 ? 210 : 24 + i * 37 % 60
            return .record(["id": .int(i), "height": .double(Double(height))])
        }
        let view = LoomView(document: try LoomCompiler.compile(DeclaredRowSlideTests.source), initialState: ["rows": .list(rows)],
                            frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        return view
    }

    @MainActor private func places(_ view: LoomView) -> [Int: Place] {
        var found: [Int: Place] = [:]
        for i in 0..<DeclaredRowSlideTests.count {
            guard let layer = view.element(id: "part-\(i)")?.renderObject as? LoomLayer, layer.superlayer != nil else { continue }
            found[i] = Place(layer: layer, position: layer.position)
        }
        return found
    }

    @MainActor private func shifted(_ view: LoomView, by step: CGFloat) throws -> [Place] {
        let before = places(view)
        view.scroll(try XCTUnwrap(view.element(id: "thread")), by: step)
        view.updateNow()
        let after = places(view)
        return before.compactMap { id, old in
            guard let new = after[id], new.layer === old.layer, new.position.y != old.position.y else { return nil }
            return new
        }
    }

    @MainActor func testARowThatOnlyFollowsItsListStartsNoSlide() throws {
        let view = try thread()
        var followed = 0
        for _ in 0..<20 {
            for place in try shifted(view, by: -90) {
                followed += 1
                XCTAssertNil(place.layer.animation(forKey: "position"))
            }
        }
        XCTAssertGreaterThan(followed, 0)
    }

    @MainActor func testARunningSlideContinuesWhileTheListShifts() throws {
        let view = try thread()
        view.runtime.set("selecting", .bool(true))
        view.updateNow()
        var continued = 0
        for place in places(view).values {
            let slide = try XCTUnwrap(place.layer.animation(forKey: "position") as? CABasicAnimation)
            XCTAssertTrue(slide.isAdditive)
            XCTAssertEqual((slide.fromValue as? NSValue)?.pointValue, CGPoint(x: -44, y: 0))
            XCTAssertEqual((slide.toValue as? NSValue)?.pointValue, .zero)
        }
        for _ in 0..<20 {
            for place in try shifted(view, by: -90) {
                guard let slide = place.layer.animation(forKey: "position") as? CABasicAnimation else { continue }
                continued += 1
                XCTAssertEqual((slide.fromValue as? NSValue)?.pointValue, CGPoint(x: -44, y: 0))
            }
        }
        XCTAssertGreaterThan(continued, 0)
    }

    @MainActor func testARowThatMovesInItsListSlidesFromWhereItWasShown() throws {
        let view = try thread()
        let start = places(view)
        view.runtime.set("selecting", .bool(true))
        view.updateNow()
        view.runtime.set("selecting", .bool(false))
        view.updateNow()
        for (id, place) in places(view) {
            XCTAssertEqual(place.position, start[id]?.position)
            let slide = try XCTUnwrap(place.layer.animation(forKey: "position") as? CABasicAnimation)
            let offset = try XCTUnwrap((slide.fromValue as? NSValue)?.pointValue)
            XCTAssertEqual(offset.y, 0, accuracy: 0.001)
            XCTAssertLessThanOrEqual(abs(offset.x), 44)
        }
    }
}
