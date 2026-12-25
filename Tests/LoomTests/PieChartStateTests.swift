import LoomCore
import XCTest

final class PieChartStateTests: XCTestCase {
    private typealias State = PieChartState<Int, String, Int>

    private let photos = State.Model(items: [.init(id: "a", count: 50, color: 1, badge: "Photos"), .init(id: "b", count: 30, color: 2), .init(id: "c", count: 20, color: 3, badge: "Files")])

    private func update(_ state: inout State, _ time: Double, to model: State.Model? = nil, width: CGFloat = 300, at point: CGPoint? = nil, still: Bool = false) {
        let next = model ?? state.model
        state.update(model: next, size: CGSize(width: width, height: 200), pointer: point, still: still, at: time)
    }

    private func point(_ angle: CGFloat, radius: CGFloat = 65) -> CGPoint { CGPoint(x: 150 + cos(angle) * radius, y: 100 + sin(angle) * radius) }

    private func settled() -> (state: State, points: [CGPoint]) {
        var state = State()
        update(&state, 0, to: photos)
        update(&state, 4)
        return (state, state.sectors.map { point($0.middle) })
    }

    func testSlicesCountUpFromTheirMeanAndLand() {
        var state = State()
        XCTAssertFalse(state.isMoving(at: 0))
        update(&state, 0, to: photos)
        XCTAssertEqual(state.sectors.map(\.count), [34, 32, 32])
        XCTAssertTrue(state.isMoving(at: 0))
        update(&state, 0.25)
        XCTAssertTrue((35..<50).contains(state.sectors[0].count))
        update(&state, 4)
        XCTAssertEqual(state.sectors.map(\.count), [50, 30, 20])
        XCTAssertEqual(state.total, 100)
        XCTAssertFalse(state.isMoving(at: 4))
        var next = photos
        next.items[0].count = 10
        update(&state, 4, to: next)
        XCTAssertEqual(state.sectors.map(\.count), [49, 30, 20], "a changed slice counts from the number that was shown, the others stay")
        update(&state, 4, to: next)
        XCTAssertEqual(state.sectors.map(\.count), [49, 30, 20], "the same model again is no new step")
    }

    func testAStillChartHasItsNumbersAtOnce() {
        var state = State()
        update(&state, 0, to: photos, still: true)
        XCTAssertEqual(state.sectors.map(\.count), [50, 30, 20])
        XCTAssertFalse(state.isMoving(at: 0))
        update(&state, 1, to: State.Model(items: [.init(id: "a", count: 10, color: 1)]))
        XCTAssertTrue(state.isMoving(at: 1))
        update(&state, 1.1, still: true)
        XCTAssertEqual(state.sectors.map(\.count), [10])
        XCTAssertFalse(state.isMoving(at: 1.1))
    }

    func testTheSliceUnderThePointerStaysLargeAndTheOthersShrink() {
        var (state, points) = settled()
        update(&state, 4, at: points[0])
        XCTAssertEqual(state.hovered, "a")
        XCTAssertEqual(state.sectors.map(\.radius), [91, 91, 91])
        XCTAssertTrue(state.isMoving(at: 4))
        update(&state, 4.05, at: points[0])
        XCTAssertTrue(state.sectors[1].radius > 86 && state.sectors[1].radius < 91)
        update(&state, 5, at: points[0])
        XCTAssertEqual(state.sectors.map(\.radius), [91, 86, 86])
        XCTAssertFalse(state.isMoving(at: 5))
        update(&state, 5, at: points[1])
        XCTAssertEqual(state.hovered, "b")
        update(&state, 6, at: points[1])
        XCTAssertEqual(state.sectors.map(\.radius), [86, 91, 86])
        for outside in [nil, point(0, radius: 0), point(0, radius: 140)] as [CGPoint?] {
            var state = state
            update(&state, 6, at: outside)
            XCTAssertNil(state.hovered)
            update(&state, 7, at: outside)
            XCTAssertEqual(state.sectors.map(\.radius), [91, 91, 91])
        }
    }

    func testTheHoverEndsAtOnceWhereNobodySeesIt() {
        var (state, points) = settled()
        update(&state, 4, at: points[0])
        state.finishHover(at: 4)
        XCTAssertEqual(state.sectors.map(\.radius), [91, 86, 86])
        XCTAssertFalse(state.isMoving(at: 4))
    }

    func testTheBubbleFadesInAtItsSliceAndOutWhereItWas() throws {
        var (state, points) = settled()
        update(&state, 4, at: points[0])
        let first = try XCTUnwrap(state.bubble)
        XCTAssertEqual(first.badge, "Photos")
        XCTAssertEqual(first.origin, state.layout.tooltipOrigin(state.sectors[0]))
        XCTAssertEqual(first.opacity(at: 4), 0)
        XCTAssertGreaterThan(first.opacity(at: 4.1), 0.5)
        XCTAssertEqual(first.opacity(at: 4.2), 1, accuracy: 1e-9)
        XCTAssertTrue(state.isFading(at: 4.1))
        XCTAssertFalse(state.isFading(at: 4.21))
        update(&state, 4.1, at: points[1])
        XCTAssertNil(state.bubble)
        let old = try XCTUnwrap(state.leaving)
        XCTAssertEqual(old.badge, "Photos")
        XCTAssertEqual(old.origin, first.origin)
        XCTAssertEqual(old.opacity(at: 4.1), first.opacity(at: 4.1))
        XCTAssertEqual(old.opacity(at: 4.31), 0)
        update(&state, 4.15, at: points[2])
        XCTAssertEqual(state.bubble?.badge, "Files")
        XCTAssertEqual(state.bubble?.opacity(at: 4.15), 0)
        XCTAssertEqual(state.leaving?.origin, first.origin, "the old bubble goes on where it was")
        update(&state, 4.31, at: points[2])
        XCTAssertNil(state.leaving)
        XCTAssertTrue(state.isFading(at: 4.31))
        XCTAssertFalse(state.isFading(at: 4.36))
    }

