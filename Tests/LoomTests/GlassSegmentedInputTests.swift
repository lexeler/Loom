import LoomCore
import XCTest

final class GlassSegmentedInputTests: XCTestCase {
    private final class Input: GlassSegmentedInput {
        var time = 10.0

        override func receiptTime() -> Double { time }
    }

    private func layout(_ labels: [String], _ size: MetalGlassSegmentSize = .large) -> MetalGlassSegmentedLayout {
        MetalGlassSegmentedLayout(labels: labels, advances: labels.map { Double($0.count) * 8 }, size: size)
    }

    private func input(selected: Int? = 0) -> Input { Input(layout: layout(["Day", "Week", "Month"]), selected: selected) }

    private func follow(_ input: Input, _ selected: Int?) -> Bool {
        input.configure(labels: input.labels, size: input.size, selected: selected) {
            XCTFail("The titles are the same")
            return input.model.layout
        }
    }

    private func middle(_ input: Input, _ index: Int) -> CGPoint {
        CGPoint(x: input.model.layout.pillFrames[index].midX, y: input.model.layout.pillFrames[index].midY)
    }

    private func rest(_ input: Input) -> CGRect {
        input.time += 5
        return input.model.state(at: input.time).rect
    }

    func testAReleasePicksOnceAndTheDocumentMayRefuseIt() {
        let input = input()
        input.press(at: middle(input, 1))
        input.time += 0.1
        XCTAssertEqual(input.release(at: middle(input, 1)), 1)
        XCTAssertNil(input.release(at: middle(input, 1)))
        XCTAssertFalse(follow(input, 1))
        XCTAssertEqual(rest(input), input.model.layout.pillFrames[1])
        input.press(at: middle(input, 2))
        input.time += 0.1
        XCTAssertEqual(input.release(at: middle(input, 2)), 2)
        XCTAssertTrue(follow(input, 1))
        XCTAssertEqual(rest(input), input.model.layout.pillFrames[1])
    }

    func testADragPicksTheTitleUnderThePill() {
        let input = input()
        input.press(at: middle(input, 0))
        for step in 1 ... 8 {
            input.time += 0.02
            input.drag(to: CGPoint(x: middle(input, 0).x + (middle(input, 2).x - middle(input, 0).x) * CGFloat(step) / 8, y: middle(input, 0).y))
        }
        XCTAssertEqual(input.release(at: middle(input, 2)), 2)
    }

    func testAPressIsNotMovedByTheValueAndACancelledOneShowsIt() {
        let input = input()
        input.press(at: middle(input, 1))
        XCTAssertFalse(follow(input, 2))
        input.cancel()
        XCTAssertNil(input.release(at: middle(input, 1)))
        XCTAssertTrue(follow(input, 2))
        XCTAssertEqual(rest(input), input.model.layout.pillFrames[2])
        input.cancel()
        XCTAssertEqual(rest(input), input.model.layout.pillFrames[2])
    }

    func testTheFirstValueIsShownAtOnceAndALaterOneSlides() {
        let input = input(selected: nil)
        XCTAssertFalse(follow(input, nil))
        XCTAssertTrue(follow(input, 2))
        input.time += 0.05
        XCTAssertEqual(input.model.state(at: input.time).rect, input.model.layout.pillFrames[2])
        XCTAssertTrue(follow(input, 0))
        input.time += 0.05
        let moving = input.model.state(at: input.time).rect.minX
        XCTAssertGreaterThan(moving, input.model.layout.pillFrames[0].minX)
        XCTAssertLessThan(moving, input.model.layout.pillFrames[2].minX)
    }

    func testNewTitlesAreMeasuredOnceAndKeepTheSelection() {
        let input = input(selected: 1)
        var measured = 0
        for (labels, size) in [(["Morning", "Evening"], MetalGlassSegmentSize.large), (["Morning", "Evening"], .large), (["Morning", "Evening"], .extraLarge)] {
            input.configure(labels: labels, size: size, selected: nil) {
                measured += 1
                return layout(labels, size)
            }
        }
        XCTAssertEqual(measured, 2)
        XCTAssertEqual(input.labels, ["Morning", "Evening"])
        XCTAssertEqual(input.size, .extraLarge)
        XCTAssertEqual(input.model.layout.labels, ["Morning", "Evening"])
        XCTAssertEqual(input.model.selected, 1)
    }

    func testNewTitlesShowTheirValueAtOnce() {
        let input = input()
        XCTAssertFalse(input.configure(labels: ["Morning", "Evening"], size: .large, selected: 1) { layout(["Morning", "Evening"]) })
        XCTAssertEqual(input.model.state(at: input.time).rect, input.model.layout.pillFrames[1])
    }

    func testASelectionFromCodeForgetsTheRelease() {
        let input = input()
        input.press(at: middle(input, 1))
        input.time += 0.1
        XCTAssertEqual(input.release(at: middle(input, 1)), 1)
        input.select(0, animated: false)
        XCTAssertFalse(follow(input, 0))
        XCTAssertEqual(input.model.selected, 0)
    }

    func testHoverTellsWhenAnotherTitleIsReached() {
        let input = input()
        XCTAssertEqual([1, 1, 2].map { input.hover(at: middle(input, $0)) }, [true, false, true])
        XCTAssertTrue(input.hover(at: nil))
        XCTAssertFalse(input.hover(at: nil))
    }
}
