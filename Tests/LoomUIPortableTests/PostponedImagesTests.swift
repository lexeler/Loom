import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class PostponedImagesTests: XCTestCase {
    private final class Picture: LoomPostponableImage {
        let name: String
        let distance: CGFloat
        let showsPicture: Bool
        let shrinks: Bool
        var postponed: (key: Int, resized: Bool)?

        init(_ name: String, away distance: CGFloat, shown: Bool = true, shrinks: Bool = false) {
            self.name = name
            self.distance = distance
            showsPicture = shown
            self.shrinks = shrinks
        }
    }

    private let images = LoomPostponedImages<Picture>(pause: 0.25)
    private var now = 10.0
    private var loaded: [String] = []
    private var onLoad: ((Picture) -> Void)?

    private func postpone(_ picture: Picture, to size: Int = 80, resized: Bool = true) {
        if picture.postponed == nil { images.add(picture) }
        picture.postponed = (size, resized)
    }

    private func load(margin: CGFloat = 200) -> Double? {
        images.load(margin: margin, clock: { now }, isNear: { $0.distance <= $1 }, load: { picture in
            XCTAssertNil(picture.postponed, picture.name)
            loaded.append(picture.name)
            onLoad?(picture)
        })
    }

    private func wake() -> Double? { images.wake { now } }

    func testAnEmptyViewLoadsNearTheScreenAndAViewWithAPictureOnlyOnTheScreen() {
        postpone(Picture("empty near", away: 150, shown: false))
        postpone(Picture("empty far", away: 250, shown: false))
        postpone(Picture("near", away: 150))
        postpone(Picture("on screen", away: 0))
        XCTAssertEqual(load(), 0.25)
        XCTAssertEqual(loaded, ["empty near", "on screen"])
        XCTAssertNil(load(margin: 300))
        XCTAssertEqual(loaded, ["empty near", "on screen", "empty far"])
    }

    func testDistantPicturesWaitUntilTheResizeIsOver() {
        let first = Picture("first", away: 500), second = Picture("second", away: 900)
        postpone(first)
        postpone(second)
        XCTAssertEqual(load(), 0.25)
        XCTAssertTrue(images.resizes(at: now))
        XCTAssertEqual(first.postponed?.key, 80)
        XCTAssertEqual(first.postponed?.resized, false)
        now += 0.125
        XCTAssertNil(load(), "one timer is enough")
        XCTAssertEqual(loaded, [])
        XCTAssertFalse(images.isEmpty)
        now += 0.125
        XCTAssertFalse(images.resizes(at: now))
        XCTAssertNil(wake())
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["first", "second"])
        XCTAssertTrue(images.isEmpty)
        XCTAssertNil(first.postponed)
    }

    func testEveryNewSizeStartsThePauseAgain() {
        let picture = Picture("tile", away: 500)
        postpone(picture)
        XCTAssertEqual(load(), 0.25)
        now += 0.125
        postpone(picture, to: 60)
        XCTAssertNil(load())
        now += 0.125
        XCTAssertEqual(wake(), 0.125)
        XCTAssertNil(load())
        XCTAssertEqual(loaded, [])
        XCTAssertEqual(picture.postponed?.key, 60)
        now += 0.125
        XCTAssertNil(wake())
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["tile"])
    }

    func testAPictureThatShrinksOnTheScreenWaitsUntilItsSizeSettles() {
        let tile = Picture("tile", away: 0, shrinks: true)
        postpone(tile)
        XCTAssertEqual(load(), 0.25)
        XCTAssertEqual(tile.postponed?.key, 80)
        XCTAssertEqual(tile.postponed?.resized, false)
        now += 0.125
        postpone(tile, to: 60)
        XCTAssertNil(load())
        now += 0.125
        XCTAssertEqual(wake(), 0.125)
        XCTAssertNil(load())
        XCTAssertEqual(loaded, [])
        now += 0.125
        XCTAssertNil(wake())
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["tile"])
        XCTAssertTrue(images.isEmpty)
    }

    func testAPictureThatShrinksOnTheScreenHoldsBackNoOther() {
        postpone(Picture("shrinks", away: 0, shrinks: true))
        postpone(Picture("grows", away: 0))
        postpone(Picture("empty", away: 0, shown: false, shrinks: true))
        postpone(Picture("far", away: 500), resized: false)
        XCTAssertFalse(images.resizes(at: now))
        XCTAssertEqual(load(), 0.25)
        XCTAssertFalse(images.resizes(at: now))
        XCTAssertEqual(loaded, ["grows", "empty", "far"])
    }

    func testAPictureThatOnlyWaitsDoesNotProlongThePause() {
        postpone(Picture("resized", away: 500))
        XCTAssertEqual(load(), 0.25)
        now += 0.125
        postpone(Picture("created", away: 500, shown: false), resized: false)
        XCTAssertNil(load())
        now += 0.125
        XCTAssertNil(wake())
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["resized", "created"])
    }

    func testWithoutAResizeThePicturesOnTheScreenLoadFirst() {
        postpone(Picture("far", away: 500), resized: false)
        postpone(Picture("on screen", away: 0), resized: false)
        postpone(Picture("farther", away: 900), resized: false)
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["on screen", "far", "farther"])
        XCTAssertTrue(images.isEmpty)
    }

    func testAPictureThatNoLongerWaitsIsLeftAlone() {
        let picture = Picture("gone", away: 0)
        postpone(picture)
        picture.postponed = nil
        XCTAssertNil(load())
        XCTAssertEqual(loaded, [])
        XCTAssertTrue(images.isEmpty)
    }

    func testAPicturePostponedWhileAnotherLoadsWaitsForTheNextPass() {
        postpone(Picture("first", away: 0))
        onLoad = { [unowned self] _ in
            onLoad = nil
            postpone(Picture("second", away: 0))
        }
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["first"])
        XCTAssertFalse(images.isEmpty)
        XCTAssertNil(load())
        XCTAssertEqual(loaded, ["first", "second"])
    }

    func testTheTimerNeverWaitsLessThanAHundredthOfASecond() {
        postpone(Picture("tile", away: 500))
        XCTAssertEqual(load(), 0.25)
        now += 0.2421875
        XCTAssertEqual(wake(), 0.01)
    }

    private final class Layer {
        let place: CGRect
        let window: CGRect?
        let parent: Layer?

        init(_ place: CGRect, window: CGRect? = nil, in parent: Layer? = nil) {
            self.place = place
            self.window = window
            self.parent = parent
        }

        func frame(in space: Layer) -> CGRect {
            var rect = CGRect(origin: .zero, size: place.size), layer = self
            while layer !== space, let parent = layer.parent {
                rect = rect.offsetBy(dx: layer.place.minX, dy: layer.place.minY)
                layer = parent
            }
            return rect
        }
    }

    private let screen = Layer(CGRect(x: 0, y: 0, width: 400, height: 400), window: CGRect(x: 0, y: 0, width: 400, height: 400),
                               in: Layer(CGRect(x: 0, y: 0, width: 400, height: 400), window: CGRect(x: 0, y: 5000, width: 1, height: 1)))

    private func isNear(_ image: Layer, margin: CGFloat = 0) -> Bool {
        LoomImageVisibility.isNear(image, root: screen, margin: margin, parent: { $0.parent }, placement: { inner, outer in
            outer.window.map { ($0, inner.frame(in: outer)) }
        })
    }

    private func image(_ x: CGFloat, _ y: CGFloat, in parent: Layer) -> Layer { Layer(CGRect(x: x, y: y, width: 40, height: 40), in: parent) }

    func testAPictureIsNearWhenEveryScrollViewAroundItShowsIt() {
        let list = Layer(CGRect(x: 0, y: 100, width: 400, height: 300), window: CGRect(x: 0, y: 1000, width: 400, height: 300), in: screen)
        func rail(at y: CGFloat) -> Layer {
            let row = Layer(CGRect(x: 0, y: y, width: 400, height: 60), in: list)
            return Layer(CGRect(x: 0, y: 10, width: 400, height: 40), window: CGRect(x: 600, y: 0, width: 400, height: 40), in: row)
        }
        let shown = rail(at: 1200), far = rail(at: 1340)
        XCTAssertTrue(isNear(image(700, 0, in: shown)))
        XCTAssertFalse(isNear(image(100, 0, in: shown)), "scrolled out sideways")
        XCTAssertFalse(isNear(image(500, 0, in: shown)))
        XCTAssertTrue(isNear(image(500, 0, in: shown), margin: 100))
        XCTAssertFalse(isNear(image(700, 0, in: far)), "its row is scrolled out")
        XCTAssertTrue(isNear(image(700, 0, in: far), margin: 100))
        XCTAssertTrue(isNear(image(0, 200, in: screen)))
        XCTAssertFalse(isNear(image(0, 450, in: screen)))
        XCTAssertTrue(isNear(image(0, 450, in: screen), margin: 100))
    }

    func testAPictureInAScrollViewOutsideTheScreenIsNotNear() {
        let below = Layer(CGRect(x: 0, y: 700, width: 400, height: 300), window: CGRect(x: 0, y: 0, width: 400, height: 300), in: screen)
        XCTAssertFalse(isNear(image(0, 0, in: below), margin: 200))
        XCTAssertTrue(isNear(image(0, 0, in: below), margin: 400))
    }

    func testAPictureInAViewThatIsNotOnTheScreenCountsAsNear() {
        XCTAssertTrue(isNear(Layer(CGRect(x: 0, y: 9000, width: 40, height: 40))))
        XCTAssertTrue(isNear(image(0, 9000, in: Layer(CGRect(x: 0, y: 0, width: 400, height: 400)))))
        let list = Layer(CGRect(x: 0, y: 0, width: 400, height: 400), window: CGRect(x: 0, y: 0, width: 400, height: 400))
        XCTAssertTrue(isNear(image(0, 200, in: list)))
        XCTAssertFalse(isNear(image(0, 900, in: list)))
    }

    func testAPictureIsVisibleWhereTheScrollViewsAroundItMeet() {
        let kinds: [NodeKind] = [.vstack, .scroll, .forEach, .vstack, .hscroll, .image]
        let chain = kinds.enumerated().map { Element(node: Int32($0.offset), kind: $0.element, scope: .empty) }
        for (parent, child) in zip(chain, chain.dropFirst()) { child.parent = parent }
        let outer = CGRect(x: 0, y: 100, width: 400, height: 200)
        var clips = [1: outer, 4: CGRect(x: 0, y: 250, width: 200, height: 100)], asked: [Int] = []
        func isVisible(_ x: CGFloat, _ y: CGFloat) -> Bool {
            asked = []
            return LoomImageVisibility.isVisible(CGRect(x: x, y: y, width: 40, height: 40), of: chain[5], in: CGRect(x: 0, y: 0, width: 400, height: 400)) { element in
                let index = Int(element.node)
                asked.append(index)
                return clips[index]
            }
        }
        XCTAssertTrue(isVisible(20, 255))
        XCTAssertEqual(asked, [4, 1])
        XCTAssertFalse(isVisible(20, 305), "the outer scroll view ends above it")
        XCTAssertFalse(isVisible(20, 190), "the inner scroll view starts below it")
        XCTAssertEqual(asked, [4])
        XCTAssertFalse(isVisible(20, 450), "it is below the screen")
        XCTAssertEqual(asked, [])
        clips[4] = CGRect(x: 0, y: 320, width: 200, height: 60)
        XCTAssertFalse(isVisible(20, 290), "the scroll views do not meet")
        clips[1] = nil
        XCTAssertTrue(isVisible(20, 290), "a scroll view that is not drawn hides nothing")
    }
}
