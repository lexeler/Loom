import XCTest
@testable import LoomGame

final class SpriteHoldTests: XCTestCase {
    private func held(loop: Bool = true, next: String? = nil, events: [LoomSpriteEvent] = []) -> LoomSpriteSheet {
        LoomSpriteSheet(image: "walk", frameWidth: 8, frameHeight: 8, columns: 3, clips: [
            LoomSpriteClip(name: "walk", frames: [0, 1, 2], fps: 10, holds: [0.125, 0.5, 0.25], loop: loop, next: next, events: events),
            LoomSpriteClip(name: "idle", frames: [2], fps: 4),
        ])
    }

    func testEachFrameKeepsItsOwnHold() {
        let sheet = held()
        var animator = LoomSpriteAnimator()
        let step = 0.0625
        let entering: [Int: Int] = [2: 1, 10: 2, 14: 0, 16: 1]
        for tick in 1 ... 16 {
            animator.advance(step, sheet: sheet, event: { _, _ in }, ended: { _ in })
            guard let expected = entering[tick] else { continue }
            XCTAssertEqual(animator.index, expected, "tick \(tick)")
            XCTAssertEqual(animator.time, 0, accuracy: 1e-15, "tick \(tick)")
        }
        var probe = LoomSpriteAnimator()
        probe.advance(0.0625, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(probe.index, 0)
        XCTAssertEqual(probe.time, 0.0625, accuracy: 1e-15)
        probe.advance(0.0625, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(probe.index, 1)
        XCTAssertEqual(probe.time, 0, accuracy: 1e-15)
        probe.advance(0.25, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(probe.index, 1)
        XCTAssertEqual(probe.time, 0.25, accuracy: 1e-15)
    }

    func testHoldPlaybackMatchesOneBigStep() {
        let sheet = held()
        var split = LoomSpriteAnimator()
        var single = LoomSpriteAnimator()
        for _ in 0 ..< 14 {
            split.advance(0.0625, sheet: sheet, event: { _, _ in }, ended: { _ in })
        }
        single.advance(0.875, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(split, single)
        XCTAssertEqual(split.index, 0)
        XCTAssertEqual(split.time, 0)

        var ragged = LoomSpriteAnimator()
        var reference = LoomSpriteAnimator()
        for _ in 0 ..< 60 {
            ragged.advance(1.0 / 60, sheet: sheet, event: { _, _ in }, ended: { _ in })
        }
        reference.advance(1.0, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(ragged.index, reference.index)
        XCTAssertEqual(ragged.time, reference.time, accuracy: 1e-12)
    }

    func testHoldsFireEventsAndHandOverToTheNextClip() {
        let sheet = held(loop: false, next: "idle", events: [LoomSpriteEvent(frame: 1, name: "step"), LoomSpriteEvent(frame: 2, name: "land")])
        var animator = LoomSpriteAnimator()
        var events: [String] = []
        var ends: [Int] = []
        for _ in 0 ..< 7 {
            animator.advance(0.0625, sheet: sheet, event: { _, name in events.append(name) }, ended: { ends.append($0) })
        }
        XCTAssertEqual(events, ["step"])
        XCTAssertTrue(ends.isEmpty)
        for _ in 0 ..< 7 {
            animator.advance(0.0625, sheet: sheet, event: { _, name in events.append(name) }, ended: { ends.append($0) })
        }
        XCTAssertEqual(events, ["step", "land"])
        XCTAssertEqual(ends, [0])
        XCTAssertEqual(animator.clip, 1)
        XCTAssertEqual(animator.index, 0)
        XCTAssertEqual(animator.time, 0)
        XCTAssertFalse(animator.finished)
    }

    func testSeekUsesTheHoldOfEveryFrame() {
        let sheet = held()
        var animator = LoomSpriteAnimator()
        animator.seek(0.0625, sheet: sheet)
        XCTAssertEqual(animator.index, 0)
        XCTAssertEqual(animator.time, 0.0625, accuracy: 1e-15)
        animator.seek(0.125, sheet: sheet)
        XCTAssertEqual(animator.index, 1)
        XCTAssertEqual(animator.time, 0, accuracy: 1e-15)
        animator.seek(0.625, sheet: sheet)
        XCTAssertEqual(animator.index, 2)
        XCTAssertEqual(animator.time, 0, accuracy: 1e-15)
        animator.seek(0.875, sheet: sheet)
        XCTAssertEqual(animator.index, 0)
        XCTAssertEqual(animator.time, 0, accuracy: 1e-15)
        animator.seek(1.0625, sheet: sheet)
        XCTAssertEqual(animator.index, 1)
        XCTAssertEqual(animator.time, 0.0625, accuracy: 1e-15)

        let once = held(loop: false)
        animator.seek(0.8125, sheet: once)
        XCTAssertEqual(animator.index, 2)
        XCTAssertEqual(animator.time, 0.1875, accuracy: 1e-15)
        XCTAssertFalse(animator.finished)
        animator.seek(0.875, sheet: once)
        XCTAssertEqual(animator.index, 2)
        XCTAssertEqual(animator.time, 0, accuracy: 1e-15)
        XCTAssertTrue(animator.finished)
    }

    func testSeekAndPlaybackAgreeAtHoldsBoundaries() {
        let sheet = held()
        for seconds in [0.0, 0.0625, 0.125, 0.5, 0.625, 0.8125, 0.875, 1.0625] {
            var played = LoomSpriteAnimator()
            played.advance(seconds, sheet: sheet, event: { _, _ in }, ended: { _ in })
            var sought = LoomSpriteAnimator()
            sought.seek(seconds, sheet: sheet)
            XCTAssertEqual(played.index, sought.index, "\(seconds) s")
            XCTAssertEqual(played.time, sought.time, accuracy: 1e-12, "\(seconds) s")
        }
    }

    func testHoldsThatDoNotFitTheFramesFallBackToFps() {
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0, 1, 2], fps: 8, holds: [0.1, 0.2]).holds, [])
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0, 1], fps: 8, holds: [0.1, 0]).holds, [])
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0, 1], fps: 8, holds: [-0.1, 0.2]).holds, [])
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0, 1], fps: 8, holds: [.nan, 0.2]).holds, [])
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0], fps: 8, holds: [0.00001]).holds, [LoomSpriteClip.minHold])
        XCTAssertEqual(LoomSpriteClip(name: "a", frames: [0], fps: 8, holds: [10000]).holds, [LoomSpriteClip.maxHold])
        XCTAssertFalse(LoomSpriteClip(name: "a", frames: [0], fps: 0).isAnimated)
        XCTAssertTrue(LoomSpriteClip(name: "a", frames: [0], fps: 0, holds: [0.5]).isAnimated)
        let clip = LoomSpriteClip(name: "a", frames: [0, 1], fps: 8, holds: [0.1])
        XCTAssertEqual(clip.holds, [])
        let sheet = LoomSpriteSheet(image: "a", frameWidth: 4, frameHeight: 4, columns: 2, clips: [clip])
        var animator = LoomSpriteAnimator()
        animator.advance(0.125, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(animator.index, 1)
        XCTAssertEqual(animator.time, 0, accuracy: 1e-15)
    }
}