    func testABubbleMovesFromSliceToSliceWithoutAFade() throws {
        var (state, points) = settled()
        update(&state, 4, at: points[0])
        update(&state, 5, at: points[2])
        let bubble = try XCTUnwrap(state.bubble)
        XCTAssertEqual(bubble.badge, "Files")
        XCTAssertEqual(bubble.origin, state.layout.tooltipOrigin(state.sectors[2]))
        XCTAssertEqual(bubble.opacity(at: 5), 1)
        XCTAssertNil(state.leaving)
    }

    func testABubbleThatANewModelBringsIsThereAtOnce() throws {
        var (state, points) = settled()
        update(&state, 4, at: points[1])
        XCTAssertNil(state.bubble)
        var next = photos
        next.items[1].badge = "Music"
        update(&state, 5, to: next, at: points[1])
        XCTAssertEqual(state.bubble?.badge, "Music")
        XCTAssertEqual(state.bubble?.opacity(at: 5), 1)
        XCTAssertFalse(state.isFading(at: 5))
        next.items[1].badge = nil
        update(&state, 6, to: next, at: points[1])
        XCTAssertEqual(state.leaving?.opacity(at: 6), 1)
        XCTAssertTrue(state.isFading(at: 6))
        next.items[1].badge = "Music"
        update(&state, 7, to: next, at: point(state.sectors[1].middle, radius: 60))
        XCTAssertEqual(state.bubble?.opacity(at: 7), 0, "here the pointer moved to it")
    }

    func testABubbleThatANewSizeBringsIsThereAtOnce() {
        var (state, _) = settled()
        let outside = CGPoint(x: 300, y: 100)
        update(&state, 4, at: outside)
        XCTAssertNil(state.hovered)
        update(&state, 5, width: 460, at: outside)
        XCTAssertNotNil(state.hovered)
        XCTAssertEqual(state.bubble?.opacity(at: 5), 1)
    }

    func testSlicesThatGrowUnderAStillPointerTakeTheHoverAndTheBubble() {
        var state = State()
        let p = point(.pi / 3 + 2 * .pi * 0.4)
        update(&state, 0, to: photos, at: p)
        XCTAssertEqual(state.hovered, "b")
        XCTAssertNil(state.bubble)
        var start: CGPoint?
        for frame in 1...240 {
            update(&state, Double(frame) / 60, at: p)
            if let bubble = state.bubble, start == nil {
                start = bubble.origin
                XCTAssertEqual(bubble.opacity(at: Double(frame) / 60), 0)
            }
        }
        XCTAssertEqual(state.hovered, "a")
        XCTAssertEqual(state.sectors.map(\.radius), [91, 86, 86])
        XCTAssertEqual(state.bubble?.origin, state.layout.tooltipOrigin(state.sectors[0]))
        XCTAssertNotEqual(state.bubble?.origin, start, "the bubble goes with its slice")
        XCTAssertEqual(state.bubble?.opacity(at: 4), 1)
    }

    func testAfterAClickThePieWaitsForThePointerToMove() {
        var (state, points) = settled()
        let p = points[0], hole = point(0, radius: 0)
        update(&state, 4, at: p)
        update(&state, 5, at: p)
        XCTAssertNil(state.click(at: hole))
        XCTAssertEqual(state.click(at: p), "a")
        update(&state, 5, at: p)
        XCTAssertNil(state.bubble)
        XCTAssertEqual(state.leaving?.opacity(at: 5), 1)
        XCTAssertEqual(state.hovered, "a")
        update(&state, 6, to: State.Model(items: photos.items.reversed()), at: p, still: true)
        XCTAssertEqual(state.hovered, "a", "the slice that was picked stays large")
        XCTAssertEqual(state.sectors.map(\.radius), [86, 86, 91])
        XCTAssertNil(state.bubble)
        update(&state, 7, at: CGPoint(x: p.x + 1, y: p.y), still: true)
        XCTAssertEqual(state.hovered, "b")
        update(&state, 8, at: points[2], still: true)
        XCTAssertEqual(state.click(at: points[2]), "a")
        update(&state, 9)
        XCTAssertNil(state.hovered)
    }

    func testAPieWithoutSlicesHasNoHover() {
        var (state, points) = settled()
        update(&state, 4, at: points[0])
        update(&state, 5, to: State.Model(), at: points[0])
        XCTAssertTrue(state.sectors.isEmpty)
        XCTAssertNil(state.hovered)
        XCTAssertNil(state.bubble)
        XCTAssertNotNil(state.leaving)
        XCTAssertNil(state.click(at: points[0]))
    }
}
